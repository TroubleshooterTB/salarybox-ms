-- Making the day easier for staff (GM, 23 Dec 2026): phone search, smart nudges, tomorrow's plan, team at a glance,
-- pictures on the factory tablet, thank-you wall and celebrations, a reader for visiting cards and bills.
-- Additive only. SalaryBox tables are read, never written.

-- 1. Find anything by a phone number (customer, collaborator, enquiry, order, service ticket). Matches the last digits;
--    returns only what the person may already open. The number itself is never returned.
create or replace function public.os_find_by_phone(p_digits text)
returns table (kind text, id uuid, title text, sub text, href text)
language plpgsql stable security definer set search_path = public as $$
declare d text := right(regexp_replace(coalesce(p_digits, ''), '\D', '', 'g'), 10);
begin
  if auth.uid() is null or length(d) < 6 then return; end if;
  return query
  with c as (
    select ct.id, ct.name, ct.kind from public.contacts ct
    where regexp_replace(coalesce(ct.phone, ''), '\D', '', 'g') like '%' || d
    union
    select ct.id, ct.name, ct.kind from public.contact_people p join public.contacts ct on ct.id = p.contact_id
    where regexp_replace(coalesce(p.phone, ''), '\D', '', 'g') like '%' || d
    limit 50
  )
  select 'enquiry'::text, l.id, coalesce(c.name, l.title), l.title || coalesce(' · ' || l.city, ''), '/sales/leads/' || l.id
  from c join public.leads l on l.contact_id = c.id
  where l.deleted_at is null and public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id)
  union all
  select 'collaborator', c.id, c.name, initcap(replace(c.kind, '_', ' ')), '/sales/collaborators/' || c.id
  from c where public.os_is_collaborator_kind(c.kind) and public.os_sales_staff()
  union all
  select 'order', o.id, coalesce(c.name, o.number), 'Order ' || coalesce(o.number, ''), '/orders/' || o.id
  from c join public.orders o on o.contact_id = c.id
  where o.status <> 'cancelled' and public.os_order_visible(o.id)
  union all
  select 'enquiry', l.id, l.title, 'Site supervisor on this enquiry', '/sales/leads/' || l.id
  from public.leads l
  where regexp_replace(coalesce(l.site_supervisor_phone, ''), '\D', '', 'g') like '%' || d
    and l.deleted_at is null and public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id)
  limit 30;
end;
$$;

-- 2. Smart nudges for a salesperson: customers looking at what we sent, quiet collaborators, quotes not opened.
create or replace view public.sales_nudge_list as
with mine as (select auth.uid() as me)
select 'viewing'::text as kind, l.id as ref_id, '/sales/leads/' || l.id as href,
       coalesce(c.name, l.title) || ' opened what you sent ' || count(v.id) || ' times today' as title,
       'Good moment to call' as sub, max(v.at) as at, 1 as rank
from public.share_links s
join public.share_views v on v.link_id = s.id and v.at >= date_trunc('day', now())
join public.leads l on l.id = s.lead_id
left join public.contacts c on c.id = l.contact_id
where l.owner_id = (select me from mine) and l.deleted_at is null and public.os_lead_is_open(l.stage_code)
group by l.id, c.name, l.title
having count(v.id) >= 2
union all
select 'quiet_collaborator', c.id, '/sales/collaborators/' || c.id,
       coalesce(c.salutation || ' ', '') || c.name || case when max(l.created_at) is null then ' has not sent a client yet'
         else ' has not sent a client in ' || (current_date - max(l.created_at)::date) || ' days' end,
       'A call or a visit keeps you in mind', coalesce(max(l.created_at), c.created_at), 3
from public.contacts c
left join public.leads l on l.architect_contact_id = c.id and l.deleted_at is null
where c.owner_id = (select me from mine) and public.os_is_collaborator_kind(c.kind) and not c.archived
group by c.id
having coalesce(max(l.created_at), c.created_at) < now() - interval '45 days'
union all
select 'quote_unopened', q.id, '/sales/quotes/' || q.id,
       'Quote ' || q.number || ' for ' || coalesce(c.name, 'a customer') || ' sent ' || (current_date - q.sent_at::date) || ' days ago, not opened',
       'Check they received it', q.sent_at, 2
from public.quotes q
left join public.contacts c on c.id = q.contact_id
where q.salesperson_id = (select me from mine) and q.state = 'sent' and q.sent_at < now() - interval '2 days'
  and q.sent_at > now() - interval '20 days'
  and not exists (select 1 from public.share_links s where s.ref_id = q.id and s.views > 0);

-- 3. Tomorrow's plan for a salesperson: follow-ups, visits, collaborator meetings, with the address for a route.
create or replace function public.os_my_plan(p_day date default current_date + 1)
returns table (kind text, at timestamptz, title text, sub text, address text, href text)
language sql stable security definer set search_path = public as $$
  select 'followup', l.next_followup_at, coalesce(c.name, l.title), l.title,
         nullif(concat_ws(', ', nullif(c.street, ''), coalesce(l.city, c.city), nullif(c.pincode, '')), ''), '/sales/leads/' || l.id
  from public.leads l left join public.contacts c on c.id = l.contact_id
  where l.owner_id = auth.uid() and l.deleted_at is null and public.os_lead_is_open(l.stage_code)
    and (l.next_followup_at at time zone 'Asia/Kolkata')::date = p_day
  union all
  select 'visit', b.starts_at, coalesce(c.name, l.title, 'Visit'), initcap(replace(b.kind, '_', ' ')), b.address,
         case when b.lead_id is not null then '/sales/leads/' || b.lead_id else '/sales/visits' end
  from public.visit_bookings b left join public.leads l on l.id = b.lead_id left join public.contacts c on c.id = l.contact_id
  where b.person_id = auth.uid() and b.status not in ('cancelled', 'done') and (b.starts_at at time zone 'Asia/Kolkata')::date = p_day
  union all
  select 'meet', null, coalesce(c.salutation || ' ', '') || c.name, 'Collaborator meeting due', nullif(concat_ws(', ', nullif(c.street, ''), c.city), ''),
         '/sales/collaborators/' || c.id
  from public.contacts c
  where c.owner_id = auth.uid() and public.os_is_collaborator_kind(c.kind) and not c.archived and c.next_meet_on = p_day
  order by 2 nulls last, 1;
$$;

-- The 7 pm note for tomorrow (run by the evening job)
create or replace function public.os_evening_plan_sweep()
returns int language plpgsql security definer set search_path = public as $$
declare r record; n int := 0; v_day date := (now() at time zone 'Asia/Kolkata')::date + 1;
begin
  for r in
    with x as (
      select l.owner_id as who, count(*) as f, 0 as v, 0 as m from public.leads l
      where l.deleted_at is null and public.os_lead_is_open(l.stage_code) and (l.next_followup_at at time zone 'Asia/Kolkata')::date = v_day
        and l.owner_id is not null group by 1
      union all
      select b.person_id, 0, count(*), 0 from public.visit_bookings b
      where b.status not in ('cancelled', 'done') and (b.starts_at at time zone 'Asia/Kolkata')::date = v_day group by 1
      union all
      select c.owner_id, 0, 0, count(*) from public.contacts c
      where public.os_is_collaborator_kind(c.kind) and not c.archived and c.next_meet_on = v_day and c.owner_id is not null group by 1
    )
    select who, sum(f) as f, sum(v) as v, sum(m) as m from x group by who
  loop
    perform public.os_notify('sales.tomorrow_plan', 'Tomorrow: ' ||
      concat_ws(', ', case when r.f > 0 then r.f || ' follow-up' || case when r.f > 1 then 's' else '' end end,
                      case when r.v > 0 then r.v || ' visit' || case when r.v > 1 then 's' else '' end end,
                      case when r.m > 0 then r.m || ' collaborator meeting' || case when r.m > 1 then 's' else '' end end),
      'Open your plan for the route and the numbers', '/sales/tomorrow', r.who, 'person', r.who);
    n := n + 1;
  end loop;
  return n;
end;
$$;
insert into public.notification_events (key, module_code, name, description, default_channels, urgent)
values ('sales.tomorrow_plan', 'sales.leads', 'Tomorrow''s plan', 'Tomorrow''s follow-ups, visits and meetings, at 7 pm', '{in_app,push}', false)
on conflict (key) do nothing;

-- 4. Team at a glance: for a manager, the people who report to them (GM, MD and Super Admin see everyone).
create or replace view public.team_today_list as
with ppl as (
  select p.id, p.full_name, p.job_title, p.department, p.branch
  from public.profiles p
  where coalesce(p.is_active, true) and p.date_of_leaving is null and p.id <> auth.uid()
    and (public.os_is_manager_of(auth.uid(), p.id) or public.os_is_top_exec() or public.is_super_admin(auth.uid()))
), att as (
  select a.user_id, min(a.timestamp) filter (where a.type ilike 'in%') as first_in, max(a.timestamp) filter (where a.type ilike 'out%') as last_out
  from public.attendance a
  where a.timestamp >= (date_trunc('day', now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata')
    and a.user_id in (select id from ppl)
  group by 1
)
select p.id, p.full_name, p.job_title, p.department, p.branch,
       (att.first_in at time zone 'Asia/Kolkata')::time as in_at,
       (att.last_out at time zone 'Asia/Kolkata')::time as out_at,
       exists (select 1 from public.leave_requests r where r.user_id = p.id and r.status ilike 'approved'
               and current_date between r.start_date and r.end_date) as on_leave,
       (select count(*) from public.order_tasks t where t.assigned_to = p.id and t.status = 'open') as open_tasks,
       (select count(*) from public.order_tasks t where t.assigned_to = p.id and t.status = 'open' and t.due_at < now()) as late_tasks,
       (select count(*) from public.leads l where l.owner_id = p.id and l.deleted_at is null and public.os_lead_is_open(l.stage_code)
          and l.next_followup_at < now()) as late_followups,
       (select count(*) from public.job_cards j where j.assigned_to = p.id and j.status in ('ready', 'in_progress')) as job_cards
from ppl p left join att on att.user_id = p.id;

-- 5. Pictures for the factory tablet: the product picture and the chosen finishes of each job card's order line.
create or replace function public.os_card_pictures(p_cards uuid[])
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_object_agg(c.id, jsonb_build_object(
    'image', coalesce(ol.image_path, pr.image_path),
    'image_bucket', case when ol.image_path is not null then 'os-files' else 'os-catalogue' end,
    'swatches', (select coalesce(jsonb_agg(jsonb_build_object('slot', mc.slot_key, 'name', fo.name, 'code', fo.code, 'image', fo.image_path)
                                           order by ms.sort, mc.slot_key), '[]')
                 from public.quote_line_material_sets ms
                 join public.quote_material_choices mc on mc.set_id = ms.id
                 join public.finish_options fo on fo.id = mc.finish_option_id
                 where ms.line_id = ol.quote_line_id))), '{}')
  from public.job_cards c
  join public.order_lines ol on ol.id = c.order_line_id
  left join public.products pr on pr.id = ol.product_id
  where c.id = any(p_cards);
$$;
revoke all on function public.os_card_pictures(uuid[]) from public, anon, authenticated;

-- 6. Thank-you wall and celebrations
create table if not exists public.staff_thanks (
  id uuid primary key default gen_random_uuid(),
  from_id uuid not null references public.profiles(id) on delete cascade default auth.uid(),
  to_id uuid not null references public.profiles(id) on delete cascade,
  message text not null check (length(btrim(message)) between 3 and 400),
  value text,
  created_at timestamptz not null default now()
);
create index if not exists staff_thanks_to on public.staff_thanks (to_id, created_at desc);
alter table public.staff_thanks enable row level security;

create table if not exists public.staff_thanks_cheers (
  thanks_id uuid not null references public.staff_thanks(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade default auth.uid(),
  created_at timestamptz not null default now(),
  primary key (thanks_id, user_id)
);
alter table public.staff_thanks_cheers enable row level security;

-- Birthdays are opt-in: a person adds their own (day and month only shown to others), or HR adds it.
create table if not exists public.staff_birthdays (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  birth_date date not null,
  show_to_team boolean not null default true,
  updated_at timestamptz not null default now()
);
alter table public.staff_birthdays enable row level security;

create or replace function public.os_is_staff() returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles p where p.id = auth.uid() and coalesce(p.is_active, true) and p.date_of_leaving is null)
     and coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') = 'staff';
$$;

create or replace function public.os_thanks_send(p_to uuid, p_message text, p_value text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v uuid; v_from text;
begin
  if not public.os_is_staff() then raise exception 'Only staff can send thanks' using errcode = '42501'; end if;
  if p_to = auth.uid() then raise exception 'Thank someone else'; end if;
  if not exists (select 1 from public.profiles where id = p_to and coalesce(is_active, true) and date_of_leaving is null) then raise exception 'Pick a colleague'; end if;
  if (select count(*) from public.staff_thanks where from_id = auth.uid() and created_at > now() - interval '1 day') >= 10 then
    raise exception 'That is 10 thank-yous today. Save some for tomorrow.';
  end if;
  insert into public.staff_thanks (to_id, message, value) values (p_to, btrim(p_message), nullif(btrim(p_value), '')) returning id into v;
  select full_name into v_from from public.profiles where id = auth.uid();
  perform public.os_notify('staff.thanks', coalesce(v_from, 'A colleague') || ' thanked you', left(btrim(p_message), 140), '/me/team', p_to, 'staff_thanks', v);
  return v;
end;
$$;
create or replace function public.os_thanks_cheer(p_id uuid, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_is_staff() then raise exception 'Only staff' using errcode = '42501'; end if;
  if p_on then insert into public.staff_thanks_cheers (thanks_id) values (p_id) on conflict do nothing;
  else delete from public.staff_thanks_cheers where thanks_id = p_id and user_id = auth.uid(); end if;
end;
$$;
create or replace function public.os_birthday_save(p_date date, p_show boolean, p_user uuid default null)
returns void language plpgsql security definer set search_path = public as $$
declare v_user uuid := coalesce(p_user, auth.uid());
begin
  if v_user <> auth.uid() and not (public.os_has_permission('hr.recruitment', 'edit') or public.is_super_admin(auth.uid())) then
    raise exception 'Only HR can set someone else''s birthday' using errcode = '42501';
  end if;
  if p_date is null then delete from public.staff_birthdays where user_id = v_user; return; end if;
  if p_date > current_date - interval '15 years' or p_date < date '1940-01-01' then raise exception 'Check the date'; end if;
  insert into public.staff_birthdays (user_id, birth_date, show_to_team) values (v_user, p_date, coalesce(p_show, true))
  on conflict (user_id) do update set birth_date = excluded.birth_date, show_to_team = excluded.show_to_team, updated_at = now();
end;
$$;
insert into public.notification_events (key, module_code, name, description, default_channels, urgent)
values ('staff.thanks', 'hr.self', 'Thank-you from a colleague', 'A colleague thanked you', '{in_app,push}', false)
on conflict (key) do nothing;

create or replace view public.staff_thanks_list as
select t.id, t.from_id, f.full_name as from_name, t.to_id, tp.full_name as to_name, tp.department as to_department,
       t.message, t.value, t.created_at,
       (select count(*) from public.staff_thanks_cheers c where c.thanks_id = t.id) as cheers,
       exists (select 1 from public.staff_thanks_cheers c where c.thanks_id = t.id and c.user_id = auth.uid()) as cheered
from public.staff_thanks t
join public.profiles f on f.id = t.from_id
join public.profiles tp on tp.id = t.to_id
where public.os_is_staff() and t.created_at > now() - interval '120 days';

-- Birthdays (day and month only, opted in) and work anniversaries, each person's next date
create or replace view public.staff_celebration_list as
with d as (select (now() at time zone 'Asia/Kolkata')::date as today)
select p.id as user_id, p.full_name, p.department, 'birthday'::text as kind,
       make_date(extract(year from d.today)::int + case when to_char(b.birth_date, 'MMDD') < to_char(d.today, 'MMDD') then 1 else 0 end,
                 extract(month from b.birth_date)::int,
                 least(extract(day from b.birth_date)::int, case when extract(month from b.birth_date) = 2 then 28 else 31 end)) as on_day,
       null::int as years
from public.staff_birthdays b join public.profiles p on p.id = b.user_id, d
where public.os_is_staff() and b.show_to_team and coalesce(p.is_active, true) and p.date_of_leaving is null
union all
select p.id, p.full_name, p.department, 'work_anniversary',
       make_date(extract(year from d.today)::int + case when to_char(p.joining_date, 'MMDD') < to_char(d.today, 'MMDD') then 1 else 0 end,
                 extract(month from p.joining_date)::int,
                 least(extract(day from p.joining_date)::int, case when extract(month from p.joining_date) = 2 then 28 else 31 end)),
       (extract(year from d.today)::int + case when to_char(p.joining_date, 'MMDD') < to_char(d.today, 'MMDD') then 1 else 0 end
         - extract(year from p.joining_date)::int)
from public.profiles p, d
where public.os_is_staff() and p.joining_date is not null and p.joining_date < d.today - 300
  and coalesce(p.is_active, true) and p.date_of_leaving is null;

create or replace view public.my_birthday as
select b.birth_date, b.show_to_team from public.staff_birthdays b where b.user_id = auth.uid();

-- 7. Reading a visiting card or a bill with AI: a daily limit per person, logged.
create table if not exists public.ai_read_log (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references public.profiles(id) on delete set null,
  kind text not null,
  ok boolean not null,
  model text,
  error text,
  created_at timestamptz not null default now()
);
alter table public.ai_read_log enable row level security;

-- 8. Help videos per screen (a link the Super Admin pastes; shown on that screen's help)
insert into public.os_settings (key, value)
values ('help.videos', '{}'::jsonb)
on conflict (key) do nothing;

revoke all on function public.os_find_by_phone(text), public.os_my_plan(date), public.os_thanks_send(uuid, text, text),
  public.os_thanks_cheer(uuid, boolean), public.os_birthday_save(date, boolean, uuid), public.os_is_staff() from public, anon;
grant execute on function public.os_find_by_phone(text), public.os_my_plan(date), public.os_thanks_send(uuid, text, text),
  public.os_thanks_cheer(uuid, boolean), public.os_birthday_save(date, boolean, uuid), public.os_is_staff() to authenticated;
revoke all on function public.os_evening_plan_sweep() from public, anon, authenticated;
grant select on public.sales_nudge_list, public.team_today_list, public.staff_thanks_list, public.staff_celebration_list, public.my_birthday to authenticated;

-- 9. Undo: a task marked done or skipped by mistake can be reopened by the same person within 10 minutes.
create or replace function public.os_task_undo(p_task uuid)
returns void language plpgsql security definer set search_path = public as $$
declare t public.order_tasks;
begin
  select * into t from public.order_tasks where id = p_task for update;
  if not found then raise exception 'Task not found'; end if;
  if t.status not in ('done', 'skipped') or t.done_by is distinct from auth.uid() or t.done_at < now() - interval '10 minutes' then
    raise exception 'This can only be undone by you, within 10 minutes';
  end if;
  update public.order_tasks set status = 'open', done_by = null, done_at = null where id = p_task;
  perform public.os_order_event(t.order_id, 'note', 'Task reopened: ' || t.title);
end;
$$;
revoke all on function public.os_task_undo(uuid) from public, anon;
grant execute on function public.os_task_undo(uuid) to authenticated;

-- 10. Quote in a minute: copy any past quote I can see onto another enquiry. Lines, material choices and pictures
-- come across; catalogue items take today's MRP unless the price was set by hand; discounts are checked again as usual.
create or replace function public.os_quote_copy_to(p_quote uuid, p_lead uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  q public.quotes;
  v_id uuid;
  ln public.quote_lines;
  v_line uuid;
  st public.quote_line_material_sets;
  v_set uuid;
begin
  select * into q from public.quotes where id = p_quote;
  if not found or not public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id) then
    raise exception 'Quote not found';
  end if;
  v_id := public.os_quote_create(p_lead, case when q.quote_type in ('selection', 'primary') then q.quote_type else 'primary' end, q.brand_id);
  update public.quotes set show_gst = q.show_gst, show_unit_discounted = q.show_unit_discounted,
         show_discount_total = q.show_discount_total, notes = q.notes
   where id = v_id;
  for ln in select * from public.quote_lines where quote_id = p_quote order by sort loop
    insert into public.quote_lines (quote_id, sort, line_kind, product_id, brand_id, description, qty, unit_mrp,
                                    discount_pct, amount, dims, placement, customisation_required, customisation_note,
                                    option_group, mrp_overridden, gst_rate, image_path)
    values (v_id, ln.sort, ln.line_kind, ln.product_id, ln.brand_id, ln.description, ln.qty,
            case when ln.product_id is not null and not coalesce(ln.mrp_overridden, false)
                 then coalesce((select p.mrp from public.products p where p.id = ln.product_id and not p.archived), ln.unit_mrp)
                 else ln.unit_mrp end,
            ln.discount_pct, ln.amount, ln.dims, ln.placement, ln.customisation_required, ln.customisation_note,
            ln.option_group, ln.mrp_overridden, ln.gst_rate, ln.image_path)
    returning id into v_line;
    for st in select * from public.quote_line_material_sets where line_id = ln.id order by sort loop
      insert into public.quote_line_material_sets (line_id, qty, sort, note) values (v_line, st.qty, st.sort, st.note)
      returning id into v_set;
      insert into public.quote_material_choices (set_id, slot_key, finish_option_id)
      select v_set, slot_key, finish_option_id from public.quote_material_choices where set_id = st.id;
    end loop;
  end loop;
  perform public.os_quote_recalc(v_id);
  insert into public.lead_activities (lead_id, kind, body, meta, created_by)
  values (p_lead, 'note', 'Quote copied from ' || coalesce(q.number, 'an earlier quote'), jsonb_build_object('quote_id', v_id, 'from', p_quote), auth.uid());
  return v_id;
end;
$$;
revoke all on function public.os_quote_copy_to(uuid, uuid) from public, anon;
grant execute on function public.os_quote_copy_to(uuid, uuid) to authenticated;

-- 11. My payslips: only my own entry from each locked payroll month (SalaryBox payroll is read, never written)
create or replace function public.os_my_payslips()
returns table (month_year text, payroll jsonb)
language sql stable security definer set search_path = public as $$
  select r.month_year, e -> 'payroll'
  from public.payroll_runs r
  cross join lateral jsonb_array_elements(case when jsonb_typeof(r.data) = 'array' then r.data else '[]'::jsonb end) e
  where r.is_locked and e ->> 'id' = auth.uid()::text
  order by r.month_year desc
  limit 24;
$$;
revoke all on function public.os_my_payslips() from public, anon;
grant execute on function public.os_my_payslips() to authenticated;

-- 12. Colleagues to thank: names, department and job title only, for staff who are signed in
create or replace view public.staff_directory with (security_barrier) as
select p.id, p.full_name, p.department, p.job_title
from public.profiles p
where public.os_is_staff()
  and coalesce(p.is_active, true) and p.date_of_leaving is null
  and coalesce((select ua.user_type from public.user_access ua where ua.user_id = p.id), 'staff') = 'staff';
revoke all on public.staff_directory from public, anon;
grant select on public.staff_directory to authenticated;
