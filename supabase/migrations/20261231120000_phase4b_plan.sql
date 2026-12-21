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
