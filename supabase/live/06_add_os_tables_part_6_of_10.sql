-- STEP 06 of 10 · adds Minimal Stroke OS tables (new tables only; SalaryBox tables are not changed).
-- Paste ALL of this file into a NEW query in the LIVE SQL Editor and press Run. It is all-or-nothing: if anything fails,
-- nothing from this step stays. Then run the next step. Files: 20261231120000_phase4b_plan.sql, 20261231130000_phase4b_mask_phone.sql, 20270101100000_phase5a_dispatch.sql, 20270102100000_phase5b_install_handover.sql

begin;

create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text);

-- ═════ 20261231120000_phase4b_plan.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261231120000') then raise exception 'Step already run: 20261231120000_phase4b_plan.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 4b · Daily plan, promised dates, skills, priority orders, machines, coating batches
-- Capacity of each work centre comes from SalaryBox (punches today, approved leave, holidays, weekly offs; read only)
-- and the skill list (home work centre, trainees count half). A plan run fills each work centre's days with the open
-- job cards in priority order and gives every card a planned start and finish and every order a forecast date.
-- Quotes get an earliest delivery date from the load; orders keep a promised date; when the forecast passes it the
-- salesperson gets a drafted delay notice. Priority orders, machines with service plans and breakdowns.
-- Additive only: no SalaryBox table is changed.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings and alerts
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('production.trainee_factor', '0.5', 'A trainee counts as this much of a skilled worker when working out capacity'),
  ('production.default_heads', '1', 'People assumed at a work centre that has nobody listed in the skill list'),
  ('production.default_minutes_per_piece', '120', 'Minutes per piece when a work centre has no standard time and no history'),
  ('production.design_days', '10', 'Days for drawings and sign-off on items that are not standard catalogue products'),
  ('production.quote_material_days', '7', 'Days to buy materials, used for the earliest delivery date on a quote'),
  ('production.material_wait_days', '10', 'Days assumed for short material that has no purchase order yet'),
  ('production.transit_days', '3', 'Days from ready at the factory to delivered at site'),
  ('production.plan_days', '180', 'How many days ahead the plan looks'),
  ('production.short_staff_pct', '30', 'Alert when a busy work centre has this many percent fewer people at work than usual'),
  ('sales.promise_buffer_days', '3', 'Days added to the earliest date when a quote''s delivery date is worked out')
on conflict (key) do nothing;

insert into public.attachment_entity_types (entity_type, module_code, table_name) values ('machine', 'production', null)
on conflict (entity_type) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('order.delay_draft', 'sales.orders', 'Order will be late', 'An order''s forecast passed its promised date: a message is drafted for the customer', false, 140),
  ('order.delay_unsent', 'sales.orders', 'Late order not told', 'A delay message was not sent to the customer within a day', false, 141),
  ('order.priority_request', 'sales.orders', 'Priority asked for', 'Sales asked to move an order ahead in the factory', false, 142),
  ('order.priority_decided', 'sales.orders', 'Priority decided', 'Operations decided a priority request', false, 143),
  ('production.short_staffed', 'production', 'Work centre short of people', 'A busy work centre has fewer people at work than usual', false, 144),
  ('machine.service_due', 'production', 'Machine service due', 'A machine is due for its service', false, 145),
  ('machine.down', 'production', 'Machine down', 'A machine was reported down', true, 146)
on conflict (key) do nothing;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('order.delay_draft', 'owner', null, '{in_app,push}'),
  ('order.delay_unsent', 'role', 'sales_head', '{in_app,push}'),
  ('order.priority_request', 'role', 'om', '{in_app,push}'),
  ('order.priority_decided', 'owner', null, '{in_app,push}'),
  ('production.short_staffed', 'role', 'factory_manager', '{in_app,push}'),
  ('production.short_staffed', 'role', 'production_manager', '{in_app}'),
  ('machine.service_due', 'role', 'factory_manager', '{in_app}'),
  ('machine.service_due', 'role', 'line_supervisor', '{in_app}'),
  ('machine.down', 'role', 'factory_manager', '{in_app,push}'),
  ('machine.down', 'role', 'production_manager', '{in_app,push}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

alter table public.order_events drop constraint if exists order_events_kind_check;
alter table public.order_events add constraint order_events_kind_check check (kind in
  ('booked', 'payment', 'payment_verified', 'payment_rejected', 'po_submitted', 'po_verified', 'po_rejected', 'materials_saved',
   'materials_approved', 'materials_reopened', 'site_saved', 'ready', 'released', 'override', 'cancelled', 'note', 'imported',
   'tasks_created', 'task_done', 'task_skipped', 'design_assigned', 'design_output', 'design_approved', 'design_declined',
   'design_frozen', 'design_reopened', 'change_requested', 'change_decided', 'bom_drafted', 'bom_checked', 'bom_locked',
   'bom_reopened', 'materials_reserved', 'materials_ready', 'materials_issued', 'jobwork_sent', 'jobwork_back', 'rework', 'scrap',
   'promise', 'delay', 'priority'));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables and new columns
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.worker_skills (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles(id) on delete cascade,
  work_centre_id uuid not null references public.work_centres(id) on delete cascade,
  level text check (level in ('trainee', 'skilled', 'expert')),             -- approved level (null until approved)
  is_home boolean not null default false,                                     -- counted in this work centre's capacity
  proposed_level text check (proposed_level in ('trainee', 'skilled', 'expert', 'none')),
  proposed_home boolean,
  proposed_by uuid references public.profiles(id) on delete set null,
  proposed_at timestamptz,
  proposal_note text,
  approved_by uuid references public.profiles(id) on delete set null,
  approved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (profile_id, work_centre_id)
);
create unique index if not exists worker_skills_one_home on public.worker_skills (profile_id) where is_home and level is not null;
create index if not exists worker_skills_centre on public.worker_skills (work_centre_id) where level is not null;

create table if not exists public.work_centre_times (
  id uuid primary key default gen_random_uuid(),
  work_centre_id uuid not null references public.work_centres(id) on delete cascade,
  category_id uuid references public.product_categories(id) on delete cascade,
  minutes_per_piece numeric(10,2) not null check (minutes_per_piece > 0),
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create unique index if not exists work_centre_times_key on public.work_centre_times
  (work_centre_id, coalesce(category_id, '00000000-0000-0000-0000-000000000000'::uuid));

create table if not exists public.machines (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null,
  work_centre_id uuid references public.work_centres(id) on delete set null,
  plant_id uuid references public.plants(id),
  make text,
  model text,
  serial_no text,
  bought_on date,
  status text not null default 'running' check (status in ('running', 'down', 'retired')),
  hours_run numeric(12,1) not null default 0,
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

create table if not exists public.machine_service_plans (
  id uuid primary key default gen_random_uuid(),
  machine_id uuid not null references public.machines(id) on delete cascade,
  task text not null,
  every_days int check (every_days > 0),
  every_hours numeric(10,1) check (every_hours > 0),
  last_done_on date,
  last_done_hours numeric(12,1),
  notified_for date,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  check (every_days is not null or every_hours is not null)
);

create table if not exists public.machine_events (
  id uuid primary key default gen_random_uuid(),
  machine_id uuid not null references public.machines(id) on delete cascade,
  kind text not null check (kind in ('breakdown', 'service', 'repair', 'hours')),
  plan_id uuid references public.machine_service_plans(id) on delete set null,
  problem_id uuid references public.production_problems(id) on delete set null,
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  hours_reading numeric(12,1),
  cost numeric(12,2) check (cost >= 0),
  vendor_id uuid references public.contacts(id) on delete set null,
  note text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists machine_events_machine on public.machine_events (machine_id, started_at desc);

create table if not exists public.order_delay_notices (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  promised_date date,
  forecast_date date not null,
  reason text,
  message text,
  status text not null default 'draft' check (status in ('draft', 'sent', 'called', 'changed', 'dismissed')),
  handled_by uuid references public.profiles(id) on delete set null,
  handled_at timestamptz,
  handled_note text,
  escalated_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists order_delay_notices_order on public.order_delay_notices (order_id, created_at desc);

alter table public.production_problems add column if not exists machine_id uuid references public.machines(id) on delete set null;
alter table public.job_time_logs add column if not exists untrained boolean not null default false;
alter table public.job_cards add column if not exists plan_start date;
alter table public.job_cards add column if not exists plan_finish date;
alter table public.job_cards add column if not exists plan_minutes numeric(12,1);

alter table public.orders add column if not exists promised_date date;
alter table public.orders add column if not exists promise_note text;
alter table public.orders add column if not exists promise_set_by uuid references public.profiles(id) on delete set null;
alter table public.orders add column if not exists forecast_date date;
alter table public.orders add column if not exists forecast_reason text;
alter table public.orders add column if not exists forecast_at timestamptz;
alter table public.orders add column if not exists priority text not null default 'normal' check (priority in ('normal', 'requested', 'high'));
alter table public.orders add column if not exists priority_reason text;
alter table public.orders add column if not exists priority_requested_by uuid references public.profiles(id) on delete set null;
alter table public.orders add column if not exists priority_requested_at timestamptz;
alter table public.orders add column if not exists priority_decided_by uuid references public.profiles(id) on delete set null;
alter table public.orders add column if not exists priority_decided_at timestamptz;
alter table public.orders add column if not exists priority_note text;

alter table public.quotes add column if not exists promise_date date;
alter table public.quotes add column if not exists promise_calc_date date;
alter table public.quotes add column if not exists promise_calc_at timestamptz;
alter table public.quotes add column if not exists promise_note text;

alter table public.worker_skills enable row level security;
alter table public.work_centre_times enable row level security;
alter table public.machines enable row level security;
alter table public.machine_service_plans enable row level security;
alter table public.machine_events enable row level security;
alter table public.order_delay_notices enable row level security;
revoke all on public.worker_skills, public.work_centre_times, public.machines, public.machine_service_plans,
  public.machine_events, public.order_delay_notices from anon, authenticated, public;

drop trigger if exists os_touch on public.worker_skills;
create trigger os_touch before update on public.worker_skills for each row execute function public.os_touch_updated();
drop trigger if exists os_touch on public.work_centre_times;
create trigger os_touch before update on public.work_centre_times for each row execute function public.os_touch_updated();
drop trigger if exists os_touch on public.machines;
create trigger os_touch before update on public.machines for each row execute function public.os_touch_updated();
drop trigger if exists os_audit on public.worker_skills;
create trigger os_audit after insert or delete or update on public.worker_skills for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_audit on public.machines;
create trigger os_audit after insert or delete or update on public.machines for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_audit on public.work_centre_times;
create trigger os_audit after insert or delete or update on public.work_centre_times for each row execute function public.os_audit_trigger('id');

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Who can do what
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Approves skill levels: HR, or the GM / MD / Super Admin
create or replace function public.os_skill_approver()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (coalesce(public.os_has_permission('hr.attendance', 'approve'), false)
    or coalesce(public.os_has_permission('hr.attendance', 'edit'), false) or public.os_is_top_exec());
$$;
-- Promises earlier than the plan and decides priority: Operations (the people who release orders), GM, MD
create or replace function public.os_promise_approver()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or coalesce(public.os_has_permission('sales.orders', 'approve'), false));
$$;
grant execute on function public.os_skill_approver(), public.os_promise_approver() to authenticated;

create or replace function public.os_today()
returns date language sql stable as $$ select (now() at time zone 'Asia/Kolkata')::date; $$;
grant execute on function public.os_today() to authenticated, service_role;

create or replace function public.os_setting_num(p_key text, p_default numeric)
returns numeric language sql stable security definer set search_path = public as $$
  select coalesce((select (value #>> '{}')::numeric from public.os_settings where key = p_key), p_default);
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Capacity, standard time, material date (service only)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- How much of a day a worker is at work: 1, 0.5 (half-day leave) or 0. Reads SalaryBox, changes nothing.
-- Today: punched in = at work; not punched by 11:00 = away; before that, the usual rules.
create or replace function public.os_worker_day(p_worker uuid, p_day date)
returns numeric language sql stable security definer set search_path = public as $$
  with p as (select * from public.profiles where id = p_worker)
  select case
    when not exists (select 1 from p where coalesce(is_active, true) and coalesce(status, 'active') <> 'inactive'
                       and (date_of_leaving is null or date_of_leaving >= p_day)) then 0
    when p_day = public.os_today() and exists (select 1 from public.attendance a where a.user_id = p_worker and a.type = 'In'
                       and (a."timestamp" at time zone 'Asia/Kolkata')::date = p_day) then 1
    when p_day = public.os_today() and (now() at time zone 'Asia/Kolkata')::time > time '11:00' then 0
    when extract(dow from p_day)::int in (select weekly_off_day from p union all select weekly_off_day_2 from p) then 0
    when exists (select 1 from public.holidays h, p where h.date = p_day and (nullif(btrim(h.branch), '') is null or h.branch = p.branch)) then 0
    when exists (select 1 from public.leave_requests l where l.user_id = p_worker and lower(l.status) = 'approved'
                   and p_day between l.start_date and l.end_date and not coalesce(l.is_half_day, false)) then 0
    when exists (select 1 from public.leave_requests l where l.user_id = p_worker and lower(l.status) = 'approved'
                   and p_day between l.start_date and l.end_date) then 0.5
    else 1 end;
$$;

-- Minutes of capacity per work centre per day, with the people counted
create or replace function public.os_capacity(p_from date, p_days int)
returns table (work_centre_id uuid, day date, heads numeric, listed int, minutes numeric, machines_down int)
language plpgsql stable security definer set search_path = public as $$
declare
  v_hours numeric := public.os_setting_num('production.hours_per_day', 8);
  v_tf numeric := public.os_setting_num('production.trainee_factor', 0.5);
  v_def numeric := public.os_setting_num('production.default_heads', 1);
begin
  return query
  with days as (select gs::date as d from generate_series(p_from, p_from + greatest(p_days, 1) - 1, interval '1 day') gs),
  centres as (select w.id from public.work_centres w where w.is_active and w.default_mode = 'in_house'),
  home as (select s.work_centre_id as wc, s.profile_id, case s.level when 'trainee' then v_tf else 1 end as wgt
           from public.worker_skills s where s.is_home and s.level is not null),
  people as (select h.wc, d.d, sum(h.wgt * public.os_worker_day(h.profile_id, d.d)) as heads, count(*)::int as listed
             from home h cross join days d group by h.wc, d.d),
  mach as (select m.work_centre_id as wc, count(*) filter (where m.status = 'down')::int as down, count(*)::int as total
           from public.machines m where m.status <> 'retired' and m.work_centre_id is not null group by m.work_centre_id)
  select c.id, d.d,
         coalesce(pp.heads, case when extract(dow from d.d) = 0
                                   or exists (select 1 from public.holidays h where h.date = d.d and nullif(btrim(h.branch), '') is null)
                                 then 0 else v_def end),
         coalesce(pp.listed, 0),
         round(coalesce(pp.heads, case when extract(dow from d.d) = 0
                                         or exists (select 1 from public.holidays h where h.date = d.d and nullif(btrim(h.branch), '') is null)
                                       then 0 else v_def end) * v_hours * 60
               * case when d.d = public.os_today() and coalesce(m.total, 0) > 0 then (m.total - m.down)::numeric / m.total else 1 end, 1),
         case when d.d = public.os_today() then coalesce(m.down, 0) else 0 end
  from centres c cross join days d
  left join people pp on pp.wc = c.id and pp.d = d.d
  left join mach m on m.wc = c.id;
end;
$$;

-- Standard minutes per piece: set for the product type, set for the work centre, last 90 days' average, setting
create or replace function public.os_minutes_per_piece(p_centre uuid, p_category uuid)
returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(
    (select minutes_per_piece from public.work_centre_times where work_centre_id = p_centre and category_id = p_category),
    (select minutes_per_piece from public.work_centre_times where work_centre_id = p_centre and category_id is null),
    (select round(sum(t.minutes) / nullif(sum(t.pieces), 0), 1) from public.job_time_logs t join public.job_cards c on c.id = t.job_card_id
     where c.work_centre_id = p_centre and t.ended_at > now() - interval '90 days' and t.pieces > 0 having sum(t.pieces) >= 3),
    public.os_setting_num('production.default_minutes_per_piece', 120));
$$;

-- When an order's materials are all in: today, or the latest purchase order date for what is short
create or replace function public.os_order_material_date(p_order uuid)
returns date language sql stable security definer set search_path = public as $$
  select greatest(public.os_today(), coalesce(max(case when short_qty <= 0 then null
                                                      when on_po > 0 and due is not null then due
                                                      else public.os_today() + public.os_setting_num('production.material_wait_days', 10)::int end),
                                             public.os_today()))
  from (
    select greatest(n.qty - coalesce(r.held, 0) - coalesce(r.issued, 0), 0) as short_qty, coalesce(p.on_po, 0) as on_po, p.due
    from public.os_order_item_needs n
    left join lateral (select sum(x.qty) as held, sum(x.issued_qty) as issued from public.stock_reservations x
                       where x.order_id = n.order_id and x.item_id = n.item_id
                         and x.finish_option_id is not distinct from n.finish_option_id and x.status in ('active', 'done')) r on true
    left join lateral (select sum(pl.qty - pl.accepted_qty - pl.rejected_qty) as on_po, min(coalesce(pl.due_date, po.due_date)) as due
                       from public.purchase_order_lines pl join public.purchase_orders po on po.id = pl.po_id
                       where pl.order_id = n.order_id and pl.item_id = n.item_id
                         and pl.finish_option_id is not distinct from n.finish_option_id
                         and po.status in ('approved', 'sent', 'partial')) p on true
    where n.order_id = p_order
  ) x;
$$;

-- Outside work days for a step: the open need's due-back date, the preferred vendor's days, or the step's planned days
create or replace function public.os_step_outside_days(p_step uuid)
returns int language sql stable security definer set search_path = public as $$
  select greatest(coalesce(
    (select vp.lead_days from public.order_route_steps r join public.vendor_processes vp on vp.work_centre_id = r.work_centre_id and vp.preferred
     where r.id = p_step limit 1),
    (select ceil(r.planned_days)::int from public.order_route_steps r where r.id = p_step),
    5), 1);
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. The plan: fills each work centre's days with the open job cards (service only; pure: writes nothing)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Rows of kind 'card' (planned start and finish) and 'order' (ready date, delivery forecast, the main reason for waiting).
-- p_boost: an order to put first (to preview a priority request).
create or replace function public.os_plan_simulate(p_boost uuid default null)
returns table (kind text, id uuid, plan_start date, plan_finish date, minutes numeric, reason text)
language plpgsql security definer set search_path = public as $$
declare
  v_today date := public.os_today();
  v_days int := public.os_setting_num('production.plan_days', 180)::int;
  v_end date;
  v_transit int := public.os_setting_num('production.transit_days', 3)::int;
  o record;
  l record;
  s record;
  c record;
  v_ready date;          -- when pieces are ready for the next step of this line
  v_prev_finish date;
  v_line_end date;
  v_order_end date;
  v_mat date;
  v_need numeric;
  v_start date;
  v_finish date;
  v_take numeric;
  v_wait int;
  v_best_wait int;
  v_reason text;
  v_cap record;
begin
  v_end := v_today + v_days - 1;
  create temp table if not exists os_plan_cap (wc uuid, d date, left_min numeric, primary key (wc, d)) on commit drop;
  create temp table if not exists os_plan_out (kind text, id uuid, plan_start date, plan_finish date, minutes numeric, reason text) on commit drop;
  truncate os_plan_cap; truncate os_plan_out;
  insert into os_plan_cap select k.work_centre_id, k.day, k.minutes from public.os_capacity(v_today, v_days) k;

  -- Rework cards first: they are urgent and short
  for c in
    select jc.*, public.os_minutes_per_piece(jc.work_centre_id, pr.category_id) as mpp
    from public.job_cards jc left join public.order_lines ol on ol.id = jc.order_line_id left join public.products pr on pr.id = ol.product_id
    where jc.kind = 'rework' and jc.status in ('waiting', 'ready', 'in_progress')
    order by jc.priority desc, jc.created_at
  loop
    v_need := greatest(c.qty - c.done_qty, 0) * c.mpp;
    v_start := null; v_finish := v_today;
    for v_cap in select * from os_plan_cap where wc = c.work_centre_id and d >= v_today and left_min > 0 order by d loop
      exit when v_need <= 0;
      v_take := least(v_cap.left_min, v_need);
      update os_plan_cap set left_min = left_min - v_take where wc = v_cap.wc and d = v_cap.d;
      v_need := v_need - v_take; v_start := coalesce(v_start, v_cap.d); v_finish := v_cap.d;
    end loop;
    insert into os_plan_out values ('card', c.id, coalesce(v_start, v_today), case when v_need > 0 then v_end else v_finish end,
      round(greatest(c.qty - c.done_qty, 0) * c.mpp, 1), null);
  end loop;

  -- Orders one by one: the boosted order, approved priority, then the earliest promised date
  for o in
    select ord.* from public.orders ord
    where ord.status not in ('cancelled', 'dispatched', 'delivered', 'closed')
      and exists (select 1 from public.job_cards jc where jc.order_id = ord.id and jc.kind = 'make' and jc.status <> 'cancelled')
    order by (ord.id = p_boost) desc, (ord.priority = 'high') desc, ord.promised_date nulls last,
             (select min(jc.due_date) from public.job_cards jc where jc.order_id = ord.id and jc.status <> 'cancelled') nulls last,
             ord.created_at
  loop
    v_mat := public.os_order_material_date(o.id);
    v_order_end := v_today; v_best_wait := -1; v_reason := null;
    for l in
      select distinct b.id as bom_id, b.order_line_id,
             exists (select 1 from public.job_cards jc where jc.order_line_id = b.order_line_id and jc.kind = 'make'
                       and (jc.started_at is not null or jc.done_qty > 0)) as started
      from public.order_boms b
      where b.order_id = o.id and b.is_current and b.status = 'locked'
    loop
      -- a line already being made has its material; others wait for the material date
      v_ready := case when l.started then v_today else v_mat end;
      if not l.started and v_mat > v_today and v_mat - v_today > v_best_wait then
        v_best_wait := v_mat - v_today; v_reason := 'Waiting for material, due ' || to_char(v_mat, 'DD Mon');
      end if;
      v_prev_finish := v_ready; v_line_end := v_ready;
      for s in
        select r.id, r.seq, r.mode, r.work_centre_id, w.name as centre,
               (select jc.id from public.job_cards jc where jc.route_step_id = r.id and jc.kind = 'make' and jc.status <> 'cancelled' limit 1) as card_id,
               (select n.id from public.job_work_needs n where n.route_step_id = r.id and n.status <> 'cancelled' limit 1) as need_id
        from public.order_route_steps r join public.work_centres w on w.id = r.work_centre_id
        where r.bom_id = l.bom_id and r.mode <> 'bought' order by r.seq
      loop
        if s.mode = 'job_work' then
          select n.status, n.due_back into c from public.job_work_needs n where n.id = s.need_id;
          if s.need_id is not null and c.status = 'back' then
            continue;
          elsif s.need_id is not null and c.status = 'sent' then
            v_finish := greatest(coalesce(c.due_back, v_today), v_today);
          else
            v_finish := greatest(v_prev_finish, v_ready) + public.os_step_outside_days(s.id);
          end if;
          v_wait := v_finish - greatest(v_ready, v_today);
          if v_wait > v_best_wait then
            v_best_wait := v_wait; v_reason := s.centre || ' at the vendor, back about ' || to_char(v_finish, 'DD Mon');
          end if;
          v_ready := v_finish; v_prev_finish := v_finish; v_line_end := greatest(v_line_end, v_finish);
          continue;
        end if;
        continue when s.card_id is null;
        select jc.*, public.os_minutes_per_piece(jc.work_centre_id, pr.category_id) as mpp into c
        from public.job_cards jc left join public.order_lines ol on ol.id = jc.order_line_id left join public.products pr on pr.id = ol.product_id
        where jc.id = s.card_id;
        if c.status = 'done' then
          v_finish := greatest(coalesce(c.finished_at::date, v_today), least(v_ready, v_today));
          v_ready := v_finish; v_prev_finish := v_finish; v_line_end := greatest(v_line_end, v_finish);
          continue;
        end if;
        v_need := greatest(c.qty - c.done_qty, 0) * c.mpp;
        v_start := null; v_finish := greatest(v_ready, v_today);
        for v_cap in select * from os_plan_cap where wc = c.work_centre_id and d >= greatest(v_ready, v_today) and left_min > 0 order by d loop
          exit when v_need <= 0;
          v_take := least(v_cap.left_min, v_need);
          update os_plan_cap set left_min = left_min - v_take where wc = v_cap.wc and d = v_cap.d;
          v_need := v_need - v_take; v_start := coalesce(v_start, v_cap.d); v_finish := v_cap.d;
        end loop;
        if v_need > 0 then v_finish := v_end; end if;
        v_start := coalesce(v_start, greatest(v_ready, v_today));
        v_finish := greatest(v_finish, v_prev_finish);            -- a step cannot finish before the one before it
        insert into os_plan_out values ('card', c.id, v_start, v_finish, round(greatest(c.qty - c.done_qty, 0) * c.mpp, 1), null);
        v_wait := v_start - greatest(v_ready, v_today);
        if v_wait > v_best_wait and v_wait > 0 then
          v_best_wait := v_wait; v_reason := s.centre || ' is busy: about ' || v_wait || ' day(s) of work ahead of this order';
        end if;
        -- pieces flow on as they are finished: the next step can start a day after this one starts
        v_ready := least(v_finish, v_start + 1); v_prev_finish := v_finish; v_line_end := greatest(v_line_end, v_finish);
      end loop;
      v_order_end := greatest(v_order_end, v_line_end);
    end loop;
    insert into os_plan_out values ('order', o.id, null, v_order_end + v_transit, null,
      coalesce(v_reason, 'On plan'));
  end loop;
  return query select * from os_plan_out;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Plan run, delay notices, sweep
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_delay_message(p_order uuid, p_new date, p_reason text)
returns text language sql stable security definer set search_path = public as $$
  select 'Dear ' || coalesce(split_part(c.name, ' ', 1), 'customer') || ', an update on your order ' || coalesce(o.number, '') ||
         '. We now expect to deliver it by ' || to_char(p_new, 'DD Mon YYYY') || ' instead of ' ||
         coalesce(to_char(o.promised_date, 'DD Mon YYYY'), 'the date we gave') || '. ' ||
         'We are sorry for the wait and will keep you posted. ' || coalesce(sp.full_name, 'Minimal Stroke')
  from public.orders o left join public.contacts c on c.id = o.contact_id left join public.profiles sp on sp.id = o.salesperson_id
  where o.id = p_order;
$$;

-- Writes the plan onto cards and orders; drafts a delay notice when an order's forecast passes its promised date
create or replace function public.os_plan_run()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  r record;
  o public.orders;
  v_cards int := 0;
  v_orders int := 0;
  v_late int := 0;
  v_last public.order_delay_notices;
  v_id uuid;
begin
  if auth.uid() is not null and not (public.os_floor_runner() or public.os_promise_approver()) then
    raise exception 'Only production or Operations can re-plan' using errcode = '42501';
  end if;
  create temp table if not exists os_plan_now (kind text, id uuid, plan_start date, plan_finish date, minutes numeric, reason text) on commit drop;
  truncate os_plan_now;
  insert into os_plan_now select * from public.os_plan_simulate(null);
  update public.job_cards c set plan_start = p.plan_start, plan_finish = p.plan_finish, plan_minutes = p.minutes
  from os_plan_now p where p.kind = 'card' and p.id = c.id
    and (c.plan_start, c.plan_finish, c.plan_minutes) is distinct from (p.plan_start, p.plan_finish, p.minutes);
  get diagnostics v_cards = row_count;
  for r in select * from os_plan_now where kind = 'order' loop
    update public.orders set forecast_date = r.plan_finish, forecast_reason = r.reason, forecast_at = now() where id = r.id
    returning * into o;
    v_orders := v_orders + 1;
    continue when o.promised_date is null or r.plan_finish <= o.promised_date;
    v_late := v_late + 1;
    select * into v_last from public.order_delay_notices where order_id = o.id order by created_at desc limit 1;
    -- one notice per slip: a new one only when the forecast moves more than 2 days past the last one
    continue when v_last.id is not null and (v_last.status = 'draft' or r.plan_finish <= v_last.forecast_date + 2);
    insert into public.order_delay_notices (order_id, promised_date, forecast_date, reason, message)
    values (o.id, o.promised_date, r.plan_finish, r.reason, public.os_delay_message(o.id, r.plan_finish, r.reason))
    returning id into v_id;
    perform public.os_order_event(o.id, 'delay', 'Forecast ' || to_char(r.plan_finish, 'DD Mon') || ' is after the promised ' ||
      to_char(o.promised_date, 'DD Mon') || '. ' || coalesce(r.reason, ''));
    perform public.os_notify('order.delay_draft', coalesce(o.number, 'Order') || ' will be late',
      'Now about ' || to_char(r.plan_finish, 'DD Mon') || ' (promised ' || to_char(o.promised_date, 'DD Mon') || '). ' ||
      coalesce(r.reason, '') || ' A message for the customer is ready.', '/orders/' || o.id, o.salesperson_id, 'order', o.id);
  end loop;
  return jsonb_build_object('cards', v_cards, 'orders', v_orders, 'late', v_late);
end;
$$;

-- Daily: re-plan, chase unsent delay notices, machine services due, short-staffed busy work centres
create or replace function public.os_plan_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_plan jsonb;
  d record;
  m record;
  k record;
  v_unsent int := 0;
  v_service int := 0;
  v_short int := 0;
  v_pct numeric := public.os_setting_num('production.short_staff_pct', 30);
begin
  v_plan := public.os_plan_run();
  for d in select n.*, o.number, o.salesperson_id from public.order_delay_notices n join public.orders o on o.id = n.order_id
           where n.status = 'draft' and n.escalated_at is null and n.created_at < now() - interval '24 hours' loop
    perform public.os_notify('order.delay_unsent', coalesce(d.number, 'Order') || ': customer not told about the delay',
      'Forecast ' || to_char(d.forecast_date, 'DD Mon') || ', promised ' || coalesce(to_char(d.promised_date, 'DD Mon'), '-') ||
      '. ' || coalesce((select full_name from public.profiles where id = d.salesperson_id), 'The salesperson') || ' has not sent the message.',
      '/orders/' || d.order_id, null, 'order', d.order_id);
    update public.order_delay_notices set escalated_at = now() where id = d.id;
    v_unsent := v_unsent + 1;
  end loop;
  for m in
    select sp.*, mc.name, mc.code, mc.hours_run,
           case when sp.every_days is not null then coalesce(sp.last_done_on, mc.bought_on, mc.created_at::date) + sp.every_days end as due_on,
           (sp.every_hours is not null and mc.hours_run - coalesce(sp.last_done_hours, 0) >= sp.every_hours) as hours_due
    from public.machine_service_plans sp join public.machines mc on mc.id = sp.machine_id
    where sp.is_active and mc.status <> 'retired'
  loop
    continue when not (m.hours_due or (m.due_on is not null and m.due_on <= public.os_today() + 3));
    continue when m.notified_for is not null and m.notified_for = coalesce(m.due_on, public.os_today());
    perform public.os_notify('machine.service_due', m.name || ': ' || m.task,
      case when m.hours_due then 'Due by running hours' else 'Due ' || to_char(m.due_on, 'DD Mon') end,
      '/production/machines/' || m.machine_id, null, 'machine', m.machine_id);
    update public.machine_service_plans set notified_for = coalesce(m.due_on, public.os_today()) where id = m.id;
    v_service := v_service + 1;
  end loop;
  for k in
    select w.name, c.heads, c.listed, c.minutes,
           (select coalesce(sum(jc.plan_minutes), 0) from public.job_cards jc where jc.work_centre_id = c.work_centre_id
              and jc.status in ('waiting', 'ready', 'in_progress')) as load
    from public.os_capacity(public.os_today(), 1) c join public.work_centres w on w.id = c.work_centre_id
    where c.listed > 0
  loop
    continue when k.heads >= k.listed * (1 - v_pct / 100.0) or k.load < k.listed * 8 * 60 * 2;
    perform public.os_notify('production.short_staffed', k.name || ': ' || trim_scale(k.heads) || ' of ' || k.listed || ' people at work',
      'About ' || round(k.load / 60.0) || ' hours of work waiting there.', '/production/plan', null, null, null);
    v_short := v_short + 1;
  end loop;
  return v_plan || jsonb_build_object('unsent', v_unsent, 'service_due', v_service, 'short_staffed', v_short);
end;
$$;

-- The salesperson handles a delay notice: sent | called | dismissed, or a new promised date
create or replace function public.os_delay_handle(p_id uuid, p_action text, p_note text default null, p_date date default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  n public.order_delay_notices;
  o public.orders;
begin
  select * into n from public.order_delay_notices where id = p_id for update;
  if not found then raise exception 'Notice not found'; end if;
  select * into o from public.orders where id = n.order_id;
  if not (public.os_order_sales_side(o.salesperson_id, o.brand_id) or public.os_promise_approver()) then
    raise exception 'Only the salesperson or Operations can handle this' using errcode = '42501';
  end if;
  if n.status <> 'draft' then raise exception 'Already handled'; end if;
  if p_action not in ('sent', 'called', 'changed', 'dismissed') then raise exception 'Pick what you did'; end if;
  if p_action = 'dismissed' and nullif(btrim(p_note), '') is null then raise exception 'Say why no message is needed'; end if;
  if p_action = 'changed' then
    if p_date is null then raise exception 'Pick the new promised date'; end if;
    if p_date < n.forecast_date and not public.os_promise_approver() then
      raise exception 'Only Operations can promise earlier than the forecast (%)', to_char(n.forecast_date, 'DD Mon');
    end if;
    update public.orders set promised_date = p_date, promise_set_by = auth.uid(),
           promise_note = coalesce(nullif(btrim(p_note), ''), promise_note) where id = o.id;
  end if;
  update public.order_delay_notices set status = p_action, handled_by = auth.uid(), handled_at = now(),
         handled_note = nullif(btrim(p_note), '') where id = p_id;
  perform public.os_order_event(o.id, 'delay', case p_action when 'sent' then 'Delay message sent to the customer'
    when 'called' then 'Customer called about the delay' when 'changed' then 'Promised date changed to ' || to_char(p_date, 'DD Mon YYYY')
    else 'No delay message: ' || btrim(p_note) end);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Promised dates
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Days of work already waiting at a work centre, from the plan (0 when free)
create or replace function public.os_centre_backlog_days(p_centre uuid)
returns int language sql stable security definer set search_path = public as $$
  select greatest(coalesce(max(plan_finish), public.os_today()) - public.os_today(), 0)
  from public.job_cards where work_centre_id = p_centre and status in ('waiting', 'ready', 'in_progress');
$$;

-- Average minutes a work centre can give on a working day (next 4 weeks)
create or replace function public.os_centre_day_minutes(p_centre uuid)
returns numeric language sql stable security definer set search_path = public as $$
  select greatest(coalesce(avg(minutes) filter (where minutes > 0), 0), 60)
  from public.os_capacity(public.os_today(), 28) where work_centre_id = p_centre;
$$;

-- Making steps for a quote line: the best route template for its product, category, brand and words
create or replace function public.os_quote_line_template(p_line uuid)
returns uuid language sql stable security definer set search_path = public as $$
  with l as (
    select ql.*, p.category_id, p.product_type, coalesce(ql.brand_id, q.brand_id) as b_id,
           lower(concat_ws(' ', ql.description, p.name)) as txt
    from public.quote_lines ql join public.quotes q on q.id = ql.quote_id
    left join public.products p on p.id = ql.product_id where ql.id = p_line)
  select t.id from public.route_templates t, l
  where t.is_active
    and (t.product_type is null or t.product_type = coalesce(l.product_type, 'made'))
    and (t.category_id is null or t.category_id = l.category_id)
    and (t.brand_id is null or t.brand_id = l.b_id)
    and (cardinality(t.keywords) = 0 or exists (select 1 from unnest(t.keywords) k where l.txt like '%' || lower(k) || '%'))
  order by (t.product_type is not null and t.product_type = coalesce(l.product_type, 'made')) desc,
           (t.category_id is not null) desc, (cardinality(t.keywords) > 0) desc, (t.brand_id is not null) desc,
           t.is_default, t.priority
  limit 1;
$$;

-- The earliest delivery date for a quote from today's load, with the steps that decide it
create or replace function public.os_quote_promise(p_quote uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  q public.quotes;
  l record;
  s record;
  v_today date := public.os_today();
  v_start date;
  v_ready date;
  v_end date;
  v_finish date;
  v_days int;
  v_all date;
  v_custom boolean := false;
  v_slow text;
  v_slow_days int := -1;
  v_date date;
begin
  select * into q from public.quotes where id = p_quote;
  if not found then raise exception 'Quote not found'; end if;
  if auth.uid() is not null and not (public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id)
                                     or public.os_promise_approver()) then
    raise exception 'You cannot see this quote' using errcode = '42501';
  end if;
  select exists (select 1 from public.quote_lines ql left join public.products p on p.id = ql.product_id
                 where ql.quote_id = q.id and ql.line_kind = 'product'
                   and (ql.product_id is null or not coalesce(p.is_catalogue, false) or nullif(btrim(ql.customisation_note), '') is not null))
  into v_custom;
  v_start := v_today + public.os_setting_num('production.quote_material_days', 7)::int
             + case when v_custom then public.os_setting_num('production.design_days', 10)::int else 0 end;
  v_all := v_start;
  for l in select ql.*, p.category_id from public.quote_lines ql left join public.products p on p.id = ql.product_id
           where ql.quote_id = q.id and ql.line_kind = 'product' loop
    v_ready := v_start; v_end := v_start;
    for s in select ts.*, w.name as centre, coalesce(ts.mode, w.default_mode) as m
             from public.route_template_steps ts join public.work_centres w on w.id = ts.work_centre_id
             where ts.template_id = public.os_quote_line_template(l.id) order by w.sort, w.name loop
      if s.m = 'bought' then continue; end if;
      if s.m = 'job_work' then
        v_days := greatest(coalesce((select vp.lead_days from public.vendor_processes vp where vp.work_centre_id = s.work_centre_id and vp.preferred limit 1),
                                    ceil(s.std_days)::int, 5), 1);
        v_finish := v_ready + v_days;
      else
        v_finish := greatest(v_ready, v_today + public.os_centre_backlog_days(s.work_centre_id))
                    + greatest(ceil(greatest(l.qty, 1) * public.os_minutes_per_piece(s.work_centre_id, l.category_id)
                                    / public.os_centre_day_minutes(s.work_centre_id))::int, 1);
        v_days := v_finish - v_ready;
      end if;
      if v_days > v_slow_days then v_slow_days := v_days; v_slow := s.centre; end if;
      v_ready := v_finish; v_end := greatest(v_end, v_finish);
    end loop;
    v_all := greatest(v_all, v_end);
  end loop;
  v_date := v_all + public.os_setting_num('production.transit_days', 3)::int + public.os_setting_num('sales.promise_buffer_days', 3)::int;
  update public.quotes set promise_calc_date = v_date, promise_calc_at = now() where id = q.id;
  return jsonb_build_object('date', v_date, 'ready', v_all, 'custom', v_custom, 'slowest', v_slow, 'slowest_days', greatest(v_slow_days, 0),
                            'promise', q.promise_date);
end;
$$;

-- Sales sets the date promised on a quote; earlier than the worked-out date needs Operations
create or replace function public.os_quote_set_promise(p_quote uuid, p_date date, p_note text default null)
returns date language plpgsql security definer set search_path = public as $$
declare
  q public.quotes;
  v_calc date;
begin
  select * into q from public.quotes where id = p_quote;
  if not found then raise exception 'Quote not found'; end if;
  if not (public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) or public.os_promise_approver()) then
    raise exception 'You cannot change this quote' using errcode = '42501';
  end if;
  if q.state in ('confirmed', 'cancelled') then raise exception 'This quote is closed: change the date on the order'; end if;
  v_calc := (public.os_quote_promise(p_quote)->>'date')::date;
  if p_date is not null and p_date < v_calc and not public.os_promise_approver() then
    raise exception 'The earliest date is %. Only Operations can promise earlier.', to_char(v_calc, 'DD Mon YYYY');
  end if;
  update public.quotes set promise_date = coalesce(p_date, v_calc), promise_note = nullif(btrim(p_note), '') where id = q.id;
  return coalesce(p_date, v_calc);
end;
$$;

-- The order keeps the quote's promise when it is booked
create or replace function public.os_order_promise_from_quote()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.promised_date is null and new.quote_id is not null then
    select coalesce(q.promise_date, q.promise_calc_date) into new.promised_date from public.quotes q where q.id = new.quote_id;
  end if;
  return new;
end;
$$;
drop trigger if exists os_order_promise on public.orders;
create trigger os_order_promise before insert on public.orders for each row execute function public.os_order_promise_from_quote();

-- Change an order's promised date: the salesperson can only move it later than the forecast; Operations can do both
create or replace function public.os_order_set_promise(p_order uuid, p_date date, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if not (public.os_order_sales_side(o.salesperson_id, o.brand_id) or public.os_promise_approver()) then
    raise exception 'Only the salesperson or Operations can change the promised date' using errcode = '42501';
  end if;
  if p_date is null then raise exception 'Pick a date'; end if;
  if p_date < coalesce(o.forecast_date, public.os_today()) and not public.os_promise_approver() then
    raise exception 'The forecast is %. Only Operations can promise earlier.', to_char(coalesce(o.forecast_date, public.os_today()), 'DD Mon YYYY');
  end if;
  update public.orders set promised_date = p_date, promise_set_by = auth.uid(), promise_note = nullif(btrim(p_note), '') where id = p_order;
  perform public.os_order_event(p_order, 'promise', 'Promised date set to ' || to_char(p_date, 'DD Mon YYYY') ||
    coalesce(' · ' || nullif(btrim(p_note), ''), ''));
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Priority orders
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_order_priority_request(p_order uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if not public.os_order_sales_side(o.salesperson_id, o.brand_id) then
    raise exception 'Only the salesperson can ask for priority' using errcode = '42501';
  end if;
  if o.status in ('cancelled', 'dispatched', 'delivered', 'closed') then raise exception 'This order is finished'; end if;
  if o.priority <> 'normal' then raise exception 'Priority is already asked for or given'; end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'Say why this order should go first'; end if;
  update public.orders set priority = 'requested', priority_reason = btrim(p_reason), priority_requested_by = auth.uid(),
         priority_requested_at = now(), priority_decided_by = null, priority_decided_at = null, priority_note = null where id = p_order;
  perform public.os_order_event(p_order, 'priority', 'Priority asked for: ' || btrim(p_reason));
  perform public.os_notify('order.priority_request', 'Priority asked for ' || coalesce(o.number, 'an order'),
    btrim(p_reason), '/orders/' || p_order, null, 'order', p_order);
end;
$$;

-- Which other orders would be later if this one went first
create or replace function public.os_order_priority_preview(p_order uuid)
returns table (order_id uuid, number text, customer text, promised_date date, forecast_now date, forecast_after date)
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order;
  if not found then raise exception 'Order not found'; end if;
  if not (public.os_promise_approver() or public.os_order_sales_side(o.salesperson_id, o.brand_id)) then
    raise exception 'You cannot see this order' using errcode = '42501';
  end if;
  create temp table if not exists os_prev_a (kind text, id uuid, plan_start date, plan_finish date, minutes numeric, reason text) on commit drop;
  create temp table if not exists os_prev_b (kind text, id uuid, plan_start date, plan_finish date, minutes numeric, reason text) on commit drop;
  truncate os_prev_a; truncate os_prev_b;
  insert into os_prev_a select * from public.os_plan_simulate(null);
  insert into os_prev_b select * from public.os_plan_simulate(p_order);
  return query
  select x.id, ord.number, c.name, ord.promised_date, a.plan_finish, b.plan_finish
  from os_prev_b b join os_prev_a a on a.kind = 'order' and a.id = b.id
  join public.orders ord on ord.id = b.id left join public.contacts c on c.id = ord.contact_id
  cross join lateral (select b.id) x
  where b.kind = 'order' and (b.plan_finish <> a.plan_finish or b.id = p_order)
  order by (b.id = p_order) desc, b.plan_finish - a.plan_finish desc;
end;
$$;

create or replace function public.os_order_priority_decide(p_order uuid, p_approve boolean, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  if not public.os_promise_approver() then raise exception 'Only Operations can decide priority' using errcode = '42501'; end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if o.priority not in ('requested', 'high') then raise exception 'No priority request on this order'; end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Say why'; end if;
  update public.orders set priority = case when p_approve then 'high' else 'normal' end, priority_decided_by = auth.uid(),
         priority_decided_at = now(), priority_note = nullif(btrim(p_note), '') where id = p_order;
  if p_approve then
    update public.job_cards set priority = greatest(priority, 2) where order_id = p_order and status in ('waiting', 'ready', 'in_progress');
  else
    update public.job_cards set priority = least(priority, 1) where order_id = p_order and status in ('waiting', 'ready', 'in_progress') and priority = 2;
  end if;
  perform public.os_order_event(p_order, 'priority', case when p_approve then 'Priority given' else 'Priority declined' end ||
    coalesce(': ' || nullif(btrim(p_note), ''), ''));
  perform public.os_notify('order.priority_decided', coalesce(o.number, 'Order') || ': priority ' || case when p_approve then 'given' else 'declined' end,
    coalesce(nullif(btrim(p_note), ''), ''), '/orders/' || p_order, coalesce(o.priority_requested_by, o.salesperson_id), 'order', p_order);
  return public.os_plan_run();
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Skills and standard times
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Supervisors propose a level ('none' removes it); HR or the GM approve. When HR proposes, it applies at once.
create or replace function public.os_skill_propose(p_worker uuid, p_centre uuid, p_level text, p_home boolean default null, p_note text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_direct boolean := public.os_skill_approver();
begin
  if not (public.os_floor_runner() or v_direct) then raise exception 'Only supervisors or HR can change skills' using errcode = '42501'; end if;
  if p_level not in ('trainee', 'skilled', 'expert', 'none') then raise exception 'Pick a level'; end if;
  if not exists (select 1 from public.profiles where id = p_worker) then raise exception 'Person not found'; end if;
  insert into public.worker_skills (profile_id, work_centre_id, proposed_level, proposed_home, proposed_by, proposed_at, proposal_note)
  values (p_worker, p_centre, p_level, p_home, auth.uid(), now(), nullif(btrim(p_note), ''))
  on conflict (profile_id, work_centre_id) do update set proposed_level = excluded.proposed_level, proposed_home = excluded.proposed_home,
    proposed_by = excluded.proposed_by, proposed_at = now(), proposal_note = excluded.proposal_note
  returning id into v_id;
  if v_direct then perform public.os_skill_decide(v_id, true, null); end if;
  return v_id;
end;
$$;

create or replace function public.os_skill_decide(p_id uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare s public.worker_skills;
begin
  if not public.os_skill_approver() then raise exception 'Only HR or the GM can approve skill levels' using errcode = '42501'; end if;
  select * into s from public.worker_skills where id = p_id for update;
  if not found or s.proposed_level is null then raise exception 'Nothing to approve'; end if;
  if p_approve then
    if coalesce(s.proposed_home, s.is_home) and s.proposed_level <> 'none' then
      update public.worker_skills set is_home = false where profile_id = s.profile_id and id <> s.id and is_home;
    end if;
    update public.worker_skills set level = nullif(s.proposed_level, 'none'),
           is_home = case when s.proposed_level = 'none' then false else coalesce(s.proposed_home, is_home) end,
           approved_by = auth.uid(), approved_at = now(), proposed_level = null, proposed_home = null, proposal_note = null
    where id = s.id;
    delete from public.worker_skills where id = s.id and level is null and proposed_level is null;
  else
    update public.worker_skills set proposed_level = null, proposed_home = null,
           proposal_note = coalesce('Declined: ' || nullif(btrim(p_note), ''), 'Declined') where id = s.id;
    delete from public.worker_skills where id = s.id and level is null;
  end if;
end;
$$;

create or replace view public.worker_skill_list as
select s.id, s.profile_id, p.full_name, p.employee_id::text as employee_id, p.department, s.work_centre_id, w.name as work_centre_name,
       s.level, s.is_home, s.proposed_level, s.proposed_home, s.proposed_at, pp.full_name as proposed_by_name, s.proposal_note,
       s.approved_at, ap.full_name as approved_by_name, public.os_skill_approver() as can_approve
from public.worker_skills s
join public.profiles p on p.id = s.profile_id
join public.work_centres w on w.id = s.work_centre_id
left join public.profiles pp on pp.id = s.proposed_by
left join public.profiles ap on ap.id = s.approved_by
where public.os_floor_viewer() or public.os_skill_approver();

create or replace function public.os_centre_time_save(p_centre uuid, p_category uuid, p_minutes numeric, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.os_floor_approver() or public.os_bom_editor()) then
    raise exception 'Only the Factory Manager or Production Engineer can set standard times' using errcode = '42501';
  end if;
  if p_minutes is null then
    delete from public.work_centre_times where work_centre_id = p_centre and category_id is not distinct from p_category;
    return;
  end if;
  if p_minutes <= 0 then raise exception 'Minutes must be more than 0'; end if;
  update public.work_centre_times set minutes_per_piece = p_minutes, note = nullif(btrim(p_note), '')
  where work_centre_id = p_centre and category_id is not distinct from p_category;
  if not found then
    insert into public.work_centre_times (work_centre_id, category_id, minutes_per_piece, note)
    values (p_centre, p_category, p_minutes, nullif(btrim(p_note), ''));
  end if;
end;
$$;

create or replace view public.work_centre_time_list as
select w.id as work_centre_id, w.name as work_centre_name, w.sort, t.id, t.category_id, pc.name as category_name, t.minutes_per_piece, t.note,
       (select round(sum(l.minutes) / nullif(sum(l.pieces), 0), 1) from public.job_time_logs l join public.job_cards c on c.id = l.job_card_id
        where c.work_centre_id = w.id and l.ended_at > now() - interval '90 days' and l.pieces > 0) as actual_minutes,
       (public.os_floor_approver() or public.os_bom_editor()) as can_edit
from public.work_centres w
left join public.work_centre_times t on t.work_centre_id = w.id
left join public.product_categories pc on pc.id = t.category_id
where w.is_active and w.default_mode = 'in_house' and public.os_floor_viewer();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 10. Machines
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_machine_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_floor_approver() then raise exception 'Only the Factory Manager can change the machine list' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Give the machine a name'; end if;
  if nullif(btrim(p->>'code'), '') is null then raise exception 'Give the machine a code'; end if;
  if v_id is null then
    insert into public.machines (code, name, work_centre_id, plant_id, make, model, serial_no, bought_on, hours_run, note)
    values (upper(btrim(p->>'code')), btrim(p->>'name'), nullif(p->>'work_centre_id', '')::uuid, nullif(p->>'plant_id', '')::uuid,
            nullif(btrim(p->>'make'), ''), nullif(btrim(p->>'model'), ''), nullif(btrim(p->>'serial_no'), ''), nullif(p->>'bought_on', '')::date,
            coalesce(nullif(p->>'hours_run', '')::numeric, 0), nullif(btrim(p->>'note'), ''))
    returning id into v_id;
  else
    update public.machines set code = upper(btrim(p->>'code')), name = btrim(p->>'name'), work_centre_id = nullif(p->>'work_centre_id', '')::uuid,
           plant_id = nullif(p->>'plant_id', '')::uuid, make = nullif(btrim(p->>'make'), ''), model = nullif(btrim(p->>'model'), ''),
           serial_no = nullif(btrim(p->>'serial_no'), ''), bought_on = nullif(p->>'bought_on', '')::date,
           note = nullif(btrim(p->>'note'), ''),
           status = case when p->>'retired' = 'true' then 'retired' when status = 'retired' then 'running' else status end
    where id = v_id;
    if not found then raise exception 'Machine not found'; end if;
  end if;
  return v_id;
end;
$$;

create or replace function public.os_machine_plan_save(p_machine uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_floor_approver() then raise exception 'Only the Factory Manager can change service plans' using errcode = '42501'; end if;
  if nullif(btrim(p->>'task'), '') is null then raise exception 'Say what the service is'; end if;
  if nullif(p->>'every_days', '') is null and nullif(p->>'every_hours', '') is null then raise exception 'Say how often: days or running hours'; end if;
  if v_id is null then
    insert into public.machine_service_plans (machine_id, task, every_days, every_hours, last_done_on)
    values (p_machine, btrim(p->>'task'), nullif(p->>'every_days', '')::int, nullif(p->>'every_hours', '')::numeric,
            coalesce(nullif(p->>'last_done_on', '')::date, public.os_today()))
    returning id into v_id;
  else
    update public.machine_service_plans set task = btrim(p->>'task'), every_days = nullif(p->>'every_days', '')::int,
           every_hours = nullif(p->>'every_hours', '')::numeric, is_active = coalesce((p->>'is_active')::boolean, is_active)
    where id = v_id and machine_id = p_machine;
    if not found then raise exception 'Service plan not found'; end if;
  end if;
  return v_id;
end;
$$;

-- breakdown | repair (back running) | service (a plan done) | hours (meter reading)
create or replace function public.os_machine_event(p_machine uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  m public.machines;
  v_kind text := p->>'kind';
  v_id uuid;
  v_hours numeric := nullif(p->>'hours_reading', '')::numeric;
begin
  if not public.os_floor_runner() then raise exception 'Only supervisors can record machine work' using errcode = '42501'; end if;
  select * into m from public.machines where id = p_machine for update;
  if not found or m.status = 'retired' then raise exception 'Machine not found'; end if;
  if v_hours is not null and v_hours < m.hours_run then raise exception 'The hours reading cannot go down (now %)', m.hours_run; end if;
  if v_kind = 'breakdown' then
    if m.status = 'down' then raise exception 'This machine is already down'; end if;
    insert into public.machine_events (machine_id, kind, note, created_by) values (m.id, 'breakdown', nullif(btrim(p->>'note'), ''), auth.uid())
    returning id into v_id;
    update public.machines set status = 'down' where id = m.id;
    perform public.os_notify('machine.down', m.name || ' is down', coalesce(nullif(btrim(p->>'note'), ''), ''),
      '/production/machines/' || m.id, null, 'machine', m.id);
  elsif v_kind = 'repair' then
    update public.machine_events set ended_at = now(), cost = nullif(p->>'cost', '')::numeric, vendor_id = nullif(p->>'vendor_id', '')::uuid,
           note = concat_ws(' · ', note, nullif(btrim(p->>'note'), ''))
    where machine_id = m.id and kind = 'breakdown' and ended_at is null returning id into v_id;
    if v_id is null then
      insert into public.machine_events (machine_id, kind, started_at, ended_at, cost, vendor_id, note, created_by)
      values (m.id, 'repair', now(), now(), nullif(p->>'cost', '')::numeric, nullif(p->>'vendor_id', '')::uuid, nullif(btrim(p->>'note'), ''), auth.uid())
      returning id into v_id;
    end if;
    update public.production_problems set status = 'closed', closed_by = auth.uid(), closed_at = now(), close_note = 'Machine repaired'
    where machine_id = m.id and status = 'open';
    update public.machines set status = 'running' where id = m.id;
  elsif v_kind = 'service' then
    if nullif(p->>'plan_id', '') is null then raise exception 'Pick the service that was done'; end if;
    insert into public.machine_events (machine_id, kind, plan_id, started_at, ended_at, hours_reading, cost, vendor_id, note, created_by)
    values (m.id, 'service', (p->>'plan_id')::uuid, now(), now(), v_hours, nullif(p->>'cost', '')::numeric, nullif(p->>'vendor_id', '')::uuid,
            nullif(btrim(p->>'note'), ''), auth.uid())
    returning id into v_id;
    update public.machine_service_plans set last_done_on = public.os_today(), last_done_hours = coalesce(v_hours, m.hours_run), notified_for = null
    where id = (p->>'plan_id')::uuid and machine_id = m.id;
  elsif v_kind = 'hours' then
    if v_hours is null then raise exception 'Enter the hours reading'; end if;
    insert into public.machine_events (machine_id, kind, hours_reading, ended_at, created_by) values (m.id, 'hours', v_hours, now(), auth.uid())
    returning id into v_id;
  else
    raise exception 'Unknown action';
  end if;
  if v_hours is not null then update public.machines set hours_run = v_hours where id = m.id; end if;
  return v_id;
end;
$$;

create or replace view public.machine_list as
select m.id, m.code, m.name, m.work_centre_id, w.name as work_centre_name, m.plant_id, pl.code as plant_code, m.make, m.model, m.serial_no,
       m.bought_on, m.status, m.hours_run, m.note,
       (select e.started_at from public.machine_events e where e.machine_id = m.id and e.kind = 'breakdown' and e.ended_at is null
        order by e.started_at desc limit 1) as down_since,
       (select coalesce(jsonb_agg(jsonb_build_object('id', sp.id, 'task', sp.task, 'every_days', sp.every_days, 'every_hours', sp.every_hours,
                 'last_done_on', sp.last_done_on, 'last_done_hours', sp.last_done_hours, 'is_active', sp.is_active,
                 'due_on', case when sp.every_days is not null then coalesce(sp.last_done_on, m.bought_on, m.created_at::date) + sp.every_days end,
                 'hours_left', case when sp.every_hours is not null then sp.every_hours - (m.hours_run - coalesce(sp.last_done_hours, 0)) end)
                 order by sp.task), '[]')
        from public.machine_service_plans sp where sp.machine_id = m.id) as plans,
       (select min(coalesce(sp.last_done_on, m.bought_on, m.created_at::date) + sp.every_days) from public.machine_service_plans sp
        where sp.machine_id = m.id and sp.is_active and sp.every_days is not null) as next_service,
       (select round(sum(extract(epoch from coalesce(e.ended_at, now()) - e.started_at) / 3600.0)::numeric, 1) from public.machine_events e
        where e.machine_id = m.id and e.kind = 'breakdown' and e.started_at > now() - interval '90 days') as down_hours_90,
       (select count(*)::int from public.machine_events e where e.machine_id = m.id and e.kind = 'breakdown' and e.started_at > now() - interval '365 days') as breakdowns_year,
       case when public.os_floor_approver() or public.os_costing_viewer() or public.os_is_top_exec() then
         (select coalesce(sum(e.cost), 0) from public.machine_events e where e.machine_id = m.id and e.started_at > now() - interval '365 days') end as cost_year,
       public.os_floor_approver() as can_edit, public.os_floor_runner() as can_record
from public.machines m
left join public.work_centres w on w.id = m.work_centre_id
left join public.plants pl on pl.id = m.plant_id
where public.os_floor_viewer();

create or replace view public.machine_event_list as
select e.id, e.machine_id, e.kind, e.plan_id, sp.task as plan_task, e.problem_id, e.started_at, e.ended_at, e.hours_reading,
       case when public.os_floor_approver() or public.os_costing_viewer() or public.os_is_top_exec() then e.cost end as cost,
       e.vendor_id, v.name as vendor_name, e.note, p.full_name as created_by_name, e.created_at
from public.machine_events e
left join public.machine_service_plans sp on sp.id = e.plan_id
left join public.contacts v on v.id = e.vendor_id
left join public.profiles p on p.id = e.created_by
where public.os_floor_viewer();

-- A worker starting a card where they are not on the skill list is marked, so the supervisor sees it
create or replace function public.os_log_untrained()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  new.untrained := not exists (select 1 from public.worker_skills s join public.job_cards c on c.work_centre_id = s.work_centre_id
                               where c.id = new.job_card_id and s.profile_id = new.worker_id and s.level is not null);
  return new;
end;
$$;
drop trigger if exists os_log_untrained on public.job_time_logs;
create trigger os_log_untrained before insert on public.job_time_logs for each row execute function public.os_log_untrained();

-- A "machine down" problem on a machine marks it down; closing the problem brings it back
create or replace function public.os_problem_machine()
returns trigger language plpgsql security definer set search_path = public as $$
declare m public.machines;
begin
  if new.machine_id is null then return new; end if;
  select * into m from public.machines where id = new.machine_id;
  if tg_op = 'INSERT' and new.kind = 'machine' and m.status = 'running' then
    insert into public.machine_events (machine_id, kind, problem_id, note, created_by) values (m.id, 'breakdown', new.id, new.note, new.reported_by);
    update public.machines set status = 'down' where id = m.id;
    perform public.os_notify('machine.down', m.name || ' is down', coalesce(new.note, 'Reported from the floor'),
      '/production/machines/' || m.id, null, 'machine', m.id);
  elsif tg_op = 'UPDATE' and new.status = 'closed' and old.status = 'open' then
    update public.machine_events set ended_at = now() where problem_id = new.id and ended_at is null;
    update public.machines set status = 'running' where id = m.id and status = 'down'
      and not exists (select 1 from public.machine_events e where e.machine_id = m.id and e.kind = 'breakdown' and e.ended_at is null);
  end if;
  return new;
end;
$$;
drop trigger if exists os_problem_machine on public.production_problems;
create trigger os_problem_machine after insert or update of status on public.production_problems
  for each row execute function public.os_problem_machine();
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 11. Tablet: 'not trained here' on cards, machine picker for 'machine down' (redefined from Phase 4a)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_kiosk_card_json(p_card uuid, p_worker uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'id', c.id, 'number', c.number, 'kind', c.kind, 'order_number', o.number, 'description', c.description, 'note', c.note,
    'step', w.name, 'qty', c.qty, 'done', c.done_qty, 'available', public.os_card_available(c.id), 'status', c.status,
    'due_date', c.due_date, 'late', c.due_date < current_date and c.status <> 'done', 'mine', c.assigned_to = p_worker,
    'priority', c.priority,
    'trained', (select s.level from public.worker_skills s where s.profile_id = p_worker and s.work_centre_id = c.work_centre_id),
    'waiting_for', case when c.status = 'waiting' then (select w2.name from public.work_centres w2
                        where w2.id = (public.os_card_prev_step(c.id)).work_centre_id) end,
    'working', (select coalesce(jsonb_agg(split_part(p.full_name, ' ', 1)), '[]') from public.job_time_logs t
                join public.profiles p on p.id = t.worker_id where t.job_card_id = c.id and t.ended_at is null))
  from public.job_cards c
  join public.work_centres w on w.id = c.work_centre_id
  left join public.orders o on o.id = c.order_id
  where c.id = p_card;
$$;

create or replace function public.os_kiosk_view(p_token text, p_badge text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.production_kiosks;
  v_worker uuid;
  v_open public.job_time_logs;
  v_name text;
begin
  k := public.os_kiosk_find(p_token);
  if k.id is null then return null; end if;
  if p_badge is null or btrim(p_badge) = '' then
    return jsonb_build_object('kiosk', jsonb_build_object('name', k.name, 'lang', k.lang,
      'idle', coalesce((select (value #>> '{}')::int from public.os_settings where key = 'production.kiosk_idle_seconds'), 30),
      'centres', (select coalesce(jsonb_agg(w.name order by w.sort), '[]') from public.work_centres w where w.id = any (k.work_centre_ids))));
  end if;
  v_worker := public.os_kiosk_worker(k.id, p_badge);
  if v_worker is null then raise exception 'Badge not recognised'; end if;
  select full_name into v_name from public.profiles where id = v_worker;
  select * into v_open from public.job_time_logs where worker_id = v_worker and ended_at is null;
  return jsonb_build_object(
    'kiosk', jsonb_build_object('name', k.name, 'lang', k.lang),
    'worker', jsonb_build_object('name', v_name),
    'machines', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'code', m.code, 'down', m.status = 'down')
                 order by m.name), '[]') from public.machines m where m.work_centre_id = any (k.work_centre_ids) and m.status <> 'retired'),
    'open', case when v_open.id is not null then public.os_kiosk_card_json(v_open.job_card_id, v_worker)
                 || jsonb_build_object('since', v_open.started_at) end,
    'cards', (select coalesce(jsonb_agg(public.os_kiosk_card_json(c.id, v_worker)
                     order by (c.assigned_to = v_worker) desc nulls last, (c.status = 'waiting'), c.priority desc, c.due_date nulls last, c.number), '[]')
              from public.job_cards c
              where c.work_centre_id = any (k.work_centre_ids) and c.status in ('waiting', 'ready', 'in_progress')
                and (k.plant_id is null or c.plant_id is null or c.plant_id = k.plant_id)),
    'today', jsonb_build_object(
      'minutes', (select coalesce(round(sum(coalesce(t.minutes, extract(epoch from now() - t.started_at) / 60.0))), 0)
                  from public.job_time_logs t where t.worker_id = v_worker and t.started_at >= current_date),
      'pieces', (select coalesce(sum(t.pieces), 0) from public.job_time_logs t where t.worker_id = v_worker and t.started_at >= current_date)));
end;
$$;

create or replace function public.os_kiosk_act(p_token text, p_badge text, p_action text, p jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.production_kiosks;
  v_worker uuid;
  c public.job_cards;
  t public.job_time_logs;
  v_id uuid;
  v_pieces numeric;
begin
  k := public.os_kiosk_find(p_token);
  if k.id is null then raise exception 'This tablet is not set up. Ask the supervisor.'; end if;
  v_worker := public.os_kiosk_worker(k.id, p_badge);
  if v_worker is null then raise exception 'Badge not recognised'; end if;
  if nullif(p->>'card_id', '') is not null then
    select * into c from public.job_cards where id = (p->>'card_id')::uuid;
    if not found or not (c.work_centre_id = any (k.work_centre_ids)) then raise exception 'This job card is not for this tablet'; end if;
  end if;
  if p_action = 'start' then
    if c.id is null then raise exception 'Pick a job card'; end if;
    v_id := public.os_log_start(c.id, v_worker, 'tablet', k.id);
    return jsonb_build_object('log_id', v_id);
  elsif p_action = 'stop' then
    select * into t from public.job_time_logs where worker_id = v_worker and ended_at is null;
    if not found then raise exception 'You are not working on a card'; end if;
    v_pieces := coalesce(nullif(p->>'pieces', '')::numeric, 0);
    perform public.os_log_close(t.id, v_pieces);
    return jsonb_build_object('ok', true);
  elsif p_action = 'material' then
    if nullif(btrim(p->>'description'), '') is null then raise exception 'Say what material you need'; end if;
    if (select count(*) from public.material_requests where kiosk_id = k.id and created_at > now() - interval '1 hour') >= 30 then
      raise exception 'Too many requests from this tablet. Ask the supervisor.';
    end if;
    insert into public.material_requests (job_card_id, order_id, work_centre_id, description, qty, unit, note, requested_by, kiosk_id)
    values (c.id, c.order_id, coalesce(c.work_centre_id, k.work_centre_ids[1]), left(btrim(p->>'description'), 300),
            nullif(p->>'qty', '')::numeric, left(nullif(btrim(p->>'unit'), ''), 20), left(nullif(btrim(p->>'note'), ''), 500), v_worker, k.id)
    returning id into v_id;
    perform public.os_notify('production.material_request', 'Material asked for: ' || left(btrim(p->>'description'), 80),
      (select full_name from public.profiles where id = v_worker) || ' at ' || k.name || coalesce(' · ' || c.number, ''),
      '/stores/issue', null, 'material_request', v_id);
    return jsonb_build_object('id', v_id);
  elsif p_action = 'problem' then
    if coalesce(p->>'kind', '') not in ('machine', 'defect', 'drawing', 'material', 'other') then raise exception 'Pick what the problem is'; end if;
    if (select count(*) from public.production_problems where kiosk_id = k.id and created_at > now() - interval '1 hour') >= 20 then
      raise exception 'Too many problems reported from this tablet. Ask the supervisor.';
    end if;
    if nullif(p->>'machine_id', '') is not null and not exists (select 1 from public.machines m where m.id = (p->>'machine_id')::uuid
                     and m.work_centre_id = any (k.work_centre_ids) and m.status <> 'retired') then
      raise exception 'This machine is not at this tablet';
    end if;
    insert into public.production_problems (kind, job_card_id, work_centre_id, kiosk_id, note, reported_by, machine_id)
    values (p->>'kind', c.id, coalesce(c.work_centre_id, k.work_centre_ids[1]), k.id, left(nullif(btrim(p->>'note'), ''), 500), v_worker,
            case when p->>'kind' = 'machine' then nullif(p->>'machine_id', '')::uuid end)
    returning id into v_id;
    perform public.os_notify('production.problem',
      case p->>'kind' when 'machine' then 'Machine down' when 'defect' then 'Defect found' when 'drawing' then 'Drawing not clear'
                      when 'material' then 'Material problem' else 'Problem' end || ' at ' || k.name,
      (select full_name from public.profiles where id = v_worker) || coalesce(' · ' || c.number, '') || coalesce(' · ' || left(btrim(p->>'note'), 120), ''),
      '/production/floor', null, 'production_problem', v_id);
    return jsonb_build_object('id', v_id);
  end if;
  raise exception 'Unknown action';
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 12. What the screens read
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Daily plan: each work centre's people at work, hours, planned work, days of work ahead
create or replace function public.os_daily_plan(p_day date default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_day date := coalesce(p_day, public.os_today());
begin
  if not public.os_floor_viewer() then raise exception 'Only the factory team can see the plan' using errcode = '42501'; end if;
  return jsonb_build_object(
    'day', v_day, 'today', public.os_today(),
    'planned_at', (select max(forecast_at) from public.orders),
    'can_replan', public.os_floor_runner() or public.os_promise_approver(),
    'short_pct', public.os_setting_num('production.short_staff_pct', 30),
    'centres', (select coalesce(jsonb_agg(x order by x->>'sort_key'), '[]') from (
      select jsonb_build_object(
        'sort_key', lpad(w.sort::text, 6, '0') || w.name,
        'id', w.id, 'name', w.name, 'heads', cap.heads, 'listed', cap.listed, 'minutes', round(cap.minutes),
        'machines_down', cap.machines_down,
        'planned', (select coalesce(round(sum(c.plan_minutes / greatest(c.plan_finish - c.plan_start + 1, 1))), 0)
                    from public.job_cards c where c.work_centre_id = w.id and c.status in ('waiting', 'ready', 'in_progress')
                      and v_day between c.plan_start and c.plan_finish),
        'backlog_days', public.os_centre_backlog_days(w.id),
        'open_cards', (select count(*)::int from public.job_cards c where c.work_centre_id = w.id and c.status in ('waiting', 'ready', 'in_progress')),
        'people', (select coalesce(jsonb_agg(jsonb_build_object('name', p.full_name, 'level', s.level,
                            'day', public.os_worker_day(s.profile_id, v_day)) order by public.os_worker_day(s.profile_id, v_day) desc, p.full_name), '[]')
                   from public.worker_skills s join public.profiles p on p.id = s.profile_id
                   where s.work_centre_id = w.id and s.is_home and s.level is not null),
        'cards', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'number', c.number, 'order_number', o.number,
                            'description', c.description, 'left', c.qty - c.done_qty, 'status', c.status, 'priority', c.priority,
                            'plan_start', c.plan_start, 'plan_finish', c.plan_finish, 'due_date', c.due_date,
                            'late', c.plan_finish > c.due_date) order by c.priority desc, c.plan_finish, c.number), '[]')
                  from public.job_cards c left join public.orders o on o.id = c.order_id
                  where c.work_centre_id = w.id and c.status in ('waiting', 'ready', 'in_progress')
                    and v_day between c.plan_start and c.plan_finish),
        'machines', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'status', m.status) order by m.name), '[]')
                     from public.machines m where m.work_centre_id = w.id and m.status <> 'retired')) as x
      from public.work_centres w
      join public.os_capacity(v_day, 1) cap on cap.work_centre_id = w.id) s));
end;
$$;

-- Powder coating to send, by colour: pieces ready from the step before, and when they must go
create or replace view public.coating_batch_list as
select n.id, n.order_id, o.number as order_number, oc.name as contact_name, n.description, n.qty, n.unit,
       coalesce(nullif(btrim(n.note), ''), 'Colour not given') as shade, n.send_by, n.due_back, n.status,
       n.vendor_id, v.name as vendor_name, o.priority as order_priority, o.promised_date,
       coalesce((select public.os_card_good(c.id) from public.job_cards c join public.order_route_steps rs on rs.id = c.route_step_id
                 where c.order_line_id = n.order_line_id and c.kind = 'make' and c.status <> 'cancelled' and rs.seq < st.seq
                 order by rs.seq desc limit 1), 0) as ready_qty,
       (n.send_by < public.os_today()) as late_to_send
from public.job_work_needs n
join public.work_centres w on w.id = n.work_centre_id and w.code = 'powder_coating'
left join public.order_route_steps st on st.id = n.route_step_id
left join public.orders o on o.id = n.order_id
left join public.contacts oc on oc.id = o.contact_id
left join public.contacts v on v.id = n.vendor_id
where n.status = 'open' and (public.os_stock_viewer() or public.os_floor_viewer());

-- Promised date, forecast and priority of each order (same visibility as the order list)
create or replace view public.order_promise_list as
select o.id as order_id, o.number, o.status, o.salesperson_id, sp.full_name as salesperson_name, c.name as contact_name,
       o.promised_date, o.promise_note, ps.full_name as promise_set_by_name,
       o.forecast_date, o.forecast_reason, o.forecast_at,
       greatest(o.forecast_date - o.promised_date, 0) as days_late,
       o.priority, o.priority_reason, o.priority_requested_at, rq.full_name as priority_requested_by_name,
       o.priority_decided_at, dc.full_name as priority_decided_by_name, o.priority_note,
       (select n.id from public.order_delay_notices n where n.order_id = o.id and n.status = 'draft' order by n.created_at desc limit 1) as open_notice_id,
       public.os_order_sales_side(o.salesperson_id, o.brand_id) as can_request,
       public.os_promise_approver() as can_decide
from public.orders o
left join public.contacts c on c.id = o.contact_id
left join public.profiles sp on sp.id = o.salesperson_id
left join public.profiles ps on ps.id = o.promise_set_by
left join public.profiles rq on rq.id = o.priority_requested_by
left join public.profiles dc on dc.id = o.priority_decided_by
where o.status <> 'cancelled'
  and (public.os_can_see_owned('sales.orders', o.salesperson_id, o.brand_id) or public.os_order_sales_side(o.salesperson_id, o.brand_id)
       or public.os_promise_approver() or public.os_floor_viewer());

create or replace view public.order_delay_notice_list as
select n.id, n.order_id, o.number as order_number, c.name as contact_name, c.phone as contact_phone_raw,
       o.salesperson_id, sp.full_name as salesperson_name, n.promised_date, n.forecast_date, n.reason, n.message, n.status,
       n.handled_at, hb.full_name as handled_by_name, n.handled_note, n.escalated_at, n.created_at,
       public.os_order_sales_side(o.salesperson_id, o.brand_id) as can_handle
from public.order_delay_notices n
join public.orders o on o.id = n.order_id
left join public.contacts c on c.id = o.contact_id
left join public.profiles sp on sp.id = o.salesperson_id
left join public.profiles hb on hb.id = n.handled_by
where public.os_can_see_owned('sales.orders', o.salesperson_id, o.brand_id) or public.os_order_sales_side(o.salesperson_id, o.brand_id)
   or public.os_promise_approver();

create or replace view public.quote_promise_list as
select q.id as quote_id, q.promise_date, q.promise_calc_date, q.promise_calc_at, q.promise_note,
       public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) as can_set,
       public.os_promise_approver() as can_promise_earlier
from public.quotes q
where public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 13. Access
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
revoke all on function
  public.os_setting_num(text, numeric), public.os_worker_day(uuid, date), public.os_capacity(date, int),
  public.os_minutes_per_piece(uuid, uuid), public.os_order_material_date(uuid), public.os_step_outside_days(uuid),
  public.os_plan_simulate(uuid), public.os_delay_message(uuid, date, text), public.os_plan_run(), public.os_plan_sweep(),
  public.os_delay_handle(uuid, text, text, date), public.os_centre_backlog_days(uuid), public.os_centre_day_minutes(uuid),
  public.os_quote_line_template(uuid), public.os_quote_promise(uuid), public.os_quote_set_promise(uuid, date, text),
  public.os_order_promise_from_quote(), public.os_order_set_promise(uuid, date, text),
  public.os_order_priority_request(uuid, text), public.os_order_priority_preview(uuid), public.os_order_priority_decide(uuid, boolean, text),
  public.os_skill_propose(uuid, uuid, text, boolean, text), public.os_skill_decide(uuid, boolean, text),
  public.os_centre_time_save(uuid, uuid, numeric, text), public.os_machine_save(jsonb), public.os_machine_plan_save(uuid, jsonb),
  public.os_machine_event(uuid, jsonb), public.os_log_untrained(), public.os_problem_machine(), public.os_daily_plan(date)
from public, anon, authenticated;

-- Actions people take (each checks who is calling)
grant execute on function
  public.os_plan_run(), public.os_delay_handle(uuid, text, text, date), public.os_quote_promise(uuid),
  public.os_quote_set_promise(uuid, date, text), public.os_order_set_promise(uuid, date, text),
  public.os_order_priority_request(uuid, text), public.os_order_priority_preview(uuid), public.os_order_priority_decide(uuid, boolean, text),
  public.os_skill_propose(uuid, uuid, text, boolean, text), public.os_skill_decide(uuid, boolean, text),
  public.os_centre_time_save(uuid, uuid, numeric, text), public.os_machine_save(jsonb), public.os_machine_plan_save(uuid, jsonb),
  public.os_machine_event(uuid, jsonb), public.os_daily_plan(date)
to authenticated;
-- Read only, and used inside the views above (views check these as the person reading)
grant execute on function public.os_setting_num(text, numeric), public.os_centre_backlog_days(uuid) to authenticated;
grant execute on function public.os_plan_sweep(), public.os_plan_run() to service_role;

revoke all on public.worker_skill_list, public.work_centre_time_list, public.machine_list, public.machine_event_list,
  public.coating_batch_list, public.order_promise_list, public.order_delay_notice_list, public.quote_promise_list from anon, public;
grant select on public.worker_skill_list, public.work_centre_time_list, public.machine_list, public.machine_event_list,
  public.coating_batch_list, public.order_promise_list, public.order_delay_notice_list, public.quote_promise_list to authenticated;

-- First plan, so every open card and order has dates straight away
select public.os_plan_run();

insert into supabase_migrations.schema_migrations (version, name) values ('20261231120000', 'phase4b_plan');

-- ═════ 20261231130000_phase4b_mask_phone.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261231130000') then raise exception 'Step already run: 20261231130000_phase4b_mask_phone.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 4b fix: the delay message list masks the customer's phone like every other list
-- (full number only for the order owner, their managers, Accounts and the Super Admin).
create or replace view public.order_delay_notice_list as
select n.id, n.order_id, o.number as order_number, c.name as contact_name,
       case when public.os_phone_visible(o.salesperson_id) then c.phone else public.os_mask_phone(c.phone) end as contact_phone_raw,
       o.salesperson_id, sp.full_name as salesperson_name, n.promised_date, n.forecast_date, n.reason, n.message, n.status,
       n.handled_at, hb.full_name as handled_by_name, n.handled_note, n.escalated_at, n.created_at,
       public.os_order_sales_side(o.salesperson_id, o.brand_id) as can_handle,
       public.os_phone_visible(o.salesperson_id) as phone_visible
from public.order_delay_notices n
join public.orders o on o.id = n.order_id
left join public.contacts c on c.id = o.contact_id
left join public.profiles sp on sp.id = o.salesperson_id
left join public.profiles hb on hb.id = n.handled_by
where public.os_can_see_owned('sales.orders', o.salesperson_id, o.brand_id) or public.os_order_sales_side(o.salesperson_id, o.brand_id)
   or public.os_promise_approver();
revoke all on public.order_delay_notice_list from anon, public;
grant select on public.order_delay_notice_list to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20261231130000', 'phase4b_mask_phone');

-- ═════ 20270101100000_phase5a_dispatch.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270101100000') then raise exception 'Step already run: 20270101100000_phase5a_dispatch.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 5a: packing, GST tax invoice, balance and storage charges, dispatch gate, shipments, loading scan, delivery proof.
-- Additive only. Reads orders, order lines, payments and job cards; SalaryBox tables are not touched.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, alerts, event kinds, file types
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('company.state_code', '"27"', 'GST state code of the company (27 = Maharashtra)'),
  ('invoice.default_hsn', '"9403"', 'HSN code used on invoice lines when the product''s category has none'),
  ('storage.free_days', '15', 'Days after an order is ready before storage charges start'),
  ('storage.pct_per_day', '1', 'Storage charge per day, as a percent of the order value before GST'),
  ('storage.flag_days', '60', 'Days after ready when an unpaid order is flagged to the GM'),
  ('dispatch.pay_first_segments', '["showroom", "architect_id"]', 'Customer types that must pay the full balance before dispatch'),
  ('dispatch.box_cm_margin', '10', 'Centimetres added to each side of the product size for a box made without a packing spec')
on conflict (key) do nothing;

insert into public.attachment_entity_types (entity_type, module_code, table_name) values ('shipment', 'dispatch', null)
on conflict (entity_type) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('order.ready', 'sales.orders', 'Order ready', 'Every job card of an order is done: the balance is requested', false, 150),
  ('order.balance_due', 'sales.orders', 'Balance to collect', 'An order is ready and has a balance to collect before dispatch', false, 151),
  ('invoice.to_raise', 'accounts', 'Invoice to raise', 'An order is ready: raise its GST tax invoice', false, 152),
  ('dispatch.ready_to_ship', 'dispatch', 'Ready to ship', 'An order has its invoice and is cleared to leave', false, 153),
  ('order.dispatched', 'sales.orders', 'Order dispatched', 'An order left the factory', false, 154),
  ('order.delivered', 'sales.orders', 'Order delivered', 'An order was delivered at site', false, 155),
  ('order.storage_flag', 'sales.orders', 'Ready order not collected', 'An order has waited at the factory past the storage limit', false, 156)
on conflict (key) do nothing;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('order.ready', 'owner', null, '{in_app,push}'),
  ('order.ready', 'role', 'logistics_manager', '{in_app}'),
  ('order.ready', 'role', 'dispatch_exec', '{in_app}'),
  ('order.balance_due', 'owner', null, '{in_app,push}'),
  ('order.balance_due', 'role', 'accountant', '{in_app}'),
  ('invoice.to_raise', 'role', 'accountant', '{in_app,push}'),
  ('dispatch.ready_to_ship', 'role', 'logistics_manager', '{in_app,push}'),
  ('order.dispatched', 'owner', null, '{in_app,push}'),
  ('order.delivered', 'owner', null, '{in_app,push}'),
  ('order.storage_flag', 'role', 'gm', '{in_app,push}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

alter table public.order_events drop constraint if exists order_events_kind_check;
alter table public.order_events add constraint order_events_kind_check check (kind in
  ('booked', 'payment', 'payment_verified', 'payment_rejected', 'po_submitted', 'po_verified', 'po_rejected', 'materials_saved',
   'materials_approved', 'materials_reopened', 'site_saved', 'ready', 'released', 'override', 'cancelled', 'note', 'imported',
   'tasks_created', 'task_done', 'task_skipped', 'design_assigned', 'design_output', 'design_approved', 'design_declined',
   'design_frozen', 'design_reopened', 'change_requested', 'change_decided', 'bom_drafted', 'bom_checked', 'bom_locked',
   'bom_reopened', 'materials_reserved', 'materials_ready', 'materials_issued', 'jobwork_sent', 'jobwork_back', 'rework', 'scrap',
   'promise', 'delay', 'priority',
   'packed', 'invoice', 'storage_waiver', 'dispatch_release', 'shipment', 'dispatched', 'delivered'));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.orders add column if not exists ready_at timestamptz;
alter table public.orders add column if not exists balance_requested_at timestamptz;
alter table public.orders add column if not exists storage_waiver_pct numeric(5,2) not null default 0
  check (storage_waiver_pct between 0 and 100);
alter table public.orders add column if not exists storage_waiver_note text;
alter table public.orders add column if not exists storage_waiver_by uuid references public.profiles(id) on delete set null;
alter table public.orders add column if not exists storage_flagged_at timestamptz;
alter table public.orders add column if not exists dispatch_release_by uuid references public.profiles(id) on delete set null;
alter table public.orders add column if not exists dispatch_release_at timestamptz;
alter table public.orders add column if not exists dispatch_release_note text;
alter table public.orders add column if not exists dispatched_at timestamptz;
alter table public.orders add column if not exists delivered_at timestamptz;

-- Boxes per product, set by the Production Engineer or dispatch. Without one, each piece is one box from its size.
create table if not exists public.packing_specs (
  product_id uuid primary key references public.products(id) on delete cascade,
  boxes jsonb not null default '[]' check (jsonb_typeof(boxes) = 'array'),   -- [{"label","l","w","h" (cm),"kg"}] per piece
  note text,
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);

create table if not exists public.order_boxes (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  order_line_id uuid references public.order_lines(id) on delete set null,
  seq int not null,                                   -- box 2 of N
  code text not null unique,                          -- short code printed as a QR on the label
  label text not null,                                -- e.g. "Madrid - Three seater · frame"
  l_cm numeric(7,1), w_cm numeric(7,1), h_cm numeric(7,1),
  kg numeric(8,2),
  status text not null default 'packed' check (status in ('packed', 'loaded', 'delivered')),
  shipment_id uuid,
  packed_by uuid references public.profiles(id) on delete set null,
  packed_at timestamptz not null default now(),
  loaded_by uuid references public.profiles(id) on delete set null,
  loaded_at timestamptz,
  delivered_at timestamptz,
  unique (order_id, seq)
);
create index if not exists order_boxes_shipment on public.order_boxes (shipment_id);

create table if not exists public.invoices (
  id uuid primary key default gen_random_uuid(),
  number text unique,                                 -- INV/26-27/0001, given when issued
  kind text not null default 'tax_invoice' check (kind in ('tax_invoice')),
  order_id uuid not null references public.orders(id) on delete restrict,
  status text not null default 'draft' check (status in ('draft', 'issued', 'cancelled')),
  invoice_date date,
  bill_to_name text not null,
  bill_to_address text,
  bill_to_gstin text check (bill_to_gstin is null or bill_to_gstin ~ '^[0-9]{2}[A-Z0-9]{13}$'),
  ship_to_address text,
  pos_state_code text not null check (pos_state_code ~ '^[0-9]{2}$'),   -- place of supply
  inter_state boolean not null,
  taxable numeric(14,2) not null default 0,
  cgst numeric(14,2) not null default 0,
  sgst numeric(14,2) not null default 0,
  igst numeric(14,2) not null default 0,
  round_off numeric(6,2) not null default 0,
  total numeric(14,2) not null default 0,
  advance_adjusted numeric(14,2) not null default 0,
  balance_payable numeric(14,2) not null default 0,
  storage_days int not null default 0,
  eway_bill text,
  irn text,
  note text,
  issued_by uuid references public.profiles(id) on delete set null,
  issued_at timestamptz,
  cancelled_by uuid references public.profiles(id) on delete set null,
  cancelled_at timestamptz,
  cancel_reason text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists invoices_order on public.invoices (order_id, status);
create unique index if not exists invoices_one_live on public.invoices (order_id) where status <> 'cancelled';

create table if not exists public.invoice_lines (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.invoices(id) on delete cascade,
  sort int not null default 0,
  order_line_id uuid references public.order_lines(id) on delete set null,
  description text not null,
  hsn text not null,
  qty numeric(12,3) not null,
  unit text not null default 'Nos',
  rate numeric(14,2) not null,                        -- taxable value per unit
  taxable numeric(14,2) not null,
  gst_rate numeric(5,2) not null,
  cgst numeric(14,2) not null default 0,
  sgst numeric(14,2) not null default 0,
  igst numeric(14,2) not null default 0,
  total numeric(14,2) not null
);
create index if not exists invoice_lines_invoice on public.invoice_lines (invoice_id, sort);

create table if not exists public.shipments (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete restrict,
  mode text not null check (mode in ('porter', 'shiprocket', 'transporter', 'own_pickup', 'customer_pickup')),
  carrier text,                                       -- transporter name
  ref text,                                           -- LR / AWB / Porter booking id
  vehicle text,
  driver_name text,
  driver_phone text,
  freight numeric(12,2),
  insured boolean not null default false,
  status text not null default 'booked' check (status in ('booked', 'loaded', 'delivered', 'cancelled')),
  booked_by uuid references public.profiles(id) on delete set null,
  booked_at timestamptz not null default now(),
  loaded_at timestamptz,
  delivered_at timestamptz,
  received_by_name text,
  delivery_note text,
  delivered_recorded_by uuid references public.profiles(id) on delete set null
);
create index if not exists shipments_order on public.shipments (order_id, status);
alter table public.order_boxes drop constraint if exists order_boxes_shipment_fk;
alter table public.order_boxes add constraint order_boxes_shipment_fk foreign key (shipment_id) references public.shipments(id) on delete set null;

alter table public.packing_specs enable row level security;
alter table public.order_boxes enable row level security;
alter table public.invoices enable row level security;
alter table public.invoice_lines enable row level security;
alter table public.shipments enable row level security;
revoke all on public.packing_specs, public.order_boxes, public.invoices, public.invoice_lines, public.shipments from anon, authenticated;
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Helpers: who may act, place of supply, storage, money, the dispatch gate
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_dispatch_staff()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or coalesce(public.os_has_permission('dispatch', 'edit'), false));
$$;
create or replace function public.os_dispatch_viewer()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or coalesce(public.os_has_permission('dispatch', 'view'), false)
    or coalesce(public.os_has_permission('accounts', 'view'), false));
$$;
create or replace function public.os_accounts_staff()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or coalesce(public.os_has_permission('accounts', 'edit'), false));
$$;
-- Money on an order: its sales side, Accounts, the top executives, or whoever may see the order as an owner.
create or replace function public.os_order_money_viewer(p_order uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and exists (select 1 from public.orders o where o.id = p_order and (
    public.os_is_top_exec() or coalesce(public.os_has_permission('accounts', 'view'), false)
    or public.os_order_sales_side(o.salesperson_id, o.brand_id) or public.os_can_see_owned('sales.orders', o.salesperson_id, o.brand_id)));
$$;

-- GST state code from a pincode (first digits); the invoice lets Accounts correct it.
create or replace function public.os_pin_state(p_pin text)
returns text language sql immutable as $$
  select case
    when p_pin is null or p_pin !~ '^[1-9][0-9]{5}$' then null
    when left(p_pin, 3) = '403' then '30'
    when left(p_pin, 3) = '160' then '04'
    when left(p_pin, 3) = '194' then '38'
    when left(p_pin, 3) = '396' then '26'
    when left(p_pin, 3) = '605' then '34'
    when left(p_pin, 3) = '737' then '11'
    when left(p_pin, 3) = '744' then '35'
    when left(p_pin, 3) = '791' then '12'
    when left(p_pin, 3) = '793' then '17'
    when left(p_pin, 3) = '795' then '14'
    when left(p_pin, 3) = '796' then '15'
    when left(p_pin, 3) in ('797', '798') then '13'
    when left(p_pin, 3) = '799' then '16'
    when left(p_pin, 3) between '814' and '816' or left(p_pin, 3) between '825' and '835' then '20'
    when left(p_pin, 3) in ('246', '247', '248', '249', '262', '263') then '05'
    when left(p_pin, 2) = '11' then '07'
    when left(p_pin, 2) in ('12', '13') then '06'
    when left(p_pin, 2) in ('14', '15', '16') then '03'
    when left(p_pin, 2) = '17' then '02'
    when left(p_pin, 2) in ('18', '19') then '01'
    when left(p_pin, 2) between '20' and '28' then '09'
    when left(p_pin, 2) between '30' and '34' then '08'
    when left(p_pin, 2) between '36' and '39' then '24'
    when left(p_pin, 2) between '40' and '44' then '27'
    when left(p_pin, 2) between '45' and '48' then '23'
    when left(p_pin, 2) = '49' then '22'
    when left(p_pin, 2) = '50' then '36'
    when left(p_pin, 2) between '51' and '53' then '37'
    when left(p_pin, 2) between '56' and '59' then '29'
    when left(p_pin, 2) between '60' and '64' then '33'
    when left(p_pin, 2) between '67' and '69' then '32'
    when left(p_pin, 2) between '70' and '74' then '19'
    when left(p_pin, 2) between '75' and '77' then '21'
    when left(p_pin, 2) = '78' then '18'
    when left(p_pin, 2) between '80' and '85' then '10'
  end;
$$;

-- Order value before GST (the storage base).
create or replace function public.os_order_pretax(p_order uuid)
returns numeric language sql stable security definer set search_path = public as $$
  select round(coalesce(sum(case when o.price_includes_gst then l.amount / (1 + l.gst_rate / 100) else l.amount end), 0), 2)
  from public.orders o join public.order_lines l on l.order_id = o.id and l.line_kind = 'product' and l.amount is not null
  where o.id = p_order;
$$;

-- Storage charges: free days after ready, then a percent of the pre-tax value per day, less the waiver; GST on top.
-- The clock stops when the tax invoice is issued (storage up to that day is billed on it) or when the order leaves.
create or replace function public.os_order_storage(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  o public.orders;
  v_until date;
  v_days int;
  v_base numeric;
  v_amt numeric;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null or o.ready_at is null then
    return jsonb_build_object('days', 0, 'amount', 0, 'gst', 0, 'total', 0, 'waiver_pct', coalesce(o.storage_waiver_pct, 0), 'starts_on', null);
  end if;
  select coalesce(min(i.invoice_date), (o.dispatched_at at time zone 'Asia/Kolkata')::date, public.os_today()) into v_until
  from public.invoices i where i.order_id = o.id and i.status = 'issued';
  v_days := greatest(0, (v_until - (o.ready_at at time zone 'Asia/Kolkata')::date) - public.os_setting_num('storage.free_days', 15)::int);
  v_base := public.os_order_pretax(o.id);
  v_amt := round(v_base * public.os_setting_num('storage.pct_per_day', 1) / 100 * v_days * (1 - o.storage_waiver_pct / 100), 2);
  return jsonb_build_object('days', v_days, 'amount', v_amt, 'gst', round(v_amt * 0.18, 2), 'total', round(v_amt * 1.18, 2),
    'waiver_pct', o.storage_waiver_pct, 'per_day', round(v_base * public.os_setting_num('storage.pct_per_day', 1) / 100, 2),
    'starts_on', ((o.ready_at at time zone 'Asia/Kolkata')::date + public.os_setting_num('storage.free_days', 15)::int + 1));
end;
$$;

-- What the customer owes now: the issued invoice total, or the order value plus storage so far; less verified payments.
create or replace function public.os_order_due(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  o public.orders;
  inv public.invoices;
  v_st jsonb;
  v_total numeric;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then return null; end if;
  select * into inv from public.invoices where order_id = o.id and status = 'issued' limit 1;
  v_st := public.os_order_storage(o.id);
  v_total := coalesce(inv.total, o.amount_total + (v_st->>'total')::numeric);
  return jsonb_build_object('order_total', o.amount_total, 'storage', v_st, 'invoice_total', inv.total, 'invoice_number', inv.number,
    'total', v_total, 'paid', o.paid_verified, 'pending', o.paid_pending, 'balance', greatest(round(v_total - o.paid_verified, 2), 0));
end;
$$;

-- The dispatch gate. Every order needs its tax invoice issued and its boxes packed; pay-first customers (showroom,
-- architect referrals by default) must have paid in full; projects follow their terms. The GM can release with a reason.
create or replace function public.os_dispatch_gate(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  o public.orders;
  v_due jsonb;
  v_pay_first boolean;
  v_boxes int;
  v_inv boolean;
  v_paid boolean;
  v_reasons text[] := '{}';
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then return null; end if;
  v_due := public.os_order_due(o.id);
  v_pay_first := coalesce(o.segment_code, 'showroom') in (select jsonb_array_elements_text(coalesce(
    (select value from public.os_settings where key = 'dispatch.pay_first_segments'), '["showroom"]')));
  select count(*) into v_boxes from public.order_boxes where order_id = o.id;
  v_inv := exists (select 1 from public.invoices where order_id = o.id and status = 'issued');
  v_paid := (v_due->>'balance')::numeric <= 1;
  if o.status not in ('ready', 'dispatched', 'delivered') then v_reasons := array_append(v_reasons, 'Not ready yet'); end if;
  if v_boxes = 0 then v_reasons := array_append(v_reasons, 'Not packed'); end if;
  if not v_inv then v_reasons := array_append(v_reasons, 'Tax invoice not issued'); end if;
  if v_pay_first and not v_paid and o.dispatch_release_at is null then v_reasons := array_append(v_reasons, 'Balance not paid'); end if;
  return jsonb_build_object('ok', cardinality(v_reasons) = 0, 'reasons', to_jsonb(v_reasons), 'pay_first', v_pay_first,
    'paid', v_paid, 'invoice', v_inv, 'boxes', v_boxes, 'released', o.dispatch_release_at is not null,
    'release_note', o.dispatch_release_note);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Ready: all job cards done (or marked by hand) → balance requested, invoice to raise
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_order_set_ready(p_order uuid, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  v_due jsonb;
begin
  update public.orders set status = 'ready', ready_at = now(), balance_requested_at = now(), updated_at = now()
  where id = p_order and status = 'in_production' returning * into o;
  if o.id is null then return; end if;
  perform public.os_order_event(o.id, 'ready', coalesce(p_note, 'All making steps done: ready to pack and dispatch'));
  v_due := public.os_order_due(o.id);
  perform public.os_notify('order.ready', coalesce(o.number, 'Order') || ' is ready',
    'Made and checked. Pack it and raise the invoice.', '/orders/' || o.id, o.salesperson_id, 'order', o.id);
  if (v_due->>'balance')::numeric > 1 then
    perform public.os_notify('order.balance_due', 'Collect the balance for ' || coalesce(o.number, 'the order'),
      'Balance ₹' || to_char((v_due->>'balance')::numeric, 'FM99,99,99,990') || ' is due before dispatch.',
      '/orders/' || o.id, o.salesperson_id, 'order', o.id);
  end if;
  perform public.os_notify('invoice.to_raise', 'Raise the invoice for ' || coalesce(o.number, 'an order'),
    'The order is ready. Draft and issue its GST tax invoice.', '/accounts/invoices?order=' || o.id, null, 'order', o.id);
end;
$$;

create or replace function public.os_job_cards_ready_check()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.order_id is not null and new.status = 'done' and old.status is distinct from 'done'
     and not exists (select 1 from public.job_cards c where c.order_id = new.order_id and c.status not in ('done', 'cancelled')) then
    perform public.os_order_set_ready(new.order_id);
  end if;
  return new;
end;
$$;
drop trigger if exists os_job_cards_ready on public.job_cards;
create trigger os_job_cards_ready after update of status on public.job_cards
for each row execute function public.os_job_cards_ready_check();

-- By hand, for orders with no job cards (traded items) or when the floor is done outside the system.
create or replace function public.os_order_mark_ready(p_order uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  if not (public.os_promise_approver() or public.os_floor_runner()) then
    raise exception 'Only Operations or production can mark an order ready' using errcode = '42501';
  end if;
  select * into o from public.orders where id = p_order for update;
  if o.id is null then raise exception 'Order not found'; end if;
  if o.status <> 'in_production' then raise exception 'Only an order in production can be marked ready'; end if;
  if exists (select 1 from public.job_cards c where c.order_id = o.id and c.status not in ('done', 'cancelled'))
     and nullif(trim(p_note), '') is null then
    raise exception 'Some job cards are still open: say why it is ready';
  end if;
  perform public.os_order_set_ready(o.id, coalesce(nullif(trim(p_note), ''), 'Marked ready'));
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Packing: boxes and labels
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_box_code()
returns text language sql volatile as $$
  select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1), '') from generate_series(1, 8);
$$;

create or replace function public.os_packing_spec_save(p_product uuid, p_boxes jsonb, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.os_dispatch_staff() or public.os_floor_runner()) then
    raise exception 'Only dispatch or production can set how a product is packed' using errcode = '42501';
  end if;
  if jsonb_typeof(p_boxes) <> 'array' or exists (select 1 from jsonb_array_elements(p_boxes) b where nullif(trim(b->>'label'), '') is null) then
    raise exception 'Every box needs a name';
  end if;
  if jsonb_array_length(p_boxes) = 0 then delete from public.packing_specs where product_id = p_product; return; end if;
  insert into public.packing_specs (product_id, boxes, note, updated_by, updated_at) values (p_product, p_boxes, p_note, auth.uid(), now())
  on conflict (product_id) do update set boxes = excluded.boxes, note = excluded.note, updated_by = auth.uid(), updated_at = now();
end;
$$;

-- Draft the boxes for an order from the packing specs (or one box per piece from the product size).
create or replace function public.os_order_pack(p_order uuid)
returns int language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  l record;
  b jsonb;
  i int;
  n int := 0;
  m numeric := public.os_setting_num('dispatch.box_cm_margin', 10);
begin
  if not public.os_dispatch_staff() then raise exception 'Only dispatch can pack orders' using errcode = '42501'; end if;
  select * into o from public.orders where id = p_order for update;
  if o.id is null then raise exception 'Order not found'; end if;
  if o.status not in ('in_production', 'ready') then raise exception 'This order cannot be packed now'; end if;
  if exists (select 1 from public.order_boxes where order_id = o.id and status <> 'packed') then
    raise exception 'Some boxes are already loaded: change boxes one by one';
  end if;
  delete from public.order_boxes where order_id = o.id;
  for l in select ol.id, ol.qty, coalesce(ol.description, p.name, 'Item') as name, p.dims, ps.boxes as spec
           from public.order_lines ol left join public.products p on p.id = ol.product_id
           left join public.packing_specs ps on ps.product_id = ol.product_id
           where ol.order_id = o.id and ol.line_kind = 'product' and ol.qty > 0
             and (ol.product_id is null or coalesce(p.name, '') !~* '(delivery|installation|freight|transport)')
           order by ol.sort loop
    for i in 1 .. ceil(l.qty)::int loop
      if l.spec is not null and jsonb_array_length(l.spec) > 0 then
        for b in select * from jsonb_array_elements(l.spec) loop
          n := n + 1;
          insert into public.order_boxes (order_id, order_line_id, seq, code, label, l_cm, w_cm, h_cm, kg, packed_by)
          values (o.id, l.id, n, public.os_box_code(), l.name || ' · ' || (b->>'label'),
                  nullif(b->>'l', '')::numeric, nullif(b->>'w', '')::numeric, nullif(b->>'h', '')::numeric, nullif(b->>'kg', '')::numeric, auth.uid());
        end loop;
      else
        n := n + 1;
        insert into public.order_boxes (order_id, order_line_id, seq, code, label, l_cm, w_cm, h_cm, packed_by)
        values (o.id, l.id, n, public.os_box_code(), l.name,
                case when l.dims ? 'l' then round((l.dims->>'l')::numeric / 10 + m) end,
                case when l.dims ? 'w' then round((l.dims->>'w')::numeric / 10 + m) end,
                case when l.dims ? 'h' then round((l.dims->>'h')::numeric / 10 + m) end, auth.uid());
      end if;
    end loop;
  end loop;
  if n > 0 then perform public.os_order_event(o.id, 'packed', n || ' box(es) packed'); end if;
  return n;
end;
$$;

-- Add, change or remove one box while it is still in the factory.
create or replace function public.os_box_save(p_order uuid, p_box uuid, p_label text, p_l numeric, p_w numeric, p_h numeric,
  p_kg numeric, p_remove boolean default false)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  bx public.order_boxes;
  v_id uuid;
begin
  if not public.os_dispatch_staff() then raise exception 'Only dispatch can change boxes' using errcode = '42501'; end if;
  if p_box is not null then
    select * into bx from public.order_boxes where id = p_box and order_id = p_order for update;
    if bx.id is null then raise exception 'Box not found'; end if;
    if bx.status <> 'packed' or bx.shipment_id is not null then raise exception 'This box is already booked on a shipment'; end if;
    if p_remove then
      delete from public.order_boxes where id = bx.id;
      update public.order_boxes x set seq = r.rn from (select id, row_number() over (order by seq) + 100000 as rn from public.order_boxes where order_id = p_order) r where x.id = r.id;
      update public.order_boxes set seq = seq - 100000 where order_id = p_order;
      return null;
    end if;
    update public.order_boxes set label = coalesce(nullif(trim(p_label), ''), label), l_cm = p_l, w_cm = p_w, h_cm = p_h, kg = p_kg where id = bx.id;
    return bx.id;
  end if;
  if nullif(trim(p_label), '') is null then raise exception 'Name the box'; end if;
  if not exists (select 1 from public.orders where id = p_order and status in ('in_production', 'ready')) then
    raise exception 'This order cannot be packed now';
  end if;
  insert into public.order_boxes (order_id, seq, code, label, l_cm, w_cm, h_cm, kg, packed_by)
  values (p_order, coalesce((select max(seq) from public.order_boxes where order_id = p_order), 0) + 1, public.os_box_code(), trim(p_label), p_l, p_w, p_h, p_kg, auth.uid())
  returning id into v_id;
  return v_id;
end;
$$;
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. GST tax invoice
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Rebuild a draft invoice's lines and totals from its order (prices including GST are worked back to taxable value).
create or replace function public.os_invoice_recalc(p_invoice uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  inv public.invoices;
  o public.orders;
  v_inter boolean;
  v_st jsonb;
  v_sum numeric;
  v_def_hsn text := coalesce((select value #>> '{}' from public.os_settings where key = 'invoice.default_hsn'), '9403');
begin
  select * into inv from public.invoices where id = p_invoice for update;
  if inv.status <> 'draft' then return; end if;
  select * into o from public.orders where id = inv.order_id;
  v_inter := inv.pos_state_code <> coalesce((select value #>> '{}' from public.os_settings where key = 'company.state_code'), '27');
  delete from public.invoice_lines where invoice_id = inv.id;
  insert into public.invoice_lines (invoice_id, sort, order_line_id, description, hsn, qty, rate, taxable, gst_rate, total)
  select inv.id, l.sort, l.id, coalesce(nullif(trim(l.description), ''), p.name, 'Item'),
         coalesce(nullif(pc.hsn_code, ''), v_def_hsn), l.qty,
         round(t.taxable / nullif(l.qty, 0), 2), t.taxable, l.gst_rate, 0
  from public.order_lines l
  left join public.products p on p.id = l.product_id
  left join public.product_categories pc on pc.id = p.category_id
  cross join lateral (select round(case when o.price_includes_gst then l.amount / (1 + l.gst_rate / 100) else l.amount end, 2) as taxable) t
  where l.order_id = o.id and l.line_kind = 'product' and coalesce(l.amount, 0) <> 0;
  v_st := public.os_order_storage(o.id);
  if (v_st->>'amount')::numeric > 0 then
    insert into public.invoice_lines (invoice_id, sort, description, hsn, qty, unit, rate, taxable, gst_rate, total)
    values (inv.id, 100000, 'Storage charges, ' || (v_st->>'days') || ' day(s) after the free period'
              || case when (v_st->>'waiver_pct')::numeric > 0 then ' (' || (v_st->>'waiver_pct') || '% waived)' else '' end,
            '996729', 1, 'Nos', (v_st->>'amount')::numeric, (v_st->>'amount')::numeric, 18, 0);
  end if;
  update public.invoice_lines set
    cgst = case when v_inter then 0 else round(taxable * gst_rate / 200, 2) end,
    sgst = case when v_inter then 0 else round(taxable * gst_rate / 200, 2) end,
    igst = case when v_inter then round(taxable * gst_rate / 100, 2) else 0 end
  where invoice_id = inv.id;
  update public.invoice_lines set total = taxable + cgst + sgst + igst where invoice_id = inv.id;
  select coalesce(sum(total), 0) into v_sum from public.invoice_lines where invoice_id = inv.id;
  update public.invoices i set inter_state = v_inter,
    taxable = s.taxable, cgst = s.cgst, sgst = s.sgst, igst = s.igst,
    round_off = round(v_sum) - v_sum, total = round(v_sum),
    advance_adjusted = least(o.paid_verified, round(v_sum)),
    balance_payable = round(v_sum) - least(o.paid_verified, round(v_sum)),
    storage_days = (v_st->>'days')::int, updated_at = now()
  from (select coalesce(sum(taxable), 0) taxable, coalesce(sum(cgst), 0) cgst, coalesce(sum(sgst), 0) sgst, coalesce(sum(igst), 0) igst
        from public.invoice_lines where invoice_id = inv.id) s
  where i.id = inv.id;
end;
$$;

-- Draft (or refresh) the tax invoice for an order.
create or replace function public.os_invoice_draft(p_order uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  c public.contacts;
  v_id uuid;
  v_pos text;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can raise invoices' using errcode = '42501'; end if;
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'Order not found'; end if;
  if o.status not in ('ready', 'dispatched', 'delivered') then raise exception 'Raise the invoice when the order is ready'; end if;
  if exists (select 1 from public.invoices where order_id = o.id and status = 'issued') then
    raise exception 'This order already has an issued invoice';
  end if;
  select id into v_id from public.invoices where order_id = o.id and status = 'draft';
  if v_id is null then
    select * into c from public.contacts where id = o.contact_id;
    v_pos := coalesce(public.os_pin_state(o.site_pincode), public.os_pin_state(c.pincode),
                      case when c.gstin ~ '^[0-9]{2}' then left(c.gstin, 2) end,
                      (select value #>> '{}' from public.os_settings where key = 'company.state_code'), '27');
    insert into public.invoices (order_id, bill_to_name, bill_to_address, bill_to_gstin, ship_to_address, pos_state_code, inter_state, created_by)
    values (o.id, coalesce(c.name, 'Customer'),
            nullif(concat_ws(', ', nullif(c.street, ''), nullif(c.city, ''), nullif(c.state, ''), nullif(c.pincode, '')), ''),
            case when c.gstin ~ '^[0-9]{2}[A-Z0-9]{13}$' then c.gstin end,
            nullif(concat_ws(', ', nullif(o.site_address, ''), nullif(o.site_city, ''), nullif(o.site_pincode, '')), ''),
            v_pos, false, auth.uid())
    returning id into v_id;
  end if;
  perform public.os_invoice_recalc(v_id);
  return v_id;
end;
$$;

create or replace function public.os_invoice_save(p_invoice uuid, p_bill_to_name text, p_bill_to_address text, p_bill_to_gstin text,
  p_ship_to text, p_pos_state text, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare inv public.invoices;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can change invoices' using errcode = '42501'; end if;
  select * into inv from public.invoices where id = p_invoice for update;
  if inv.id is null then raise exception 'Invoice not found'; end if;
  if inv.status <> 'draft' then raise exception 'An issued invoice cannot be changed: cancel it and raise a new one'; end if;
  if nullif(trim(p_bill_to_name), '') is null then raise exception 'Bill to whom?'; end if;
  if nullif(upper(trim(p_bill_to_gstin)), '') is not null and upper(trim(p_bill_to_gstin)) !~ '^[0-9]{2}[A-Z0-9]{13}$' then
    raise exception 'This does not look like a GSTIN';
  end if;
  if p_pos_state !~ '^[0-9]{2}$' then raise exception 'Pick the place of supply'; end if;
  update public.invoices set bill_to_name = trim(p_bill_to_name), bill_to_address = nullif(trim(p_bill_to_address), ''),
    bill_to_gstin = nullif(upper(trim(p_bill_to_gstin)), ''), ship_to_address = nullif(trim(p_ship_to), ''),
    pos_state_code = p_pos_state, note = nullif(trim(p_note), ''), updated_at = now()
  where id = inv.id;
  perform public.os_invoice_recalc(inv.id);
end;
$$;

create or replace function public.os_invoice_issue(p_invoice uuid)
returns text language plpgsql security definer set search_path = public as $$
declare
  inv public.invoices;
  o public.orders;
  v_no text;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can issue invoices' using errcode = '42501'; end if;
  select * into inv from public.invoices where id = p_invoice for update;
  if inv.id is null then raise exception 'Invoice not found'; end if;
  if inv.status <> 'draft' then raise exception 'This invoice is not a draft'; end if;
  perform public.os_invoice_recalc(inv.id);              -- storage and payments as of today
  select * into inv from public.invoices where id = p_invoice;
  if inv.total <= 0 then raise exception 'Nothing to invoice'; end if;
  v_no := public.next_document_number('tax_invoice', null, public.os_today());
  update public.invoices set status = 'issued', number = v_no, invoice_date = public.os_today(), issued_by = auth.uid(),
    issued_at = now(), updated_at = now() where id = inv.id;
  select * into o from public.orders where id = inv.order_id;
  perform public.os_order_event(o.id, 'invoice', 'Tax invoice ' || v_no || ' issued, ₹' || to_char(inv.total, 'FM99,99,99,990'));
  if (public.os_dispatch_gate(o.id)->>'ok')::boolean then
    perform public.os_notify('dispatch.ready_to_ship', coalesce(o.number, 'Order') || ' can leave',
      'Invoice issued and cleared. Book the vehicle.', '/dispatch/' || o.id, null, 'order', o.id);
  end if;
  return v_no;
end;
$$;

create or replace function public.os_invoice_refs(p_invoice uuid, p_eway text, p_irn text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can change invoices' using errcode = '42501'; end if;
  update public.invoices set eway_bill = nullif(trim(p_eway), ''), irn = nullif(trim(p_irn), ''), updated_at = now()
  where id = p_invoice and status = 'issued';
  if not found then raise exception 'Only an issued invoice takes an e-way bill or IRN'; end if;
end;
$$;

create or replace function public.os_invoice_cancel(p_invoice uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare inv public.invoices;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can cancel invoices' using errcode = '42501'; end if;
  if nullif(trim(p_reason), '') is null then raise exception 'Say why the invoice is cancelled'; end if;
  select * into inv from public.invoices where id = p_invoice for update;
  if inv.id is null then raise exception 'Invoice not found'; end if;
  if inv.status = 'cancelled' then return; end if;
  if exists (select 1 from public.orders where id = inv.order_id and status in ('dispatched', 'delivered')) then
    raise exception 'The goods have left: fix it with a credit note instead';
  end if;
  if inv.status = 'draft' then delete from public.invoices where id = inv.id; return; end if;
  update public.invoices set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(), cancel_reason = trim(p_reason),
    updated_at = now() where id = inv.id;
  perform public.os_order_event(inv.order_id, 'invoice', 'Tax invoice ' || inv.number || ' cancelled: ' || trim(p_reason));
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Storage waiver and the GM's release
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_storage_waive(p_order uuid, p_pct numeric, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  v_head boolean := coalesce(public.os_my_role_code() in ('sales_head'), false);
begin
  if not (public.os_is_top_exec() or v_head) then
    raise exception 'Only the Sales Head or the GM can waive storage charges' using errcode = '42501';
  end if;
  if p_pct is null or p_pct < 0 or p_pct > 100 then raise exception 'Waiver must be 0 to 100 percent'; end if;
  if p_pct > 50 and not public.os_is_top_exec() then raise exception 'Over 50 percent needs the GM'; end if;
  if nullif(trim(p_note), '') is null then raise exception 'Say why'; end if;
  select * into o from public.orders where id = p_order for update;
  if o.id is null then raise exception 'Order not found'; end if;
  if exists (select 1 from public.invoices where order_id = o.id and status = 'issued') then
    raise exception 'The invoice is already issued';
  end if;
  update public.orders set storage_waiver_pct = p_pct, storage_waiver_note = trim(p_note), storage_waiver_by = auth.uid(), updated_at = now()
  where id = o.id;
  perform public.os_order_event(o.id, 'storage_waiver', p_pct || '% of storage charges waived: ' || trim(p_note));
  perform public.os_invoice_recalc(i.id) from public.invoices i where i.order_id = o.id and i.status = 'draft';
end;
$$;

create or replace function public.os_dispatch_release(p_order uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD can let an unpaid order leave' using errcode = '42501'; end if;
  if nullif(trim(p_note), '') is null then raise exception 'Say why it may leave before payment'; end if;
  update public.orders set dispatch_release_by = auth.uid(), dispatch_release_at = now(), dispatch_release_note = trim(p_note), updated_at = now()
  where id = p_order and status in ('ready', 'dispatched');
  if not found then raise exception 'Only a ready order can be released'; end if;
  perform public.os_order_event(p_order, 'dispatch_release', 'Allowed to leave before full payment: ' || trim(p_note));
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Shipments, loading scan, delivery
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_shipment_book(p_order uuid, p_mode text, p_carrier text, p_ref text, p_vehicle text,
  p_driver text, p_driver_phone text, p_freight numeric, p_insured boolean)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  v_gate jsonb;
  v_id uuid;
begin
  if not public.os_dispatch_staff() then raise exception 'Only dispatch can book vehicles' using errcode = '42501'; end if;
  select * into o from public.orders where id = p_order for update;
  if o.id is null then raise exception 'Order not found'; end if;
  v_gate := public.os_dispatch_gate(o.id);
  if not (v_gate->>'ok')::boolean then
    raise exception 'Cannot leave yet: %', (select string_agg(x, ', ') from jsonb_array_elements_text(v_gate->'reasons') x);
  end if;
  if not exists (select 1 from public.order_boxes where order_id = o.id and shipment_id is null and status = 'packed') then
    raise exception 'Every box is already on a shipment';
  end if;
  if p_mode not in ('porter', 'shiprocket', 'transporter', 'own_pickup', 'customer_pickup') then raise exception 'Pick how it goes'; end if;
  if p_mode = 'transporter' and nullif(trim(p_carrier), '') is null then raise exception 'Name the transporter'; end if;
  insert into public.shipments (order_id, mode, carrier, ref, vehicle, driver_name, driver_phone, freight, insured, booked_by)
  values (o.id, p_mode, nullif(trim(p_carrier), ''), nullif(trim(p_ref), ''), nullif(upper(trim(p_vehicle)), ''),
          nullif(trim(p_driver), ''), nullif(trim(p_driver_phone), ''), p_freight, coalesce(p_insured, false), auth.uid())
  returning id into v_id;
  update public.order_boxes set shipment_id = v_id where order_id = o.id and shipment_id is null and status = 'packed';
  perform public.os_order_event(o.id, 'shipment', 'Vehicle booked: ' || replace(p_mode, '_', ' ')
    || coalesce(' · ' || nullif(trim(p_carrier), ''), '') || coalesce(' · ' || nullif(upper(trim(p_vehicle)), ''), ''));
  return v_id;
end;
$$;

-- Scan a box code onto the vehicle. Returns how many of the shipment's boxes are loaded.
create or replace function public.os_box_scan(p_shipment uuid, p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  s public.shipments;
  bx public.order_boxes;
begin
  if not public.os_dispatch_staff() then raise exception 'Only dispatch can load' using errcode = '42501'; end if;
  select * into s from public.shipments where id = p_shipment for update;
  if s.id is null then raise exception 'Shipment not found'; end if;
  if s.status <> 'booked' then raise exception 'This vehicle has already left'; end if;
  select * into bx from public.order_boxes where code = upper(trim(p_code));
  if bx.id is null then raise exception 'No box with code %', upper(trim(p_code)); end if;
  if bx.shipment_id is distinct from s.id then raise exception 'Box % is not for this vehicle', bx.code; end if;
  if bx.status = 'packed' then
    update public.order_boxes set status = 'loaded', loaded_by = auth.uid(), loaded_at = now() where id = bx.id;
  end if;
  return (select jsonb_build_object('box', bx.seq, 'label', bx.label, 'loaded', count(*) filter (where status <> 'packed'), 'total', count(*))
          from public.order_boxes where shipment_id = s.id);
end;
$$;

create or replace function public.os_shipment_loaded(p_shipment uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  s public.shipments;
  o public.orders;
  v_left int;
begin
  if not public.os_dispatch_staff() then raise exception 'Only dispatch can load' using errcode = '42501'; end if;
  select * into s from public.shipments where id = p_shipment for update;
  if s.id is null or s.status <> 'booked' then raise exception 'This vehicle is not waiting to load'; end if;
  select count(*) into v_left from public.order_boxes where shipment_id = s.id and status = 'packed';
  if v_left > 0 then raise exception '% box(es) not scanned yet', v_left; end if;
  update public.shipments set status = 'loaded', loaded_at = now() where id = s.id;
  select * into o from public.orders where id = s.order_id for update;
  if not exists (select 1 from public.order_boxes where order_id = o.id and status = 'packed') and o.status = 'ready' then
    update public.orders set status = 'dispatched', dispatched_at = now(), updated_at = now() where id = o.id;
    perform public.os_order_event(o.id, 'dispatched', 'Left the factory' || coalesce(' on ' || s.vehicle, ''));
    perform public.os_notify('order.dispatched', coalesce(o.number, 'Order') || ' has left the factory',
      coalesce(replace(s.mode, '_', ' '), '') || coalesce(' · ' || s.vehicle, '') || coalesce(' · driver ' || s.driver_name, ''),
      '/orders/' || o.id, o.salesperson_id, 'order', o.id);
  else
    perform public.os_order_event(o.id, 'shipment', 'Part of the order loaded' || coalesce(' on ' || s.vehicle, ''));
  end if;
end;
$$;

-- Delivery proof: who received it, a note; photos and the signature are files on the shipment.
create or replace function public.os_shipment_delivered(p_shipment uuid, p_received_by text, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare
  s public.shipments;
  o public.orders;
begin
  if not public.os_dispatch_staff() then raise exception 'Only dispatch can record delivery' using errcode = '42501'; end if;
  if nullif(trim(p_received_by), '') is null then raise exception 'Who received it?'; end if;
  select * into s from public.shipments where id = p_shipment for update;
  if s.id is null or s.status <> 'loaded' then raise exception 'This vehicle has not left yet'; end if;
  update public.shipments set status = 'delivered', delivered_at = now(), received_by_name = trim(p_received_by),
    delivery_note = nullif(trim(p_note), ''), delivered_recorded_by = auth.uid() where id = s.id;
  update public.order_boxes set status = 'delivered', delivered_at = now() where shipment_id = s.id;
  select * into o from public.orders where id = s.order_id for update;
  if o.status = 'dispatched' and not exists (select 1 from public.order_boxes where order_id = o.id and status <> 'delivered') then
    update public.orders set status = 'delivered', delivered_at = now(), updated_at = now() where id = o.id;
    perform public.os_order_event(o.id, 'delivered', 'Delivered, received by ' || trim(p_received_by));
    perform public.os_notify('order.delivered', coalesce(o.number, 'Order') || ' delivered',
      'Received by ' || trim(p_received_by) || '.', '/orders/' || o.id, o.salesperson_id, 'order', o.id);
  else
    perform public.os_order_event(o.id, 'shipment', 'Part delivered, received by ' || trim(p_received_by));
  end if;
end;
$$;

create or replace function public.os_shipment_cancel(p_shipment uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_dispatch_staff() then raise exception 'Only dispatch can cancel bookings' using errcode = '42501'; end if;
  update public.order_boxes set shipment_id = null, status = 'packed', loaded_at = null, loaded_by = null
  where shipment_id = p_shipment and exists (select 1 from public.shipments s where s.id = p_shipment and s.status = 'booked');
  update public.shipments set status = 'cancelled' where id = p_shipment and status = 'booked';
  if not found then raise exception 'Only a booking that has not left can be cancelled'; end if;
end;
$$;

-- Daily: flag ready orders that have waited past the storage limit (once).
create or replace function public.os_dispatch_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  o record;
  n int := 0;
begin
  for o in select * from public.orders where status = 'ready' and storage_flagged_at is null
             and ready_at < now() - make_interval(days => public.os_setting_num('storage.flag_days', 60)::int) loop
    update public.orders set storage_flagged_at = now() where id = o.id;
    perform public.os_notify('order.storage_flag', coalesce(o.number, 'Order') || ' still at the factory',
      'Ready ' || public.os_setting_num('storage.flag_days', 60)::int || '+ days ago and not collected. Decide: wait, resell or cancel.',
      '/orders/' || o.id, null, 'order', o.id);
    n := n + 1;
  end loop;
  return jsonb_build_object('storage_flagged', n);
end;
$$;
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Lists the app reads
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace view public.dispatch_order_list as
select o.id as order_id, o.number, o.status, o.segment_code, o.salesperson_id, sp.full_name as salesperson_name,
       c.name as contact_name, o.site_address, o.site_city, o.site_pincode, o.site_contact_name,
       case when public.os_phone_visible(o.salesperson_id) or public.os_dispatch_staff() then o.site_contact_phone
            else public.os_mask_phone(o.site_contact_phone) end as site_contact_phone,
       o.installation_needed, o.promised_date, o.forecast_date, o.ready_at, o.balance_requested_at, o.dispatched_at, o.delivered_at,
       o.dispatch_release_at, o.dispatch_release_note, o.storage_waiver_pct, o.storage_waiver_note,
       (select count(*) from public.order_boxes b where b.order_id = o.id) as boxes,
       (select count(*) from public.order_boxes b where b.order_id = o.id and b.status <> 'packed') as boxes_out,
       (select count(*) from public.job_cards j where j.order_id = o.id and j.status not in ('done', 'cancelled')) as open_cards,
       (select i.number from public.invoices i where i.order_id = o.id and i.status = 'issued' limit 1) as invoice_number,
       (select i.id from public.invoices i where i.order_id = o.id and i.status <> 'cancelled' limit 1) as invoice_id,
       (select i.status from public.invoices i where i.order_id = o.id and i.status <> 'cancelled' limit 1) as invoice_status,
       public.os_dispatch_gate(o.id) as gate,
       case when public.os_order_money_viewer(o.id) then public.os_order_due(o.id) end as due,
       public.os_dispatch_staff() as can_dispatch,
       public.os_accounts_staff() as can_invoice,
       public.os_is_top_exec() as can_release,
       (public.os_is_top_exec() or coalesce(public.os_my_role_code() = 'sales_head', false)) as can_waive
from public.orders o
left join public.contacts c on c.id = o.contact_id
left join public.profiles sp on sp.id = o.salesperson_id
where o.status in ('in_production', 'ready', 'dispatched', 'delivered')
  and (public.os_dispatch_viewer() or public.os_order_money_viewer(o.id));

create or replace view public.order_box_list as
select b.id, b.order_id, o.number as order_number, c.name as contact_name, o.site_city, b.order_line_id, b.seq,
       (select count(*) from public.order_boxes x where x.order_id = b.order_id) as of_total,
       b.code, b.label, b.l_cm, b.w_cm, b.h_cm, b.kg, b.status, b.shipment_id, b.packed_at, pb.full_name as packed_by_name,
       b.loaded_at, b.delivered_at
from public.order_boxes b
join public.orders o on o.id = b.order_id
left join public.contacts c on c.id = o.contact_id
left join public.profiles pb on pb.id = b.packed_by
where public.os_dispatch_viewer() or public.os_order_money_viewer(o.id);

create or replace view public.packing_spec_list as
select p.id as product_id, p.name as product_name, p.dims, ps.boxes, ps.note, ps.updated_at, ub.full_name as updated_by_name
from public.packing_specs ps
join public.products p on p.id = ps.product_id
left join public.profiles ub on ub.id = ps.updated_by
where public.os_dispatch_viewer() or public.os_floor_runner();

create or replace view public.invoice_list as
select i.id, i.number, i.kind, i.status, i.order_id, o.number as order_number, o.salesperson_id, sp.full_name as salesperson_name,
       i.invoice_date, i.bill_to_name, i.bill_to_address, i.bill_to_gstin, i.ship_to_address, i.pos_state_code, i.inter_state,
       i.taxable, i.cgst, i.sgst, i.igst, i.round_off, i.total, i.advance_adjusted, i.balance_payable, i.storage_days,
       i.eway_bill, i.irn, i.note, i.issued_at, ib.full_name as issued_by_name, i.cancelled_at, i.cancel_reason, i.created_at,
       (select coalesce(jsonb_agg(jsonb_build_object('voucher', p.voucher_number, 'amount', p.amount, 'on', p.received_on, 'mode', p.mode)
               order by p.received_on), '[]') from public.order_payments p where p.order_id = o.id and p.status = 'verified') as payments,
       b.code as brand_code,
       public.os_accounts_staff() as can_edit
from public.invoices i
join public.orders o on o.id = i.order_id
left join public.brands b on b.id = o.brand_id
left join public.profiles sp on sp.id = o.salesperson_id
left join public.profiles ib on ib.id = i.issued_by
where public.os_is_top_exec() or coalesce(public.os_has_permission('accounts', 'view'), false)
   or public.os_order_sales_side(o.salesperson_id, o.brand_id) or public.os_can_see_owned('sales.orders', o.salesperson_id, o.brand_id);

create or replace view public.invoice_line_list as
select l.id, l.invoice_id, l.sort, l.description, l.hsn, l.qty, l.unit, l.rate, l.taxable, l.gst_rate, l.cgst, l.sgst, l.igst, l.total
from public.invoice_lines l
where exists (select 1 from public.invoice_list v where v.id = l.invoice_id);

create or replace view public.shipment_list as
select s.id, s.order_id, o.number as order_number, c.name as contact_name, o.site_city, o.site_address, s.mode, s.carrier, s.ref,
       s.vehicle, s.driver_name, s.driver_phone,
       case when public.os_order_money_viewer(o.id) or public.os_dispatch_staff() then s.freight end as freight,
       s.insured, s.status, s.booked_at, bb.full_name as booked_by_name, s.loaded_at, s.delivered_at, s.received_by_name, s.delivery_note,
       (select count(*) from public.order_boxes b where b.shipment_id = s.id) as boxes,
       (select count(*) from public.order_boxes b where b.shipment_id = s.id and b.status <> 'packed') as boxes_loaded
from public.shipments s
join public.orders o on o.id = s.order_id
left join public.contacts c on c.id = o.contact_id
left join public.profiles bb on bb.id = s.booked_by
where public.os_dispatch_viewer() or public.os_order_money_viewer(o.id);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 10. Grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
revoke all on function
  public.os_order_set_ready(uuid, text), public.os_job_cards_ready_check(), public.os_invoice_recalc(uuid), public.os_dispatch_sweep(),
  public.os_box_code()
from public, anon, authenticated;
grant execute on function public.os_dispatch_sweep() to service_role;

revoke all on function
  public.os_dispatch_staff(), public.os_dispatch_viewer(), public.os_accounts_staff(), public.os_order_money_viewer(uuid),
  public.os_order_pretax(uuid), public.os_order_storage(uuid), public.os_order_due(uuid), public.os_dispatch_gate(uuid),
  public.os_order_mark_ready(uuid, text), public.os_packing_spec_save(uuid, jsonb, text), public.os_order_pack(uuid),
  public.os_box_save(uuid, uuid, text, numeric, numeric, numeric, numeric, boolean),
  public.os_invoice_draft(uuid), public.os_invoice_save(uuid, text, text, text, text, text, text), public.os_invoice_issue(uuid),
  public.os_invoice_refs(uuid, text, text), public.os_invoice_cancel(uuid, text), public.os_storage_waive(uuid, numeric, text),
  public.os_dispatch_release(uuid, text),
  public.os_shipment_book(uuid, text, text, text, text, text, text, numeric, boolean), public.os_box_scan(uuid, text),
  public.os_shipment_loaded(uuid), public.os_shipment_delivered(uuid, text, text), public.os_shipment_cancel(uuid)
from public, anon;
grant execute on function
  public.os_dispatch_staff(), public.os_dispatch_viewer(), public.os_accounts_staff(), public.os_order_money_viewer(uuid),
  public.os_order_pretax(uuid), public.os_order_storage(uuid), public.os_order_due(uuid), public.os_dispatch_gate(uuid),
  public.os_pin_state(text),
  public.os_order_mark_ready(uuid, text), public.os_packing_spec_save(uuid, jsonb, text), public.os_order_pack(uuid),
  public.os_box_save(uuid, uuid, text, numeric, numeric, numeric, numeric, boolean),
  public.os_invoice_draft(uuid), public.os_invoice_save(uuid, text, text, text, text, text, text), public.os_invoice_issue(uuid),
  public.os_invoice_refs(uuid, text, text), public.os_invoice_cancel(uuid, text), public.os_storage_waive(uuid, numeric, text),
  public.os_dispatch_release(uuid, text),
  public.os_shipment_book(uuid, text, text, text, text, text, text, numeric, boolean), public.os_box_scan(uuid, text),
  public.os_shipment_loaded(uuid), public.os_shipment_delivered(uuid, text, text), public.os_shipment_cancel(uuid)
to authenticated;

revoke all on public.dispatch_order_list, public.order_box_list, public.packing_spec_list, public.invoice_list, public.invoice_line_list,
  public.shipment_list from public, anon;
grant select on public.dispatch_order_list, public.order_box_list, public.packing_spec_list, public.invoice_list, public.invoice_line_list,
  public.shipment_list to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270101100000', 'phase5a_dispatch');

-- ═════ 20270102100000_phase5b_install_handover.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270102100000') then raise exception 'Step already run: 20270102100000_phase5b_install_handover.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 5b: installation teams and calendar, site checks, installer job page (staff in the app, contractors by secret link),
-- sign-off with signature and photos; the customer link (order tracking before delivery, handover after it: a warranty card
-- per piece, care guides, invoices, feedback and a 24-hour damage report).
-- Additive only. SalaryBox tables are not touched.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, alerts, event kinds, file types
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('install.jobs_per_team_day', '2', 'Most installation jobs one team takes on one day'),
  ('install.checklist', '["Pieces unpacked and checked for damage", "Placed as agreed with the customer", "Levelled and fixed firmly", "Cushions and covers fitted", "Customer shown how to use and care for it", "Packing waste taken away"]',
   'Checklist the installer ticks before the customer signs'),
  ('handover.damage_hours', '24', 'Hours after delivery during which the customer can report transit damage on their link'),
  ('handover.review_urls', '{}', 'Google review link per brand code, e.g. {"MS": "https://g.page/r/..."}; shown after a good rating')
on conflict (key) do nothing;

insert into public.attachment_entity_types (entity_type, module_code, table_name) values
  ('installation', 'installation', null),
  ('customer_report', 'installation', null)
on conflict (entity_type) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('install.to_plan', 'installation', 'Installation to plan', 'An order needing installation is ready: give it a team and a date', false, 160),
  ('install.assigned', 'installation', 'Installation job for you', 'Your team has an installation job on a date', false, 161),
  ('install.planned', 'sales.orders', 'Installation date set', 'Your customer''s installation has a team and a date', false, 162),
  ('install.site_check_failed', 'installation', 'Site not ready', 'A site check found the site not ready (e.g. ceiling not strong enough for a swing)', false, 163),
  ('install.issue', 'installation', 'Problem at installation', 'An installer reported a problem at site', true, 164),
  ('install.done', 'sales.orders', 'Installed', 'An installation was finished and signed by the customer', false, 165),
  ('install.overdue', 'installation', 'Installation not finished', 'A planned installation date has passed without sign-off', false, 166),
  ('order.damage_reported', 'sales.orders', 'Damage reported by customer', 'The customer reported damage on their link after delivery', true, 167),
  ('order.feedback_low', 'sales.orders', 'Low customer rating', 'The customer gave a rating of 3 or less', false, 168)
on conflict (key) do nothing;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('install.to_plan', 'role', 'logistics_manager', '{in_app,push}'),
  ('install.to_plan', 'role', 'install_lead', '{in_app}'),
  ('install.assigned', 'owner', null, '{in_app,push}'),
  ('install.planned', 'owner', null, '{in_app}'),
  ('install.site_check_failed', 'owner', null, '{in_app,push}'),
  ('install.site_check_failed', 'role', 'logistics_manager', '{in_app}'),
  ('install.issue', 'owner', null, '{in_app,push}'),
  ('install.issue', 'role', 'logistics_manager', '{in_app,push}'),
  ('install.issue', 'role', 'om', '{in_app}'),
  ('install.done', 'owner', null, '{in_app,push}'),
  ('install.overdue', 'role', 'logistics_manager', '{in_app,push}'),
  ('order.damage_reported', 'owner', null, '{in_app,push}'),
  ('order.damage_reported', 'role', 'om', '{in_app,push}'),
  ('order.damage_reported', 'role', 'logistics_manager', '{in_app,push}'),
  ('order.feedback_low', 'owner', null, '{in_app,push}'),
  ('order.feedback_low', 'role', 'om', '{in_app,push}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

alter table public.order_events drop constraint if exists order_events_kind_check;
alter table public.order_events add constraint order_events_kind_check check (kind in
  ('booked', 'payment', 'payment_verified', 'payment_rejected', 'po_submitted', 'po_verified', 'po_rejected', 'materials_saved',
   'materials_approved', 'materials_reopened', 'site_saved', 'ready', 'released', 'override', 'cancelled', 'note', 'imported',
   'tasks_created', 'task_done', 'task_skipped', 'design_assigned', 'design_output', 'design_approved', 'design_declined',
   'design_frozen', 'design_reopened', 'change_requested', 'change_decided', 'bom_drafted', 'bom_checked', 'bom_locked',
   'bom_reopened', 'materials_reserved', 'materials_ready', 'materials_issued', 'jobwork_sent', 'jobwork_back', 'rework', 'scrap',
   'promise', 'delay', 'priority',
   'packed', 'invoice', 'storage_waiver', 'dispatch_release', 'shipment', 'dispatched', 'delivered',
   'install', 'installed', 'customer_link', 'customer_report'));

alter table public.orders add column if not exists installed_at timestamptz;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Our own installation teams and contractor teams (a contractor team works from a secret job link, no login).
create table if not exists public.install_teams (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  kind text not null default 'own' check (kind in ('own', 'contractor')),
  lead_id uuid references public.profiles(id) on delete set null,
  member_ids uuid[] not null default '{}',
  contractor_id uuid references public.contacts(id) on delete set null,
  phone text,
  area text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

-- One installation job per order (a cancelled one can be followed by a new one).
create table if not exists public.installations (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  status text not null default 'to_plan' check (status in ('to_plan', 'planned', 'on_site', 'done', 'cancelled')),
  site_check text not null default 'not_needed' check (site_check in ('not_needed', 'needed', 'ok', 'failed')),
  site_check_note text,
  site_check_by uuid references public.profiles(id) on delete set null,
  site_check_at timestamptz,
  team_id uuid references public.install_teams(id) on delete set null,
  scheduled_on date,
  slot text check (slot in ('morning', 'afternoon', 'full_day')),
  plan_note text,
  planned_by uuid references public.profiles(id) on delete set null,
  planned_at timestamptz,
  customer_told_at timestamptz,
  arrived_at timestamptz,
  arrived_lat numeric(9,6),
  arrived_lng numeric(9,6),
  checklist jsonb not null default '[]',
  done_at timestamptz,
  signed_by_name text,
  photo_consent boolean,
  done_note text,
  done_by_name text,
  overdue_flagged_at timestamptz,
  cancel_reason text,
  created_at timestamptz not null default now()
);
create unique index if not exists installations_one_live on public.installations (order_id) where status <> 'cancelled';
create index if not exists installations_day on public.installations (scheduled_on, team_id);

-- Secret links with no login: the customer's order link, and a contractor's job link. Only a hash of the token is kept.
create table if not exists public.public_links (
  id uuid primary key default gen_random_uuid(),
  token_hash text not null unique,
  kind text not null check (kind in ('customer', 'install_job')),
  ref_id uuid not null,
  created_by uuid,
  created_at timestamptz not null default now(),
  closed_at timestamptz,
  last_seen_at timestamptz,
  seen_count int not null default 0
);
create index if not exists public_links_ref on public.public_links (kind, ref_id);

-- What customers and installers report: feedback (rating), transit damage, a problem at installation.
create table if not exists public.customer_reports (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  installation_id uuid references public.installations(id) on delete set null,
  kind text not null check (kind in ('feedback', 'damage', 'install_issue')),
  rating smallint check (rating between 1 and 5),
  body text,
  source text not null default 'customer' check (source in ('customer', 'installer', 'staff')),
  reporter_name text,
  status text not null default 'open' check (status in ('open', 'handled')),
  handled_by uuid references public.profiles(id) on delete set null,
  handled_at timestamptz,
  handled_note text,
  created_at timestamptz not null default now()
);
create index if not exists customer_reports_order on public.customer_reports (order_id, kind);

-- Warranty in months per part of a piece. The most specific rule wins: a material maker, then the series, then the brand.
create table if not exists public.warranty_rules (
  id uuid primary key default gen_random_uuid(),
  component text not null check (component in ('frame', 'fabric', 'weave', 'wood', 'stone_glass')),
  brand_id uuid references public.brands(id) on delete cascade,
  series_id uuid references public.brand_series(id) on delete cascade,
  maker_match text,                    -- matched against the material's maker or name, e.g. Agora, Rehau
  months int not null check (months between 0 and 240),
  note text,
  sort int not null default 100
);

-- Care guide per material family, printed on the customer's handover page for the materials on their order.
create table if not exists public.care_guides (
  family_code text primary key,        -- fabric, wicker_rope, powder_coat, wood, stone, glass
  title text not null,
  tips text[] not null default '{}',
  sort int not null default 100
);

alter table public.install_teams enable row level security;
alter table public.installations enable row level security;
alter table public.public_links enable row level security;
alter table public.customer_reports enable row level security;
alter table public.warranty_rules enable row level security;
alter table public.care_guides enable row level security;
revoke all on public.install_teams, public.installations, public.public_links, public.customer_reports,
  public.warranty_rules, public.care_guides from anon, authenticated;

-- Starting rules from the quotation terms (Suave/Premium 5 years, Metro/Project 2, Liso Urbano 1; Agora fabric 5;
-- Rehau weave 3, other weaves 1). Editable later; the user confirms the Urban Jula tiers.
insert into public.warranty_rules (component, brand_id, series_id, maker_match, months, note, sort)
select r.component, b.id, s.id, r.maker, r.months, r.note, r.sort
from (values
  ('frame', 'MS', 'PREM', null, 60, 'Premium (Suave) frame', 10),
  ('frame', 'MS', 'PROJ', null, 24, 'Project Series (Metro) frame', 10),
  ('frame', 'UJ', 'MS', null, 60, 'Urban Jula, Minimal Stroke tier frame', 10),
  ('frame', 'UJ', 'LU', null, 12, 'Urban Jula, Liso Urbano tier frame', 10),
  ('frame', 'LU', 'LU', null, 12, 'Liso Urbano frame', 10),
  ('frame', 'MS', null, null, 24, 'Minimal Stroke frame', 20),
  ('frame', 'LU', null, null, 12, 'Liso Urbano frame', 20),
  ('frame', 'UJ', null, null, 12, 'Urban Jula frame', 20),
  ('frame', null, null, null, 12, 'Frame', 90),
  ('fabric', null, null, 'Agora', 60, 'Agora fabric (Spain)', 10),
  ('fabric', null, null, null, 12, 'Fabric, as per the maker', 90),
  ('weave', null, null, 'Rehau', 36, 'Rehau wicker (Germany)', 10),
  ('weave', null, null, null, 12, 'Wicker or rope', 90),
  ('wood', null, null, null, 12, 'Wood', 90),
  ('stone_glass', null, null, null, 12, 'Stone or glass top', 90)
) as r(component, brand, series, maker, months, note, sort)
left join public.brands b on b.code = r.brand
left join public.brand_series s on s.brand_id = b.id and s.code = r.series
where not exists (select 1 from public.warranty_rules w where w.note = r.note and w.component = r.component);

insert into public.care_guides (family_code, title, tips, sort) values
  ('powder_coat', 'Frame (powder coated)', array[
    'Wipe with a soft damp cloth and mild soap; dry it afterwards.',
    'Do not use abrasive pads, thinner or strong cleaners.',
    'Near the sea, rinse with fresh water once a month to keep salt off.',
    'Touch up any deep scratch early; ask us for the matching shade.'], 10),
  ('fabric', 'Outdoor fabric and cushions', array[
    'Brush off dust and leaves; clean spills at once with a damp cloth.',
    'For stains, mild soap in lukewarm water; rinse well and air dry.',
    'Stand cushions on their edge after rain so they drain and dry quickly.',
    'Store cushions in a dry place or under a cover during the monsoon.'], 20),
  ('wicker_rope', 'Wicker and rope weave', array[
    'Vacuum or brush the weave gently; wash with mild soap and water.',
    'Do not pull loose ends; call us and we will fix them.',
    'Avoid sharp objects and heavy point loads on the weave.',
    'A cover in heavy rain and strong sun keeps the colour longer.'], 30),
  ('wood', 'Wood', array[
    'Dust with a dry cloth; wipe spills straight away.',
    'Keep out of standing water; use coasters and mats for hot or wet things.',
    'Re-oil or re-polish once a year to keep the finish.'], 40),
  ('stone', 'Stone top', array[
    'Wipe with a damp cloth; use pH-neutral cleaners only.',
    'Wipe acidic spills (lemon, wine, vinegar) at once.',
    'Do not drop heavy objects on the edges.'], 50),
  ('glass', 'Glass top', array[
    'Clean with glass cleaner and a soft cloth.',
    'Do not place very hot items directly on the glass.',
    'Lift, do not slide, heavy objects across it.'], 60)
on conflict (family_code) do nothing;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Helpers: who plans, who is on a job, warranty months
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Plans installations: Logistics Manager, Installation Team Lead, the top executives.
create or replace function public.os_install_planner()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or coalesce(public.os_has_permission('installation', 'approve'), false)
    or coalesce(public.os_my_role_code() in ('install_lead', 'logistics_manager'), false));
$$;

-- On the team doing this job (lead or member).
create or replace function public.os_install_member(p_team uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and exists (select 1 from public.install_teams t
    where t.id = p_team and (t.lead_id = auth.uid() or auth.uid() = any (t.member_ids)));
$$;

create or replace function public.os_warranty_months(p_component text, p_brand uuid, p_series uuid, p_maker text, p_name text)
returns int language sql stable security definer set search_path = public as $$
  select w.months from public.warranty_rules w
  where w.component = p_component
    and (w.brand_id is null or w.brand_id = p_brand) and (w.series_id is null or w.series_id = p_series)
    and (w.maker_match is null or coalesce(p_maker, '') ilike '%' || w.maker_match || '%' or coalesce(p_name, '') ilike '%' || w.maker_match || '%')
  order by (w.maker_match is not null) desc, (w.series_id is not null) desc, (w.brand_id is not null) desc, w.sort
  limit 1;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Installation jobs: made when an order needing installation is ready; site check; plan; cancel
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_install_ensure(p_order uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  v_id uuid;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null or o.installation_needed is not true or o.status not in ('ready', 'dispatched', 'delivered') then return null; end if;
  select id into v_id from public.installations where order_id = o.id and status <> 'cancelled';
  if v_id is not null then return v_id; end if;
  insert into public.installations (order_id, site_check, checklist)
  values (o.id, case when o.swing_hanging = 'ceiling' then 'needed' else 'not_needed' end,
          coalesce((select jsonb_agg(jsonb_build_object('item', x, 'done', false))
                    from jsonb_array_elements_text((select value from public.os_settings where key = 'install.checklist')) x), '[]'))
  returning id into v_id;
  perform public.os_order_event(o.id, 'install', case when o.swing_hanging = 'ceiling'
    then 'Installation to plan; the ceiling needs a site check first' else 'Installation to plan' end);
  perform public.os_notify('install.to_plan', 'Installation to plan · ' || coalesce(o.number, 'order'),
    coalesce(o.site_city, '') || case when o.swing_hanging = 'ceiling' then ' · ceiling swing: check the site first' else '' end,
    '/dispatch/install/' || v_id, null, 'installation', v_id);
  return v_id;
end;
$$;

create or replace function public.os_orders_install_trigger()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'cancelled' then
    update public.installations set status = 'cancelled', cancel_reason = 'Order cancelled'
    where order_id = new.id and status in ('to_plan', 'planned');
  elsif new.status in ('ready', 'dispatched', 'delivered') and new.installation_needed is true then
    perform public.os_install_ensure(new.id);
  end if;
  return new;
end;
$$;
drop trigger if exists orders_install on public.orders;
create trigger orders_install after update of status, installation_needed on public.orders
  for each row execute function public.os_orders_install_trigger();

create or replace function public.os_install_team_save(p_id uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := p_id;
  v_name text := nullif(trim(p->>'name'), '');
  v_kind text := coalesce(nullif(p->>'kind', ''), 'own');
  v_members uuid[] := coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(coalesce(p->'member_ids', '[]')) x), '{}');
begin
  if not public.os_install_planner() then raise exception 'Only logistics can edit installation teams' using errcode = '42501'; end if;
  if v_name is null then raise exception 'Give the team a name'; end if;
  if v_kind not in ('own', 'contractor') then raise exception 'Unknown team kind'; end if;
  if v_kind = 'contractor' and nullif(p->>'phone', '') is null then raise exception 'Add the contractor''s phone, for the job link'; end if;
  if v_id is null then
    insert into public.install_teams (name, kind, lead_id, member_ids, contractor_id, phone, area, is_active, updated_by)
    values (v_name, v_kind, nullif(p->>'lead_id', '')::uuid, v_members, nullif(p->>'contractor_id', '')::uuid,
            nullif(trim(p->>'phone'), ''), nullif(trim(p->>'area'), ''), coalesce((p->>'is_active')::boolean, true), auth.uid())
    returning id into v_id;
  else
    update public.install_teams set name = v_name, kind = v_kind, lead_id = nullif(p->>'lead_id', '')::uuid, member_ids = v_members,
      contractor_id = nullif(p->>'contractor_id', '')::uuid, phone = nullif(trim(p->>'phone'), ''), area = nullif(trim(p->>'area'), ''),
      is_active = coalesce((p->>'is_active')::boolean, true), updated_at = now(), updated_by = auth.uid()
    where id = v_id;
    if not found then raise exception 'Team not found'; end if;
  end if;
  return v_id;
end;
$$;

-- Site check before planning (ceiling swings): ok, or not ready with what needs doing.
create or replace function public.os_install_site_check(p_inst uuid, p_ok boolean, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare
  i public.installations;
  o public.orders;
begin
  select * into i from public.installations where id = p_inst for update;
  if i.id is null then raise exception 'Installation not found'; end if;
  if not (public.os_install_planner() or public.os_install_member(i.team_id)) then
    raise exception 'Only the installation team or logistics can record a site check' using errcode = '42501';
  end if;
  if i.status not in ('to_plan', 'planned') then raise exception 'This job is past planning'; end if;
  if not p_ok and nullif(trim(p_note), '') is null then raise exception 'Say what is not ready at the site'; end if;
  select * into o from public.orders where id = i.order_id;
  update public.installations set site_check = case when p_ok then 'ok' else 'failed' end, site_check_note = nullif(trim(p_note), ''),
    site_check_by = auth.uid(), site_check_at = now(),
    status = case when p_ok then status else 'to_plan' end,
    scheduled_on = case when p_ok then scheduled_on end, slot = case when p_ok then slot end, team_id = case when p_ok then team_id end
  where id = i.id;
  perform public.os_order_event(o.id, 'install', case when p_ok then 'Site checked: ready' else 'Site not ready: ' || trim(p_note) end);
  if not p_ok then
    perform public.os_notify('install.site_check_failed', 'Site not ready · ' || coalesce(o.number, 'order'), trim(p_note),
      '/orders/' || o.id, o.salesperson_id, 'installation', i.id);
  end if;
end;
$$;

create or replace function public.os_install_plan(p_inst uuid, p_team uuid, p_date date, p_slot text, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare
  i public.installations;
  o public.orders;
  t public.install_teams;
  v_n int;
  v_max int := public.os_setting_num('install.jobs_per_team_day', 2)::int;
  v_when text;
  m uuid;
begin
  if not public.os_install_planner() then raise exception 'Only logistics can plan installations' using errcode = '42501'; end if;
  select * into i from public.installations where id = p_inst for update;
  if i.id is null then raise exception 'Installation not found'; end if;
  if i.status not in ('to_plan', 'planned') then raise exception 'This job is already under way or closed'; end if;
  if i.site_check in ('needed', 'failed') then raise exception 'Check the site first: the ceiling must be confirmed before a date is given'; end if;
  select * into t from public.install_teams where id = p_team;
  if t.id is null or not t.is_active then raise exception 'Pick an active team'; end if;
  if p_date is null or p_date < public.os_today() then raise exception 'Pick a date from today on'; end if;
  if coalesce(p_slot, '') not in ('morning', 'afternoon', 'full_day') then raise exception 'Pick morning, afternoon or full day'; end if;
  select count(*) into v_n from public.installations
  where team_id = t.id and scheduled_on = p_date and status in ('planned', 'on_site') and id <> i.id;
  if v_n >= v_max then
    raise exception '% already has % job(s) on %', t.name, v_n, to_char(p_date, 'DD Mon');
  end if;
  select * into o from public.orders where id = i.order_id;
  update public.installations set status = 'planned', team_id = t.id, scheduled_on = p_date, slot = p_slot,
    plan_note = nullif(trim(p_note), ''), planned_by = auth.uid(), planned_at = now(), customer_told_at = null, overdue_flagged_at = null
  where id = i.id;
  v_when := to_char(p_date, 'Dy DD Mon') || ', ' || replace(p_slot, '_', ' ');
  perform public.os_order_event(o.id, 'install', 'Installation planned: ' || v_when || ' · ' || t.name);
  foreach m in array (t.member_ids || case when t.lead_id is null then '{}'::uuid[] else array[t.lead_id] end) loop
    perform public.os_notify('install.assigned', 'Installation · ' || v_when,
      coalesce(o.number, '') || ' · ' || coalesce(o.site_city, ''), '/dispatch/install/' || i.id, m, 'installation', i.id);
  end loop;
  perform public.os_notify('install.planned', 'Installation date · ' || coalesce(o.number, 'order'), v_when || ' · ' || t.name,
    '/orders/' || o.id, o.salesperson_id, 'installation', i.id);
end;
$$;

create or replace function public.os_install_told(p_inst uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_install_planner() then raise exception 'Only logistics can do this' using errcode = '42501'; end if;
  update public.installations set customer_told_at = now() where id = p_inst and status = 'planned';
  if not found then raise exception 'Plan the job first'; end if;
end;
$$;

create or replace function public.os_install_cancel(p_inst uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare
  i public.installations;
begin
  if not public.os_install_planner() then raise exception 'Only logistics can cancel installations' using errcode = '42501'; end if;
  if nullif(trim(p_reason), '') is null then raise exception 'Say why'; end if;
  update public.installations set status = 'cancelled', cancel_reason = trim(p_reason)
  where id = p_inst and status in ('to_plan', 'planned', 'on_site') returning * into i;
  if i.id is null then raise exception 'Only an open job can be cancelled'; end if;
  update public.public_links set closed_at = now() where kind = 'install_job' and ref_id = i.id and closed_at is null;
  perform public.os_order_event(i.order_id, 'install', 'Installation cancelled: ' || trim(p_reason));
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. At site: arrive, tick the checklist, report a problem, finish with signature and photos.
--    One core, used by staff in the app and by contractors through their job link.
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_install_do(p_inst uuid, p_action text, p jsonb, p_actor text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  i public.installations;
  o public.orders;
  v_id uuid;
  v_list jsonb;
begin
  select * into i from public.installations where id = p_inst for update;
  if i.id is null then raise exception 'Installation not found'; end if;
  if i.status in ('done', 'cancelled') then raise exception 'This job is closed'; end if;
  select * into o from public.orders where id = i.order_id;
  p := coalesce(p, '{}');

  if p_action = 'arrive' then
    if i.status = 'to_plan' then raise exception 'This job has no date yet'; end if;
    update public.installations set status = 'on_site', arrived_at = coalesce(arrived_at, now()),
      arrived_lat = coalesce(arrived_lat, case when p->>'lat' ~ '^-?[0-9]+(\.[0-9]+)?$' then (p->>'lat')::numeric end),
      arrived_lng = coalesce(arrived_lng, case when p->>'lng' ~ '^-?[0-9]+(\.[0-9]+)?$' then (p->>'lng')::numeric end)
    where id = i.id;
    if i.arrived_at is null then perform public.os_order_event(o.id, 'install', 'Installers at site · ' || coalesce(p_actor, '')); end if;

  elsif p_action = 'checklist' then
    if jsonb_typeof(p->'checklist') <> 'array' then raise exception 'Unknown checklist'; end if;
    select coalesce(jsonb_agg(jsonb_build_object('item', e->>'item', 'done',
             coalesce((select (x->>'done')::boolean from jsonb_array_elements(p->'checklist') x where x->>'item' = e->>'item' limit 1), false))
             order by n), '[]')
      into v_list from jsonb_array_elements(i.checklist) with ordinality as t(e, n);
    update public.installations set checklist = v_list where id = i.id;

  elsif p_action = 'issue' then
    if nullif(trim(p->>'note'), '') is null then raise exception 'Write what the problem is'; end if;
    insert into public.customer_reports (order_id, installation_id, kind, body, source, reporter_name)
    values (o.id, i.id, 'install_issue', trim(p->>'note'), 'installer', p_actor) returning id into v_id;
    perform public.os_order_event(o.id, 'customer_report', 'Problem at installation: ' || trim(p->>'note'));
    perform public.os_notify('install.issue', 'Problem at installation · ' || coalesce(o.number, 'order'), trim(p->>'note'),
      '/dispatch/reports', o.salesperson_id, 'installation', i.id);
    return jsonb_build_object('ok', true, 'report_id', v_id);

  elsif p_action = 'done' then
    if i.status <> 'on_site' then raise exception 'Mark that you are at the site first'; end if;
    if exists (select 1 from jsonb_array_elements(i.checklist) e where not coalesce((e->>'done')::boolean, false)) then
      raise exception 'Tick every item on the checklist first';
    end if;
    if nullif(trim(p->>'signed_by'), '') is null then raise exception 'Write the name of the person who signs'; end if;
    if not exists (select 1 from public.attachments where entity_type = 'installation' and entity_id = i.id and status = 'ready'
                   and label = 'Customer signature') then
      raise exception 'Get the customer''s signature first';
    end if;
    if not exists (select 1 from public.attachments where entity_type = 'installation' and entity_id = i.id and status = 'ready'
                   and label = 'After photo') then
      raise exception 'Add at least one photo of the installed pieces';
    end if;
    update public.installations set status = 'done', done_at = now(), signed_by_name = trim(p->>'signed_by'),
      photo_consent = coalesce((p->>'photo_consent')::boolean, false), done_note = nullif(trim(p->>'note'), ''), done_by_name = p_actor
    where id = i.id;
    update public.orders set installed_at = now(), updated_at = now() where id = o.id;
    update public.public_links set closed_at = now() where kind = 'install_job' and ref_id = i.id and closed_at is null;
    perform public.os_order_event(o.id, 'installed', 'Installed and signed by ' || trim(p->>'signed_by'));
    perform public.os_notify('install.done', 'Installed · ' || coalesce(o.number, 'order'),
      'Signed by ' || trim(p->>'signed_by') || '. Share the customer link for the warranty card.', '/orders/' || o.id,
      o.salesperson_id, 'installation', i.id);
  else
    raise exception 'Unknown action';
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.os_install_act(p_inst uuid, p_action text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_team uuid;
begin
  select team_id into v_team from public.installations where id = p_inst;
  if not (public.os_install_planner() or public.os_install_member(v_team)) then
    raise exception 'Only the installation team or logistics can do this' using errcode = '42501';
  end if;
  return public.os_install_do(p_inst, p_action, p, (select full_name from public.profiles where id = auth.uid()));
end;
$$;

create or replace function public.os_customer_report_handle(p_id uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare
  r public.customer_reports;
begin
  select * into r from public.customer_reports where id = p_id for update;
  if r.id is null then raise exception 'Report not found'; end if;
  if not (public.os_dispatch_staff() or public.os_install_planner() or coalesce(public.os_my_role_code() = 'om', false)
          or public.os_order_money_viewer(r.order_id)) then
    raise exception 'You cannot close this report' using errcode = '42501';
  end if;
  if nullif(trim(p_note), '') is null then raise exception 'Write what was done'; end if;
  update public.customer_reports set status = 'handled', handled_by = auth.uid(), handled_at = now(), handled_note = trim(p_note)
  where id = r.id;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Warranty card and care guides for an order
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_order_warranty(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  o public.orders;
  v_start date;
  l record;
  s record;
  m record;
  v_pieces jsonb := '[]';
  v_parts jsonb;
  v_frame text;
  v_months int;
  v_coat text;
  v_fams text[] := array['powder_coat'];
  v_sets int;
  v_any boolean := false;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then return null; end if;
  v_start := (case when o.installation_needed then coalesce(o.installed_at, o.delivered_at) else o.delivered_at end at time zone 'Asia/Kolkata')::date;
  for l in select ol.id, ol.sort, ol.qty, ol.quote_line_id, coalesce(p.name, ol.description) as name,
                  coalesce(ol.brand_id, p.brand_id) as brand_id, p.series_id, bs.default_frame_material as frame
           from public.order_lines ol left join public.products p on p.id = ol.product_id
           left join public.brand_series bs on bs.id = p.series_id
           where ol.order_id = p_order and ol.line_kind = 'product' order by ol.sort loop
    select count(*) into v_sets from public.quote_line_material_sets where line_id = l.quote_line_id;
    for s in select ms.id, ms.qty, row_number() over (order by ms.sort, ms.created_at) as n
             from public.quote_line_material_sets ms where ms.line_id = l.quote_line_id
             union all select null::uuid, l.qty, 1 where v_sets = 0 loop
      v_coat := (select fo.name from public.quote_material_choices c join public.finish_options fo on fo.id = c.finish_option_id
                 where c.set_id = s.id and fo.family_code = 'powder_coat' limit 1);
      v_frame := coalesce(l.frame, 'Frame') || coalesce(' · powder coat ' || v_coat, '');
      v_months := coalesce(public.os_warranty_months('frame', l.brand_id, l.series_id, null, null), 12);
      v_parts := jsonb_build_array(jsonb_build_object('part', 'Frame', 'material', v_frame, 'months', v_months,
        'until', case when v_start is not null then (v_start + make_interval(months => v_months))::date end));
      for m in select distinct on (comp, fo.name) fo.name, fo.maker, fo.code, fo.family_code,
                      case fo.family_code when 'fabric' then 'fabric' when 'wicker_rope' then 'weave' when 'wood_type' then 'wood'
                                          when 'stone' then 'stone_glass' when 'glass' then 'stone_glass' end as comp
               from public.quote_material_choices c join public.finish_options fo on fo.id = c.finish_option_id
               where c.set_id = s.id and fo.family_code in ('fabric', 'wicker_rope', 'wood_type', 'stone', 'glass')
               order by comp, fo.name loop
        v_any := true;
        v_fams := v_fams || case m.family_code when 'wood_type' then 'wood' else m.family_code end;
        v_months := coalesce(public.os_warranty_months(m.comp, l.brand_id, l.series_id, m.maker, m.name), 12);
        v_parts := v_parts || jsonb_build_object(
          'part', case m.comp when 'fabric' then 'Fabric' when 'weave' then 'Weave' when 'wood' then 'Wood' else 'Top' end,
          'material', trim(coalesce(m.maker || ' ', '') || m.name || coalesce(' (' || m.code || ')', '')), 'months', v_months,
          'until', case when v_start is not null then (v_start + make_interval(months => v_months))::date end);
      end loop;
      v_pieces := v_pieces || jsonb_build_object('line_id', l.id, 'name', l.name, 'qty', s.qty,
        'set_no', case when v_sets > 1 then s.n end, 'sets', v_sets, 'parts', v_parts);
    end loop;
  end loop;
  if not v_any then v_fams := v_fams || array['fabric', 'wicker_rope']; end if;
  return jsonb_build_object('starts_on', v_start, 'pieces', v_pieces,
    'care', coalesce((select jsonb_agg(jsonb_build_object('title', g.title, 'tips', to_jsonb(g.tips)) order by g.sort)
                      from public.care_guides g where g.family_code = any (v_fams)), '[]'));
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Secret links: the customer's order link and a contractor's job link
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_link_create(p_kind text, p_ref uuid)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare
  v_token text;
  v_status text;
begin
  if p_kind = 'customer' then
    select status into v_status from public.orders where id = p_ref;
    if v_status is null then raise exception 'Order not found'; end if;
    if v_status = 'cancelled' then raise exception 'This order is cancelled'; end if;
    if not (public.os_order_money_viewer(p_ref) or public.os_dispatch_staff() or public.os_install_planner()) then
      raise exception 'You cannot share this order' using errcode = '42501';
    end if;
  elsif p_kind = 'install_job' then
    if not public.os_install_planner() then raise exception 'Only logistics can share job links' using errcode = '42501'; end if;
    select status into v_status from public.installations where id = p_ref;
    if v_status is null then raise exception 'Installation not found'; end if;
    if v_status not in ('planned', 'on_site') then raise exception 'Plan the job before sharing it'; end if;
  else
    raise exception 'Unknown link';
  end if;
  update public.public_links set closed_at = now() where kind = p_kind and ref_id = p_ref and closed_at is null;
  v_token := encode(gen_random_bytes(24), 'hex');
  insert into public.public_links (token_hash, kind, ref_id, created_by)
  values (encode(digest(v_token, 'sha256'), 'hex'), p_kind, p_ref, auth.uid());
  if p_kind = 'customer' then perform public.os_order_event(p_ref, 'customer_link', 'Customer link made'); end if;
  return v_token;
end;
$$;

-- Service only: an open link by its token.
create or replace function public.os_link_find(p_token text)
returns public.public_links language plpgsql security definer set search_path = public, extensions as $$
declare
  k public.public_links;
  v_status text;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{48}$' then return null; end if;
  select * into k from public.public_links where token_hash = encode(digest(p_token, 'sha256'), 'hex');
  if not found or k.closed_at is not null then return null; end if;
  if k.kind = 'customer' then
    select status into v_status from public.orders where id = k.ref_id;
    if v_status is null or v_status = 'cancelled' then update public.public_links set closed_at = now() where id = k.id; return null; end if;
  else
    select status into v_status from public.installations where id = k.ref_id;
    if v_status is null or v_status in ('done', 'cancelled') then update public.public_links set closed_at = now() where id = k.id; return null; end if;
  end if;
  return k;
end;
$$;

-- What the customer sees: progress, vehicle, installation date, balance and how to pay; after delivery the
-- warranty card, care guides and invoices. No costs, no staff-only notes.
create or replace function public.os_customer_view(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  o public.orders;
  v_brand public.brands;
  v_co jsonb := coalesce((select value from public.os_settings where key = 'company.profile'), '{}');
  v_due jsonb;
  v_inst record;
  v_hours int := public.os_setting_num('handover.damage_hours', 24)::int;
  v_fb public.customer_reports;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then return null; end if;
  select * into v_brand from public.brands where id = o.brand_id;
  v_due := public.os_order_due(o.id);
  select i.status, i.scheduled_on, i.slot, i.site_check, i.done_at, i.signed_by_name, t.name as team_name into v_inst
  from public.installations i left join public.install_teams t on t.id = i.team_id
  where i.order_id = o.id and i.status <> 'cancelled' limit 1;
  select * into v_fb from public.customer_reports where order_id = o.id and kind = 'feedback' order by created_at desc limit 1;
  return jsonb_build_object(
    'order', jsonb_build_object('number', o.number, 'status', o.status, 'order_date', o.order_date, 'promised_date', o.promised_date,
      'customer', (select name from public.contacts where id = o.contact_id), 'city', o.site_city,
      'installation_needed', coalesce(o.installation_needed, false)),
    'brand', jsonb_build_object('code', v_brand.code, 'name', v_brand.name, 'tagline', v_brand.tagline, 'instagram', v_brand.instagram,
      'website', v_brand.website),
    'salesperson', (select jsonb_build_object('name', p.full_name, 'phone', p.phone_number) from public.profiles p where p.id = o.salesperson_id),
    'company', jsonb_build_object('name', v_co->>'legal_name', 'phone', v_co->>'phone', 'email', v_co->>'email', 'address', v_co->>'address'),
    'stages', jsonb_build_array(
      jsonb_build_object('key', 'booked', 'label', 'Order confirmed', 'at', o.created_at, 'done', true),
      jsonb_build_object('key', 'making', 'label', 'Being made', 'at', o.released_at,
        'done', o.status in ('in_design', 'in_production', 'ready', 'dispatched', 'delivered', 'closed')),
      jsonb_build_object('key', 'ready', 'label', 'Ready at the factory', 'at', o.ready_at, 'done', o.ready_at is not null),
      jsonb_build_object('key', 'dispatched', 'label', 'On the way', 'at', o.dispatched_at, 'done', o.dispatched_at is not null),
      jsonb_build_object('key', 'delivered', 'label', 'Delivered', 'at', o.delivered_at, 'done', o.delivered_at is not null))
      || case when coalesce(o.installation_needed, false) then jsonb_build_array(jsonb_build_object('key', 'installed', 'label', 'Installed',
           'at', o.installed_at, 'done', o.installed_at is not null)) else '[]'::jsonb end,
    'items', coalesce((select jsonb_agg(jsonb_build_object('name', coalesce(p.name, l.description), 'qty', l.qty) order by l.sort)
                       from public.order_lines l left join public.products p on p.id = l.product_id
                       where l.order_id = o.id and l.line_kind = 'product'), '[]'),
    'shipments', coalesce((select jsonb_agg(jsonb_build_object('mode', s.mode, 'carrier', s.carrier, 'ref', s.ref, 'vehicle', s.vehicle,
                       'driver_name', s.driver_name, 'driver_phone', s.driver_phone, 'status', s.status, 'loaded_at', s.loaded_at,
                       'delivered_at', s.delivered_at, 'received_by', s.received_by_name) order by s.booked_at)
                       from public.shipments s where s.order_id = o.id and s.status <> 'cancelled'), '[]'),
    'installation', case when v_inst.status is not null then jsonb_build_object('status', v_inst.status, 'date', v_inst.scheduled_on,
      'slot', v_inst.slot, 'team', v_inst.team_name, 'site_check', v_inst.site_check, 'done_at', v_inst.done_at,
      'signed_by', v_inst.signed_by_name) end,
    'money', jsonb_build_object('total', v_due->'total', 'paid', v_due->'paid', 'balance', v_due->'balance',
      'storage', v_due->'storage'->'total',
      'upi', case when (v_due->>'balance')::numeric > 0 then v_co->>'upi' end,
      'bank', case when (v_due->>'balance')::numeric > 0 then v_co->'bank' end),
    'invoices', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'number', i.number, 'date', i.invoice_date, 'total', i.total)
                          order by i.invoice_date) from public.invoices i where i.order_id = o.id and i.status = 'issued'), '[]'),
    'handover', case when o.delivered_at is not null then public.os_order_warranty(o.id) end,
    'feedback', case when v_fb.id is not null then jsonb_build_object('rating', v_fb.rating, 'body', v_fb.body, 'at', v_fb.created_at) end,
    'damage', jsonb_build_object('open_until', o.delivered_at + make_interval(hours => v_hours),
      'open', o.delivered_at is not null and now() <= o.delivered_at + make_interval(hours => v_hours),
      'reported', (select count(*) from public.customer_reports r where r.order_id = o.id and r.kind = 'damage')),
    'review_url', (select value->>v_brand.code from public.os_settings where key = 'handover.review_urls'));
end;
$$;

-- A contractor's view of one job: the site, the customer to call, what to install, the checklist.
create or replace function public.os_install_job_view(p_inst uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  i public.installations;
  o public.orders;
begin
  select * into i from public.installations where id = p_inst;
  if i.id is null then return null; end if;
  select * into o from public.orders where id = i.order_id;
  return jsonb_build_object('id', i.id, 'status', i.status, 'date', i.scheduled_on, 'slot', i.slot, 'plan_note', i.plan_note,
    'site_check', i.site_check, 'site_check_note', i.site_check_note, 'arrived_at', i.arrived_at, 'checklist', i.checklist,
    'team', (select name from public.install_teams where id = i.team_id),
    'order_number', o.number, 'customer', (select name from public.contacts where id = o.contact_id),
    'site_address', o.site_address, 'site_city', o.site_city, 'site_pincode', o.site_pincode,
    'site_contact_name', o.site_contact_name, 'site_contact_phone', o.site_contact_phone, 'site_access', o.site_access,
    'site_notes', o.site_notes, 'swing_hanging', o.swing_hanging,
    'items', coalesce((select jsonb_agg(jsonb_build_object('name', coalesce(p.name, l.description), 'qty', l.qty, 'note', l.customisation_note)
                       order by l.sort) from public.order_lines l left join public.products p on p.id = l.product_id
                       where l.order_id = o.id and l.line_kind = 'product'), '[]'),
    'boxes', (select count(*) from public.order_boxes b where b.order_id = o.id),
    'files', coalesce((select jsonb_agg(jsonb_build_object('label', a.label, 'filename', a.filename) order by a.created_at)
                       from public.attachments a where a.entity_type = 'installation' and a.entity_id = i.id and a.status = 'ready'), '[]'));
end;
$$;

create or replace function public.os_link_view(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.public_links;
begin
  k := public.os_link_find(p_token);
  if k.id is null then return null; end if;
  update public.public_links set last_seen_at = now(), seen_count = seen_count + 1 where id = k.id;
  if k.kind = 'customer' then return jsonb_build_object('kind', 'customer') || public.os_customer_view(k.ref_id); end if;
  return jsonb_build_object('kind', 'install_job') || public.os_install_job_view(k.ref_id);
end;
$$;

create or replace function public.os_link_act(p_token text, p_action text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.public_links;
  o public.orders;
  v_rating int;
  v_id uuid;
  v_hours int := public.os_setting_num('handover.damage_hours', 24)::int;
begin
  k := public.os_link_find(p_token);
  if k.id is null then raise exception 'This link has expired or the work is finished'; end if;
  p := coalesce(p, '{}');
  if k.kind = 'install_job' then
    return public.os_install_do(k.ref_id, p_action, p,
      (select t.name from public.installations i join public.install_teams t on t.id = i.team_id where i.id = k.ref_id));
  end if;

  select * into o from public.orders where id = k.ref_id;
  if (select count(*) from public.customer_reports where order_id = o.id and source = 'customer'
        and created_at > now() - interval '1 hour') >= 6 then
    raise exception 'Too many messages in an hour; please call us';
  end if;
  if p_action = 'feedback' then
    v_rating := case when p->>'rating' ~ '^[1-5]$' then (p->>'rating')::int end;
    if v_rating is null then raise exception 'Pick a rating from 1 to 5'; end if;
    if o.delivered_at is null then raise exception 'You can rate us once your order is delivered'; end if;
    if exists (select 1 from public.customer_reports where order_id = o.id and kind = 'feedback') then
      raise exception 'Thank you, your rating is already saved';
    end if;
    insert into public.customer_reports (order_id, kind, rating, body, source, reporter_name)
    values (o.id, 'feedback', v_rating, nullif(left(trim(p->>'comment'), 1000), ''), 'customer', 'Customer') returning id into v_id;
    perform public.os_order_event(o.id, 'customer_report', 'Customer rated ' || v_rating || ' of 5');
    if v_rating <= 3 then
      perform public.os_notify('order.feedback_low', 'Rating ' || v_rating || '/5 · ' || coalesce(o.number, 'order'),
        coalesce(nullif(left(trim(p->>'comment'), 200), ''), 'No comment.') || ' Call the customer.', '/dispatch/reports',
        o.salesperson_id, 'order', o.id);
    end if;
    return jsonb_build_object('ok', true, 'report_id', v_id);
  elsif p_action = 'damage' then
    if o.delivered_at is null then raise exception 'You can report damage once your order is delivered'; end if;
    if now() > o.delivered_at + make_interval(hours => v_hours) then
      raise exception 'The % hour window to report transit damage has passed; please call us', v_hours;
    end if;
    if nullif(trim(p->>'note'), '') is null then raise exception 'Write what is damaged'; end if;
    insert into public.customer_reports (order_id, kind, body, source, reporter_name)
    values (o.id, 'damage', left(trim(p->>'note'), 1000), 'customer', 'Customer') returning id into v_id;
    perform public.os_order_event(o.id, 'customer_report', 'Customer reported damage: ' || left(trim(p->>'note'), 200));
    perform public.os_notify('order.damage_reported', 'Damage reported · ' || coalesce(o.number, 'order'), left(trim(p->>'note'), 200),
      '/dispatch/reports', o.salesperson_id, 'order', o.id);
    return jsonb_build_object('ok', true, 'report_id', v_id);
  end if;
  raise exception 'Unknown action';
end;
$$;

create or replace function public.os_link_file_begin(p_token text, p_kind text, p_filename text, p_mime text, p_size bigint, p_ref uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.public_links;
  safe text := regexp_replace(coalesce(nullif(trim(p_filename), ''), 'file'), '[^A-Za-z0-9._-]+', '-', 'g');
  v_entity text;
  v_id uuid;
  v_label text;
  a public.attachments;
begin
  k := public.os_link_find(p_token);
  if k.id is null then raise exception 'This link has expired or the work is finished'; end if;
  if p_size is null or p_size > 15 * 1024 * 1024 then raise exception 'Files can be at most 15 MB'; end if;
  if coalesce(p_mime, '') !~ '^(image/(jpeg|png|webp|heic|heif)|video/(mp4|quicktime)|application/pdf)$' then
    raise exception 'Upload a photo, a short video or a PDF';
  end if;
  if k.kind = 'customer' then
    if p_kind <> 'damage' then raise exception 'Unknown file kind'; end if;
    select id into v_id from public.customer_reports where id = p_ref and order_id = k.ref_id and kind = 'damage'
      and created_at > now() - interval '1 day';
    if v_id is null then raise exception 'Report the damage first'; end if;
    v_entity := 'customer_report'; v_label := 'Damage photo';
  else
    v_label := case p_kind when 'before' then 'Before photo' when 'after' then 'After photo' when 'signature' then 'Customer signature'
                           when 'site' then 'Site photo' when 'issue' then 'Problem photo' end;
    if v_label is null then raise exception 'Unknown file kind'; end if;
    v_entity := 'installation'; v_id := k.ref_id;
  end if;
  if (select count(*) from public.attachments where entity_type = v_entity and entity_id = v_id and uploaded_by is null
        and created_at > now() - interval '1 day') >= 30 then
    raise exception 'Too many files today from this link';
  end if;
  insert into public.attachments (entity_type, entity_id, path, filename, mime_type, size_bytes, label, version, status, uploaded_by)
  values (v_entity, v_id, v_entity || '/' || v_id || '/link-' || gen_random_uuid() || '-' || left(safe, 100),
          p_filename, p_mime, p_size, v_label, 1, 'pending', null)
  returning * into a;
  return jsonb_build_object('id', a.id, 'bucket', a.bucket, 'path', a.path);
end;
$$;

create or replace function public.os_link_file_done(p_token text, p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  k public.public_links;
begin
  k := public.os_link_find(p_token);
  if k.id is null then raise exception 'This link has expired or the work is finished'; end if;
  update public.attachments a set status = 'ready'
  where a.id = p_id and a.status = 'pending' and a.uploaded_by is null
    and ((k.kind = 'install_job' and a.entity_type = 'installation' and a.entity_id = k.ref_id)
      or (k.kind = 'customer' and a.entity_type = 'customer_report'
          and a.entity_id in (select r.id from public.customer_reports r where r.order_id = k.ref_id)));
  if not found then raise exception 'File not found'; end if;
end;
$$;

-- An issued invoice of the customer's own order, for printing from their link.
create or replace function public.os_link_invoice(p_token text, p_invoice uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.public_links;
  i public.invoices;
begin
  k := public.os_link_find(p_token);
  if k.id is null or k.kind <> 'customer' then return null; end if;
  select * into i from public.invoices where id = p_invoice and order_id = k.ref_id and status = 'issued';
  if i.id is null then return null; end if;
  return jsonb_build_object(
    'invoice', (to_jsonb(i) - 'created_by' - 'issued_by' - 'cancelled_by')
      || jsonb_build_object('order_number', (select number from public.orders where id = i.order_id),
           'brand_code', (select b.code from public.orders o join public.brands b on b.id = o.brand_id where o.id = i.order_id),
           'payments', (select coalesce(jsonb_agg(jsonb_build_object('voucher', p.voucher_number, 'amount', p.amount, 'on', p.received_on,
                          'mode', p.mode) order by p.received_on), '[]') from public.order_payments p
                        where p.order_id = i.order_id and p.status = 'verified')),
    'lines', (select coalesce(jsonb_agg(to_jsonb(l) order by l.sort), '[]') from public.invoice_lines l where l.invoice_id = i.id),
    'company', coalesce((select value from public.os_settings where key = 'company.profile'), '{}'));
end;
$$;

-- Daily: create missing installation jobs; flag planned dates that passed without sign-off (once).
create or replace function public.os_install_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  r record;
  n_new int := 0;
  n_late int := 0;
begin
  for r in select o.id from public.orders o where o.installation_needed is true and o.status in ('ready', 'dispatched', 'delivered')
             and not exists (select 1 from public.installations i where i.order_id = o.id and i.status <> 'cancelled') loop
    perform public.os_install_ensure(r.id); n_new := n_new + 1;
  end loop;
  for r in select i.id, i.scheduled_on, o.number, o.site_city from public.installations i join public.orders o on o.id = i.order_id
           where i.status in ('planned', 'on_site') and i.scheduled_on < public.os_today() and i.overdue_flagged_at is null loop
    update public.installations set overdue_flagged_at = now() where id = r.id;
    perform public.os_notify('install.overdue', 'Installation not signed off · ' || coalesce(r.number, 'order'),
      'Planned for ' || to_char(r.scheduled_on, 'DD Mon') || ' · ' || coalesce(r.site_city, ''), '/dispatch/install/' || r.id,
      null, 'installation', r.id);
    n_late := n_late + 1;
  end loop;
  return jsonb_build_object('installations_made', n_new, 'installations_late', n_late);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Lists the app reads
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace view public.install_team_list as
select t.id, t.name, t.kind, t.lead_id, lp.full_name as lead_name, t.member_ids,
       (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name) order by p.full_name), '[]')
        from public.profiles p where p.id = any (t.member_ids)) as members,
       t.contractor_id, c.name as contractor_name, t.phone, t.area, t.is_active,
       public.os_install_planner() as can_edit
from public.install_teams t
left join public.profiles lp on lp.id = t.lead_id
left join public.contacts c on c.id = t.contractor_id
where public.os_install_planner() or public.os_dispatch_viewer() or public.os_install_member(t.id)
   or coalesce(public.os_has_permission('installation', 'view'), false);

create or replace view public.installation_list as
select i.id, i.order_id, o.number as order_number, o.status as order_status, c.name as contact_name,
       o.site_address, o.site_city, o.site_pincode, o.site_contact_name,
       case when public.os_install_planner() or public.os_install_member(i.team_id) or public.os_dispatch_staff()
                 or public.os_phone_visible(o.salesperson_id) then o.site_contact_phone
            else public.os_mask_phone(o.site_contact_phone) end as site_contact_phone,
       o.site_access, o.site_notes, o.swing_hanging, o.salesperson_id, sp.full_name as salesperson_name,
       o.promised_date, o.ready_at, o.dispatched_at, o.delivered_at,
       i.status, i.site_check, i.site_check_note, i.site_check_at, i.team_id, t.name as team_name, t.kind as team_kind, t.phone as team_phone,
       i.scheduled_on, i.slot, i.plan_note, i.planned_at, i.customer_told_at, i.arrived_at, i.arrived_lat, i.arrived_lng,
       i.checklist, i.done_at, i.signed_by_name, i.photo_consent, i.done_note, i.done_by_name, i.cancel_reason, i.created_at,
       (select coalesce(jsonb_agg(jsonb_build_object('name', coalesce(p.name, l.description), 'qty', l.qty, 'note', l.customisation_note)
                order by l.sort), '[]')
        from public.order_lines l left join public.products p on p.id = l.product_id
        where l.order_id = o.id and l.line_kind = 'product') as items,
       (select count(*) from public.order_boxes b where b.order_id = o.id) as boxes,
       (select count(*) from public.customer_reports r where r.installation_id = i.id and r.status = 'open') as open_issues,
       public.os_install_planner() as can_plan,
       (public.os_install_planner() or public.os_install_member(i.team_id)) as can_act,
       public.os_install_member(i.team_id) as is_mine
from public.installations i
join public.orders o on o.id = i.order_id
left join public.contacts c on c.id = o.contact_id
left join public.profiles sp on sp.id = o.salesperson_id
left join public.install_teams t on t.id = i.team_id
where public.os_install_planner() or public.os_dispatch_viewer() or public.os_install_member(i.team_id)
   or public.os_order_money_viewer(o.id);

create or replace view public.customer_report_list as
select r.id, r.order_id, o.number as order_number, c.name as contact_name, o.site_city, o.salesperson_id, sp.full_name as salesperson_name,
       r.installation_id, r.kind, r.rating, r.body, r.source, r.reporter_name, r.status, r.handled_at, hb.full_name as handled_by_name,
       r.handled_note, r.created_at,
       (select count(*) from public.attachments a where a.status = 'ready' and
          ((a.entity_type = 'customer_report' and a.entity_id = r.id)
           or (r.kind = 'install_issue' and a.entity_type = 'installation' and a.entity_id = r.installation_id and a.label = 'Problem photo'))) as files
from public.customer_reports r
join public.orders o on o.id = r.order_id
left join public.contacts c on c.id = o.contact_id
left join public.profiles sp on sp.id = o.salesperson_id
left join public.profiles hb on hb.id = r.handled_by
where public.os_install_planner() or public.os_dispatch_viewer() or public.os_order_money_viewer(o.id)
   or coalesce(public.os_my_role_code() = 'om', false);

-- The latest open customer link of an order: when it was made and whether the customer opened it.
create or replace view public.customer_link_list as
select distinct on (k.ref_id) k.ref_id as order_id, k.created_at, cb.full_name as created_by_name, k.last_seen_at, k.seen_count
from public.public_links k
left join public.profiles cb on cb.id = k.created_by
where k.kind = 'customer' and k.closed_at is null
  and (public.os_order_money_viewer(k.ref_id) or public.os_dispatch_viewer() or public.os_install_planner())
order by k.ref_id, k.created_at desc;

create or replace view public.warranty_rule_list as
select w.id, w.component, w.brand_id, b.code as brand_code, w.series_id, s.name as series_name, w.maker_match, w.months, w.note, w.sort
from public.warranty_rules w
left join public.brands b on b.id = w.brand_id
left join public.brand_series s on s.id = w.series_id
where auth.uid() is not null;

create or replace view public.care_guide_list as
select g.family_code, g.title, g.tips, g.sort from public.care_guides g where auth.uid() is not null;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
revoke all on function
  public.os_install_ensure(uuid), public.os_orders_install_trigger(), public.os_install_do(uuid, text, jsonb, text),
  public.os_order_warranty(uuid), public.os_customer_view(uuid), public.os_install_job_view(uuid),
  public.os_link_find(text), public.os_link_view(text), public.os_link_act(text, text, jsonb),
  public.os_link_file_begin(text, text, text, text, bigint, uuid), public.os_link_file_done(text, uuid),
  public.os_link_invoice(text, uuid), public.os_install_sweep()
from public, anon, authenticated;
grant execute on function
  public.os_link_view(text), public.os_link_act(text, text, jsonb), public.os_link_file_begin(text, text, text, text, bigint, uuid),
  public.os_link_file_done(text, uuid), public.os_link_invoice(text, uuid), public.os_install_sweep()
to service_role;

revoke all on function
  public.os_install_planner(), public.os_install_member(uuid), public.os_warranty_months(text, uuid, uuid, text, text),
  public.os_install_team_save(uuid, jsonb), public.os_install_site_check(uuid, boolean, text),
  public.os_install_plan(uuid, uuid, date, text, text), public.os_install_told(uuid), public.os_install_cancel(uuid, text),
  public.os_install_act(uuid, text, jsonb), public.os_customer_report_handle(uuid, text), public.os_link_create(text, uuid)
from public, anon;
grant execute on function
  public.os_install_planner(), public.os_install_member(uuid), public.os_warranty_months(text, uuid, uuid, text, text),
  public.os_install_team_save(uuid, jsonb), public.os_install_site_check(uuid, boolean, text),
  public.os_install_plan(uuid, uuid, date, text, text), public.os_install_told(uuid), public.os_install_cancel(uuid, text),
  public.os_install_act(uuid, text, jsonb), public.os_customer_report_handle(uuid, text), public.os_link_create(text, uuid)
to authenticated;

revoke all on public.install_team_list, public.installation_list, public.customer_report_list, public.customer_link_list,
  public.warranty_rule_list, public.care_guide_list from public, anon;
grant select on public.install_team_list, public.installation_list, public.customer_report_list, public.customer_link_list,
  public.warranty_rule_list, public.care_guide_list to authenticated;

-- Orders that are already ready and need installation get their job now.
do $$
begin
  perform public.os_install_ensure(o.id) from public.orders o
  where o.installation_needed is true and o.status in ('ready', 'dispatched', 'delivered')
    and not exists (select 1 from public.installations i where i.order_id = o.id and i.status <> 'cancelled');
end;
$$;

-- People who can be put on an installation team (for the team editor).
create or replace view public.install_people_list as
select p.id, p.full_name, rt.name as role_name, rt.code as role_code
from public.profiles p
join public.user_access ua on ua.user_id = p.id and ua.is_active
join public.role_templates rt on rt.id = ua.role_template_id
where public.os_install_planner() and lower(coalesce(p.status, 'active')) = 'active'
  and (rt.code in ('installer', 'install_lead', 'helper_loader', 'logistics_manager')
       or coalesce(public.os_has_permission('installation', 'view', p.id), false));
revoke all on public.install_people_list from public, anon;
grant select on public.install_people_list to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270102100000', 'phase5b_install_handover');

commit;
select 'Step 06 of 10 done' as result;
