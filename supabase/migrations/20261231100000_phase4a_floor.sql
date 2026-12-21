-- Phase 4a · Factory floor: job cards, the worker tablet, quality checks and rework, time and labour cost, real cost
-- Every in-house making step of a locked materials list becomes a job card. Workers start and finish work on a shared
-- tablet by scanning their badge; each start and stop is a time log costed from the SalaryBox salary (visible only to
-- costing). The QC Supervisor checks finished pieces; failures wait for the Factory Manager (rework, scrap or use as is).
-- Scrap and offcuts, material requests from the floor, order progress and planned vs actual cost.
-- Additive only: no SalaryBox table is touched (profiles are only read).

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, files, notifications
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('production.work_days_month', '26', 'Working days in a month, to turn a monthly salary into an hourly cost'),
  ('production.hours_per_day', '8', 'Working hours in a day, to turn a salary into an hourly cost'),
  ('production.default_hour_cost', '120', 'Hourly cost used when a worker has no salary entered (rupees)'),
  ('production.kiosk_idle_seconds', '30', 'The tablet logs a worker out after this many seconds without a tap'),
  ('production.max_log_hours', '12', 'A time log left running longer than this is closed by the system at this many hours'),
  ('production.supervisor_roles', '["line_supervisor", "production_manager", "factory_manager"]', 'Roles that run the floor (assign, record work, scrap)')
on conflict (key) do nothing;

insert into public.attachment_entity_types (entity_type, module_code, table_name) values
  ('job_card', 'production', null),
  ('qc_inspection', 'qc', null),
  ('production_problem', 'production', null)
on conflict (entity_type) do nothing;

alter table public.order_events drop constraint if exists order_events_kind_check;
alter table public.order_events add constraint order_events_kind_check check (kind in
  ('booked', 'payment', 'payment_verified', 'payment_rejected', 'po_submitted', 'po_verified', 'po_rejected', 'materials_saved',
   'materials_approved', 'materials_reopened', 'site_saved', 'ready', 'released', 'override', 'cancelled', 'note', 'imported',
   'tasks_created', 'task_done', 'task_skipped', 'design_assigned', 'design_output', 'design_approved', 'design_declined',
   'design_frozen', 'design_reopened', 'change_requested', 'change_decided', 'bom_drafted', 'bom_checked', 'bom_locked',
   'bom_reopened', 'materials_reserved', 'materials_ready', 'materials_issued', 'jobwork_sent', 'jobwork_back', 'rework', 'scrap'));

alter table public.stock_moves drop constraint if exists stock_moves_reason_check;
alter table public.stock_moves add constraint stock_moves_reason_check check (reason in
  ('receipt', 'qc_pass', 'qc_reject', 'issue', 'return', 'adjust', 'opening', 'transfer', 'scrap',
   'job_work_out', 'job_work_back', 'job_work_used', 'count', 'offcut'));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.job_cards (
  id uuid primary key default gen_random_uuid(),
  number text not null unique,
  kind text not null default 'make' check (kind in ('make', 'rework')),
  order_id uuid references public.orders(id) on delete set null,
  order_line_id uuid references public.order_lines(id) on delete set null,
  bom_id uuid references public.order_boms(id) on delete set null,
  route_step_id uuid references public.order_route_steps(id) on delete set null,
  parent_card_id uuid references public.job_cards(id) on delete set null,     -- rework: the card whose pieces failed
  rework_id uuid,
  work_centre_id uuid not null references public.work_centres(id),
  plant_id uuid references public.plants(id),
  seq int not null default 0,
  description text not null,
  note text,                                                                   -- shade, coating colour, instructions
  qty numeric(12,3) not null check (qty > 0),
  done_qty numeric(12,3) not null default 0 check (done_qty >= 0),
  passed_qty numeric(12,3) not null default 0 check (passed_qty >= 0),         -- passed a check (or reworked / used as is)
  failed_qty numeric(12,3) not null default 0 check (failed_qty >= 0),
  status text not null default 'waiting' check (status in ('waiting', 'ready', 'in_progress', 'done', 'cancelled')),
  priority int not null default 0,
  assigned_to uuid references public.profiles(id) on delete set null,
  planned_start date,
  due_date date,
  started_at timestamptz,
  finished_at timestamptz,
  late_notified_at timestamptz,
  cancelled_at timestamptz,
  cancel_reason text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index if not exists job_cards_centre on public.job_cards (work_centre_id, status);
create index if not exists job_cards_order on public.job_cards (order_id);
create index if not exists job_cards_bom on public.job_cards (bom_id);
create unique index if not exists job_cards_step on public.job_cards (route_step_id) where kind = 'make' and status <> 'cancelled';

create table if not exists public.worker_badges (
  profile_id uuid primary key references public.profiles(id) on delete cascade,
  code text not null unique check (code ~ '^[A-Z0-9]{10}$'),
  issued_at timestamptz not null default now(),
  issued_by uuid,
  is_active boolean not null default true
);

create table if not exists public.production_kiosks (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  plant_id uuid references public.plants(id),
  work_centre_ids uuid[] not null default '{}',
  token_hash text unique,
  lang text not null default 'hi' check (lang in ('en', 'hi', 'mr')),
  is_active boolean not null default true,
  last_seen_at timestamptz,
  bad_badges int not null default 0,
  bad_badges_since timestamptz,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

create table if not exists public.job_time_logs (
  id uuid primary key default gen_random_uuid(),
  job_card_id uuid not null references public.job_cards(id) on delete cascade,
  worker_id uuid not null references public.profiles(id),
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  minutes numeric(8,1),
  pieces numeric(12,3) not null default 0 check (pieces >= 0),
  hour_cost numeric(10,2),
  cost numeric(12,2),
  via text not null default 'tablet' check (via in ('tablet', 'supervisor', 'system')),
  kiosk_id uuid references public.production_kiosks(id) on delete set null,
  note text,
  created_by uuid,
  created_at timestamptz not null default now(),
  check (ended_at is null or ended_at >= started_at)
);
create unique index if not exists job_time_logs_open on public.job_time_logs (worker_id) where ended_at is null;
create index if not exists job_time_logs_card on public.job_time_logs (job_card_id);

create table if not exists public.qc_checklists (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  work_centre_id uuid not null references public.work_centres(id),
  category_id uuid references public.product_categories(id) on delete set null,   -- empty: every product
  is_active boolean not null default true,
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index if not exists qc_checklists_centre on public.qc_checklists (work_centre_id) where is_active;

create table if not exists public.qc_checklist_items (
  id uuid primary key default gen_random_uuid(),
  checklist_id uuid not null references public.qc_checklists(id) on delete cascade,
  sort int not null default 10,
  label text not null,
  kind text not null default 'pass' check (kind in ('pass', 'measure', 'photo')),
  min_value numeric(12,3),
  max_value numeric(12,3),
  unit text,
  required boolean not null default true
);
create index if not exists qc_checklist_items_list on public.qc_checklist_items (checklist_id, sort);

create table if not exists public.qc_inspections (
  id uuid primary key default gen_random_uuid(),
  job_card_id uuid not null references public.job_cards(id) on delete cascade,
  checklist_id uuid references public.qc_checklists(id) on delete set null,
  qty_checked numeric(12,3) not null check (qty_checked > 0),
  qty_passed numeric(12,3) not null default 0 check (qty_passed >= 0),
  qty_failed numeric(12,3) not null default 0 check (qty_failed >= 0),
  results jsonb not null default '[]',
  cause text,
  note text,
  inspected_by uuid,
  created_at timestamptz not null default now(),
  check (qty_passed + qty_failed = qty_checked)
);
create index if not exists qc_inspections_card on public.qc_inspections (job_card_id);

create table if not exists public.rework_requests (
  id uuid primary key default gen_random_uuid(),
  inspection_id uuid references public.qc_inspections(id) on delete set null,
  job_card_id uuid not null references public.job_cards(id) on delete cascade,
  order_id uuid references public.orders(id) on delete set null,
  qty numeric(12,3) not null check (qty > 0),
  cause text,
  status text not null default 'to_approve' check (status in ('to_approve', 'rework', 'scrap', 'use_as_is')),
  decided_by uuid,
  decided_at timestamptz,
  decision_note text,
  rework_card_id uuid references public.job_cards(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists rework_requests_status on public.rework_requests (status);

create table if not exists public.material_requests (
  id uuid primary key default gen_random_uuid(),
  job_card_id uuid references public.job_cards(id) on delete set null,
  order_id uuid references public.orders(id) on delete set null,
  work_centre_id uuid references public.work_centres(id),
  item_id uuid references public.cost_materials(id),
  description text not null,
  qty numeric(12,3),
  unit text,
  note text,
  status text not null default 'open' check (status in ('open', 'done', 'cancelled')),
  requested_by uuid references public.profiles(id),
  kiosk_id uuid references public.production_kiosks(id) on delete set null,
  closed_by uuid,
  closed_at timestamptz,
  close_note text,
  created_at timestamptz not null default now()
);
create index if not exists material_requests_status on public.material_requests (status, created_at);

create table if not exists public.production_problems (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('machine', 'defect', 'drawing', 'material', 'other')),
  job_card_id uuid references public.job_cards(id) on delete set null,
  work_centre_id uuid references public.work_centres(id),
  kiosk_id uuid references public.production_kiosks(id) on delete set null,
  note text,
  reported_by uuid references public.profiles(id),
  status text not null default 'open' check (status in ('open', 'closed')),
  closed_by uuid,
  closed_at timestamptz,
  close_note text,
  created_at timestamptz not null default now()
);
create index if not exists production_problems_status on public.production_problems (status, created_at);

do $$
declare t text;
begin
  foreach t in array array['job_cards', 'worker_badges', 'production_kiosks', 'job_time_logs', 'qc_checklists', 'qc_checklist_items',
                           'qc_inspections', 'rework_requests', 'material_requests', 'production_problems'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;

drop trigger if exists os_touch on public.job_cards;
create trigger os_touch before update on public.job_cards for each row execute function public.os_touch_updated();
drop trigger if exists os_touch on public.production_kiosks;
create trigger os_touch before update on public.production_kiosks for each row execute function public.os_touch_updated();
drop trigger if exists os_touch on public.qc_checklists;
create trigger os_touch before update on public.qc_checklists for each row execute function public.os_touch_updated();
drop trigger if exists os_audit on public.job_cards;
create trigger os_audit after insert or delete or update on public.job_cards for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_audit on public.worker_badges;
create trigger os_audit after insert or delete or update on public.worker_badges for each row execute function public.os_audit_trigger('profile_id');
drop trigger if exists os_audit on public.production_kiosks;
create trigger os_audit after insert or delete or update on public.production_kiosks for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_audit on public.qc_checklists;
create trigger os_audit after insert or delete or update on public.qc_checklists for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_audit on public.rework_requests;
create trigger os_audit after insert or delete or update on public.rework_requests for each row execute function public.os_audit_trigger('id');

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('production.problem', 'production', 'Problem on the floor', 'A worker reported a problem from the tablet', true, 130),
  ('production.rework_to_approve', 'production', 'Failed check to decide', 'Pieces failed a quality check: rework, scrap or use as is', false, 131),
  ('production.material_request', 'inventory', 'Material asked for', 'The floor asked the stores for material', false, 132),
  ('production.card_late', 'production', 'Job card late', 'A job card is past its due date', false, 133),
  ('production.scrapped', 'production', 'Pieces scrapped', 'The Factory Manager scrapped failed pieces of an order', false, 134)
on conflict (key) do nothing;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('production.problem', 'role', 'line_supervisor', '{in_app,push}'),
  ('production.problem', 'role', 'factory_manager', '{in_app,push}'),
  ('production.rework_to_approve', 'role', 'factory_manager', '{in_app,push}'),
  ('production.material_request', 'role', 'stores_keeper', '{in_app,push}'),
  ('production.card_late', 'role', 'line_supervisor', '{in_app,push}'),
  ('production.card_late', 'role', 'production_manager', '{in_app}'),
  ('production.scrapped', 'role', 'om', '{in_app,push}'),
  ('production.scrapped', 'role', 'production_manager', '{in_app}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value = r.audience_value);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Who can do what
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Sees the floor: production or QC viewers and top executives
create or replace function public.os_floor_viewer()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (coalesce(public.os_has_permission('production', 'view'), false)
                                     or coalesce(public.os_has_permission('qc', 'view'), false) or public.os_is_top_exec());
$$;
-- Runs the floor: supervisors, the Production and Factory Manager
create or replace function public.os_floor_runner()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_my_role_code() = any (public.os_setting_list('production.supervisor_roles'))
                                     or coalesce(public.os_has_permission('production', 'approve'), false) or public.os_is_top_exec());
$$;
-- Decides failed pieces, sets up tablets: production approvers (Factory and Production Manager)
create or replace function public.os_floor_approver()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (coalesce(public.os_has_permission('production', 'approve'), false) or public.os_is_top_exec());
$$;
-- Checks pieces: QC editors
create or replace function public.os_qc_inspector()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (coalesce(public.os_has_permission('qc', 'edit'), false) or public.os_is_top_exec());
$$;
-- Writes checklists: the Production Engineer, QC approvers
create or replace function public.os_qc_editor()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_bom_editor() or coalesce(public.os_has_permission('qc', 'approve'), false));
$$;
-- Gives badges: production approvers and HR
create or replace function public.os_badge_manager()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_floor_approver() or coalesce(public.os_has_permission('hr.attendance', 'edit'), false));
$$;
grant execute on function public.os_floor_viewer(), public.os_floor_runner(), public.os_floor_approver(), public.os_qc_inspector(),
  public.os_qc_editor(), public.os_badge_manager() to authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Labour cost and job card rules (service only)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Hourly cost of a worker from their SalaryBox salary. Never shown to the floor.
create or replace function public.os_worker_hour_cost(p_worker uuid)
returns numeric language plpgsql stable security definer set search_path = public as $$
declare
  p record;
  v_days numeric := coalesce((select (value #>> '{}')::numeric from public.os_settings where key = 'production.work_days_month'), 26);
  v_hours numeric := coalesce((select (value #>> '{}')::numeric from public.os_settings where key = 'production.hours_per_day'), 8);
  v_default numeric := coalesce((select (value #>> '{}')::numeric from public.os_settings where key = 'production.default_hour_cost'), 120);
begin
  select ctc_amount, salary_type into p from public.profiles where id = p_worker;
  if coalesce(p.ctc_amount, 0) <= 0 then return v_default; end if;
  return round(case coalesce(p.salary_type, 'Monthly')
    when 'Monthly' then p.ctc_amount / v_days / v_hours
    when 'Daily' then p.ctc_amount / v_hours
    when 'Hourly' then p.ctc_amount
    when 'Piece' then v_default
    else p.ctc_amount / 12 / v_days / v_hours                       -- yearly CTC
  end, 2);
end;
$$;

-- Does this card's work centre have a checklist for this product?
create or replace function public.os_card_needs_check(p_card uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.job_cards c
    join public.qc_checklists k on k.work_centre_id = c.work_centre_id and k.is_active
    left join public.order_lines ol on ol.id = c.order_line_id
    left join public.products pr on pr.id = ol.product_id
    where c.id = p_card and c.kind = 'make' and (k.category_id is null or k.category_id = pr.category_id));
$$;

-- The checklist that applies (the one for the product's category first)
create or replace function public.os_card_checklist(p_card uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select k.id from public.job_cards c
  join public.qc_checklists k on k.work_centre_id = c.work_centre_id and k.is_active
  left join public.order_lines ol on ol.id = c.order_line_id
  left join public.products pr on pr.id = ol.product_id
  where c.id = p_card and (k.category_id is null or k.category_id = pr.category_id)
  order by (k.category_id is not null) desc, k.created_at limit 1;
$$;

-- Pieces this card hands on to the next step
create or replace function public.os_card_good(p_card uuid)
returns numeric language sql stable security definer set search_path = public as $$
  select case when public.os_card_needs_check(c.id) then c.passed_qty else c.done_qty end
  from public.job_cards c where c.id = p_card;
$$;

-- The step before this card's step (skipping bought-in steps)
create or replace function public.os_card_prev_step(p_card uuid)
returns public.order_route_steps language sql stable security definer set search_path = public as $$
  select r.* from public.job_cards c
  join public.order_route_steps r on r.bom_id = c.bom_id and r.seq < c.seq and r.mode <> 'bought'
  where c.id = p_card and c.kind = 'make'
  order by r.seq desc limit 1;
$$;

-- Pieces the step before has finished and passed on
create or replace function public.os_card_available(p_card uuid)
returns numeric language plpgsql stable security definer set search_path = public as $$
declare
  c public.job_cards;
  r public.order_route_steps;
  v numeric;
begin
  select * into c from public.job_cards where id = p_card;
  if not found then return 0; end if;
  if c.kind = 'rework' then return c.qty; end if;
  r := public.os_card_prev_step(p_card);
  if r.id is null then return c.qty; end if;
  if r.mode = 'in_house' then
    select public.os_card_good(x.id) into v from public.job_cards x
    where x.route_step_id = r.id and x.kind = 'make' and x.status <> 'cancelled';
  else
    select sum(l.qty_back - l.qty_rejected) into v
    from public.job_work_needs n join public.job_work_challan_lines l on l.need_id = n.id
    where n.route_step_id = r.id and n.status <> 'cancelled';
    if v is null and not exists (select 1 from public.job_work_needs n where n.route_step_id = r.id and n.status <> 'cancelled') then
      v := c.qty;                                                    -- outside work not tracked here: do not block
    end if;
  end if;
  return least(c.qty, greatest(coalesce(v, 0), 0));
end;
$$;

-- Status from the numbers: waiting → ready → in progress → done
create or replace function public.os_card_refresh(p_card uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  c public.job_cards;
  v_status text;
begin
  select * into c from public.job_cards where id = p_card for update;
  if not found or c.status = 'cancelled' then return; end if;
  if exists (select 1 from public.job_time_logs where job_card_id = c.id and ended_at is null) then v_status := 'in_progress';
  elsif c.done_qty >= c.qty then v_status := 'done';
  elsif public.os_card_available(c.id) > c.done_qty then v_status := 'ready';
  else v_status := 'waiting';
  end if;
  if v_status is distinct from c.status then
    update public.job_cards set status = v_status,
           finished_at = case when v_status = 'done' then coalesce(finished_at, now()) else null end
    where id = c.id;
  end if;
end;
$$;

create or replace function public.os_cards_refresh_bom(p_bom uuid)
returns void language plpgsql security definer set search_path = public as $$
declare x record;
begin
  if p_bom is null then return; end if;
  for x in select id from public.job_cards where bom_id = p_bom and status <> 'cancelled' order by seq, created_at loop
    perform public.os_card_refresh(x.id);
  end loop;
end;
$$;

-- Job cards for every in-house step of an order's locked materials lists
create or replace function public.os_cards_plan(p_order uuid)
returns int language plpgsql security definer set search_path = public as $$
declare
  s record;
  v_n int := 0;
  v_card uuid;
begin
  -- Outside work is planned first, so the cards after it know to wait for it
  perform public.os_jobwork_plan(p_order);
  -- Cards from older versions of a materials list that nobody has started are dropped
  update public.job_cards c set status = 'cancelled', cancelled_at = now(), cancel_reason = 'Materials list changed'
  where c.order_id = p_order and c.kind = 'make' and c.status in ('waiting', 'ready') and c.done_qty = 0
    and exists (select 1 from public.order_boms b where b.id = c.bom_id and not b.is_current)
    and not exists (select 1 from public.job_time_logs t where t.job_card_id = c.id);
  for s in
    select r.id as step_id, r.bom_id, r.seq, r.work_centre_id, coalesce(r.plant_id, w.plant_id) as plant_id, r.note,
           b.order_id, b.order_line_id, ol.qty,
           coalesce(nullif(btrim(ol.description), ''), 'Item') as description,
           coalesce(o.released_at, b.locked_at, now())::date as start_date,
           coalesce((select sum(r2.planned_days) from public.order_route_steps r2 where r2.bom_id = r.bom_id and r2.seq < r.seq), 0) as before_days,
           r.planned_days
    from public.order_boms b
    join public.orders o on o.id = b.order_id
    join public.order_route_steps r on r.bom_id = b.id and r.mode = 'in_house'
    join public.work_centres w on w.id = r.work_centre_id
    join public.order_lines ol on ol.id = b.order_line_id
    where b.order_id = p_order and b.is_current and b.status = 'locked' and o.status <> 'cancelled'
      and not exists (select 1 from public.job_cards c where c.route_step_id = r.id and c.kind = 'make' and c.status <> 'cancelled')
      and not exists (select 1 from public.job_cards c where c.order_line_id = b.order_line_id and c.work_centre_id = r.work_centre_id
                        and c.kind = 'make' and c.status <> 'cancelled')
    order by b.order_line_id, r.seq
  loop
    insert into public.job_cards (number, order_id, order_line_id, bom_id, route_step_id, work_centre_id, plant_id, seq,
                                  description, note, qty, planned_start, due_date)
    values (public.next_document_number('job_card'), s.order_id, s.order_line_id, s.bom_id, s.step_id, s.work_centre_id,
            s.plant_id, s.seq, s.description, s.note, greatest(s.qty, 1),
            s.start_date + ceil(s.before_days)::int,
            s.start_date + ceil(s.before_days + greatest(s.planned_days, 1))::int)
    returning id into v_card;
    v_n := v_n + 1;
  end loop;
  for s in select distinct bom_id from public.job_cards where order_id = p_order and status <> 'cancelled' loop
    perform public.os_cards_refresh_bom(s.bom_id);
  end loop;
  return v_n;
end;
$$;

-- Close a time log: minutes, cost, pieces onto the card (service only)
create or replace function public.os_log_close(p_log uuid, p_pieces numeric, p_end timestamptz default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  t public.job_time_logs;
  c public.job_cards;
  v_room numeric;
  v_end timestamptz := coalesce(p_end, now());
  v_rate numeric;
  v_min numeric;
begin
  select * into t from public.job_time_logs where id = p_log for update;
  if not found or t.ended_at is not null then raise exception 'This work is already stopped'; end if;
  select * into c from public.job_cards where id = t.job_card_id for update;
  if coalesce(p_pieces, 0) < 0 then raise exception 'Pieces cannot be less than 0'; end if;
  v_room := case when c.kind = 'rework' then c.qty else public.os_card_available(c.id) end - c.done_qty;
  if coalesce(p_pieces, 0) > greatest(v_room, 0) then
    raise exception 'Only % more piece(s) can be finished on this card', trim_scale(round(greatest(v_room, 0), 3));
  end if;
  v_rate := public.os_worker_hour_cost(t.worker_id);
  v_min := round(extract(epoch from (greatest(v_end, t.started_at) - t.started_at)) / 60.0, 1);
  update public.job_time_logs set ended_at = greatest(v_end, t.started_at), minutes = v_min, pieces = coalesce(p_pieces, 0),
         hour_cost = v_rate, cost = round(v_min / 60.0 * v_rate, 2)
  where id = t.id;
  if coalesce(p_pieces, 0) > 0 then
    update public.job_cards set done_qty = done_qty + p_pieces where id = c.id;
    -- Reworked pieces go back to the card they failed on
    if c.kind = 'rework' and c.parent_card_id is not null then
      update public.job_cards set passed_qty = passed_qty + p_pieces where id = c.parent_card_id;
      perform public.os_cards_refresh_bom((select bom_id from public.job_cards where id = c.parent_card_id));
    end if;
  end if;
  perform public.os_card_refresh(c.id);
  perform public.os_cards_refresh_bom(c.bom_id);
end;
$$;

-- Start work on a card (service only). A worker works on one card at a time: any other open work is paused.
create or replace function public.os_log_start(p_card uuid, p_worker uuid, p_via text, p_kiosk uuid default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  c public.job_cards;
  t public.job_time_logs;
  v_id uuid;
  v_avail numeric;
  r public.order_route_steps;
begin
  select * into c from public.job_cards where id = p_card;
  if not found or c.status = 'cancelled' then raise exception 'Job card not found'; end if;
  if c.status = 'done' then raise exception 'This job card is finished'; end if;
  v_avail := case when c.kind = 'rework' then c.qty else public.os_card_available(c.id) end;
  if v_avail <= c.done_qty then
    r := public.os_card_prev_step(c.id);
    raise exception 'Waiting for %: % of % piece(s) ready',
      coalesce((select name from public.work_centres where id = r.work_centre_id), 'the step before'), trim_scale(round(v_avail, 3)), trim_scale(round(c.qty, 3));
  end if;
  select * into t from public.job_time_logs where worker_id = p_worker and ended_at is null;
  if found then
    if t.job_card_id = c.id then return t.id; end if;
    perform public.os_log_close(t.id, 0);
  end if;
  insert into public.job_time_logs (job_card_id, worker_id, via, kiosk_id, created_by)
  values (c.id, p_worker, p_via, p_kiosk, auth.uid()) returning id into v_id;
  update public.job_cards set started_at = coalesce(started_at, now()) where id = c.id;
  perform public.os_card_refresh(c.id);
  return v_id;
end;
$$;

revoke all on function public.os_worker_hour_cost(uuid), public.os_card_needs_check(uuid), public.os_card_checklist(uuid),
  public.os_card_good(uuid), public.os_card_prev_step(uuid), public.os_card_available(uuid), public.os_card_refresh(uuid),
  public.os_cards_refresh_bom(uuid), public.os_cards_plan(uuid), public.os_log_close(uuid, numeric, timestamptz),
  public.os_log_start(uuid, uuid, text, uuid) from public, anon, authenticated;
grant execute on function public.os_worker_hour_cost(uuid), public.os_card_needs_check(uuid), public.os_card_checklist(uuid),
  public.os_card_good(uuid), public.os_card_prev_step(uuid), public.os_card_available(uuid), public.os_card_refresh(uuid),
  public.os_cards_refresh_bom(uuid), public.os_cards_plan(uuid), public.os_log_close(uuid, numeric, timestamptz),
  public.os_log_start(uuid, uuid, text, uuid) to service_role;

-- Orders: cards when the materials lists lock; stop everything when the order is cancelled
create or replace function public.os_trg_order_cards()
returns trigger language plpgsql security definer set search_path = public as $$
declare t record;
begin
  if new.status = 'cancelled' and old.status is distinct from 'cancelled' then
    for t in select l.id from public.job_time_logs l join public.job_cards c on c.id = l.job_card_id
             where c.order_id = new.id and l.ended_at is null loop
      update public.job_time_logs set ended_at = now(),
             minutes = round(extract(epoch from now() - started_at) / 60.0, 1), via = 'system', note = 'Order cancelled'
      where id = t.id;
    end loop;
    update public.job_cards set status = 'cancelled', cancelled_at = now(), cancel_reason = 'Order cancelled'
    where order_id = new.id and status <> 'done' and status <> 'cancelled';
  elsif new.bom_status = 'locked' and old.bom_status is distinct from 'locked' then
    perform public.os_cards_plan(new.id);
  end if;
  return new;
end;
$$;
drop trigger if exists os_order_cards on public.orders;
create trigger os_order_cards after update of bom_status, status on public.orders
  for each row execute function public.os_trg_order_cards();

-- Outside work coming back makes the next in-house card ready
create or replace function public.os_trg_jw_line_cards()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.kind = 'pieces' and new.need_id is not null
     and (new.qty_back, new.qty_rejected) is distinct from (old.qty_back, old.qty_rejected) then
    perform public.os_cards_refresh_bom((select bom_id from public.job_work_needs where id = new.need_id));
  end if;
  return new;
end;
$$;
drop trigger if exists os_jw_line_cards on public.job_work_challan_lines;
create trigger os_jw_line_cards after update of qty_back, qty_rejected on public.job_work_challan_lines
  for each row execute function public.os_trg_jw_line_cards();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. The worker tablet (service only, called by the server route with the tablet's secret link)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_kiosk_find(p_token text)
returns public.production_kiosks language plpgsql security definer set search_path = public, extensions as $$
declare k public.production_kiosks;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{48}$' then return null; end if;
  select * into k from public.production_kiosks where token_hash = encode(digest(p_token, 'sha256'), 'hex') and is_active;
  if not found then return null; end if;
  update public.production_kiosks set last_seen_at = now() where id = k.id and (last_seen_at is null or last_seen_at < now() - interval '1 minute');
  return k;
end;
$$;

-- The worker behind a badge; wrong badges are counted and lock the tablet for 10 minutes after 10 tries
create or replace function public.os_kiosk_worker(p_kiosk uuid, p_badge text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  k public.production_kiosks;
  v uuid;
begin
  select * into k from public.production_kiosks where id = p_kiosk for update;
  if k.bad_badges >= 10 and k.bad_badges_since > now() - interval '10 minutes' then
    raise exception 'Too many wrong badges. Wait 10 minutes.';
  end if;
  select b.profile_id into v from public.worker_badges b join public.profiles p on p.id = b.profile_id
  where b.code = upper(btrim(coalesce(p_badge, ''))) and b.is_active and coalesce(p.is_active, true);
  if v is null then
    update public.production_kiosks set bad_badges = case when bad_badges_since > now() - interval '10 minutes' then bad_badges + 1 else 1 end,
           bad_badges_since = case when bad_badges_since > now() - interval '10 minutes' then bad_badges_since else now() end
    where id = p_kiosk;
    return null;
  end if;
  update public.production_kiosks set bad_badges = 0 where id = p_kiosk and bad_badges > 0;
  return v;
end;
$$;

create or replace function public.os_kiosk_card_json(p_card uuid, p_worker uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'id', c.id, 'number', c.number, 'kind', c.kind, 'order_number', o.number, 'description', c.description, 'note', c.note,
    'step', w.name, 'qty', c.qty, 'done', c.done_qty, 'available', public.os_card_available(c.id), 'status', c.status,
    'due_date', c.due_date, 'late', c.due_date < current_date and c.status <> 'done', 'mine', c.assigned_to = p_worker,
    'priority', c.priority,
    'waiting_for', case when c.status = 'waiting' then (select w2.name from public.work_centres w2
                        where w2.id = (public.os_card_prev_step(c.id)).work_centre_id) end,
    'working', (select coalesce(jsonb_agg(split_part(p.full_name, ' ', 1)), '[]') from public.job_time_logs t
                join public.profiles p on p.id = t.worker_id where t.job_card_id = c.id and t.ended_at is null))
  from public.job_cards c
  join public.work_centres w on w.id = c.work_centre_id
  left join public.orders o on o.id = c.order_id
  where c.id = p_card;
$$;

-- What the tablet shows. Without a badge: only the tablet's name and language.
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

-- Tablet actions: start | stop | material | problem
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
    insert into public.production_problems (kind, job_card_id, work_centre_id, kiosk_id, note, reported_by)
    values (p->>'kind', c.id, coalesce(c.work_centre_id, k.work_centre_ids[1]), k.id, left(nullif(btrim(p->>'note'), ''), 500), v_worker)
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

-- A photo of a problem, from the tablet
create or replace function public.os_kiosk_file_begin(p_token text, p_badge text, p_problem uuid, p_filename text, p_mime text, p_size bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.production_kiosks;
  v_worker uuid;
  a public.attachments;
  safe text := regexp_replace(coalesce(nullif(trim(p_filename), ''), 'photo'), '[^A-Za-z0-9._-]+', '-', 'g');
begin
  k := public.os_kiosk_find(p_token);
  if k.id is null then raise exception 'This tablet is not set up. Ask the supervisor.'; end if;
  v_worker := public.os_kiosk_worker(k.id, p_badge);
  if v_worker is null then raise exception 'Badge not recognised'; end if;
  if not exists (select 1 from public.production_problems where id = p_problem and kiosk_id = k.id and reported_by = v_worker
                   and created_at > now() - interval '1 hour') then
    raise exception 'File not found';
  end if;
  if p_size is null or p_size > 15 * 1024 * 1024 then raise exception 'Files can be at most 15 MB'; end if;
  if coalesce(p_mime, '') !~ '^image/(jpeg|png|webp|heic|heif)$' then raise exception 'Upload a photo'; end if;
  if (select count(*) from public.attachments where entity_type = 'production_problem' and entity_id = p_problem) >= 3 then
    raise exception 'Too many photos';
  end if;
  insert into public.attachments (entity_type, entity_id, path, filename, mime_type, size_bytes, label, version, status, uploaded_by)
  values ('production_problem', p_problem, 'production_problem/' || p_problem || '/' || gen_random_uuid() || '-' || left(safe, 100),
          p_filename, p_mime, p_size, 'Photo from the floor', 1, 'pending', v_worker)
  returning * into a;
  return jsonb_build_object('id', a.id, 'bucket', a.bucket, 'path', a.path);
end;
$$;

create or replace function public.os_kiosk_file_done(p_token text, p_badge text, p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  k public.production_kiosks;
  v_worker uuid;
begin
  k := public.os_kiosk_find(p_token);
  if k.id is null then raise exception 'This tablet is not set up. Ask the supervisor.'; end if;
  v_worker := public.os_kiosk_worker(k.id, p_badge);
  update public.attachments set status = 'ready'
  where id = p_id and entity_type = 'production_problem' and uploaded_by = v_worker and status = 'pending';
  if not found then raise exception 'File not found'; end if;
end;
$$;

revoke all on function public.os_kiosk_find(text), public.os_kiosk_worker(uuid, text), public.os_kiosk_card_json(uuid, uuid),
  public.os_kiosk_view(text, text), public.os_kiosk_act(text, text, text, jsonb),
  public.os_kiosk_file_begin(text, text, uuid, text, text, bigint), public.os_kiosk_file_done(text, text, uuid) from public, anon, authenticated;
grant execute on function public.os_kiosk_find(text), public.os_kiosk_worker(uuid, text), public.os_kiosk_card_json(uuid, uuid),
  public.os_kiosk_view(text, text), public.os_kiosk_act(text, text, text, jsonb),
  public.os_kiosk_file_begin(text, text, uuid, text, text, bigint), public.os_kiosk_file_done(text, text, uuid) to service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Supervisors, QC and the Factory Manager (from the web)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_job_card_update(p_card uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare c public.job_cards;
begin
  if not public.os_floor_runner() then raise exception 'Only supervisors can change job cards' using errcode = '42501'; end if;
  select * into c from public.job_cards where id = p_card for update;
  if not found or c.status = 'cancelled' then raise exception 'Job card not found'; end if;
  update public.job_cards set
    assigned_to = case when p ? 'assigned_to' then nullif(p->>'assigned_to', '')::uuid else assigned_to end,
    priority = case when p ? 'priority' then coalesce(nullif(p->>'priority', '')::int, 0) else priority end,
    note = case when p ? 'note' then nullif(btrim(p->>'note'), '') else note end,
    due_date = case when p ? 'due_date' then coalesce(nullif(p->>'due_date', '')::date, due_date) else due_date end
  where id = c.id;
end;
$$;

-- Record work for a worker without the tablet: start, stop, or add finished work with minutes
create or replace function public.os_job_card_record(p_card uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  c public.job_cards;
  t public.job_time_logs;
  v_worker uuid := nullif(p->>'worker_id', '')::uuid;
  v_min numeric := nullif(p->>'minutes', '')::numeric;
  v_log uuid;
begin
  if not public.os_floor_runner() then raise exception 'Only supervisors can record work' using errcode = '42501'; end if;
  select * into c from public.job_cards where id = p_card;
  if not found or c.status = 'cancelled' then raise exception 'Job card not found'; end if;
  if v_worker is null then raise exception 'Pick the worker'; end if;
  if p->>'action' = 'start' then
    perform public.os_log_start(c.id, v_worker, 'supervisor');
  elsif p->>'action' = 'stop' then
    select * into t from public.job_time_logs where worker_id = v_worker and job_card_id = c.id and ended_at is null;
    if not found then raise exception 'This worker is not working on this card'; end if;
    perform public.os_log_close(t.id, coalesce(nullif(p->>'pieces', '')::numeric, 0));
  elsif p->>'action' = 'add' then
    if v_min is null or v_min <= 0 or v_min > 16 * 60 then raise exception 'Enter the minutes worked (up to 16 hours)'; end if;
    if exists (select 1 from public.job_time_logs where worker_id = v_worker and ended_at is null) then
      raise exception 'Stop this worker''s running work first';
    end if;
    insert into public.job_time_logs (job_card_id, worker_id, started_at, via, created_by, note)
    values (c.id, v_worker, now() - make_interval(mins => v_min::int), 'supervisor', auth.uid(), nullif(btrim(p->>'note'), ''))
    returning id into v_log;
    perform public.os_log_close(v_log, coalesce(nullif(p->>'pieces', '')::numeric, 0));
  else
    raise exception 'Unknown action';
  end if;
end;
$$;

-- Scrap from the floor, or a reusable offcut back to the store (as its own batch)
create or replace function public.os_job_card_scrap(p_card uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  c public.job_cards;
  m public.cost_materials;
  v_item uuid := nullif(p->>'item_id', '')::uuid;
  v_lot uuid := nullif(p->>'lot_id', '')::uuid;
  v_qty numeric := nullif(p->>'qty', '')::numeric;
  v_wip uuid;
  v_new uuid;
begin
  if not public.os_floor_runner() then raise exception 'Only supervisors can record scrap' using errcode = '42501'; end if;
  select * into c from public.job_cards where id = p_card;
  if not found or c.order_id is null then raise exception 'Job card not found'; end if;
  select * into m from public.cost_materials where id = v_item;
  if not found then raise exception 'Pick the material'; end if;
  if v_qty is null or v_qty <= 0 then raise exception 'Enter the quantity'; end if;
  v_wip := public.os_plant_location(c.plant_id, 'wip');
  if p->>'kind' = 'scrap' then
    perform public.os_stock_move(v_item, v_lot, v_qty, v_wip, public.os_location('SCRAP'), 'scrap', null, c.order_id,
                                 'job_card', c.id, coalesce(nullif(btrim(p->>'note'), ''), 'Scrap from ' || c.number));
  elsif p->>'kind' = 'offcut' then
    insert into public.stock_lots (item_id, finish_option_id, lot_no, note)
    values (v_item, (select finish_option_id from public.stock_lots where id = v_lot),
            'OFFCUT-' || to_char(now(), 'YYMMDD') || '-' || substr(md5(random()::text), 1, 4), 'Offcut from ' || c.number)
    returning id into v_new;
    -- Out of the factory floor on the source batch, into the store as its own offcut batch
    perform public.os_stock_move(v_item, v_lot, v_qty, v_wip, public.os_location('ADJUST'), 'offcut', null, c.order_id,
                                 'job_card', c.id, coalesce(nullif(btrim(p->>'note'), ''), 'Offcut from ' || c.number));
    perform public.os_stock_move(v_item, v_new, v_qty, public.os_location('ADJUST'), public.os_plant_location(c.plant_id, 'store'),
                                 'offcut', null, null, 'job_card', c.id, 'Offcut from ' || c.number);
  else
    raise exception 'Pick scrap or offcut';
  end if;
  perform public.os_order_event(c.order_id, 'scrap', trim_scale(round(v_qty, 3)) || ' ' || m.unit || ' ' || m.name ||
    case p->>'kind' when 'scrap' then ' scrapped' else ' back to the store as an offcut' end || ' (' || c.number || ')');
end;
$$;

-- A quality check of finished pieces. Failed pieces wait for the Factory Manager.
create or replace function public.os_qc_inspect(p_card uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  c public.job_cards;
  v_checked numeric := nullif(p->>'qty_checked', '')::numeric;
  v_failed numeric := coalesce(nullif(p->>'qty_failed', '')::numeric, 0);
  v_open numeric;
  v_id uuid;
  v_req uuid;
  v_any_bad boolean;
begin
  if not public.os_qc_inspector() then raise exception 'Only QC can check pieces' using errcode = '42501'; end if;
  select * into c from public.job_cards where id = p_card for update;
  if not found or c.status = 'cancelled' then raise exception 'Job card not found'; end if;
  v_open := c.done_qty - coalesce((select sum(qty_checked) from public.qc_inspections where job_card_id = c.id), 0);
  if v_checked is null or v_checked <= 0 then raise exception 'Enter how many pieces you checked'; end if;
  if v_checked > v_open then raise exception 'Only % finished piece(s) are waiting for a check', trim_scale(round(greatest(v_open, 0), 3)); end if;
  if v_failed < 0 or v_failed > v_checked then raise exception 'Failed pieces must be between 0 and the pieces checked'; end if;
  select exists (select 1 from jsonb_array_elements(coalesce(p->'results', '[]')) r where (r->>'ok')::boolean is false) into v_any_bad;
  if v_any_bad and v_failed = 0 then raise exception 'A check item failed: enter how many pieces failed'; end if;
  if v_failed > 0 and nullif(btrim(p->>'cause'), '') is null then raise exception 'Say why the pieces failed'; end if;
  insert into public.qc_inspections (job_card_id, checklist_id, qty_checked, qty_passed, qty_failed, results, cause, note, inspected_by)
  values (c.id, coalesce(nullif(p->>'checklist_id', '')::uuid, public.os_card_checklist(c.id)), v_checked, v_checked - v_failed, v_failed,
          coalesce(p->'results', '[]'), nullif(btrim(p->>'cause'), ''), nullif(btrim(p->>'note'), ''), auth.uid())
  returning id into v_id;
  update public.job_cards set passed_qty = passed_qty + (v_checked - v_failed), failed_qty = failed_qty + v_failed where id = c.id;
  if v_failed > 0 then
    insert into public.rework_requests (inspection_id, job_card_id, order_id, qty, cause)
    values (v_id, c.id, c.order_id, v_failed, btrim(p->>'cause')) returning id into v_req;
    perform public.os_notify('production.rework_to_approve', trim_scale(round(v_failed, 3)) || ' piece(s) failed at ' ||
      (select name from public.work_centres where id = c.work_centre_id),
      c.number || ' · ' || coalesce((select number from public.orders where id = c.order_id), '') || ' · ' || btrim(p->>'cause'),
      '/production/rework', null, 'rework_request', v_req);
  end if;
  perform public.os_cards_refresh_bom(c.bom_id);
  return v_id;
end;
$$;

-- The Factory Manager decides failed pieces: rework (a new card), scrap, or use as is
create or replace function public.os_rework_decide(p_req uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  r public.rework_requests;
  c public.job_cards;
  v_card uuid;
  v_centre uuid;
  v_note text := nullif(btrim(p->>'note'), '');
begin
  if not public.os_floor_approver() then raise exception 'Only the Factory Manager can decide failed pieces' using errcode = '42501'; end if;
  select * into r from public.rework_requests where id = p_req for update;
  if not found or r.status <> 'to_approve' then raise exception 'Already decided'; end if;
  select * into c from public.job_cards where id = r.job_card_id;
  if p->>'decision' = 'rework' then
    v_centre := coalesce(nullif(p->>'work_centre_id', '')::uuid, c.work_centre_id);
    insert into public.job_cards (number, kind, order_id, order_line_id, bom_id, parent_card_id, rework_id, work_centre_id, plant_id,
                                  seq, description, note, qty, status, priority, planned_start, due_date, created_by)
    values (public.next_document_number('job_card'), 'rework', c.order_id, c.order_line_id, c.bom_id, c.id, r.id, v_centre, c.plant_id,
            c.seq, 'Rework: ' || c.description, coalesce(v_note, r.cause), r.qty, 'ready', greatest(c.priority, 1),
            current_date, current_date + 1, auth.uid())
    returning id into v_card;
    update public.rework_requests set status = 'rework', rework_card_id = v_card where id = r.id;
  elsif p->>'decision' = 'use_as_is' then
    if v_note is null then raise exception 'Say why the pieces can be used as they are'; end if;
    update public.job_cards set passed_qty = passed_qty + r.qty where id = c.id;
    update public.rework_requests set status = 'use_as_is' where id = r.id;
  elsif p->>'decision' = 'scrap' then
    if v_note is null then raise exception 'Say why the pieces are scrapped'; end if;
    update public.rework_requests set status = 'scrap' where id = r.id;
    perform public.os_notify('production.scrapped', trim_scale(round(r.qty, 3)) || ' piece(s) scrapped on ' ||
      coalesce((select number from public.orders where id = c.order_id), c.number),
      c.description || ' · ' || v_note || '. They have to be made again.', '/orders/' || c.order_id, null, 'order', c.order_id);
  else
    raise exception 'Pick rework, scrap or use as is';
  end if;
  update public.rework_requests set decided_by = auth.uid(), decided_at = now(), decision_note = v_note where id = r.id;
  if c.order_id is not null then
    perform public.os_order_event(c.order_id, 'rework', trim_scale(round(r.qty, 3)) || ' failed piece(s) of ' || c.description || ': ' ||
      case p->>'decision' when 'rework' then 'sent for rework' when 'scrap' then 'scrapped' else 'used as they are' end);
  end if;
  perform public.os_cards_refresh_bom(c.bom_id);
  return v_card;
end;
$$;

create or replace function public.os_material_request_add(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  c public.job_cards;
  v_id uuid;
begin
  if not public.os_floor_runner() then raise exception 'Only supervisors can ask for material here' using errcode = '42501'; end if;
  if nullif(p->>'job_card_id', '') is not null then select * into c from public.job_cards where id = (p->>'job_card_id')::uuid; end if;
  if nullif(btrim(p->>'description'), '') is null and nullif(p->>'item_id', '') is null then raise exception 'Say what material you need'; end if;
  insert into public.material_requests (job_card_id, order_id, work_centre_id, item_id, description, qty, unit, note, requested_by)
  values (c.id, c.order_id, c.work_centre_id, nullif(p->>'item_id', '')::uuid,
          coalesce(nullif(btrim(p->>'description'), ''), (select name from public.cost_materials where id = (p->>'item_id')::uuid)),
          nullif(p->>'qty', '')::numeric, nullif(btrim(p->>'unit'), ''), nullif(btrim(p->>'note'), ''), auth.uid())
  returning id into v_id;
  perform public.os_notify('production.material_request', 'Material asked for', coalesce(c.number || ' · ', '') ||
    coalesce(nullif(btrim(p->>'description'), ''), ''), '/stores/issue', null, 'material_request', v_id);
  return v_id;
end;
$$;

create or replace function public.os_material_request_close(p_id uuid, p_status text, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.os_stock_handler() or public.os_floor_runner()) then
    raise exception 'Only the stores or supervisors can close material requests' using errcode = '42501';
  end if;
  if p_status not in ('done', 'cancelled') then raise exception 'Pick done or cancelled'; end if;
  update public.material_requests set status = p_status, closed_by = auth.uid(), closed_at = now(), close_note = nullif(btrim(p_note), '')
  where id = p_id and status = 'open';
  if not found then raise exception 'Already closed'; end if;
end;
$$;

create or replace function public.os_problem_close(p_id uuid, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_floor_runner() then raise exception 'Only supervisors can close problems' using errcode = '42501'; end if;
  update public.production_problems set status = 'closed', closed_by = auth.uid(), closed_at = now(), close_note = nullif(btrim(p_note), '')
  where id = p_id and status = 'open';
  if not found then raise exception 'Already closed'; end if;
end;
$$;

-- Tablets: the Factory Manager sets them up and opens each one with its own secret link
create or replace function public.os_kiosk_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_floor_approver() then raise exception 'Only the Factory Manager can set up tablets' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Give the tablet a name'; end if;
  if coalesce(jsonb_array_length(p->'work_centre_ids'), 0) = 0 then raise exception 'Pick at least one work centre'; end if;
  if v_id is null then
    insert into public.production_kiosks (name, plant_id, work_centre_ids, lang, created_by)
    values (btrim(p->>'name'), nullif(p->>'plant_id', '')::uuid,
            array(select x::uuid from jsonb_array_elements_text(p->'work_centre_ids') x), coalesce(nullif(p->>'lang', ''), 'hi'), auth.uid())
    returning id into v_id;
  else
    update public.production_kiosks set name = btrim(p->>'name'), plant_id = nullif(p->>'plant_id', '')::uuid,
           work_centre_ids = array(select x::uuid from jsonb_array_elements_text(p->'work_centre_ids') x),
           lang = coalesce(nullif(p->>'lang', ''), lang), is_active = coalesce((p->>'is_active')::boolean, is_active)
    where id = v_id;
    if not found then raise exception 'Tablet not found'; end if;
  end if;
  return v_id;
end;
$$;

-- A new secret link for a tablet (the old one stops working)
create or replace function public.os_kiosk_link(p_id uuid)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_token text := encode(gen_random_bytes(24), 'hex');
begin
  if not public.os_floor_approver() then raise exception 'Only the Factory Manager can set up tablets' using errcode = '42501'; end if;
  update public.production_kiosks set token_hash = encode(digest(v_token, 'sha256'), 'hex'), bad_badges = 0 where id = p_id and is_active;
  if not found then raise exception 'Tablet not found'; end if;
  return v_token;
end;
$$;

-- Badges: a new code each time (a lost badge stops working)
create or replace function public.os_badge_issue(p_worker uuid)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare
  v_code text;
  v_alpha text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  i int;
begin
  if not public.os_badge_manager() then raise exception 'Only the Factory Manager or HR can give badges' using errcode = '42501'; end if;
  if not exists (select 1 from public.profiles where id = p_worker) then raise exception 'Person not found'; end if;
  loop
    v_code := '';
    for i in 1..10 loop v_code := v_code || substr(v_alpha, 1 + (get_byte(gen_random_bytes(1), 0) % 32), 1); end loop;
    exit when not exists (select 1 from public.worker_badges where code = v_code);
  end loop;
  insert into public.worker_badges (profile_id, code, issued_by) values (p_worker, v_code, auth.uid())
  on conflict (profile_id) do update set code = excluded.code, issued_at = now(), issued_by = excluded.issued_by, is_active = true;
  return v_code;
end;
$$;

create or replace function public.os_badge_stop(p_worker uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_badge_manager() then raise exception 'Only the Factory Manager or HR can stop badges' using errcode = '42501'; end if;
  update public.worker_badges set is_active = false where profile_id = p_worker;
end;
$$;

-- People for the floor pickers; badge codes only for those who print badges
create or replace function public.os_floor_workers(p_q text default null)
returns table (id uuid, full_name text, employee_id text, job_title text, department text, branch text, has_badge boolean,
               badge_code text, badge_issued_at timestamptz)
language sql stable security definer set search_path = public as $$
  select p.id, p.full_name, p.employee_id::text, p.job_title, p.department, p.branch, b.is_active is true,
         case when public.os_badge_manager() and b.is_active then b.code end, b.issued_at
  from public.profiles p left join public.worker_badges b on b.profile_id = p.id
  where (public.os_floor_runner() or public.os_badge_manager())
    and coalesce(p.is_active, true) and p.date_of_leaving is null
    and (p_q is null or btrim(p_q) = '' or p.full_name ilike '%' || btrim(p_q) || '%' or p.employee_id::text ilike '%' || btrim(p_q) || '%'
         or p.department ilike '%' || btrim(p_q) || '%')
  order by (b.is_active is true) desc, p.full_name
  limit 300;
$$;

-- Checklists (the Production Engineer)
create or replace function public.os_checklist_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
  x jsonb;
  v_n int := 0;
begin
  if not public.os_qc_editor() then raise exception 'Only the Production Engineer or QC can change checklists' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Give the checklist a name'; end if;
  if nullif(p->>'work_centre_id', '') is null then raise exception 'Pick the work centre'; end if;
  if v_id is null then
    insert into public.qc_checklists (name, work_centre_id, category_id, is_active, note)
    values (btrim(p->>'name'), (p->>'work_centre_id')::uuid, nullif(p->>'category_id', '')::uuid,
            coalesce((p->>'is_active')::boolean, true), nullif(btrim(p->>'note'), ''))
    returning id into v_id;
  else
    update public.qc_checklists set name = btrim(p->>'name'), work_centre_id = (p->>'work_centre_id')::uuid,
           category_id = nullif(p->>'category_id', '')::uuid, is_active = coalesce((p->>'is_active')::boolean, is_active),
           note = nullif(btrim(p->>'note'), '')
    where id = v_id;
    if not found then raise exception 'Checklist not found'; end if;
  end if;
  if p ? 'items' then
    delete from public.qc_checklist_items where checklist_id = v_id;
    for x in select * from jsonb_array_elements(p->'items') loop
      continue when nullif(btrim(x->>'label'), '') is null;
      v_n := v_n + 1;
      insert into public.qc_checklist_items (checklist_id, sort, label, kind, min_value, max_value, unit, required)
      values (v_id, v_n * 10, btrim(x->>'label'), coalesce(nullif(x->>'kind', ''), 'pass'), nullif(x->>'min_value', '')::numeric,
              nullif(x->>'max_value', '')::numeric, nullif(btrim(x->>'unit'), ''), coalesce((x->>'required')::boolean, true));
    end loop;
  end if;
  return v_id;
end;
$$;

-- Daily sweep: late cards, forgotten running work
create or replace function public.os_floor_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  c record;
  v_late int := 0;
  v_closed int := 0;
  v_max numeric := coalesce((select (value #>> '{}')::numeric from public.os_settings where key = 'production.max_log_hours'), 12);
begin
  if auth.uid() is not null and not public.os_is_top_exec() then raise exception 'Not allowed' using errcode = '42501'; end if;
  for c in select t.id, t.started_at from public.job_time_logs t
           where t.ended_at is null and t.started_at < now() - make_interval(hours => v_max::int) loop
    perform public.os_log_close(c.id, 0, c.started_at + make_interval(hours => v_max::int));
    update public.job_time_logs set via = 'system', note = 'Left running: stopped by the system at ' || v_max || ' hours' where id = c.id;
    v_closed := v_closed + 1;
  end loop;
  for c in select j.id, j.number, j.description, j.due_date, w.name as centre, o.number as order_number
           from public.job_cards j join public.work_centres w on w.id = j.work_centre_id left join public.orders o on o.id = j.order_id
           where j.status in ('waiting', 'ready', 'in_progress') and j.due_date < current_date and j.late_notified_at is null loop
    perform public.os_notify('production.card_late', 'Late at ' || c.centre || ': ' || c.number,
      coalesce(c.order_number || ' · ', '') || c.description || ' · was due ' || to_char(c.due_date, 'DD Mon'),
      '/production/cards/' || c.id, null, 'job_card', c.id);
    update public.job_cards set late_notified_at = now() where id = c.id;
    v_late := v_late + 1;
  end loop;
  return jsonb_build_object('late', v_late, 'closed', v_closed);
end;
$$;

revoke all on function public.os_job_card_update(uuid, jsonb), public.os_job_card_record(uuid, jsonb), public.os_job_card_scrap(uuid, jsonb),
  public.os_qc_inspect(uuid, jsonb), public.os_rework_decide(uuid, jsonb), public.os_material_request_add(jsonb),
  public.os_material_request_close(uuid, text, text), public.os_problem_close(uuid, text), public.os_kiosk_save(jsonb),
  public.os_kiosk_link(uuid), public.os_badge_issue(uuid), public.os_badge_stop(uuid), public.os_floor_workers(text),
  public.os_checklist_save(jsonb), public.os_floor_sweep() from public, anon;
grant execute on function public.os_job_card_update(uuid, jsonb), public.os_job_card_record(uuid, jsonb), public.os_job_card_scrap(uuid, jsonb),
  public.os_qc_inspect(uuid, jsonb), public.os_rework_decide(uuid, jsonb), public.os_material_request_add(jsonb),
  public.os_material_request_close(uuid, text, text), public.os_problem_close(uuid, text), public.os_kiosk_save(jsonb),
  public.os_kiosk_link(uuid), public.os_badge_issue(uuid), public.os_badge_stop(uuid), public.os_floor_workers(text),
  public.os_checklist_save(jsonb), public.os_floor_sweep() to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Lists the app reads
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace view public.job_card_list as
select c.id, c.number, c.kind, c.status, c.order_id, o.number as order_number, c.order_line_id, c.bom_id, c.route_step_id,
       c.parent_card_id, pc.number as parent_number, c.work_centre_id, w.code as work_centre_code, w.name as work_centre_name,
       c.plant_id, pl.code as plant_code, c.seq, c.description, c.note, c.qty, c.done_qty, c.passed_qty, c.failed_qty,
       public.os_card_available(c.id) as available_qty, public.os_card_good(c.id) as good_qty,
       public.os_card_needs_check(c.id) as needs_check,
       greatest(c.done_qty - coalesce((select sum(i.qty_checked) from public.qc_inspections i where i.job_card_id = c.id), 0), 0)
         * (case when public.os_card_needs_check(c.id) then 1 else 0 end) as to_check_qty,
       c.priority, c.assigned_to, ap.full_name as assigned_name, c.planned_start, c.due_date,
       (c.due_date < current_date and c.status in ('waiting', 'ready', 'in_progress')) as late,
       (select w2.name from public.work_centres w2 where w2.id = (public.os_card_prev_step(c.id)).work_centre_id) as prev_step_name,
       (select string_agg(p.full_name, ', ' order by t.started_at) from public.job_time_logs t join public.profiles p on p.id = t.worker_id
        where t.job_card_id = c.id and t.ended_at is null) as working_now,
       (select coalesce(sum(coalesce(t.minutes, extract(epoch from now() - t.started_at) / 60.0)), 0) from public.job_time_logs t
        where t.job_card_id = c.id) as minutes_total,
       c.started_at, c.finished_at, c.cancel_reason, c.created_at,
       public.os_floor_runner() as can_run, public.os_qc_inspector() as can_check
from public.job_cards c
join public.work_centres w on w.id = c.work_centre_id
left join public.orders o on o.id = c.order_id
left join public.plants pl on pl.id = c.plant_id
left join public.job_cards pc on pc.id = c.parent_card_id
left join public.profiles ap on ap.id = c.assigned_to
where public.os_floor_viewer() or (c.order_id is not null and public.os_order_visible(c.order_id) and public.os_bom_viewer());

create or replace view public.job_time_log_list as
select t.id, t.job_card_id, c.number as card_number, c.order_id, t.worker_id, p.full_name as worker_name, t.started_at, t.ended_at,
       coalesce(t.minutes, round(extract(epoch from now() - t.started_at) / 60.0, 1)) as minutes, t.pieces, t.via, t.note,
       k.name as kiosk_name,
       case when public.os_costing_viewer() or public.os_is_top_exec() then t.hour_cost end as hour_cost,
       case when public.os_costing_viewer() or public.os_is_top_exec() then t.cost end as cost
from public.job_time_logs t
join public.job_cards c on c.id = t.job_card_id
join public.profiles p on p.id = t.worker_id
left join public.production_kiosks k on k.id = t.kiosk_id
where public.os_floor_viewer();

create or replace view public.qc_checklist_list as
select k.id, k.name, k.work_centre_id, w.name as work_centre_name, k.category_id, pc.name as category_name, k.is_active, k.note,
       (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'label', i.label, 'kind', i.kind, 'min_value', i.min_value,
                 'max_value', i.max_value, 'unit', i.unit, 'required', i.required) order by i.sort), '[]')
        from public.qc_checklist_items i where i.checklist_id = k.id) as items,
       public.os_qc_editor() as can_edit
from public.qc_checklists k
join public.work_centres w on w.id = k.work_centre_id
left join public.product_categories pc on pc.id = k.category_id
where public.os_floor_viewer();

create or replace view public.qc_inspection_list as
select i.id, i.job_card_id, c.number as card_number, c.order_id, o.number as order_number, c.work_centre_id, w.name as work_centre_name,
       i.checklist_id, i.qty_checked, i.qty_passed, i.qty_failed, i.results, i.cause, i.note, i.inspected_by,
       p.full_name as inspected_by_name, i.created_at
from public.qc_inspections i
join public.job_cards c on c.id = i.job_card_id
join public.work_centres w on w.id = c.work_centre_id
left join public.orders o on o.id = c.order_id
left join public.profiles p on p.id = i.inspected_by
where public.os_floor_viewer();

create or replace view public.rework_request_list as
select r.id, r.job_card_id, c.number as card_number, c.description, c.work_centre_id, w.name as work_centre_name,
       r.order_id, o.number as order_number, r.qty, r.cause, r.status, r.decided_by, p.full_name as decided_by_name, r.decided_at,
       r.decision_note, r.rework_card_id, rc.number as rework_card_number, r.created_at, i.inspected_by,
       ip.full_name as inspected_by_name, public.os_floor_approver() as can_decide
from public.rework_requests r
join public.job_cards c on c.id = r.job_card_id
join public.work_centres w on w.id = c.work_centre_id
left join public.orders o on o.id = r.order_id
left join public.profiles p on p.id = r.decided_by
left join public.qc_inspections i on i.id = r.inspection_id
left join public.profiles ip on ip.id = i.inspected_by
left join public.job_cards rc on rc.id = r.rework_card_id
where public.os_floor_viewer();

create or replace view public.material_request_list as
select m.id, m.job_card_id, c.number as card_number, m.order_id, o.number as order_number, m.work_centre_id, w.name as work_centre_name,
       m.item_id, cm.name as item_name, m.description, m.qty, m.unit, m.note, m.status, m.requested_by, p.full_name as requested_by_name,
       k.name as kiosk_name, m.closed_by, cp.full_name as closed_by_name, m.closed_at, m.close_note, m.created_at,
       (public.os_stock_handler() or public.os_floor_runner()) as can_close
from public.material_requests m
left join public.job_cards c on c.id = m.job_card_id
left join public.orders o on o.id = m.order_id
left join public.work_centres w on w.id = m.work_centre_id
left join public.cost_materials cm on cm.id = m.item_id
left join public.profiles p on p.id = m.requested_by
left join public.profiles cp on cp.id = m.closed_by
left join public.production_kiosks k on k.id = m.kiosk_id
where public.os_floor_viewer() or public.os_stock_viewer();

create or replace view public.production_problem_list as
select x.id, x.kind, x.job_card_id, c.number as card_number, c.order_id, o.number as order_number, x.work_centre_id,
       w.name as work_centre_name, k.name as kiosk_name, x.note, x.reported_by, p.full_name as reported_by_name, x.status,
       x.closed_by, cp.full_name as closed_by_name, x.closed_at, x.close_note, x.created_at, public.os_floor_runner() as can_close
from public.production_problems x
left join public.job_cards c on c.id = x.job_card_id
left join public.orders o on o.id = c.order_id
left join public.work_centres w on w.id = x.work_centre_id
left join public.profiles p on p.id = x.reported_by
left join public.profiles cp on cp.id = x.closed_by
left join public.production_kiosks k on k.id = x.kiosk_id
where public.os_floor_viewer();

create or replace view public.production_kiosk_list as
select k.id, k.name, k.plant_id, pl.code as plant_code, pl.name as plant_name, k.work_centre_ids,
       (select string_agg(w.name, ', ' order by w.sort) from public.work_centres w where w.id = any (k.work_centre_ids)) as work_centre_names,
       k.lang, k.is_active, k.token_hash is not null as has_link, k.last_seen_at, k.created_at, public.os_floor_approver() as can_edit
from public.production_kiosks k
left join public.plants pl on pl.id = k.plant_id
where public.os_floor_runner() or public.os_badge_manager();

-- Each step of each order line, in order: in-house cards, outside work, bought-in parts
create or replace view public.order_step_progress as
select b.order_id, b.order_line_id, ol.description as line_description, ol.qty as line_qty, ol.sort as line_sort,
       r.id as route_step_id, r.seq, r.mode, w.id as work_centre_id, w.name as work_centre_name, r.note,
       c.id as card_id, c.number as card_number, c.status as card_status, c.done_qty, public.os_card_good(c.id) as good_qty,
       c.due_date, c.finished_at,
       (select string_agg(split_part(p.full_name, ' ', 1), ', ') from public.job_time_logs t join public.profiles p on p.id = t.worker_id
        where t.job_card_id = c.id and t.ended_at is null) as working_now,
       n.id as need_id, n.status as need_status, n.due_back,
       (select sum(l.qty_back - l.qty_rejected) from public.job_work_challan_lines l where l.need_id = n.id) as back_qty,
       case
         when r.mode = 'bought' then 'bought'
         when r.mode = 'in_house' then coalesce(c.status, 'not_planned')
         when n.status in ('open', 'on_challan') then 'to_send'
         when n.status = 'sent' then 'at_vendor'
         when n.status = 'back' then 'done'
         else 'not_planned'
       end as step_status
from public.order_boms b
join public.order_lines ol on ol.id = b.order_line_id
join public.order_route_steps r on r.bom_id = b.id
join public.work_centres w on w.id = r.work_centre_id
left join public.job_cards c on c.route_step_id = r.id and c.kind = 'make' and c.status <> 'cancelled'
left join public.job_work_needs n on n.route_step_id = r.id and n.status <> 'cancelled'
where b.is_current and b.status = 'locked'
  and (public.os_floor_viewer() or public.os_order_visible(b.order_id));

-- Planned against real cost per order: costing only
create or replace view public.order_cost_actual as
select o.id as order_id, o.number as order_number, o.amount_untaxed,
       (select sum(lc.planned_unit_cost * ol.qty) from public.order_lines ol join public.order_line_costs lc on lc.order_line_id = ol.id
        where ol.order_id = o.id) as planned_cost,
       coalesce((select sum(case when lt.kind = 'wip' then m.qty else 0 end * coalesce(m.unit_cost, 0))
                      - sum(case when lf.kind = 'wip' and lt.kind in ('store', 'adjust') then m.qty else 0 end * coalesce(m.unit_cost, 0))
                 from public.stock_moves m
                 join public.stock_locations lf on lf.id = m.from_location
                 join public.stock_locations lt on lt.id = m.to_location
                 where m.order_id = o.id), 0) as material_cost,
       coalesce((select sum(t.cost) from public.job_time_logs t join public.job_cards c on c.id = t.job_card_id where c.order_id = o.id), 0) as labour_cost,
       coalesce((select sum(t.minutes) from public.job_time_logs t join public.job_cards c on c.id = t.job_card_id where c.order_id = o.id), 0) as labour_minutes,
       coalesce((select sum(coalesce(l.rate, 0) * l.qty) from public.job_work_challan_lines l join public.job_work_challans ch on ch.id = l.challan_id
                 where l.order_id = o.id and l.kind = 'pieces' and ch.status in ('sent', 'partial', 'back')), 0) as outside_cost
from public.orders o
where (public.os_costing_viewer() or public.os_is_top_exec()) and o.status <> 'cancelled';

-- First-pass yield by work centre, last 30 days
create or replace view public.qc_yield as
select w.id as work_centre_id, w.name as work_centre_name, sum(i.qty_checked) as checked, sum(i.qty_passed) as passed,
       round(100.0 * sum(i.qty_passed) / nullif(sum(i.qty_checked), 0), 1) as first_pass_pct,
       (select x.cause from public.qc_inspections x join public.job_cards xc on xc.id = x.job_card_id
        where xc.work_centre_id = w.id and x.qty_failed > 0 and x.created_at > now() - interval '30 days'
        group by x.cause order by sum(x.qty_failed) desc limit 1) as top_cause
from public.qc_inspections i
join public.job_cards c on c.id = i.job_card_id
join public.work_centres w on w.id = c.work_centre_id
where i.created_at > now() - interval '30 days' and public.os_floor_viewer()
group by w.id, w.name;

do $$
declare v text;
begin
  foreach v in array array['job_card_list', 'job_time_log_list', 'qc_checklist_list', 'qc_inspection_list', 'rework_request_list',
                           'material_request_list', 'production_problem_list', 'production_kiosk_list', 'order_step_progress',
                           'order_cost_actual', 'qc_yield'] loop
    execute format('revoke all on public.%I from anon, public', v);
    execute format('grant select on public.%I to authenticated', v);
  end loop;
end $$;

-- Orders already locked before this phase get their cards now
do $$
declare o record;
begin
  for o in select id from public.orders where bom_status = 'locked' and status not in ('cancelled') and coalesce(imported, false) = false loop
    perform public.os_cards_plan(o.id);
  end loop;
end $$;

-- Floor workers (production access to their own work only) do not see stock, challans or their values
create or replace function public.os_stock_viewer()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (
    coalesce(public.os_has_permission('inventory', 'view'), false)
    or coalesce(public.os_has_permission('purchase', 'view'), false)
    or (public.os_bom_viewer() and coalesce(public.os_permission_scope('production', 'view'), '') <> 'own')
    or public.os_is_top_exec());
$$;
