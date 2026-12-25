-- Step 44: Reconnect (win back quiet customers) and the closing guide for follow-ups. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270207100000') then raise exception 'Step already run: 20270207100000_reconnect_and_closing_guide.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Reconnect (win back forgotten customers) and the closing guide for follow-ups (GM, 25 Dec 2026).
--
-- Reconnect: architects, interior designers, PMCs, builders and past buyers who have gone quiet are put on the sales
-- team's daily list. Anyone still linked to a salesperson who works here goes to that person; the rest are shared out
-- across the team, the Sales Head included. Each person gets a few a day (most valuable first). An enquiry made from one
-- of them is a normal enquiry, marked "from Reconnect". When it becomes an order of at least ₹1 lakh (before GST), the
-- salesperson earns a win-back bonus of ₹1,000 on top of the regular incentive, shown separately.
--
-- Closing guide: for each open enquiry, what this follow-up call should achieve, what to say instead of "just checking
-- on the status", the questions that move it to a decision, answers to common objections, and live reasons to decide
-- now (quote ending, festive delivery date, offer running). Each logged follow-up records the next step agreed.

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings (Sales Head / GM can change them on the Reconnect page)
insert into public.os_settings (key, value, description) values
  ('reconnect.dormant_days', '90', 'A contact is quiet when there was no order, enquiry, quote, call or meeting for this many days'),
  ('reconnect.per_day', '5', 'Reconnect contacts on each salesperson''s list per day'),
  ('reconnect.snooze_days', '60', 'Days a contact rests after "not now" or four calls with no answer'),
  ('reconnect.bonus', '1000', 'Win-back bonus in ₹ for each Reconnect enquiry that becomes an order'),
  ('reconnect.bonus_min_order', '100000', 'Smallest order (₹, before GST) that earns the win-back bonus'),
  ('reconnect.team_roles', '["sales_head", "bdm", "store_manager", "asst_store_manager", "field_sales"]', 'Roles that get Reconnect contacts')
on conflict (key) do nothing;
insert into public.lead_sources (code, name, sla_minutes, sort) values ('reconnect', 'Reconnect (a quiet contact won back)', 240, 135)
on conflict (code) do nothing;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables
create table if not exists public.reconnect_targets (
  id uuid primary key default gen_random_uuid(),
  contact_id uuid not null references public.contacts(id) on delete cascade,
  assigned_to uuid references public.profiles(id) on delete set null,
  assigned_why text not null default 'shared' check (assigned_why in ('their_contact', 'shared', 'by_hand')),
  status text not null default 'waiting' check (status in
    ('waiting', 'talking', 'resting', 'enquiry', 'won', 'not_interested', 'wrong_number', 'active_again')),
  past_orders int not null default 0,
  past_value numeric(14,2) not null default 0,
  past_quotes int not null default 0,
  last_business_on date,
  last_touch_on date,
  priority numeric(12,2) not null default 0,
  next_on date,
  attempts int not null default 0,
  no_answer_run int not null default 0,
  last_outcome text,
  last_note text,
  lead_id uuid references public.leads(id) on delete set null,
  closed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists reconnect_targets_open on public.reconnect_targets (contact_id)
  where status in ('waiting', 'talking', 'resting', 'enquiry');
create index if not exists reconnect_targets_person on public.reconnect_targets (assigned_to, status, next_on);

create table if not exists public.reconnect_attempts (
  id uuid primary key default gen_random_uuid(),
  target_id uuid not null references public.reconnect_targets(id) on delete cascade,
  kind text not null check (kind in ('call', 'whatsapp', 'email', 'visit', 'system')),
  outcome text not null check (outcome in ('no_answer', 'call_back', 'sent_info', 'interested', 'not_now', 'not_interested',
    'wrong_number', 'enquiry', 'assigned', 'won')),
  note text,
  next_on date,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now()
);
create index if not exists reconnect_attempts_target on public.reconnect_attempts (target_id, created_at desc);
create index if not exists reconnect_attempts_by on public.reconnect_attempts (created_by, created_at);

alter table public.leads add column if not exists reconnect_target_id uuid references public.reconnect_targets(id) on delete set null;

create table if not exists public.reconnect_wins (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null unique references public.orders(id) on delete cascade,
  target_id uuid references public.reconnect_targets(id) on delete set null,
  salesperson_id uuid references public.profiles(id) on delete set null,
  month date not null,
  order_value numeric(14,2) not null,
  bonus numeric(10,2) not null,
  created_at timestamptz not null default now()
);

alter table public.commission_statements add column if not exists win_back_bonus numeric(12,2) not null default 0;
alter table public.commission_statements add column if not exists win_back_detail jsonb;

alter table public.reconnect_targets enable row level security;
alter table public.reconnect_attempts enable row level security;
alter table public.reconnect_wins enable row level security;
revoke all on public.reconnect_targets, public.reconnect_attempts, public.reconnect_wins from anon, authenticated;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Who is on the Reconnect team, and who may manage it
create or replace function public.os_reconnect_team()
returns table (user_id uuid) language sql stable security definer set search_path = public as $$
  select ua.user_id
  from public.user_access ua
  join public.role_templates rt on rt.id = ua.role_template_id
  join public.profiles p on p.id = ua.user_id
  where ua.is_active and coalesce(ua.user_type, 'staff') = 'staff'
    and lower(coalesce(p.status, 'active')) = 'active'
    and rt.code in (select jsonb_array_elements_text(coalesce((select value from public.os_settings where key = 'reconnect.team_roles'),
                                                              '["sales_head","bdm","store_manager","asst_store_manager","field_sales"]')))
$$;

create or replace function public.os_reconnect_manager()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or coalesce(public.os_my_role_code(), '') = 'sales_head')
$$;

create or replace function public.os_reconnect_can_act(p_target uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.reconnect_targets t where t.id = p_target
                 and (t.assigned_to = auth.uid() or public.os_reconnect_manager() or public.os_is_manager_of(auth.uid(), t.assigned_to)))
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Building the list (daily from the alert run; "Look again now" on the Reconnect page)
create or replace function public.os_reconnect_refresh()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_days int := public.os_setting_num('reconnect.dormant_days', 90)::int;
  v_cut date := current_date - public.os_setting_num('reconnect.dormant_days', 90)::int;
  v_added int := 0; v_closed int := 0; v_moved int := 0; r record; v_to uuid;
begin
  if auth.uid() is not null and not public.os_reconnect_manager() then
    raise exception 'Only the Sales Head, GM or MD refresh the Reconnect list' using errcode = '42501';
  end if;

  -- Business and contact history per contact
  if to_regclass('pg_temp.rc_stats') is not null then drop table rc_stats; end if;
  if to_regclass('pg_temp.rc_team') is not null then drop table rc_team; end if;
  create temporary table rc_stats on commit drop as
  with o as (
    select x.cid, count(distinct x.oid) as n, sum(x.val) as val, max(x.d) as last_d, (array_agg(x.sp order by x.d desc))[1] as sp
    from (select ord.id as oid, unnest(array[ord.contact_id, ord.collaborator_id]) as cid, ord.order_date as d, ord.salesperson_id as sp,
                 coalesce(ord.amount_untaxed, round(ord.amount_total / 1.18, 2), 0) as val
          from public.orders ord where ord.status <> 'cancelled') x
    where x.cid is not null group by x.cid
  ), q as (
    select x.cid, count(distinct x.qid) as n, max(x.d) as last_d, (array_agg(x.sp order by x.d desc))[1] as sp
    from (select qu.id as qid, unnest(array[qu.contact_id, qu.collaborator_id]) as cid, qu.created_at::date as d, qu.salesperson_id as sp
          from public.quotes qu where qu.state <> 'cancelled') x
    where x.cid is not null group by x.cid
  ), l as (
    select x.cid, max(x.d) as last_d, bool_or(x.open) as open_lead, (array_agg(x.sp order by x.d desc))[1] as sp
    from (select unnest(array[le.contact_id, le.architect_contact_id]) as cid,
                 greatest(le.created_at, coalesce(le.last_activity_at, le.created_at))::date as d, le.owner_id as sp,
                 (le.deleted_at is null and le.stage_code in ('new', 'qualified', 'site_visit', 'quote_sent', 'negotiation')
                  and le.reconnect_target_id is null) as open
          from public.leads le) x
    where x.cid is not null group by x.cid
  ), t as (
    select contact_id as cid, max(created_at)::date as last_d from public.collaborator_touches group by contact_id
  )
  select c.id as contact_id, c.kind, c.owner_id,
         coalesce(o.n, 0) as orders, coalesce(o.val, 0) as value, coalesce(q.n, 0) as quotes,
         greatest(o.last_d, q.last_d) as last_business, greatest(o.last_d, q.last_d, l.last_d, t.last_d) as last_touch,
         coalesce(l.open_lead, false) as open_lead, coalesce(o.sp, q.sp, l.sp) as last_sp
  from public.contacts c
  left join o on o.cid = c.id left join q on q.cid = c.id left join l on l.cid = c.id left join t on t.cid = c.id
  where c.scope = 'main' and not c.archived and c.forgotten_at is null
    and (nullif(btrim(c.phone), '') is not null or nullif(btrim(c.email), '') is not null)
    and (coalesce(o.n, 0) > 0 or public.os_is_collaborator_kind(c.kind) or c.kind = 'interior_designer');

  create temporary table rc_team on commit drop as select user_id from public.os_reconnect_team();

  -- Contacts that came back by themselves (an enquiry not from Reconnect, or a new order): taken off the list
  with gone as (
    update public.reconnect_targets t set status = 'active_again', closed_at = now(), updated_at = now()
    from rc_stats s
    where s.contact_id = t.contact_id and t.status in ('waiting', 'talking', 'resting')
      and (s.open_lead or s.last_business > t.created_at::date)
    returning t.id
  ) select count(*) into v_closed from gone;

  -- New quiet contacts
  with ins as (
    insert into public.reconnect_targets (contact_id, past_orders, past_value, past_quotes, last_business_on, last_touch_on, priority)
    select s.contact_id, s.orders, s.value, s.quotes, s.last_business, s.last_touch,
           round(s.value / 100000.0 * 10 + s.orders * 8 + s.quotes * 2
                 + case when public.os_is_collaborator_kind(s.kind) or s.kind = 'interior_designer' then 5 else 0 end, 2)
    from rc_stats s
    where not s.open_lead and (s.last_touch is null or s.last_touch < v_cut)
      and not exists (select 1 from public.reconnect_targets t where t.contact_id = s.contact_id
                      and (t.status in ('waiting', 'talking', 'resting', 'enquiry')
                           or (t.status in ('not_interested', 'wrong_number') and t.closed_at > now() - interval '180 days')))
    returning id
  ) select count(*) into v_added from ins;

  -- Keep the history figures fresh on open rows
  update public.reconnect_targets t set past_orders = s.orders, past_value = s.value, past_quotes = s.quotes,
    last_business_on = s.last_business, last_touch_on = greatest(s.last_touch, t.last_touch_on)
  from rc_stats s where s.contact_id = t.contact_id and t.status in ('waiting', 'talking', 'resting')
    and (t.past_orders, t.past_value, t.past_quotes) is distinct from (s.orders, s.value, s.quotes);

  -- Assign: the contact's own salesperson if they still work in sales here, else share out by load
  for r in
    select t.id, s.owner_id, s.last_sp from public.reconnect_targets t join rc_stats s on s.contact_id = t.contact_id
    where t.status in ('waiting', 'talking', 'resting', 'enquiry')
      and (t.assigned_to is null or t.assigned_to not in (select user_id from rc_team))
    order by t.priority desc
  loop
    v_to := case when r.owner_id in (select user_id from rc_team) then r.owner_id
                 when r.last_sp in (select user_id from rc_team) then r.last_sp end;
    if v_to is not null then
      update public.reconnect_targets set assigned_to = v_to, assigned_why = 'their_contact', updated_at = now() where id = r.id;
    else
      select m.user_id into v_to from rc_team m
      left join public.reconnect_targets x on x.assigned_to = m.user_id and x.status in ('waiting', 'talking', 'resting')
      group by m.user_id order by count(x.id), m.user_id limit 1;
      if v_to is null then continue; end if;
      update public.reconnect_targets set assigned_to = v_to, assigned_why = 'shared', updated_at = now() where id = r.id;
    end if;
    insert into public.reconnect_attempts (target_id, kind, outcome, note, created_by)
    values (r.id, 'system', 'assigned', 'On the list of ' || coalesce((select full_name from public.profiles where id = v_to), 'someone'), null);
    v_moved := v_moved + 1;
  end loop;

  return jsonb_build_object('added', v_added, 'came_back', v_closed, 'assigned', v_moved, 'quiet_after_days', v_days);
end;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. My list for today, and the full list
create or replace function public.os_reconnect_rows(p_user uuid default null, p_today_only boolean default true, p_limit int default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare u uuid := coalesce(p_user, auth.uid()); v_per int := public.os_setting_num('reconnect.per_day', 5)::int; v_done int; v jsonb;
begin
  if u <> auth.uid() and not public.os_reconnect_manager() and not public.os_is_manager_of(auth.uid(), u) then
    raise exception 'You can see only your own Reconnect list' using errcode = '42501';
  end if;
  select count(distinct a.target_id) into v_done from public.reconnect_attempts a join public.reconnect_targets t on t.id = a.target_id
  where t.assigned_to = u and a.created_by = u and a.kind <> 'system' and a.created_at >= date_trunc('day', now());
  select coalesce(jsonb_agg(x order by x->>'rank', (x->>'priority')::numeric desc), '[]') into v from (
    select jsonb_build_object(
      'id', t.id, 'contact_id', c.id, 'name', c.name, 'salutation', c.salutation, 'kind', c.kind, 'city', c.city,
      'phone', case when t.assigned_to = auth.uid() or public.os_reconnect_manager() then c.phone else public.os_mask_phone(c.phone) end,
      'email', case when t.assigned_to = auth.uid() or public.os_reconnect_manager() then c.email else public.os_mask_email(c.email) end,
      'company', (select pc.name from public.contacts pc where pc.id = coalesce(c.parent_id, c.collaborator_id)),
      'status', t.status, 'past_orders', t.past_orders, 'past_value', t.past_value, 'past_quotes', t.past_quotes,
      'last_business_on', t.last_business_on, 'last_touch_on', t.last_touch_on, 'priority', t.priority, 'next_on', t.next_on,
      'attempts', t.attempts, 'last_outcome', t.last_outcome, 'last_note', t.last_note, 'assigned_why', t.assigned_why,
      'assigned_to', t.assigned_to, 'lead_id', t.lead_id,
      'rank', case when t.next_on is not null and t.next_on <= current_date then '1' when t.status = 'talking' then '2' else '3' end
    ) as x
    from public.reconnect_targets t join public.contacts c on c.id = t.contact_id
    where t.assigned_to = u
      and (case when p_today_only then t.status in ('waiting', 'talking', 'resting') and (t.next_on is null or t.next_on <= current_date)
                else t.status in ('waiting', 'talking', 'resting', 'enquiry') end)
  ) s;
  if p_today_only then
    -- promised call-backs always show; new names fill the day up to the daily number
    select coalesce(jsonb_agg(e order by n), '[]') into v from (
      select e, n, row_number() over (partition by (e->>'rank') = '1' order by n) as k
      from jsonb_array_elements(v) with ordinality z(e, n)
    ) s where e->>'rank' = '1' or k <= greatest(coalesce(p_limit, v_per) - v_done, 0);
  end if;
  return jsonb_build_object('rows', v, 'done_today', v_done, 'per_day', v_per);
end;
$$;

-- This month's Reconnect score (Sales day card and the team board)
create or replace function public.os_reconnect_score(p_user uuid default null, p_month date default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare u uuid := coalesce(p_user, auth.uid()); m date := date_trunc('month', coalesce(p_month, current_date))::date; v jsonb;
begin
  if u <> auth.uid() and not public.os_reconnect_manager() and not public.os_is_manager_of(auth.uid(), u) then
    raise exception 'You can see only your own score' using errcode = '42501';
  end if;
  select jsonb_build_object(
    'on_list', (select count(*) from public.reconnect_targets where assigned_to = u and status in ('waiting', 'talking', 'resting')),
    'contacted', (select count(distinct a.target_id) from public.reconnect_attempts a where a.created_by = u and a.kind <> 'system'
                  and a.created_at >= m and a.created_at < m + interval '1 month'),
    'talking', (select count(*) from public.reconnect_targets where assigned_to = u and status = 'talking'),
    'enquiries', (select count(*) from public.leads where owner_id = u and reconnect_target_id is not null
                  and created_at >= m and created_at < m + interval '1 month'),
    'wins', (select count(*) from public.reconnect_wins where salesperson_id = u and month = m),
    'win_value', (select coalesce(sum(order_value), 0) from public.reconnect_wins where salesperson_id = u and month = m),
    'bonus', (select coalesce(sum(bonus), 0) from public.reconnect_wins where salesperson_id = u and month = m),
    'bonus_each', public.os_setting_num('reconnect.bonus', 1000),
    'bonus_min_order', public.os_setting_num('reconnect.bonus_min_order', 100000)
  ) into v;
  return v;
end;
$$;

-- Team board for the Sales Head, GM and MD
create or replace function public.os_reconnect_board(p_month date default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m date := date_trunc('month', coalesce(p_month, current_date))::date; v jsonb;
begin
  if not public.os_reconnect_manager() then raise exception 'Only the Sales Head, GM or MD see the team board' using errcode = '42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('user_id', p.id, 'full_name', p.full_name, 'job_title', p.job_title)
                            || public.os_reconnect_score(p.id, m) order by p.full_name), '[]')
    into v from public.profiles p where p.id in (select user_id from public.os_reconnect_team());
  return jsonb_build_object('people', v,
    'waiting_unassigned', (select count(*) from public.reconnect_targets where assigned_to is null and status in ('waiting', 'talking', 'resting')),
    'total_open', (select count(*) from public.reconnect_targets where status in ('waiting', 'talking', 'resting', 'enquiry')),
    'settings', jsonb_build_object(
      'dormant_days', public.os_setting_num('reconnect.dormant_days', 90), 'per_day', public.os_setting_num('reconnect.per_day', 5),
      'snooze_days', public.os_setting_num('reconnect.snooze_days', 60), 'bonus', public.os_setting_num('reconnect.bonus', 1000),
      'bonus_min_order', public.os_setting_num('reconnect.bonus_min_order', 100000)));
end;
$$;

create or replace function public.os_reconnect_settings_save(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare k text;
begin
  if not public.os_reconnect_manager() then raise exception 'Only the Sales Head, GM or MD change Reconnect settings' using errcode = '42501'; end if;
  if (p ? 'bonus' or p ? 'bonus_min_order') and not public.os_is_top_exec() then
    raise exception 'Only the GM or MD change the win-back bonus' using errcode = '42501';
  end if;
  foreach k in array array['dormant_days', 'per_day', 'snooze_days', 'bonus', 'bonus_min_order'] loop
    if p ? k then
      if coalesce(nullif(p->>k, '')::numeric, -1) < 0 then raise exception 'Enter a number for %', replace(k, '_', ' '); end if;
      insert into public.os_settings (key, value, updated_at, updated_by) values ('reconnect.' || k, to_jsonb((p->>k)::numeric), now(), auth.uid())
      on conflict (key) do update set value = excluded.value, updated_at = now(), updated_by = auth.uid();
    end if;
  end loop;
end;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Logging a call, moving a contact to someone else, and linking the enquiry
create or replace function public.os_reconnect_log(p_target uuid, p_kind text, p_outcome text, p_note text default null, p_next_on date default null)
returns void language plpgsql security definer set search_path = public as $$
declare t public.reconnect_targets; c public.contacts; v_next date; v_status text; v_snooze int := public.os_setting_num('reconnect.snooze_days', 60)::int;
begin
  select * into t from public.reconnect_targets where id = p_target for update;
  if not found then raise exception 'Not on the Reconnect list'; end if;
  if not public.os_reconnect_can_act(p_target) then raise exception 'This contact is on someone else''s list' using errcode = '42501'; end if;
  if t.status not in ('waiting', 'talking', 'resting') then raise exception 'This contact is already closed on the list'; end if;
  if p_kind not in ('call', 'whatsapp', 'email', 'visit') then raise exception 'Choose call, WhatsApp, email or visit'; end if;
  if p_outcome not in ('no_answer', 'call_back', 'sent_info', 'interested', 'not_now', 'not_interested', 'wrong_number') then
    raise exception 'Choose what happened';
  end if;
  if p_outcome = 'call_back' and p_next_on is null then raise exception 'When should you call back?'; end if;
  if p_next_on is not null and p_next_on < current_date then raise exception 'The next date must be today or later'; end if;
  if p_outcome in ('not_interested', 'wrong_number') and nullif(btrim(p_note), '') is null then raise exception 'Add a short note on why'; end if;

  v_next := coalesce(p_next_on, case p_outcome
    when 'no_answer' then current_date + 3 when 'sent_info' then current_date + 7 when 'interested' then current_date + 3
    when 'not_now' then current_date + v_snooze end);
  v_status := case p_outcome
    when 'not_interested' then 'not_interested' when 'wrong_number' then 'wrong_number'
    when 'not_now' then 'resting' when 'interested' then 'talking' when 'call_back' then 'talking'
    when 'sent_info' then case when t.status = 'talking' then 'talking' else 'waiting' end
    else t.status end;
  -- four calls in a row with no answer: rest it for a while
  if p_outcome = 'no_answer' and t.no_answer_run + 1 >= 4 then v_status := 'resting'; v_next := current_date + v_snooze; end if;

  insert into public.reconnect_attempts (target_id, kind, outcome, note, next_on)
  values (p_target, p_kind, p_outcome, nullif(btrim(p_note), ''), v_next);
  update public.reconnect_targets set
    status = v_status, next_on = case when v_status in ('not_interested', 'wrong_number') then null else v_next end,
    attempts = attempts + 1, no_answer_run = case when p_outcome = 'no_answer' then no_answer_run + 1 else 0 end,
    last_outcome = p_outcome, last_note = coalesce(nullif(btrim(p_note), ''), last_note), last_touch_on = current_date,
    closed_at = case when v_status in ('not_interested', 'wrong_number') then now() end, updated_at = now()
  where id = p_target;

  -- keeps the collaborator's meeting rhythm in step
  select * into c from public.contacts where id = t.contact_id;
  if (public.os_is_collaborator_kind(c.kind) or c.kind = 'interior_designer') and p_outcome not in ('no_answer', 'wrong_number') then
    insert into public.collaborator_touches (contact_id, kind, note, created_by)
    values (c.id, case p_kind when 'email' then 'note' else p_kind end,
            'Reconnect: ' || replace(p_outcome, '_', ' ') || coalesce(' · ' || nullif(btrim(p_note), ''), ''), auth.uid());
    if c.meet_every_days is not null then
      update public.contacts set next_meet_on = current_date + c.meet_every_days where id = c.id;
    end if;
  end if;
end;
$$;

create or replace function public.os_reconnect_assign(p_target uuid, p_user uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_reconnect_manager() then raise exception 'Only the Sales Head, GM or MD move Reconnect contacts' using errcode = '42501'; end if;
  if p_user not in (select user_id from public.os_reconnect_team()) then raise exception 'Choose someone on the sales team'; end if;
  update public.reconnect_targets set assigned_to = p_user, assigned_why = 'by_hand', updated_at = now()
  where id = p_target and status in ('waiting', 'talking', 'resting', 'enquiry');
  if not found then raise exception 'Not an open Reconnect contact'; end if;
  insert into public.reconnect_attempts (target_id, kind, outcome, note)
  values (p_target, 'system', 'assigned', 'Moved to ' || (select full_name from public.profiles where id = p_user));
end;
$$;

-- Add a contact to the list by hand (from the contact or collaborator page)
create or replace function public.os_reconnect_add(p_contact uuid, p_user uuid default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_to uuid := coalesce(p_user, auth.uid());
begin
  if not public.os_sales_staff() then raise exception 'Only the sales team uses Reconnect' using errcode = '42501'; end if;
  if v_to <> auth.uid() and not public.os_reconnect_manager() then raise exception 'You can add contacts only to your own list' using errcode = '42501'; end if;
  if not exists (select 1 from public.contacts where id = p_contact and scope = 'main' and forgotten_at is null) then raise exception 'Contact not found'; end if;
  select id into v_id from public.reconnect_targets where contact_id = p_contact and status in ('waiting', 'talking', 'resting', 'enquiry');
  if v_id is not null then return v_id; end if;
  insert into public.reconnect_targets (contact_id, assigned_to, assigned_why, priority, next_on)
  values (p_contact, v_to, 'by_hand', 50, current_date) returning id into v_id;
  insert into public.reconnect_attempts (target_id, kind, outcome, note)
  values (v_id, 'system', 'assigned', 'Added by hand');
  return v_id;
end;
$$;

create or replace function public.os_reconnect_link_lead(p_target uuid, p_lead uuid)
returns void language plpgsql security definer set search_path = public as $$
declare l public.leads;
begin
  if not public.os_reconnect_can_act(p_target) then raise exception 'This contact is on someone else''s list' using errcode = '42501'; end if;
  select * into l from public.leads where id = p_lead;
  if not found or l.deleted_at is not null then raise exception 'Enquiry not found'; end if;
  if not public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id) then raise exception 'You cannot change this enquiry' using errcode = '42501'; end if;
  update public.leads set reconnect_target_id = p_target where id = p_lead and reconnect_target_id is null;
  update public.reconnect_targets set status = 'enquiry', lead_id = p_lead, next_on = null, attempts = attempts + 1,
    last_outcome = 'enquiry', last_touch_on = current_date, updated_at = now()
  where id = p_target and status in ('waiting', 'talking', 'resting');
  insert into public.reconnect_attempts (target_id, kind, outcome, note)
  values (p_target, 'call', 'enquiry', 'Enquiry made: ' || l.title);
  insert into public.lead_activities (lead_id, kind, body, meta, created_by)
  values (p_lead, 'note', 'This enquiry came from Reconnect (a quiet contact won back).', jsonb_build_object('reconnect', p_target), auth.uid());
end;
$$;

-- History of one contact on the list
create or replace function public.os_reconnect_history(p_target uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select case when public.os_reconnect_can_act(p_target) then coalesce(jsonb_agg(jsonb_build_object(
    'kind', a.kind, 'outcome', a.outcome, 'note', a.note, 'next_on', a.next_on, 'created_at', a.created_at,
    'by', (select full_name from public.profiles where id = a.created_by)) order by a.created_at desc), '[]') end
  from public.reconnect_attempts a where a.target_id = p_target
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. The win-back bonus: an order from a Reconnect enquiry of at least the minimum value
create or replace function public.os_reconnect_order_win()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_target uuid; v_val numeric;
begin
  if new.status = 'cancelled' or new.lead_id is null then
    if tg_op = 'UPDATE' and new.status = 'cancelled' then delete from public.reconnect_wins where order_id = new.id; end if;
    return new;
  end if;
  select reconnect_target_id into v_target from public.leads where id = new.lead_id;
  if v_target is null then return new; end if;
  v_val := coalesce(new.amount_untaxed, round(new.amount_total / 1.18, 2), 0);
  if v_val < public.os_setting_num('reconnect.bonus_min_order', 100000) then
    delete from public.reconnect_wins where order_id = new.id;
    return new;
  end if;
  insert into public.reconnect_wins (order_id, target_id, salesperson_id, month, order_value, bonus)
  values (new.id, v_target, new.salesperson_id, date_trunc('month', new.order_date)::date, v_val, public.os_setting_num('reconnect.bonus', 1000))
  on conflict (order_id) do update set salesperson_id = excluded.salesperson_id, month = excluded.month, order_value = excluded.order_value;
  update public.reconnect_targets set status = 'won', closed_at = coalesce(closed_at, now()), updated_at = now() where id = v_target;
  if not exists (select 1 from public.reconnect_attempts where target_id = v_target and outcome = 'won') then
    insert into public.reconnect_attempts (target_id, kind, outcome, note, created_by)
    values (v_target, 'system', 'won', 'Won back: order ' || coalesce(new.number, 'booked'), new.salesperson_id);
  end if;
  return new;
end;
$$;
drop trigger if exists orders_reconnect_win on public.orders;
create trigger orders_reconnect_win after insert or update of status, amount_untaxed, amount_total, salesperson_id, lead_id on public.orders
  for each row execute function public.os_reconnect_order_win();

-- The monthly incentive run, as before, plus the win-back bonus as its own part of each statement
create or replace function public.os_commission_run(p_month date)
returns integer language plpgsql security definer set search_path = public as $$
declare m date := date_trunc('month', p_month)::date; r record; c jsonb; cu jsonb; tb jsonb; n int := 0;
  plan jsonb := (select value from public.os_settings where key = 'incentive.sales_plan');
  v_total numeric; v_share numeric; v_rel numeric; v_wb numeric; v_wbd jsonb;
begin
  if auth.uid() is not null and not public.os_is_top_exec() and coalesce(public.os_my_role_code(), '') not in ('hr_manager', 'accountant') then
    raise exception 'Only the GM, MD, HR or Accounts work out incentives' using errcode = '42501';
  end if;
  if plan is null then raise exception 'The sales incentive plan is not set' using errcode = '22023'; end if;
  for r in select user_id, sum(amount) as target from public.sales_targets where month = m and user_id is not null group by user_id loop
    if exists (select 1 from public.commission_statements where user_id = r.user_id and month = m and status <> 'to_approve') then continue; end if;
    c := public.os_incentive_calc(r.user_id, m, plan);
    cu := public.os_incentive_catch_up(r.user_id, m, plan);
    tb := public.os_incentive_team(r.user_id, m, plan);
    v_total := (c->>'amount')::numeric + coalesce((cu->>'amount')::numeric, 0) + coalesce((tb->>'bonus')::numeric, 0);
    v_share := case when coalesce((plan->>'pay_when_paid')::boolean, true) then (c->>'paid_share')::numeric else 1 end;
    v_rel := round(v_total * v_share);
    -- win-back bonus: its own part, paid in full with the statement
    select coalesce(sum(w.bonus), 0), jsonb_agg(jsonb_build_object('order_id', w.order_id, 'order_ref', o.number, 'customer', ct.name,
           'order_value', w.order_value, 'bonus', w.bonus))
      into v_wb, v_wbd
    from public.reconnect_wins w join public.orders o on o.id = w.order_id left join public.contacts ct on ct.id = o.contact_id
    where w.salesperson_id = r.user_id and w.month = m;
    v_total := v_total + v_wb; v_rel := v_rel + v_wb;
    insert into public.commission_statements (user_id, month, target, collected, net_sales, achievement_pct, rate_pct, per_amount, amount,
      base_amount, above_amount, minimum_amount, catch_up_amount, team_bonus, team_detail, released_amount, detail, win_back_bonus, win_back_detail)
    values (r.user_id, m, r.target, (c->>'counted')::numeric, (c->>'net')::numeric, (c->>'achievement_pct')::numeric, 0, (c->>'per_amount')::numeric,
      v_total, (c->>'base')::numeric, (c->>'above')::numeric, (c->>'minimum')::numeric, coalesce((cu->>'amount')::numeric, 0),
      coalesce((tb->>'bonus')::numeric, 0), case when tb is not null or coalesce((cu->>'amount')::numeric, 0) > 0 then jsonb_build_object('team', tb, 'catch_up', cu) end,
      v_rel, c->'orders', v_wb, v_wbd)
    on conflict (user_id, month) do update set target = excluded.target, collected = excluded.collected, net_sales = excluded.net_sales,
      achievement_pct = excluded.achievement_pct, rate_pct = 0, per_amount = excluded.per_amount, amount = excluded.amount,
      base_amount = excluded.base_amount, above_amount = excluded.above_amount, minimum_amount = excluded.minimum_amount,
      catch_up_amount = excluded.catch_up_amount, team_bonus = excluded.team_bonus, team_detail = excluded.team_detail,
      released_amount = excluded.released_amount, detail = excluded.detail,
      win_back_bonus = excluded.win_back_bonus, win_back_detail = excluded.win_back_detail;
    n := n + 1;
  end loop;
  -- people with a win-back but no target this month get a statement with the bonus only
  for r in select w.salesperson_id as user_id, sum(w.bonus) as wb,
                  jsonb_agg(jsonb_build_object('order_id', w.order_id, 'order_ref', o.number, 'customer', ct.name,
                            'order_value', w.order_value, 'bonus', w.bonus)) as wbd
           from public.reconnect_wins w join public.orders o on o.id = w.order_id left join public.contacts ct on ct.id = o.contact_id
           where w.month = m and w.salesperson_id is not null
             and w.salesperson_id not in (select user_id from public.sales_targets where month = m and user_id is not null)
           group by w.salesperson_id loop
    if exists (select 1 from public.commission_statements where user_id = r.user_id and month = m and status <> 'to_approve') then continue; end if;
    insert into public.commission_statements (user_id, month, target, collected, net_sales, achievement_pct, rate_pct, per_amount, amount,
      base_amount, above_amount, minimum_amount, catch_up_amount, team_bonus, released_amount, detail, win_back_bonus, win_back_detail)
    values (r.user_id, m, 0, 0, 0, 0, 0, 0, r.wb, 0, 0, 0, 0, 0, r.wb, '[]', r.wb, r.wbd)
    on conflict (user_id, month) do update set amount = excluded.amount, released_amount = excluded.released_amount,
      win_back_bonus = excluded.win_back_bonus, win_back_detail = excluded.win_back_detail;
    n := n + 1;
  end loop;
  if n > 0 then
    perform public.os_notify('sales.commission_ready', 'Incentives for ' || to_char(m, 'Mon YYYY') || ' are ready', n || ' people. Check and approve.', '/sales/commission', null, 'commission', null);
  end if;
  return n;
end;
$$;

-- Releasing as customers pay: the regular part follows payments, the win-back part is paid in full
create or replace function public.os_incentive_release_sweep()
returns int language plpgsql security definer set search_path = public as $$
declare r record; v_c numeric; v_p numeric; v_rel numeric; n int := 0;
begin
  if coalesce(((select value from public.os_settings where key = 'incentive.sales_plan')->>'pay_when_paid')::boolean, true) is false then return 0; end if;
  for r in select * from public.commission_statements where released_amount < amount and month >= (date_trunc('month', current_date) - interval '12 months')::date loop
    select coalesce(sum((d->>'counted')::numeric), 0),
           coalesce(sum((d->>'counted')::numeric * case when coalesce(o.amount_total, 0) <= 0 then 1 else least(coalesce(o.paid_verified, 0) / o.amount_total, 1) end), 0)
      into v_c, v_p
    from jsonb_array_elements(r.detail) d left join public.orders o on o.id = (d->>'order_id')::uuid
    where d ? 'order_id';
    v_rel := case when v_c > 0 then round((r.amount - r.win_back_bonus) * v_p / v_c) + r.win_back_bonus else r.amount end;
    if v_rel > r.released_amount then
      update public.commission_statements set released_amount = least(v_rel, amount), released_at = now() where id = r.id;
      n := n + 1;
    end if;
  end loop;
  return n;
end;
$$;

drop view if exists public.commission_list;
create view public.commission_list as
select s.id, s.user_id, p.full_name, s.month, s.target, s.collected, s.net_sales, s.achievement_pct, s.rate_pct, s.per_amount, s.amount,
  s.base_amount, s.above_amount, s.minimum_amount, s.catch_up_amount, s.team_bonus, s.team_detail, s.released_amount,
  s.status, s.approved_at, s.detail, s.win_back_bonus, s.win_back_detail
from public.commission_statements s join public.profiles p on p.id = s.user_id
where s.user_id = auth.uid() or public.os_is_top_exec() or public.os_my_role_code() = any (array['hr_manager', 'accountant'])
   or (public.os_my_role_code() = 'sales_head' and public.os_mis_sees_person(s.user_id));
grant select on public.commission_list to authenticated;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Closing guide
create table if not exists public.closing_playbooks (
  code text primary key check (code ~ '^[a-z_]+$'),
  title text not null,
  when_text text not null,
  goal text not null,
  opener text not null,
  questions text[] not null default '{}',
  objections jsonb not null default '[]',      -- [{if, say}]
  avoid text,
  next_steps text[] not null default '{}',
  sort int not null default 100,
  active boolean not null default true,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
alter table public.closing_playbooks enable row level security;
revoke all on public.closing_playbooks from anon, authenticated;

insert into public.closing_playbooks (code, title, when_text, goal, opener, questions, objections, avoid, next_steps, sort) values
('first_call', 'First call on a new enquiry', 'New enquiry, not met yet',
 'Book a showroom visit or a site visit with a date and time. Nothing else.',
 'Hello {name}, this is {me} from {brand}. You asked about {interest}. I have two or three ideas for your space; when can you come to the showroom, or shall I come to the site?',
 array['Which space is this for, and what size is it?', 'When do you want it in place?', 'Who else will decide with you: family, architect?', 'Is Saturday morning or Monday evening better for the visit?'],
 '[{"if": "Just send me prices", "say": "I will send the catalogue now. Prices depend on size, fabric and finish, so a 20-minute visit saves you a lot of back and forth. Saturday 11 or Monday 6?"},
   {"if": "I am only looking", "say": "Perfect, looking is the best time to visit, there is no pressure. Seeing the weave and fabric in person helps you decide later."}]',
 'Do not quote prices on the first call without knowing the size and use.',
 array['showroom_visit', 'site_visit'], 10),
('after_selection', 'Selection quote sent', 'Selection quote sent, customer choosing between options',
 'Narrow it down to one option and book the material selection meeting.',
 'Hello {name}, {me} here. I sent you the options for {interest}. Of those, which one did you like most, A or B?',
 array['What do you like most about that option?', 'Anything you would change: size, colour, fabric?', 'Shall we fix the fabric and finish this week so I can make your final quote?', 'Would Thursday or Saturday suit you for choosing fabrics?'],
 '[{"if": "Still thinking", "say": "Of course. What is the one thing you are not sure about? Usually it is the fabric or the size, and we can settle that in one visit."},
   {"if": "Need to discuss with family", "say": "Makes sense. Can we do a short video call with them, or should I bring the samples home?"}]',
 'Do not ask "did you see the quote?". Ask which option they prefer.',
 array['material_selection', 'showroom_visit', 'revised_quote'], 20),
('after_primary', 'Final (primary) quote sent', 'Primary quote sent, waiting for the decision',
 'Get a decision date and the advance date. Ask for the order.',
 'Hello {name}, {me} here. Your final quote for {interest} is ready with the sizes and fabrics we chose. Shall we confirm it so we can block your production slot?',
 array['Is everything in the quote as you want it?', 'Is anything stopping you from going ahead today?', 'If we confirm this week, delivery is around {delivery}. Does that work?', 'Shall I send the payment link for the advance, or will you pay at the showroom?'],
 '[{"if": "Price is high", "say": "I understand. Is it the total, or one item? We can change the fabric or size on that item to bring it down, without cutting the quality."},
   {"if": "Will decide next month", "say": "No problem. The price holds till {valid_until}. Shall I keep the slot and we confirm by then?"},
   {"if": "Another quote is cheaper", "say": "Can I see what they offer? Check the frame material, the fabric brand and the warranty: ours is aluminium with {fabric} and a {warranty} warranty."}]',
 'Do not say "just checking on the status". Ask for the order.',
 array['advance_date', 'decision_date', 'revised_quote'], 30),
('negotiation', 'Price discussion', 'Customer asking for a better price',
 'Close with a fair give and take: something for something. Fix the advance date.',
 'Hello {name}, {me} here. I spoke to my senior about your request. If we confirm today with the advance, this is the best I can do.',
 array['If I can bring it to this amount, can we confirm today?', 'Can you pay the advance this week?', 'Shall I hold this price till {valid_until}?'],
 '[{"if": "Give me more discount", "say": "I can do this much if we confirm today. Or we keep the price and I add the cushions covers free. Which do you prefer?"},
   {"if": "Your competitor is cheaper", "say": "Prices differ because of materials. Ours is virgin aluminium with outdoor fabric and a warranty in writing. Let us compare item by item."}]',
 'Never give a discount without getting something back (advance today, bigger order, quick decision).',
 array['advance_date', 'decision_date'], 40),
('gone_quiet', 'Customer has gone quiet', 'No reply for 5 days or more',
 'Restart the conversation with something new, then book a next step.',
 'Hello {name}, {me} here. We just finished a similar {interest} for a client in {city}; I thought you would like the photos. Also, a few things in your quote have changed. Can I take two minutes?',
 array['Is this still on for you, or has the plan changed?', 'What would help you decide: a visit, a sample, or a call with our designer?', 'Shall we meet this week to close the open points?'],
 '[{"if": "Plan is on hold", "say": "Understood. When should I check back? I will also send you any new offer before then."},
   {"if": "Bought elsewhere", "say": "Thank you for telling me. May I ask what made you choose them? It helps us improve."}]',
 'Do not send "any update?". Bring something new each time: photos, a sample, a new date.',
 array['showroom_visit', 'decision_date', 'none'], 50),
('quote_ending', 'Quote is about to end', 'Quote validity ends in 3 days or less',
 'Use the end date: confirm now, or agree a new decision date.',
 'Hello {name}, {me} here. The prices in your quote are valid till {valid_until}. After that the new rates apply. Shall we confirm before then?',
 array['Can we confirm by {valid_until}?', 'Is there anything left to sort out before you confirm?', 'Shall I send the payment link now?'],
 '[{"if": "Can you extend it?", "say": "I can ask once. If we fix the advance date now, I will request the extension today."}]',
 'Do not let a quote end quietly. Call 3 days before.',
 array['advance_date', 'decision_date'], 60),
('with_architect', 'Architect or designer is involved', 'An architect, ID or PMC is on the enquiry',
 'Get the architect on board: a meeting with them, or their approval of the selection.',
 'Hello {collaborator}, {me} from {brand}. Your client {name} liked our {interest}. Can we take 15 minutes to go through the selection together, so it fits your design?',
 array['Is the selection in line with your design for the space?', 'Shall we come to your office with samples this week?', 'When is the client planning to finalise?'],
 '[{"if": "Busy right now", "say": "I will send the drawings and samples list on WhatsApp. Can we speak for 10 minutes on Friday?"}]',
 'Do not go around the architect. Work with them.',
 array['architect_meeting', 'material_selection'], 70)
on conflict (code) do nothing;

create or replace function public.os_closing_playbooks()
returns setof public.closing_playbooks language sql stable security definer set search_path = public as $$
  select * from public.closing_playbooks where public.os_sales_staff() or public.os_is_top_exec() order by sort, code
$$;

create or replace function public.os_closing_playbook_save(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_reconnect_manager() then raise exception 'Only the Sales Head, GM or MD change the closing guide' using errcode = '42501'; end if;
  update public.closing_playbooks set
    title = coalesce(nullif(btrim(p->>'title'), ''), title), when_text = coalesce(nullif(btrim(p->>'when_text'), ''), when_text),
    goal = coalesce(nullif(btrim(p->>'goal'), ''), goal), opener = coalesce(nullif(btrim(p->>'opener'), ''), opener),
    questions = case when p ? 'questions' then array(select btrim(x) from jsonb_array_elements_text(p->'questions') x where btrim(x) <> '') else questions end,
    objections = case when p ? 'objections' then p->'objections' else objections end,
    avoid = case when p ? 'avoid' then nullif(btrim(p->>'avoid'), '') else avoid end,
    active = coalesce((p->>'active')::boolean, active), updated_at = now(), updated_by = auth.uid()
  where code = p->>'code';
  if not found then raise exception 'Guide not found'; end if;
end;
$$;

-- The guide for one enquiry: which situation it is in and the live reasons to decide now
create or replace function public.os_closing_guide(p_lead uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare l public.leads; q record; v_code text; v_days_quiet int; v_valid_left int; v_collab text; v_fest record; v_offer record; v_limit numeric;
  v_me text; v_brand text; v_contact public.contacts;
begin
  select * into l from public.leads where id = p_lead;
  if not found or l.deleted_at is not null or not public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id) then
    raise exception 'Enquiry not found';
  end if;
  select * into v_contact from public.contacts where id = l.contact_id;
  select q2.id, q2.number, q2.quote_type, q2.state, q2.valid_until, q2.amount_total, q2.max_line_discount, q2.sent_at
    into q from public.quotes q2 where q2.lead_id = p_lead and q2.state <> 'cancelled' order by q2.created_at desc limit 1;
  v_days_quiet := (current_date - coalesce(l.last_activity_at, l.created_at)::date);
  v_valid_left := case when q.state = 'sent' and q.valid_until is not null then q.valid_until - current_date end;
  select coalesce(salutation || ' ', '') || name into v_collab from public.contacts where id = l.architect_contact_id;
  v_code := case
    when l.stage_code = 'new' or l.first_response_at is null then 'first_call'
    when v_valid_left is not null and v_valid_left between 0 and 3 then 'quote_ending'
    when l.stage_code = 'negotiation' then 'negotiation'
    when v_days_quiet >= 5 and q.id is not null then 'gone_quiet'
    when q.state = 'sent' and q.quote_type in ('primary', 'final', 'approval') then 'after_primary'
    when q.state = 'sent' then 'after_selection'
    when v_collab is not null then 'with_architect'
    else 'first_call' end;
  select f.name, f.deliver_by into v_fest from public.festive_dates f
  where f.active and f.deliver_by >= current_date and (f.brand_ids = '{}' or l.brand_id = any (f.brand_ids)) order by f.deliver_by limit 1;
  select c.name, c.discount_pct, c.ends_on into v_offer from public.sales_campaigns c
  where c.status = 'approved' and current_date between c.starts_on and c.ends_on and (c.brand_ids = '{}' or l.brand_id = any (c.brand_ids))
  order by c.discount_pct desc limit 1;
  v_limit := public.os_discount_limit(auth.uid());
  select full_name into v_me from public.profiles where id = auth.uid();
  select name into v_brand from public.brands where id = l.brand_id;
  return jsonb_build_object(
    'code', v_code,
    'playbook', (select to_jsonb(b) from public.closing_playbooks b where b.code = v_code and b.active),
    'also', (select coalesce(jsonb_agg(jsonb_build_object('code', b.code, 'title', b.title) order by b.sort), '[]')
             from public.closing_playbooks b where b.active and b.code <> v_code),
    'fill', jsonb_build_object('name', coalesce(v_contact.salutation || ' ', '') || coalesce(v_contact.name, l.title), 'me', split_part(coalesce(v_me, ''), ' ', 1),
      'brand', coalesce(v_brand, 'Minimal Stroke'), 'interest', coalesce(nullif(l.product_interest, ''), 'your furniture'),
      'city', coalesce(v_contact.city, 'your city'), 'collaborator', coalesce(v_collab, 'there'),
      'valid_until', coalesce(to_char(q.valid_until, 'DD Mon'), 'the end date')),
    'levers', jsonb_strip_nulls(jsonb_build_object(
      'quote', case when q.id is not null then jsonb_build_object('number', q.number, 'type', q.quote_type, 'state', q.state,
                    'amount', q.amount_total, 'valid_until', q.valid_until, 'days_left', v_valid_left, 'max_discount', q.max_line_discount) end,
      'days_quiet', v_days_quiet,
      'festive', case when v_fest.name is not null then jsonb_build_object('name', v_fest.name, 'deliver_by', v_fest.deliver_by) end,
      'offer', case when v_offer.name is not null then jsonb_build_object('name', v_offer.name, 'pct', v_offer.discount_pct, 'ends_on', v_offer.ends_on) end,
      'discount_room', case when q.id is not null and v_limit is not null then greatest(v_limit - coalesce(q.max_line_discount, 0), 0) end,
      'collaborator', v_collab,
      'from_reconnect', l.reconnect_target_id is not null))
  );
end;
$$;

-- The next step agreed on a follow-up (picked when the call is logged)
create or replace function public.os_lead_activity_next_step(p_activity uuid, p_step text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_step not in ('showroom_visit', 'site_visit', 'material_selection', 'revised_quote', 'architect_meeting', 'decision_date', 'advance_date', 'none') then
    raise exception 'Choose the next step';
  end if;
  update public.lead_activities set meta = meta || jsonb_build_object('next_step', p_step)
  where id = p_activity and created_by = auth.uid() and created_at > now() - interval '1 day';
  if not found then raise exception 'You can set the next step only on your own follow-up of today'; end if;
end;
$$;

-- How many follow-ups ended with a next step agreed (last 7 days), for me or my team
create or replace function public.os_closing_stats(p_days int default 7)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('user_id', u.id, 'full_name', u.full_name, 'follow_ups', s.n, 'with_next_step', s.k,
    'pct', case when s.n > 0 then round(100.0 * s.k / s.n) end) order by u.full_name), '[]')
  from (select a.created_by, count(*) as n,
               count(*) filter (where coalesce(a.meta->>'next_step', 'none') <> 'none') as k
        from public.lead_activities a
        where a.kind in ('call', 'whatsapp', 'visit', 'meeting', 'email') and a.created_at > now() - make_interval(days => p_days)
          and coalesce(a.meta->>'source', '') <> 'odoo'
        group by a.created_by) s
  join public.profiles u on u.id = s.created_by
  where s.created_by = auth.uid() or public.os_reconnect_manager() or public.os_is_manager_of(auth.uid(), s.created_by)
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Access
revoke all on function public.os_reconnect_team(), public.os_reconnect_manager(), public.os_reconnect_can_act(uuid),
  public.os_reconnect_refresh(), public.os_reconnect_rows(uuid, boolean, int), public.os_reconnect_score(uuid, date),
  public.os_reconnect_board(date), public.os_reconnect_settings_save(jsonb), public.os_reconnect_log(uuid, text, text, text, date),
  public.os_reconnect_assign(uuid, uuid), public.os_reconnect_add(uuid, uuid), public.os_reconnect_link_lead(uuid, uuid),
  public.os_reconnect_history(uuid), public.os_reconnect_order_win(),
  public.os_closing_playbooks(), public.os_closing_playbook_save(jsonb), public.os_closing_guide(uuid),
  public.os_lead_activity_next_step(uuid, text), public.os_closing_stats(int) from public, anon;
grant execute on function public.os_reconnect_refresh(), public.os_reconnect_rows(uuid, boolean, int), public.os_reconnect_score(uuid, date),
  public.os_reconnect_board(date), public.os_reconnect_settings_save(jsonb), public.os_reconnect_log(uuid, text, text, text, date),
  public.os_reconnect_assign(uuid, uuid), public.os_reconnect_add(uuid, uuid), public.os_reconnect_link_lead(uuid, uuid),
  public.os_reconnect_history(uuid), public.os_reconnect_manager(),
  public.os_closing_playbooks(), public.os_closing_playbook_save(jsonb), public.os_closing_guide(uuid),
  public.os_lead_activity_next_step(uuid, text), public.os_closing_stats(int) to authenticated, service_role;
grant execute on function public.os_reconnect_team(), public.os_reconnect_can_act(uuid) to service_role;

insert into supabase_migrations.schema_migrations (version, name) values ('20270207100000', 'reconnect_and_closing_guide');
commit;
-- Build the first Reconnect list now (it is rebuilt every morning after this).
select public.os_reconnect_refresh() as reconnect_list;
select coalesce(p.full_name, 'Nobody yet') as salesperson, count(*) as contacts, count(*) filter (where t.past_orders > 0) as past_buyers, round(sum(t.past_value) / 100000, 1) as past_business_lakh from public.reconnect_targets t left join public.profiles p on p.id = t.assigned_to where t.status = 'waiting' group by 1 order by 2 desc;
