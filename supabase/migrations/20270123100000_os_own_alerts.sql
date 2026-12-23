-- Keep the SalaryBox app exactly as it is (GM, 23 Dec 2026: "the salarybox app should not be affected till I say so").
-- Minimal Stroke OS alerts no longer go into SalaryBox's alert list (the bell staff see in SalaryBox). They live in the
-- OS's own list (notification_outbox, in-app rows) and show in the OS bell. The GM can later switch on
-- notify.salarybox_bell to also copy them into SalaryBox. Only OS objects change here.

insert into public.os_settings (key, value, description)
values ('notify.salarybox_bell', 'false'::jsonb, 'Also show Minimal Stroke OS alerts in the SalaryBox app bell')
on conflict (key) do nothing;

alter table public.notification_outbox add column if not exists read_at timestamptz;

create or replace function public.os_notify(
  p_event text, p_title text, p_body text default null, p_link text default null,
  p_owner uuid default null, p_entity_type text default null, p_entity_id uuid default null,
  p_only_rule uuid default null)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  ev public.notification_events;
  rule public.notification_rules;
  uid uuid;
  ch text;
  st record;
  prefs public.notification_prefs;
  n int := 0;
  seen text[] := '{}';
begin
  select * into ev from public.notification_events where key = p_event;
  if not found then
    raise exception 'Unknown notification event %', p_event using errcode = '22023';
  end if;
  for rule in select * from public.notification_rules
              where event_key = p_event and is_active and (p_only_rule is null or id = p_only_rule)
  loop
    for uid in select * from public.os_notify_recipients(rule, p_owner)
    loop
      select * into prefs from public.notification_prefs where user_id = uid;
      foreach ch in array rule.channels
      loop
        continue when (uid::text || ch) = any (seen);           -- one alert per person per channel
        seen := seen || (uid::text || ch);
        if ch = 'in_app' then
          -- SalaryBox's own bell stays as it is unless the GM switches this on (notify.salarybox_bell).
          if coalesce((select (value)::text = 'true' from public.os_settings where key = 'notify.salarybox_bell'), false) then
            insert into public.notifications (user_id, title, message, type)
            values (uid, p_title, coalesce(p_body, ''), case when ev.urgent then 'Urgent' else 'Info' end);
          end if;
          insert into public.notification_outbox (event_key, user_id, channel, title, body, link, entity_type,
                                                  entity_id, urgent, status, sent_at)
          values (p_event, uid, 'in_app', p_title, p_body, p_link, p_entity_type, p_entity_id, ev.urgent, 'sent', now());
        else
          if (ch = 'push' and prefs.push_enabled is false) or (ch = 'email' and prefs.email_enabled is false) then
            continue;
          end if;
          select * into st from public.os_notify_send_time(uid, ev.urgent, now() + make_interval(mins => rule.delay_minutes));
          insert into public.notification_outbox (event_key, user_id, channel, title, body, link, entity_type,
                                                  entity_id, urgent, digest, scheduled_for)
          values (p_event, uid, ch, p_title, p_body, p_link, p_entity_type, p_entity_id, ev.urgent,
                  st.is_digest, st.send_at);
        end if;
        n := n + 1;
      end loop;
    end loop;
  end loop;
  return n;
end;
$$;


revoke all on function public.os_notify(text, text, text, text, uuid, text, uuid, uuid) from public, anon, authenticated;
grant execute on function public.os_notify(text, text, text, text, uuid, text, uuid, uuid) to service_role;

-- The OS bell: my in-app alerts, newest first.
create or replace view public.my_alerts with (security_invoker = true) as
  select id, event_key, title, body, link, urgent, created_at, read_at
  from public.notification_outbox
  where user_id = auth.uid() and channel = 'in_app'
  order by created_at desc
  limit 100;
grant select on public.my_alerts to authenticated;

create or replace function public.os_alerts_read(p_ids bigint[] default null)
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  update public.notification_outbox set read_at = now()
   where user_id = auth.uid() and channel = 'in_app' and read_at is null
     and (p_ids is null or id = any (p_ids));
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.os_alerts_read(bigint[]) from public, anon;
grant execute on function public.os_alerts_read(bigint[]) to authenticated;
