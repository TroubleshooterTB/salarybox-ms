-- Phase 3b · Outside work, vendor link, vendor scores
-- Outside work (powder coating, pretreatment, cushions, wood work) is planned from each order's locked making steps.
-- Stores ticks what is ready, makes one job-work challan per vendor and process, sends it, and receives it back.
-- Material we supply (e.g. fabric to the cushion maker) moves to the vendor's own stock place and counts as used on
-- the order when the challan closes. Vendors get a secret link per document to confirm dates, report progress and
-- upload their invoice. Vendor scores come from deliveries, quality checks and outside work over the last 180 days.
-- Rates and values are visible to purchase, costing, accounts and the GM/MD only; stores sees quantities.
-- Additive only: no SalaryBox table is touched.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, numbering, files, reasons
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('jobwork.default_days', '5', 'Days a vendor usually keeps outside work when no lead time is set'),
  ('jobwork.score_min_on_time', '80', 'Vendors below this on-time % are flagged'),
  ('jobwork.score_max_rejected', '5', 'Vendors above this rejected % are flagged'),
  ('vendor_link.actions_per_hour', '30', 'Most actions one vendor link may make in an hour'),
  ('jobwork.challan_terms', '["Goods sent for job work under section 143 of the CGST Act. They remain our property.", "Return the processed goods with this challan number on your delivery challan.", "Goods are to be returned within one year of this challan.", "Tell us at once of any shortage or damage on receipt.", "Your invoice is paid only for pieces that pass our quality check."]', 'Lines printed at the foot of the job-work challan')
on conflict (key) do nothing;

insert into public.number_series (code, name, format, per_brand) values
  ('job_work_challan', 'Job-work challan', 'JWC/{FY}/{SEQ}', false)
on conflict (code) do nothing;

insert into public.attachment_entity_types (entity_type, module_code, table_name) values
  ('job_work_challan', 'inventory', null)
on conflict (entity_type) do nothing;

alter table public.stock_moves drop constraint if exists stock_moves_reason_check;
alter table public.stock_moves add constraint stock_moves_reason_check check (reason in
  ('receipt', 'qc_pass', 'qc_reject', 'issue', 'return', 'adjust', 'opening', 'transfer', 'scrap',
   'job_work_out', 'job_work_back', 'job_work_used'));

alter table public.order_events drop constraint if exists order_events_kind_check;
alter table public.order_events add constraint order_events_kind_check check (kind in
  ('booked', 'payment', 'payment_verified', 'payment_rejected', 'po_submitted', 'po_verified', 'po_rejected',
   'materials_saved', 'materials_approved', 'materials_reopened', 'site_saved', 'ready', 'released', 'override',
   'cancelled', 'note', 'imported',
   'tasks_created', 'task_done', 'task_skipped', 'design_assigned', 'design_output', 'design_approved',
   'design_declined', 'design_frozen', 'design_reopened', 'change_requested', 'change_decided',
   'bom_drafted', 'bom_checked', 'bom_locked', 'bom_reopened',
   'materials_reserved', 'materials_ready', 'materials_issued',
   'jobwork_sent', 'jobwork_back'));

-- A stock place per vendor for material they hold for us
alter table public.stock_locations add column if not exists vendor_id uuid references public.contacts(id);
create unique index if not exists stock_locations_vendor on public.stock_locations (vendor_id) where vendor_id is not null;

-- What the vendor told us on a purchase order
alter table public.purchase_orders add column if not exists vendor_confirmed_date date;
alter table public.purchase_orders add column if not exists vendor_proposed_date date;
alter table public.purchase_orders add column if not exists vendor_note text;
alter table public.purchase_orders add column if not exists vendor_updated_at timestamptz;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Outside work each vendor does, at an agreed rate
create table if not exists public.vendor_processes (
  id uuid primary key default gen_random_uuid(),
  vendor_id uuid not null references public.contacts(id) on delete cascade,
  work_centre_id uuid not null references public.work_centres(id),
  rate numeric(14,2) check (rate >= 0),
  unit text not null default 'piece' check (unit in ('piece', 'kg', 'sqft', 'set', 'm')),
  lead_days int check (lead_days >= 0),
  preferred boolean not null default false,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (vendor_id, work_centre_id)
);
create unique index if not exists vendor_processes_one_preferred on public.vendor_processes (work_centre_id) where preferred;

-- Outside work to send: one per outside-work making step of a locked materials list
create table if not exists public.job_work_needs (
  id uuid primary key default gen_random_uuid(),
  order_id uuid references public.orders(id) on delete set null,
  order_line_id uuid references public.order_lines(id) on delete set null,
  bom_id uuid references public.order_boms(id) on delete set null,
  route_step_id uuid references public.order_route_steps(id) on delete set null,
  work_centre_id uuid not null references public.work_centres(id),
  description text not null,
  qty numeric(14,3) not null check (qty > 0),
  unit text not null default 'piece',
  note text,
  vendor_id uuid references public.contacts(id),
  send_by date,
  due_back date,
  status text not null default 'open' check (status in ('open', 'on_challan', 'sent', 'back', 'cancelled')),
  notified_at timestamptz,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists job_work_needs_step on public.job_work_needs (route_step_id) where status <> 'cancelled';
create index if not exists job_work_needs_order on public.job_work_needs (order_id);

create table if not exists public.job_work_challans (
  id uuid primary key default gen_random_uuid(),
  number text unique,
  vendor_id uuid not null references public.contacts(id),
  work_centre_id uuid not null references public.work_centres(id),
  plant_id uuid references public.plants(id),
  status text not null default 'draft'
    check (status in ('draft', 'to_approve', 'approved', 'sent', 'partial', 'back', 'cancelled')),
  challan_date date,
  due_back date,
  transport text,
  notes text,
  flags text[] not null default '{}',
  total_value numeric(14,2) not null default 0,
  submitted_by uuid, submitted_at timestamptz,
  approved_by uuid, approved_at timestamptz, approval_note text,
  sent_by uuid, sent_at timestamptz,
  closed_at timestamptz,
  cancelled_at timestamptz, cancel_reason text,
  vendor_status text check (vendor_status in ('received', 'in_progress', 'ready')),
  vendor_status_at timestamptz,
  vendor_proposed_date date,
  vendor_note text,
  late_notified_at timestamptz,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.job_work_challan_lines (
  id uuid primary key default gen_random_uuid(),
  challan_id uuid not null references public.job_work_challans(id) on delete cascade,
  sort int not null default 10,
  kind text not null check (kind in ('pieces', 'material')),
  need_id uuid references public.job_work_needs(id) on delete set null,
  order_id uuid references public.orders(id) on delete set null,
  item_id uuid references public.cost_materials(id),
  lot_id uuid references public.stock_lots(id),
  description text not null,
  note text,
  hsn text,
  qty numeric(14,3) not null check (qty > 0),
  unit text not null default 'piece',
  rate numeric(14,2),
  agreed_rate numeric(14,2),
  value numeric(14,2) not null default 0 check (value >= 0),
  qty_back numeric(14,3) not null default 0,
  qty_rejected numeric(14,3) not null default 0,
  qty_returned numeric(14,3) not null default 0,     -- material: unused and brought back to the store
  qty_used numeric(14,3) not null default 0          -- material: used by the vendor on our order
);
create index if not exists job_work_challan_lines_challan on public.job_work_challan_lines (challan_id);

-- Each time goods come back from a vendor
create table if not exists public.job_work_returns (
  id uuid primary key default gen_random_uuid(),
  challan_id uuid not null references public.job_work_challans(id) on delete cascade,
  line_id uuid not null references public.job_work_challan_lines(id) on delete cascade,
  qty_ok numeric(14,3) not null default 0 check (qty_ok >= 0),
  qty_rejected numeric(14,3) not null default 0 check (qty_rejected >= 0),
  qty_returned numeric(14,3) not null default 0 check (qty_returned >= 0),
  reason text,
  vendor_challan_ref text,
  received_by uuid,
  received_at timestamptz not null default now()
);
create index if not exists job_work_returns_challan on public.job_work_returns (challan_id);

-- Secret links for vendors: only a hash of the token is kept
create table if not exists public.vendor_links (
  id uuid primary key default gen_random_uuid(),
  token_hash text not null unique,
  ref_type text not null check (ref_type in ('purchase_order', 'job_work_challan')),
  ref_id uuid not null,
  vendor_id uuid not null references public.contacts(id),
  created_by uuid,
  created_at timestamptz not null default now(),
  closed_at timestamptz,
  last_seen_at timestamptz,
  seen_count int not null default 0
);
create index if not exists vendor_links_ref on public.vendor_links (ref_type, ref_id);

create table if not exists public.vendor_link_events (
  id uuid primary key default gen_random_uuid(),
  link_id uuid not null references public.vendor_links(id) on delete cascade,
  ref_type text not null,
  ref_id uuid not null,
  action text not null,
  body text,
  meta jsonb,
  created_at timestamptz not null default now()
);
create index if not exists vendor_link_events_ref on public.vendor_link_events (ref_type, ref_id, created_at desc);
create index if not exists vendor_link_events_link on public.vendor_link_events (link_id, created_at desc);

alter table public.vendor_processes enable row level security;
alter table public.job_work_needs enable row level security;
alter table public.job_work_challans enable row level security;
alter table public.job_work_challan_lines enable row level security;
alter table public.job_work_returns enable row level security;
alter table public.vendor_links enable row level security;
alter table public.vendor_link_events enable row level security;
revoke all on public.vendor_processes, public.job_work_needs, public.job_work_challans, public.job_work_challan_lines,
  public.job_work_returns, public.vendor_links, public.vendor_link_events from anon, authenticated;

alter table public.job_work_needs add column if not exists updated_by uuid;
alter table public.job_work_challans add column if not exists updated_by uuid;

drop trigger if exists os_touch on public.vendor_processes;
create trigger os_touch before update on public.vendor_processes for each row execute function public.os_touch_updated();
drop trigger if exists os_touch on public.job_work_needs;
create trigger os_touch before update on public.job_work_needs for each row execute function public.os_touch_updated();
drop trigger if exists os_touch on public.job_work_challans;
create trigger os_touch before update on public.job_work_challans for each row execute function public.os_touch_updated();
drop trigger if exists os_audit on public.vendor_processes;
create trigger os_audit after insert or delete or update on public.vendor_processes for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_audit on public.job_work_challans;
create trigger os_audit after insert or delete or update on public.job_work_challans for each row execute function public.os_audit_trigger('id');

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Notifications
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('jobwork.to_send', 'inventory', 'Outside work to send', 'Order pieces are due to go to a vendor for outside work', false, 110),
  ('jobwork.to_approve', 'purchase', 'Outside work to approve', 'A job-work challan has no agreed rate or is above it', false, 111),
  ('jobwork.ready_to_collect', 'inventory', 'Outside work ready', 'A vendor says the outside work is ready to collect', false, 112),
  ('jobwork.late', 'purchase', 'Outside work late', 'Outside work is past the date it was due back', false, 113),
  ('jobwork.rejected', 'production', 'Outside work rejected', 'Pieces came back from a vendor and failed the check', true, 114),
  ('vendor.date_changed', 'purchase', 'Vendor changed a date', 'A vendor confirmed or proposed a new date by their link', false, 115),
  ('vendor.invoice_uploaded', 'accounts', 'Vendor invoice uploaded', 'A vendor uploaded their invoice by their link', false, 116)
on conflict (key) do nothing;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('jobwork.to_send', 'role', 'stores_keeper', '{in_app,push}'),
  ('jobwork.to_approve', 'role', 'purchase_manager', '{in_app,push}'),
  ('jobwork.ready_to_collect', 'role', 'stores_keeper', '{in_app,push}'),
  ('jobwork.ready_to_collect', 'role', 'logistics', '{in_app}'),
  ('jobwork.late', 'role', 'purchase_manager', '{in_app,push}'),
  ('jobwork.rejected', 'role', 'production_manager', '{in_app,push}'),
  ('jobwork.rejected', 'role', 'purchase_manager', '{in_app}'),
  ('vendor.date_changed', 'role', 'purchase_manager', '{in_app,push}'),
  ('vendor.invoice_uploaded', 'role', 'accountant', '{in_app}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Helpers
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- The vendor's own stock place, created on first use
create or replace function public.os_jobwork_location(p_vendor uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
begin
  select id into v_id from public.stock_locations where vendor_id = p_vendor;
  if v_id is null then
    insert into public.stock_locations (code, name, kind, vendor_id, sort)
    values ('JW-' || upper(left(replace(p_vendor::text, '-', ''), 10)),
            'At ' || coalesce((select name from public.contacts where id = p_vendor), 'vendor'), 'job_work', p_vendor, 500)
    returning id into v_id;
  end if;
  return v_id;
end;
$$;

-- The usual vendor for a process
create or replace function public.os_process_vendor(p_wc uuid)
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select vp.vendor_id from public.vendor_processes vp
  join public.vendor_profiles pr on pr.contact_id = vp.vendor_id and pr.is_active
  where vp.work_centre_id = p_wc order by vp.preferred desc, vp.rate nulls last limit 1;
$$;

revoke all on function public.os_jobwork_location(uuid), public.os_process_vendor(uuid) from public, anon, authenticated;
grant execute on function public.os_jobwork_location(uuid), public.os_process_vendor(uuid) to service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Planning outside work from the making steps
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_jobwork_plan(p_order uuid)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  s record;
  v_n int := 0;
  v_vendor uuid;
  v_lead int;
  v_default int := coalesce((select (value #>> '{}')::int from public.os_settings where key = 'jobwork.default_days'), 5);
begin
  -- Needs from older versions of a materials list that were never sent are dropped
  update public.job_work_needs n set status = 'cancelled', updated_at = now()
  where n.order_id = p_order and n.status = 'open'
    and (n.bom_id is null and n.route_step_id is not null
         or exists (select 1 from public.order_boms b where b.id = n.bom_id and not b.is_current));
  for s in
    select r.id as step_id, r.bom_id, r.work_centre_id, r.note, b.order_id, b.order_line_id, ol.qty,
           coalesce(nullif(btrim(ol.description), ''), 'Item') as description,
           coalesce(b.locked_at, now())::date as start_date,
           coalesce((select sum(r2.planned_days) from public.order_route_steps r2 where r2.bom_id = r.bom_id and r2.seq < r.seq), 0) as before_days,
           r.planned_days
    from public.order_boms b
    join public.order_route_steps r on r.bom_id = b.id and r.mode = 'job_work'
    join public.order_lines ol on ol.id = b.order_line_id
    where b.order_id = p_order and b.is_current and b.status = 'locked'
      and not exists (select 1 from public.job_work_needs n where n.route_step_id = r.id and n.status <> 'cancelled')
  loop
    v_vendor := public.os_process_vendor(s.work_centre_id);
    select coalesce(vp.lead_days, pr.lead_days) into v_lead
    from public.vendor_processes vp left join public.vendor_profiles pr on pr.contact_id = vp.vendor_id
    where vp.vendor_id = v_vendor and vp.work_centre_id = s.work_centre_id;
    insert into public.job_work_needs (order_id, order_line_id, bom_id, route_step_id, work_centre_id, description, qty,
                                       note, vendor_id, send_by, due_back)
    values (s.order_id, s.order_line_id, s.bom_id, s.step_id, s.work_centre_id, s.description, greatest(s.qty, 1),
            s.note, v_vendor, s.start_date + ceil(s.before_days)::int,
            s.start_date + ceil(s.before_days)::int + greatest(coalesce(v_lead, ceil(s.planned_days)::int, v_default), 1));
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;
revoke all on function public.os_jobwork_plan(uuid) from public, anon, authenticated;
grant execute on function public.os_jobwork_plan(uuid) to service_role;

create or replace function public.os_trg_order_jobwork()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.status = 'cancelled' and old.status is distinct from 'cancelled' then
    update public.job_work_needs set status = 'cancelled', updated_at = now()
    where order_id = new.id and status = 'open';
  elsif new.bom_status = 'locked' and old.bom_status is distinct from 'locked' then
    perform public.os_jobwork_plan(new.id);
  end if;
  return new;
end;
$$;
drop trigger if exists os_order_jobwork on public.orders;
create trigger os_order_jobwork after update of bom_status, status on public.orders
  for each row execute function public.os_trg_order_jobwork();

-- Outside work added by hand (a repair, a piece that is not on a materials list)
create or replace function public.os_jobwork_need_add(p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
  v_wc uuid := (p->>'work_centre_id')::uuid;
  v_qty numeric := nullif(p->>'qty', '')::numeric;
begin
  if not (public.os_stock_handler() or public.os_purchase_editor()) then
    raise exception 'Only stores or purchase can add outside work' using errcode = '42501';
  end if;
  if v_wc is null or not exists (select 1 from public.work_centres where id = v_wc) then raise exception 'Pick the process'; end if;
  if nullif(btrim(p->>'description'), '') is null then raise exception 'Say what goes out'; end if;
  if coalesce(v_qty, 0) <= 0 then raise exception 'Enter how many'; end if;
  insert into public.job_work_needs (order_id, work_centre_id, description, qty, unit, note, vendor_id, send_by, due_back, created_by)
  values (nullif(p->>'order_id', '')::uuid, v_wc, btrim(p->>'description'), v_qty, coalesce(nullif(p->>'unit', ''), 'piece'),
          nullif(btrim(p->>'note'), ''), coalesce(nullif(p->>'vendor_id', '')::uuid, public.os_process_vendor(v_wc)),
          coalesce(nullif(p->>'send_by', '')::date, current_date),
          coalesce(nullif(p->>'due_back', '')::date, current_date
                   + coalesce((select (value #>> '{}')::int from public.os_settings where key = 'jobwork.default_days'), 5)),
          auth.uid())
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.os_jobwork_need_update(p_need uuid, p jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  n public.job_work_needs;
begin
  if not (public.os_stock_handler() or public.os_purchase_editor()) then
    raise exception 'Only stores or purchase can change outside work' using errcode = '42501';
  end if;
  select * into n from public.job_work_needs where id = p_need for update;
  if not found or n.status <> 'open' then raise exception 'Only outside work not yet on a challan can change'; end if;
  if p ? 'vendor_id' and nullif(p->>'vendor_id', '') is not null and not public.os_purchase_editor()
     and not exists (select 1 from public.vendor_processes where vendor_id = (p->>'vendor_id')::uuid and work_centre_id = n.work_centre_id) then
    raise exception 'Stores can pick only vendors who do this work; purchase can pick any vendor' using errcode = '42501';
  end if;
  update public.job_work_needs set
    vendor_id = case when p ? 'vendor_id' then nullif(p->>'vendor_id', '')::uuid else vendor_id end,
    note = case when p ? 'note' then nullif(btrim(p->>'note'), '') else note end,
    send_by = case when p ? 'send_by' then coalesce(nullif(p->>'send_by', '')::date, send_by) else send_by end,
    due_back = case when p ? 'due_back' then coalesce(nullif(p->>'due_back', '')::date, due_back) else due_back end,
    status = case when (p->>'cancel')::boolean is true then 'cancelled' else status end
  where id = p_need;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Challans
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Flags for the Purchase Manager: no agreed rate, or above it
create or replace function public.os_jobwork_refresh(p_challan uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  c public.job_work_challans;
  v_flags text[] := '{}';
  l record;
begin
  select * into c from public.job_work_challans where id = p_challan;
  for l in select * from public.job_work_challan_lines where challan_id = p_challan and kind = 'pieces' order by sort loop
    if l.agreed_rate is null then
      v_flags := v_flags || ('No agreed rate: ' || l.description);
    elsif coalesce(l.rate, 0) > l.agreed_rate then
      v_flags := v_flags || ('Above the agreed rate: ' || l.description || ' (' || l.rate || ' vs ' || l.agreed_rate || ')');
    end if;
  end loop;
  update public.job_work_challans set flags = v_flags,
    total_value = coalesce((select sum(value) from public.job_work_challan_lines where challan_id = p_challan), 0)
  where id = p_challan;
end;
$$;
revoke all on function public.os_jobwork_refresh(uuid) from public, anon, authenticated;
grant execute on function public.os_jobwork_refresh(uuid) to service_role;

-- Tick needs → one challan per vendor and process
create or replace function public.os_jobwork_challan_make(p_needs uuid[], p_vendor uuid default null)
returns uuid[]
language plpgsql
security definer
set search_path = public
as $$
declare
  g record;
  r record;
  v_ids uuid[] := '{}';
  v_c uuid;
  v_rate numeric;
  v_sort int;
  v_value numeric;
begin
  if not (public.os_stock_handler() or public.os_purchase_editor()) then
    raise exception 'Only stores or purchase can make challans' using errcode = '42501';
  end if;
  if p_vendor is not null and not public.os_purchase_editor() then
    raise exception 'Only purchase can send work to a different vendor' using errcode = '42501';
  end if;
  if exists (select 1 from public.job_work_needs where id = any(p_needs) and status <> 'open') then
    raise exception 'Some of this outside work is already on a challan';
  end if;
  if exists (select 1 from public.job_work_needs where id = any(p_needs) and coalesce(p_vendor, vendor_id) is null) then
    raise exception 'Pick a vendor for every line first';
  end if;
  for g in
    select coalesce(p_vendor, n.vendor_id) as vendor_id, n.work_centre_id, max(n.due_back) as due_back
    from public.job_work_needs n where n.id = any(p_needs)
    group by 1, 2
  loop
    insert into public.job_work_challans (vendor_id, work_centre_id, plant_id, due_back, created_by)
    values (g.vendor_id, g.work_centre_id, public.os_default_plant(), g.due_back, auth.uid())
    returning id into v_c;
    select vp.rate into v_rate from public.vendor_processes vp where vp.vendor_id = g.vendor_id and vp.work_centre_id = g.work_centre_id;
    v_sort := 0;
    for r in
      select jn.* from public.job_work_needs jn
      where jn.id = any(p_needs) and coalesce(p_vendor, jn.vendor_id) = g.vendor_id and jn.work_centre_id = g.work_centre_id
      order by jn.note nulls last, jn.send_by, jn.created_at
    loop
      v_sort := v_sort + 10;
      v_value := coalesce((select round(oc.planned_unit_cost * r.qty, 2) from public.order_line_costs oc
                           where oc.order_line_id = r.order_line_id), 0);
      insert into public.job_work_challan_lines (challan_id, sort, kind, need_id, order_id, description, note, qty, unit,
                                                 rate, agreed_rate, value, hsn)
      values (v_c, v_sort, 'pieces', r.id, r.order_id, r.description, r.note, r.qty, r.unit, v_rate, v_rate, v_value, '9403');
      update public.job_work_needs set status = 'on_challan', vendor_id = g.vendor_id where id = r.id;
    end loop;
    perform public.os_jobwork_refresh(v_c);
    v_ids := v_ids || v_c;
  end loop;
  return v_ids;
end;
$$;

-- Edit a challan before it goes: dates, notes, rates (rate viewers), values, and material we supply
create or replace function public.os_jobwork_challan_save(p_challan uuid, p jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  c public.job_work_challans;
  x jsonb;
  l public.job_work_challan_lines;
  m public.cost_materials;
  v_rate_changed boolean := false;
  v_qty numeric;
begin
  if not (public.os_stock_handler() or public.os_purchase_editor()) then
    raise exception 'Only stores or purchase can change challans' using errcode = '42501';
  end if;
  select * into c from public.job_work_challans where id = p_challan for update;
  if not found then raise exception 'Challan not found'; end if;
  if c.status not in ('draft', 'to_approve', 'approved') then raise exception 'This challan has gone; it can no longer change'; end if;
  if p ? 'vendor_id' and nullif(p->>'vendor_id', '')::uuid is distinct from c.vendor_id then
    if not public.os_purchase_editor() then raise exception 'Only purchase can change the vendor' using errcode = '42501'; end if;
    update public.job_work_challans set vendor_id = (p->>'vendor_id')::uuid where id = p_challan;
    update public.job_work_challan_lines l set agreed_rate = vp.rate, rate = coalesce(vp.rate, l.rate)
    from public.vendor_processes vp
    where l.challan_id = p_challan and l.kind = 'pieces' and vp.vendor_id = (p->>'vendor_id')::uuid and vp.work_centre_id = c.work_centre_id;
    update public.job_work_challan_lines set agreed_rate = null
    where challan_id = p_challan and kind = 'pieces'
      and not exists (select 1 from public.vendor_processes vp where vp.vendor_id = (p->>'vendor_id')::uuid and vp.work_centre_id = c.work_centre_id);
    v_rate_changed := true;
  end if;
  update public.job_work_challans set
    due_back = case when p ? 'due_back' then coalesce(nullif(p->>'due_back', '')::date, due_back) else due_back end,
    transport = case when p ? 'transport' then nullif(btrim(p->>'transport'), '') else transport end,
    notes = case when p ? 'notes' then nullif(btrim(p->>'notes'), '') else notes end
  where id = p_challan;
  for x in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
    if nullif(x->>'id', '') is not null then
      select * into l from public.job_work_challan_lines where id = (x->>'id')::uuid and challan_id = p_challan for update;
      if not found then raise exception 'That line is not on this challan'; end if;
      if (x->>'remove')::boolean is true then
        if l.need_id is not null then update public.job_work_needs set status = 'open' where id = l.need_id; end if;
        delete from public.job_work_challan_lines where id = l.id;
        continue;
      end if;
      if x ? 'rate' and public.os_purchase_rates_viewer() and nullif(x->>'rate', '')::numeric is distinct from l.rate then
        update public.job_work_challan_lines set rate = nullif(x->>'rate', '')::numeric where id = l.id;
        v_rate_changed := true;
      end if;
      if x ? 'value' and public.os_purchase_rates_viewer() then
        update public.job_work_challan_lines set value = greatest(coalesce(nullif(x->>'value', '')::numeric, 0), 0) where id = l.id;
      end if;
      if x ? 'qty' then
        v_qty := nullif(x->>'qty', '')::numeric;
        if coalesce(v_qty, 0) <= 0 then raise exception 'Quantity must be more than zero'; end if;
        update public.job_work_challan_lines set qty = v_qty where id = l.id;
      end if;
      if x ? 'note' then update public.job_work_challan_lines set note = nullif(btrim(x->>'note'), '') where id = l.id; end if;
    elsif nullif(x->>'item_id', '') is not null then
      -- Material we supply to the vendor
      select * into m from public.cost_materials where id = (x->>'item_id')::uuid;
      if not found or not m.is_stocked then raise exception 'Pick a stock item'; end if;
      v_qty := nullif(x->>'qty', '')::numeric;
      if coalesce(v_qty, 0) <= 0 then raise exception 'Enter how much material goes'; end if;
      if m.track_lots and nullif(x->>'lot_id', '') is null then raise exception 'Pick the batch (shade) of %', m.name; end if;
      insert into public.job_work_challan_lines (challan_id, sort, kind, order_id, item_id, lot_id, description, qty, unit, value, hsn)
      values (p_challan, coalesce((select max(sort) from public.job_work_challan_lines where challan_id = p_challan), 0) + 10,
              'material', nullif(x->>'order_id', '')::uuid, m.id, nullif(x->>'lot_id', '')::uuid,
              m.name || coalesce(' · ' || (select coalesce(f.name, sl.lot_no) from public.stock_lots sl
                                            left join public.finish_options f on f.id = sl.finish_option_id
                                            where sl.id = nullif(x->>'lot_id', '')::uuid), ''),
              v_qty, m.unit, round(v_qty * coalesce((select avg_cost from public.stock_item_costs where item_id = m.id), 0), 2), m.hsn);
    end if;
  end loop;
  if not exists (select 1 from public.job_work_challan_lines where challan_id = p_challan) then
    raise exception 'A challan needs at least one line';
  end if;
  perform public.os_jobwork_refresh(p_challan);
  if v_rate_changed and c.status = 'approved' then
    update public.job_work_challans set status = 'draft', approved_at = null, approved_by = null where id = p_challan;
  end if;
end;
$$;

create or replace function public.os_jobwork_decide(p_challan uuid, p_approve boolean, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  c public.job_work_challans;
begin
  if not public.os_purchase_approver() then raise exception 'Only the Purchase Manager approves outside work' using errcode = '42501'; end if;
  select * into c from public.job_work_challans where id = p_challan for update;
  if not found or c.status not in ('draft', 'to_approve') then raise exception 'This challan is not waiting for approval'; end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Say why it is sent back'; end if;
  update public.job_work_challans set
    status = case when p_approve then 'approved' else 'draft' end,
    approved_by = case when p_approve then auth.uid() end, approved_at = case when p_approve then now() end,
    approval_note = nullif(btrim(p_note), '')
  where id = p_challan;
  perform public.os_notify('jobwork.to_send', case when p_approve then 'Outside work approved · ' else 'Outside work sent back · ' end
    || (select name from public.contacts where id = c.vendor_id),
    coalesce(nullif(btrim(p_note), ''), 'Ready to send'), '/stores/outside/' || p_challan, c.created_by, 'job_work_challan', p_challan);
end;
$$;

-- Send: a flagged challan goes to the Purchase Manager first; otherwise it is numbered and material moves out
create or replace function public.os_jobwork_send(p_challan uuid)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  c public.job_work_challans;
  l record;
  r public.stock_reservations;
  v_store uuid;
  v_vendor_loc uuid;
  v_left numeric;
  v_take numeric;
  v_number text;
begin
  if not (public.os_stock_handler() or public.os_purchase_editor()) then
    raise exception 'Only stores or purchase can send outside work' using errcode = '42501';
  end if;
  select * into c from public.job_work_challans where id = p_challan for update;
  if not found then raise exception 'Challan not found'; end if;
  if c.status not in ('draft', 'approved', 'to_approve') then raise exception 'This challan has already gone'; end if;
  perform public.os_jobwork_refresh(p_challan);
  select * into c from public.job_work_challans where id = p_challan;
  if cardinality(c.flags) > 0 and c.status <> 'approved' then
    if c.status = 'draft' then
      update public.job_work_challans set status = 'to_approve', submitted_by = auth.uid(), submitted_at = now() where id = p_challan;
      perform public.os_notify('jobwork.to_approve', 'Outside work to approve · ' || (select name from public.contacts where id = c.vendor_id),
        array_to_string(c.flags, '; '), '/purchase/outside/' || p_challan, null, 'job_work_challan', p_challan);
    end if;
    return 'to_approve';
  end if;
  v_store := public.os_plant_location(c.plant_id, 'store');
  v_vendor_loc := public.os_jobwork_location(c.vendor_id);
  v_number := public.next_document_number('job_work_challan');
  update public.job_work_challans set number = v_number, status = 'sent', challan_date = current_date,
    sent_by = auth.uid(), sent_at = now()
  where id = p_challan;
  for l in select * from public.job_work_challan_lines where challan_id = p_challan and kind = 'material' loop
    -- Use the order's kept-aside stock first, like giving material to the factory
    v_left := l.qty;
    if l.order_id is not null then
      for r in select * from public.stock_reservations where order_id = l.order_id and item_id = l.item_id
               and lot_id is not distinct from l.lot_id and status = 'active' and qty > 0 for update loop
        v_take := least(r.qty, v_left);
        update public.stock_reservations set qty = qty - v_take, issued_qty = issued_qty + v_take,
               status = case when qty - v_take <= 0 then 'done' else status end, updated_at = now()
        where id = r.id;
        v_left := v_left - v_take;
        exit when v_left <= 0;
      end loop;
    end if;
    if v_left > 0 and public.os_stock_free(l.item_id, l.lot_id) < v_left then
      raise exception 'Only % of % is free to send', round(greatest(public.os_stock_free(l.item_id, l.lot_id), 0), 3), l.description;
    end if;
    perform public.os_stock_move(l.item_id, l.lot_id, l.qty, v_store, v_vendor_loc, 'job_work_out', null, l.order_id,
                                 'job_work_challan', p_challan, v_number);
  end loop;
  update public.job_work_needs set status = 'sent'
  where id in (select need_id from public.job_work_challan_lines where challan_id = p_challan and need_id is not null);
  for l in select distinct order_id from public.job_work_challan_lines where challan_id = p_challan and order_id is not null loop
    perform public.os_order_event(l.order_id, 'jobwork_sent',
      (select name from public.work_centres where id = c.work_centre_id) || ' · sent to ' ||
      (select name from public.contacts where id = c.vendor_id) || ' on ' || v_number ||
      coalesce(', due back ' || to_char(c.due_back, 'DD Mon'), ''), null);
  end loop;
  return 'sent';
end;
$$;

create or replace function public.os_jobwork_cancel(p_challan uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  c public.job_work_challans;
begin
  if not (public.os_stock_handler() or public.os_purchase_editor()) then
    raise exception 'Only stores or purchase can cancel challans' using errcode = '42501';
  end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'Say why it is cancelled'; end if;
  select * into c from public.job_work_challans where id = p_challan for update;
  if not found then raise exception 'Challan not found'; end if;
  if c.status not in ('draft', 'to_approve', 'approved') then
    raise exception 'This challan has gone to the vendor; receive what comes back instead';
  end if;
  update public.job_work_challans set status = 'cancelled', cancelled_at = now(), cancel_reason = btrim(p_reason) where id = p_challan;
  update public.job_work_needs set status = 'open'
  where id in (select need_id from public.job_work_challan_lines where challan_id = p_challan and need_id is not null);
  update public.vendor_links set closed_at = now() where ref_type = 'job_work_challan' and ref_id = p_challan and closed_at is null;
end;
$$;

-- Goods back from the vendor. p: {vendor_challan_ref, lines: [{line_id, ok, rejected, returned, reason}]}
create or replace function public.os_jobwork_receive(p_challan uuid, p jsonb)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  c public.job_work_challans;
  l public.job_work_challan_lines;
  x jsonb;
  v_ok numeric;
  v_rej numeric;
  v_ret numeric;
  v_n int := 0;
  v_rejected numeric := 0;
  v_open boolean;
  v_vendor_loc uuid;
  v_left numeric;
  o record;
begin
  if not public.os_stock_handler() then raise exception 'Only the stores can receive outside work' using errcode = '42501'; end if;
  select * into c from public.job_work_challans where id = p_challan for update;
  if not found then raise exception 'Challan not found'; end if;
  if c.status not in ('sent', 'partial') then raise exception 'Only a challan that has gone can come back'; end if;
  v_vendor_loc := public.os_jobwork_location(c.vendor_id);
  for x in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
    select * into l from public.job_work_challan_lines where id = (x->>'line_id')::uuid and challan_id = p_challan for update;
    if not found then raise exception 'That line is not on this challan'; end if;
    v_ok := coalesce(nullif(x->>'ok', '')::numeric, 0);
    v_rej := coalesce(nullif(x->>'rejected', '')::numeric, 0);
    v_ret := coalesce(nullif(x->>'returned', '')::numeric, 0);
    continue when v_ok + v_rej + v_ret <= 0;
    if v_ok < 0 or v_rej < 0 or v_ret < 0 then raise exception 'Quantities cannot be negative'; end if;
    if l.kind = 'pieces' then
      if v_ret > 0 then raise exception 'Pieces come back as passed or rejected'; end if;
      if l.qty_back + v_ok + v_rej > l.qty then
        raise exception 'Only % of % are still out', l.qty - l.qty_back, l.description;
      end if;
      if v_rej > 0 and nullif(btrim(x->>'reason'), '') is null then raise exception 'Say what was wrong with the rejected %', l.description; end if;
      update public.job_work_challan_lines set qty_back = qty_back + v_ok + v_rej, qty_rejected = qty_rejected + v_rej where id = l.id;
      v_rejected := v_rejected + v_rej;
    else
      if v_ok > 0 or v_rej > 0 then raise exception 'Material comes back as unused, brought back to the store'; end if;
      if l.qty_returned + l.qty_used + v_ret > l.qty then
        raise exception 'Only % of % is still at the vendor', l.qty - l.qty_returned - l.qty_used, l.description;
      end if;
      perform public.os_stock_move(l.item_id, l.lot_id, v_ret, v_vendor_loc, public.os_plant_location(c.plant_id, 'store'),
                                   'job_work_back', null, l.order_id, 'job_work_challan', p_challan, c.number);
      update public.job_work_challan_lines set qty_returned = qty_returned + v_ret where id = l.id;
    end if;
    insert into public.job_work_returns (challan_id, line_id, qty_ok, qty_rejected, qty_returned, reason, vendor_challan_ref, received_by)
    values (p_challan, l.id, v_ok, v_rej, v_ret, nullif(btrim(x->>'reason'), ''), nullif(btrim(p->>'vendor_challan_ref'), ''), auth.uid());
    v_n := v_n + 1;
  end loop;
  if v_n = 0 then raise exception 'Enter what came back'; end if;

  -- Pieces fully back close their need
  update public.job_work_needs n set status = 'back'
  from public.job_work_challan_lines jl
  where jl.challan_id = p_challan and jl.need_id = n.id and jl.qty_back >= jl.qty and n.status = 'sent';

  select exists (select 1 from public.job_work_challan_lines where challan_id = p_challan and kind = 'pieces' and qty_back < qty)
    into v_open;
  if not v_open then
    -- Everything is back: material still at the vendor counts as used on the order
    for l in select * from public.job_work_challan_lines where challan_id = p_challan and kind = 'material'
             and qty - qty_returned - qty_used > 0 loop
      v_left := l.qty - l.qty_returned - l.qty_used;
      perform public.os_stock_move(l.item_id, l.lot_id, v_left, v_vendor_loc, public.os_plant_location(c.plant_id, 'wip'),
                                   'job_work_used', null, l.order_id, 'job_work_challan', p_challan, c.number);
      update public.job_work_challan_lines set qty_used = qty_used + v_left where id = l.id;
    end loop;
    update public.job_work_challans set status = 'back', closed_at = now() where id = p_challan;
    update public.vendor_links set closed_at = now() where ref_type = 'job_work_challan' and ref_id = p_challan and closed_at is null;
  else
    update public.job_work_challans set status = 'partial' where id = p_challan;
  end if;

  for o in select distinct order_id from public.job_work_challan_lines where challan_id = p_challan and order_id is not null loop
    perform public.os_order_event(o.order_id, 'jobwork_back',
      (select name from public.work_centres where id = c.work_centre_id) || ' · back from ' ||
      (select name from public.contacts where id = c.vendor_id) || ' (' || c.number || ')' ||
      case when v_rejected > 0 then ', ' || trim_scale(v_rejected) || ' rejected' else '' end, null);
  end loop;
  if v_rejected > 0 then
    perform public.os_notify('jobwork.rejected', 'Outside work rejected · ' || c.number,
      trim_scale(v_rejected) || ' piece' || case when v_rejected = 1 then '' else 's' end || ' from ' ||
      (select name from public.contacts where id = c.vendor_id) || ' failed the check',
      '/stores/outside/' || p_challan, null, 'job_work_challan', p_challan);
  end if;
  return case when v_open then 'partial' else 'back' end;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Vendor processes
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_vendor_process_save(p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
  v_vendor uuid := (p->>'vendor_id')::uuid;
  v_wc uuid := (p->>'work_centre_id')::uuid;
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can set vendor rates' using errcode = '42501'; end if;
  if not exists (select 1 from public.vendor_profiles where contact_id = v_vendor) then raise exception 'Vendor not found'; end if;
  if not exists (select 1 from public.work_centres where id = v_wc) then raise exception 'Pick the process'; end if;
  if (p->>'preferred')::boolean is true then
    update public.vendor_processes set preferred = false where work_centre_id = v_wc and vendor_id <> v_vendor;
  end if;
  insert into public.vendor_processes (vendor_id, work_centre_id, rate, unit, lead_days, preferred, notes, updated_by)
  values (v_vendor, v_wc, nullif(p->>'rate', '')::numeric, coalesce(nullif(p->>'unit', ''), 'piece'),
          nullif(p->>'lead_days', '')::int, coalesce((p->>'preferred')::boolean, false), nullif(btrim(p->>'notes'), ''), auth.uid())
  on conflict (vendor_id, work_centre_id) do update set
    rate = excluded.rate, unit = excluded.unit, lead_days = excluded.lead_days, preferred = excluded.preferred,
    notes = excluded.notes, updated_by = auth.uid()
  returning id into v_id;
  -- Open outside work without a vendor picks up the preferred one
  update public.job_work_needs set vendor_id = v_vendor
  where status = 'open' and vendor_id is null and work_centre_id = v_wc;
  return v_id;
end;
$$;

create or replace function public.os_vendor_process_remove(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can change vendor rates' using errcode = '42501'; end if;
  delete from public.vendor_processes where id = p_id;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Vendor links
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- A new link replaces any earlier one for the same document; the token is shown once and never stored
create or replace function public.os_vendor_link_create(p_ref_type text, p_ref_id uuid)
returns text
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_vendor uuid;
  v_status text;
  v_token text;
begin
  if p_ref_type = 'purchase_order' then
    if not public.os_purchase_editor() then raise exception 'Only purchase can share purchase orders' using errcode = '42501'; end if;
    select vendor_id, status into v_vendor, v_status from public.purchase_orders where id = p_ref_id;
    if v_status not in ('approved', 'sent', 'partial') then raise exception 'Share the link once the purchase order is approved'; end if;
  elsif p_ref_type = 'job_work_challan' then
    if not (public.os_stock_handler() or public.os_purchase_editor()) then
      raise exception 'Only stores or purchase can share challans' using errcode = '42501';
    end if;
    select vendor_id, status into v_vendor, v_status from public.job_work_challans where id = p_ref_id;
    if v_status not in ('sent', 'partial') then raise exception 'Share the link once the challan has gone'; end if;
  else
    raise exception 'Unknown document';
  end if;
  if v_vendor is null then raise exception 'Document not found'; end if;
  update public.vendor_links set closed_at = now() where ref_type = p_ref_type and ref_id = p_ref_id and closed_at is null;
  v_token := encode(gen_random_bytes(24), 'hex');
  insert into public.vendor_links (token_hash, ref_type, ref_id, vendor_id, created_by)
  values (encode(digest(v_token, 'sha256'), 'hex'), p_ref_type, p_ref_id, v_vendor, auth.uid());
  return v_token;
end;
$$;

-- Service only: find an open link by token
create or replace function public.os_vendor_link_find(p_token text)
returns public.vendor_links
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  k public.vendor_links;
  v_status text;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{48}$' then return null; end if;
  select * into k from public.vendor_links where token_hash = encode(digest(p_token, 'sha256'), 'hex');
  if not found or k.closed_at is not null then return null; end if;
  -- Close links whose document has finished
  if k.ref_type = 'purchase_order' then
    select status into v_status from public.purchase_orders where id = k.ref_id;
    if v_status in ('received', 'cancelled') then update public.vendor_links set closed_at = now() where id = k.id; return null; end if;
  else
    select status into v_status from public.job_work_challans where id = k.ref_id;
    if v_status in ('back', 'cancelled') then update public.vendor_links set closed_at = now() where id = k.id; return null; end if;
  end if;
  return k;
end;
$$;

-- Service only: what the vendor sees. No other vendor's data, no costs other than their own rates.
create or replace function public.os_vendor_link_view(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  k public.vendor_links;
  v jsonb;
  v_company jsonb;
begin
  k := public.os_vendor_link_find(p_token);
  if k.id is null then return null; end if;
  update public.vendor_links set last_seen_at = now(), seen_count = seen_count + 1 where id = k.id;
  select jsonb_build_object('name', coalesce(value->>'legal_name', 'Minimal Stroke Studio Pvt. Ltd.'), 'phone', value->>'phone',
                            'email', value->>'email')
    into v_company from public.os_settings where key = 'company.profile';
  v_company := coalesce(v_company, jsonb_build_object('name', 'Minimal Stroke Studio Pvt. Ltd.'));
  if k.ref_type = 'purchase_order' then
    select jsonb_build_object(
      'kind', 'purchase_order', 'number', po.number, 'status', po.status, 'order_date', po.order_date, 'due_date', po.due_date,
      'vendor_name', c.name, 'confirmed_date', po.vendor_confirmed_date, 'proposed_date', po.vendor_proposed_date,
      'vendor_note', po.vendor_note, 'deliver_to', pl.name, 'deliver_address', pl.address,
      'lines', coalesce((select jsonb_agg(jsonb_build_object(
          'description', coalesce(l.description, ''), 'vendor_code', l.vendor_code,
          'shade', f.name, 'qty', l.qty, 'unit', l.unit, 'rate', l.rate, 'due_date', coalesce(l.due_date, po.due_date),
          'received', l.received_qty) order by l.sort)
        from public.purchase_order_lines l left join public.finish_options f on f.id = l.finish_option_id where l.po_id = po.id), '[]'),
      'total', po.total)
    into v
    from public.purchase_orders po join public.contacts c on c.id = po.vendor_id left join public.plants pl on pl.id = po.plant_id
    where po.id = k.ref_id;
  else
    select jsonb_build_object(
      'kind', 'job_work_challan', 'number', ch.number, 'status', ch.status, 'challan_date', ch.challan_date, 'due_date', ch.due_back,
      'vendor_name', c.name, 'process', w.name, 'vendor_status', ch.vendor_status, 'proposed_date', ch.vendor_proposed_date,
      'vendor_note', ch.vendor_note, 'return_to', pl.name, 'return_address', pl.address,
      'lines', coalesce((select jsonb_agg(jsonb_build_object(
          'description', l.description, 'note', l.note, 'kind', l.kind, 'qty', l.qty, 'unit', l.unit,
          'rate', case when l.kind = 'pieces' then l.rate end, 'back', l.qty_back + l.qty_returned) order by l.sort)
        from public.job_work_challan_lines l where l.challan_id = ch.id), '[]'))
    into v
    from public.job_work_challans ch join public.contacts c on c.id = ch.vendor_id
    join public.work_centres w on w.id = ch.work_centre_id left join public.plants pl on pl.id = ch.plant_id
    where ch.id = k.ref_id;
  end if;
  return v || jsonb_build_object('company', v_company,
    'files', coalesce((select jsonb_agg(jsonb_build_object('filename', a.filename, 'label', a.label, 'at', a.created_at) order by a.created_at)
                       from public.attachments a where a.entity_type = k.ref_type and a.entity_id = k.ref_id and a.status = 'ready'
                         and a.uploaded_by is null), '[]'),
    'history', coalesce((select jsonb_agg(jsonb_build_object('action', e.action, 'body', e.body, 'at', e.created_at) order by e.created_at desc)
                         from (select * from public.vendor_link_events where link_id = k.id order by created_at desc limit 20) e), '[]'));
end;
$$;

-- Service only: a vendor action. p_action: confirm | propose | progress | note
create or replace function public.os_vendor_link_act(p_token text, p_action text, p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  k public.vendor_links;
  v_limit int := coalesce((select (value #>> '{}')::int from public.os_settings where key = 'vendor_link.actions_per_hour'), 30);
  v_date date;
  v_note text := left(nullif(btrim(p->>'note'), ''), 500);
  v_status text := p->>'status';
  v_number text;
  v_vendor text;
  v_body text;
  v_link text;
begin
  k := public.os_vendor_link_find(p_token);
  if k.id is null then raise exception 'This link has expired or the work is finished'; end if;
  if (select count(*) from public.vendor_link_events where link_id = k.id and created_at > now() - interval '1 hour') >= v_limit then
    raise exception 'Too many updates from this link; please try again in an hour';
  end if;
  v_vendor := (select name from public.contacts where id = k.vendor_id);
  if p_action in ('confirm', 'propose') then
    v_date := nullif(p->>'date', '')::date;
    if v_date is null then raise exception 'Pick a date'; end if;
    if v_date < current_date then raise exception 'The date cannot be in the past'; end if;
    if p_action = 'propose' and v_note is null then raise exception 'Say why the date changes'; end if;
  elsif p_action = 'progress' then
    if k.ref_type <> 'job_work_challan' or v_status not in ('received', 'in_progress', 'ready') then raise exception 'Pick a progress step'; end if;
  elsif p_action = 'note' then
    if v_note is null then raise exception 'Write a message'; end if;
  else
    raise exception 'Unknown action';
  end if;

  if k.ref_type = 'purchase_order' then
    select number into v_number from public.purchase_orders where id = k.ref_id;
    v_link := '/purchase/orders/' || k.ref_id;
    if p_action = 'confirm' then
      update public.purchase_orders set vendor_confirmed_date = v_date, vendor_proposed_date = null,
        vendor_note = coalesce(v_note, vendor_note), vendor_updated_at = now() where id = k.ref_id;
    elsif p_action = 'propose' then
      update public.purchase_orders set vendor_proposed_date = v_date, vendor_note = v_note, vendor_updated_at = now() where id = k.ref_id;
    elsif p_action = 'note' then
      update public.purchase_orders set vendor_note = v_note, vendor_updated_at = now() where id = k.ref_id;
    end if;
  else
    select number into v_number from public.job_work_challans where id = k.ref_id;
    v_link := '/purchase/outside/' || k.ref_id;
    if p_action = 'confirm' then
      update public.job_work_challans set vendor_proposed_date = v_date, vendor_note = coalesce(v_note, vendor_note) where id = k.ref_id;
    elsif p_action = 'propose' then
      update public.job_work_challans set vendor_proposed_date = v_date, vendor_note = v_note where id = k.ref_id;
    elsif p_action = 'progress' then
      update public.job_work_challans set vendor_status = v_status, vendor_status_at = now(),
        vendor_note = coalesce(v_note, vendor_note) where id = k.ref_id;
    elsif p_action = 'note' then
      update public.job_work_challans set vendor_note = v_note where id = k.ref_id;
    end if;
  end if;

  v_body := case p_action
    when 'confirm' then 'Confirmed delivery by ' || to_char(v_date, 'DD Mon YYYY')
    when 'propose' then 'Proposed a new date: ' || to_char(v_date, 'DD Mon YYYY') || ' · ' || v_note
    when 'progress' then case v_status when 'received' then 'Received the goods' when 'in_progress' then 'Work in progress'
                                       else 'Ready to collect' end || coalesce(' · ' || v_note, '')
    else v_note end;
  insert into public.vendor_link_events (link_id, ref_type, ref_id, action, body, meta)
  values (k.id, k.ref_type, k.ref_id, p_action, v_body, jsonb_strip_nulls(jsonb_build_object('date', v_date, 'status', v_status)));

  if p_action in ('confirm', 'propose') then
    perform public.os_notify('vendor.date_changed', v_vendor || ' · ' || coalesce(v_number, ''), v_body, v_link, null, k.ref_type, k.ref_id);
  elsif p_action = 'progress' and v_status = 'ready' then
    perform public.os_notify('jobwork.ready_to_collect', 'Ready to collect · ' || v_vendor, coalesce(v_number, '') || coalesce(' · ' || v_note, ''),
      '/stores/outside/' || k.ref_id, null, k.ref_type, k.ref_id);
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- Service only: reserve a file path for a vendor upload, then mark it ready
create or replace function public.os_vendor_link_file_begin(p_token text, p_kind text, p_filename text, p_mime text, p_size bigint)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  k public.vendor_links;
  safe text := regexp_replace(coalesce(nullif(trim(p_filename), ''), 'file'), '[^A-Za-z0-9._-]+', '-', 'g');
  a public.attachments;
begin
  k := public.os_vendor_link_find(p_token);
  if k.id is null then raise exception 'This link has expired or the work is finished'; end if;
  if p_kind not in ('invoice', 'photo') then raise exception 'Unknown file kind'; end if;
  if p_size is null or p_size > 15 * 1024 * 1024 then raise exception 'Files can be at most 15 MB'; end if;
  if coalesce(p_mime, '') !~ '^(image/(jpeg|png|webp|heic|heif)|application/pdf)$' then raise exception 'Upload a photo or a PDF'; end if;
  if (select count(*) from public.attachments where entity_type = k.ref_type and entity_id = k.ref_id and uploaded_by is null
        and created_at > now() - interval '1 day') >= 20 then
    raise exception 'Too many files today from this link';
  end if;
  insert into public.attachments (entity_type, entity_id, path, filename, mime_type, size_bytes, label, version, status)
  values (k.ref_type, k.ref_id, k.ref_type || '/' || k.ref_id || '/vendor-' || gen_random_uuid() || '-' || left(safe, 100),
          p_filename, p_mime, p_size, case p_kind when 'invoice' then 'Vendor invoice' else 'Vendor photo' end, 1, 'pending')
  returning * into a;
  return jsonb_build_object('id', a.id, 'bucket', a.bucket, 'path', a.path);
end;
$$;

create or replace function public.os_vendor_link_file_done(p_token text, p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  k public.vendor_links;
  a public.attachments;
  v_number text;
begin
  k := public.os_vendor_link_find(p_token);
  if k.id is null then raise exception 'This link has expired or the work is finished'; end if;
  update public.attachments set status = 'ready'
  where id = p_id and entity_type = k.ref_type and entity_id = k.ref_id and status = 'pending' and uploaded_by is null
  returning * into a;
  if a.id is null then raise exception 'File not found'; end if;
  insert into public.vendor_link_events (link_id, ref_type, ref_id, action, body)
  values (k.id, k.ref_type, k.ref_id, case when a.label = 'Vendor invoice' then 'invoice' else 'photo' end,
          case when a.label = 'Vendor invoice' then 'Uploaded the invoice' else 'Uploaded a photo' end || ' · ' || a.filename);
  if a.label = 'Vendor invoice' then
    v_number := case k.ref_type when 'purchase_order' then (select number from public.purchase_orders where id = k.ref_id)
                                else (select number from public.job_work_challans where id = k.ref_id) end;
    perform public.os_notify('vendor.invoice_uploaded', 'Vendor invoice · ' || (select name from public.contacts where id = k.vendor_id),
      coalesce(v_number, '') || ' · ' || a.filename,
      case k.ref_type when 'purchase_order' then '/purchase/orders/' else '/purchase/outside/' end || k.ref_id, null, k.ref_type, k.ref_id);
  end if;
end;
$$;

revoke all on function public.os_vendor_link_find(text), public.os_vendor_link_view(text), public.os_vendor_link_act(text, text, jsonb),
  public.os_vendor_link_file_begin(text, text, text, text, bigint), public.os_vendor_link_file_done(text, uuid)
  from public, anon, authenticated;
grant execute on function public.os_vendor_link_find(text), public.os_vendor_link_view(text), public.os_vendor_link_act(text, text, jsonb),
  public.os_vendor_link_file_begin(text, text, text, text, bigint), public.os_vendor_link_file_done(text, uuid) to service_role;

-- Staff RPCs
revoke all on function public.os_jobwork_need_add(jsonb), public.os_jobwork_need_update(uuid, jsonb),
  public.os_jobwork_challan_make(uuid[], uuid), public.os_jobwork_challan_save(uuid, jsonb), public.os_jobwork_decide(uuid, boolean, text),
  public.os_jobwork_send(uuid), public.os_jobwork_cancel(uuid, text), public.os_jobwork_receive(uuid, jsonb),
  public.os_vendor_process_save(jsonb), public.os_vendor_process_remove(uuid), public.os_vendor_link_create(text, uuid)
  from public, anon;
grant execute on function public.os_jobwork_need_add(jsonb), public.os_jobwork_need_update(uuid, jsonb),
  public.os_jobwork_challan_make(uuid[], uuid), public.os_jobwork_challan_save(uuid, jsonb), public.os_jobwork_decide(uuid, boolean, text),
  public.os_jobwork_send(uuid), public.os_jobwork_cancel(uuid, text), public.os_jobwork_receive(uuid, jsonb),
  public.os_vendor_process_save(jsonb), public.os_vendor_process_remove(uuid), public.os_vendor_link_create(text, uuid)
  to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Sweep: outside work due to go, and late outside work
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_jobwork_sweep()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_due int;
  v_late int := 0;
  c record;
begin
  select count(*) into v_due from public.job_work_needs
  where status = 'open' and send_by <= current_date + 1 and notified_at is null;
  if v_due > 0 then
    perform public.os_notify('jobwork.to_send', 'Outside work to send · ' || v_due,
      v_due || ' item' || case when v_due = 1 then '' else 's' end || ' due to go to vendors by tomorrow',
      '/stores/outside', null, null, null);
    update public.job_work_needs set notified_at = now()
    where status = 'open' and send_by <= current_date + 1 and notified_at is null;
  end if;
  for c in select ch.*, v.name as vendor_name from public.job_work_challans ch join public.contacts v on v.id = ch.vendor_id
           where ch.status in ('sent', 'partial') and ch.due_back < current_date and ch.late_notified_at is null loop
    perform public.os_notify('jobwork.late', 'Outside work late · ' || c.number,
      c.vendor_name || ' was due to return it ' || to_char(c.due_back, 'DD Mon'), '/purchase/outside/' || c.id, null, 'job_work_challan', c.id);
    update public.job_work_challans set late_notified_at = now() where id = c.id;
    v_late := v_late + 1;
  end loop;
  return jsonb_build_object('to_send', v_due, 'late', v_late);
end;
$$;
revoke all on function public.os_jobwork_sweep() from public, anon, authenticated;
grant execute on function public.os_jobwork_sweep() to service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 10. Lists the app reads
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace view public.vendor_process_list as
select vp.id, vp.vendor_id, c.name as vendor_name, vp.work_centre_id, w.code as work_centre_code, w.name as work_centre_name,
       case when public.os_purchase_rates_viewer() then vp.rate end as rate,
       vp.unit, coalesce(vp.lead_days, pr.lead_days) as lead_days, vp.preferred, vp.notes, vp.updated_at
from public.vendor_processes vp
join public.contacts c on c.id = vp.vendor_id
join public.work_centres w on w.id = vp.work_centre_id
left join public.vendor_profiles pr on pr.contact_id = vp.vendor_id
where public.os_stock_viewer() or coalesce(public.os_has_permission('purchase', 'view'), false);
revoke all on public.vendor_process_list from anon, public;
grant select on public.vendor_process_list to authenticated;

create or replace view public.job_work_need_list as
select n.id, n.order_id, o.number as order_number, oc.name as contact_name, n.order_line_id, n.work_centre_id,
       w.code as work_centre_code, w.name as work_centre_name, n.description, n.qty, n.unit, n.note, n.vendor_id,
       v.name as vendor_name, n.send_by, n.due_back, n.status, n.created_at,
       (n.status = 'open' and n.send_by < current_date) as late_to_send,
       ch.id as challan_id, ch.number as challan_number, ch.status as challan_status, ch.vendor_status,
       (n.status in ('sent') and ch.due_back < current_date) as late_back
from public.job_work_needs n
join public.work_centres w on w.id = n.work_centre_id
left join public.orders o on o.id = n.order_id
left join public.contacts oc on oc.id = o.contact_id
left join public.contacts v on v.id = n.vendor_id
left join lateral (select c.* from public.job_work_challan_lines l join public.job_work_challans c on c.id = l.challan_id
                   where l.need_id = n.id and c.status <> 'cancelled' order by c.created_at desc limit 1) ch on true
where public.os_stock_viewer();
revoke all on public.job_work_need_list from anon, public;
grant select on public.job_work_need_list to authenticated;

create or replace view public.job_work_challan_list as
select ch.id, ch.number, ch.vendor_id, v.name as vendor_name, v.phone as vendor_phone, v.email as vendor_email, v.gstin as vendor_gstin,
       concat_ws(', ', nullif(v.street, ''), nullif(v.city, ''), nullif(v.state, ''), nullif(v.pincode, '')) as vendor_address,
       ch.work_centre_id, w.name as work_centre_name, ch.plant_id, pl.name as plant_name, pl.address as plant_address,
       ch.status, ch.challan_date, ch.due_back, ch.transport, ch.notes,
       case when public.os_purchase_rates_viewer() then ch.flags else '{}' end as flags,
       cardinality(ch.flags) > 0 as needs_approval,
       ch.total_value,
       ch.submitted_at, ch.approved_at, ap.full_name as approved_by_name, ch.approval_note,
       ch.sent_at, sp.full_name as sent_by_name, ch.closed_at, ch.cancelled_at, ch.cancel_reason,
       ch.vendor_status, ch.vendor_status_at, ch.vendor_proposed_date, ch.vendor_note,
       ch.created_at, cp.full_name as created_by_name, ch.created_by,
       (ch.due_back < current_date and ch.status in ('sent', 'partial')) as late,
       (select count(*)::int from public.job_work_challan_lines l where l.challan_id = ch.id) as line_count,
       (select coalesce(sum(l.qty), 0) from public.job_work_challan_lines l where l.challan_id = ch.id and l.kind = 'pieces') as pieces,
       (select coalesce(sum(l.qty - l.qty_back), 0) from public.job_work_challan_lines l where l.challan_id = ch.id and l.kind = 'pieces') as pieces_out,
       (select string_agg(distinct o.number, ', ') from public.job_work_challan_lines l join public.orders o on o.id = l.order_id
        where l.challan_id = ch.id) as order_numbers,
       (select max(k.created_at) from public.vendor_links k where k.ref_type = 'job_work_challan' and k.ref_id = ch.id and k.closed_at is null) as link_created_at,
       (select max(k.last_seen_at) from public.vendor_links k where k.ref_type = 'job_work_challan' and k.ref_id = ch.id) as link_seen_at,
       public.os_stock_handler() or public.os_purchase_editor() as can_edit,
       public.os_purchase_approver() as can_approve, public.os_stock_handler() as can_receive,
       public.os_purchase_editor() as can_change_vendor, public.os_purchase_rates_viewer() as sees_rates
from public.job_work_challans ch
join public.contacts v on v.id = ch.vendor_id
join public.work_centres w on w.id = ch.work_centre_id
left join public.plants pl on pl.id = ch.plant_id
left join public.profiles ap on ap.id = ch.approved_by
left join public.profiles sp on sp.id = ch.sent_by
left join public.profiles cp on cp.id = ch.created_by
where public.os_stock_viewer();
revoke all on public.job_work_challan_list from anon, public;
grant select on public.job_work_challan_list to authenticated;

create or replace view public.job_work_challan_line_list as
select l.id, l.challan_id, l.sort, l.kind, l.need_id, l.order_id, o.number as order_number, oc.name as contact_name,
       l.item_id, m.code as item_code, l.lot_id, sl.lot_no, f.code as shade_code, f.name as shade_name, f.image_path as shade_image,
       l.description, l.note, l.hsn, l.qty, l.unit,
       case when public.os_purchase_rates_viewer() then l.rate end as rate,
       case when public.os_purchase_rates_viewer() then l.agreed_rate end as agreed_rate,
       l.value,
       l.qty_back, l.qty_rejected, l.qty_returned, l.qty_used,
       case when l.kind = 'pieces' then l.qty - l.qty_back else l.qty - l.qty_returned - l.qty_used end as still_out
from public.job_work_challan_lines l
left join public.orders o on o.id = l.order_id
left join public.contacts oc on oc.id = o.contact_id
left join public.cost_materials m on m.id = l.item_id
left join public.stock_lots sl on sl.id = l.lot_id
left join public.finish_options f on f.id = sl.finish_option_id
where public.os_stock_viewer();
revoke all on public.job_work_challan_line_list from anon, public;
grant select on public.job_work_challan_line_list to authenticated;

create or replace view public.job_work_return_list as
select r.id, r.challan_id, r.line_id, l.description, l.kind, l.unit, r.qty_ok, r.qty_rejected, r.qty_returned, r.reason,
       r.vendor_challan_ref, r.received_at, p.full_name as received_by_name
from public.job_work_returns r
join public.job_work_challan_lines l on l.id = r.line_id
left join public.profiles p on p.id = r.received_by
where public.os_stock_viewer();
revoke all on public.job_work_return_list from anon, public;
grant select on public.job_work_return_list to authenticated;

-- What vendors did by their link, shown on the document
create or replace view public.vendor_link_event_list as
select e.id, e.ref_type, e.ref_id, e.action, e.body, e.created_at
from public.vendor_link_events e
where public.os_stock_viewer() or coalesce(public.os_has_permission('purchase', 'view'), false);
revoke all on public.vendor_link_event_list from anon, public;
grant select on public.vendor_link_event_list to authenticated;

-- Outside work on each order, for the order and production pages
create or replace view public.order_outside_work as
select n.id, n.order_id, n.order_line_id, n.description, w.name as work_centre_name, n.qty, n.status, n.send_by, n.due_back,
       v.name as vendor_name, ch.number as challan_number, ch.vendor_status,
       coalesce(l.qty_rejected, 0) as qty_rejected,
       (n.status = 'sent' and coalesce(ch.due_back, n.due_back) < current_date) as late
from public.job_work_needs n
join public.work_centres w on w.id = n.work_centre_id
left join public.contacts v on v.id = n.vendor_id
left join lateral (select l2.* from public.job_work_challan_lines l2 join public.job_work_challans c2 on c2.id = l2.challan_id
                   where l2.need_id = n.id and c2.status <> 'cancelled' order by c2.created_at desc limit 1) l on true
left join public.job_work_challans ch on ch.id = l.challan_id
where n.status <> 'cancelled' and n.order_id is not null
  and (public.os_stock_viewer() or public.os_bom_viewer() or public.os_order_visible(n.order_id));
revoke all on public.order_outside_work from anon, public;
grant select on public.order_outside_work to authenticated;

-- Vendor scores over the last 180 days
create or replace view public.vendor_scorecard as
with s as (
  select coalesce((select (value #>> '{}')::numeric from public.os_settings where key = 'jobwork.score_min_on_time'), 80) as min_on_time,
         coalesce((select (value #>> '{}')::numeric from public.os_settings where key = 'jobwork.score_max_rejected'), 5) as max_rejected
), deliveries as (
  select po.vendor_id,
         count(*) as lines,
         count(*) filter (where g.received_at::date <= coalesce(pl.due_date, po.vendor_confirmed_date, po.due_date, g.received_at::date)) as on_time,
         avg(greatest(g.received_at::date - coalesce(pl.due_date, po.due_date, g.received_at::date), 0)) as days_late,
         sum(gl.qty) as qty_in,
         sum(coalesce(gl.rejected_qty, 0)) as qty_rejected
  from public.goods_receipt_lines gl
  join public.goods_receipts g on g.id = gl.grn_id
  join public.purchase_order_lines pl on pl.id = gl.po_line_id
  join public.purchase_orders po on po.id = pl.po_id
  where g.received_at > now() - interval '180 days'
  group by po.vendor_id
), outside as (
  select ch.vendor_id,
         count(*) as returns,
         count(*) filter (where r.received_at::date <= coalesce(ch.due_back, r.received_at::date)) as on_time,
         avg(greatest(r.received_at::date - coalesce(ch.due_back, r.received_at::date), 0)) as days_late,
         sum(r.qty_ok + r.qty_rejected) as qty_back,
         sum(r.qty_rejected) as qty_rejected
  from public.job_work_returns r
  join public.job_work_challans ch on ch.id = r.challan_id
  join public.job_work_challan_lines l on l.id = r.line_id and l.kind = 'pieces'
  where r.received_at > now() - interval '180 days'
  group by ch.vendor_id
), open_late as (
  select vendor_id, count(*) as n from (
    select vendor_id from public.purchase_orders where status in ('approved', 'sent', 'partial') and due_date < current_date
    union all
    select vendor_id from public.job_work_challans where status in ('sent', 'partial') and due_back < current_date) x
  group by vendor_id
), scored as (
  select pr.contact_id as vendor_id, c.name as vendor_name,
         d.lines as delivery_lines,
         round(100.0 * d.on_time / nullif(d.lines, 0), 0) as delivery_on_time_pct,
         round(100.0 * d.qty_rejected / nullif(d.qty_in, 0), 1) as delivery_rejected_pct,
         o.returns as outside_returns,
         round(100.0 * o.on_time / nullif(o.returns, 0), 0) as outside_on_time_pct,
         round(100.0 * o.qty_rejected / nullif(o.qty_back, 0), 1) as outside_rejected_pct,
         round(((coalesce(d.days_late, 0) * coalesce(d.lines, 0) + coalesce(o.days_late, 0) * coalesce(o.returns, 0))
                / nullif(coalesce(d.lines, 0) + coalesce(o.returns, 0), 0))::numeric, 1) as avg_days_late,
         coalesce(ol.n, 0)::int as open_late
  from public.vendor_profiles pr
  join public.contacts c on c.id = pr.contact_id
  left join deliveries d on d.vendor_id = pr.contact_id
  left join outside o on o.vendor_id = pr.contact_id
  left join open_late ol on ol.vendor_id = pr.contact_id
)
select sc.*,
       round(100.0 * (coalesce(d2.on_time, 0) + coalesce(o2.on_time, 0)) / nullif(coalesce(d2.lines, 0) + coalesce(o2.returns, 0), 0), 0) as on_time_pct,
       (coalesce(sc.delivery_on_time_pct, 100) < s.min_on_time or coalesce(sc.outside_on_time_pct, 100) < s.min_on_time
        or coalesce(sc.delivery_rejected_pct, 0) > s.max_rejected or coalesce(sc.outside_rejected_pct, 0) > s.max_rejected) as flagged
from scored sc
cross join s
left join deliveries d2 on d2.vendor_id = sc.vendor_id
left join outside o2 on o2.vendor_id = sc.vendor_id
where public.os_stock_viewer() or coalesce(public.os_has_permission('purchase', 'view'), false);
revoke all on public.vendor_scorecard from anon, public;
grant select on public.vendor_scorecard to authenticated;

-- Company details and terms for the printed challan (stores and purchase)
create or replace function public.os_jobwork_print_settings()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select case when public.os_stock_viewer() then jsonb_build_object(
    'company', (select value from public.os_settings where key = 'company.profile'),
    'terms', (select value from public.os_settings where key = 'jobwork.challan_terms')) end;
$$;
revoke all on function public.os_jobwork_print_settings() from public, anon;
grant execute on function public.os_jobwork_print_settings() to authenticated, service_role;

-- Purchase orders: what the vendor said by their link (new columns at the end)
create or replace view public.purchase_order_list as
select po.id, po.number, po.vendor_id, c.name as vendor_name, c.phone as vendor_phone, c.email as vendor_email, c.gstin as vendor_gstin,
       concat_ws(', ', nullif(c.street, ''), nullif(c.city, ''), nullif(c.state, ''), nullif(c.pincode, '')) as vendor_address,
       po.plant_id, pl.code as plant_code, pl.name as plant_name, pl.address as plant_address, po.status, po.order_date, po.due_date,
       po.notes,
       case when public.os_purchase_rates_viewer() then po.subtotal end as subtotal,
       case when public.os_purchase_rates_viewer() then po.gst_amount end as gst_amount,
       case when public.os_purchase_rates_viewer() then po.total end as total,
       case when public.os_purchase_rates_viewer() then po.flags else '{}' end as flags,
       po.submitted_at, sp.full_name as submitted_by_name, po.approved_at, ap.full_name as approved_by_name, po.approval_note,
       po.sent_at, po.sent_via, po.cancelled_at, po.cancel_reason, po.created_at, cp.full_name as created_by_name, po.created_by,
       (select count(*)::int from public.purchase_order_lines l where l.po_id = po.id) as line_count,
       (po.due_date < current_date and po.status in ('approved', 'sent', 'partial')) as late,
       public.os_purchase_editor() as can_edit, public.os_purchase_approver() as can_approve,
       public.os_stock_handler() as can_receive, public.os_purchase_rates_viewer() as sees_rates,
       po.vendor_confirmed_date, po.vendor_proposed_date, po.vendor_note, po.vendor_updated_at,
       (select max(k.created_at) from public.vendor_links k where k.ref_type = 'purchase_order' and k.ref_id = po.id and k.closed_at is null) as link_created_at,
       (select max(k.last_seen_at) from public.vendor_links k where k.ref_type = 'purchase_order' and k.ref_id = po.id) as link_seen_at
from public.purchase_orders po
join public.contacts c on c.id = po.vendor_id
left join public.plants pl on pl.id = po.plant_id
left join public.profiles sp on sp.id = po.submitted_by
left join public.profiles ap on ap.id = po.approved_by
left join public.profiles cp on cp.id = po.created_by
where coalesce(public.os_has_permission('purchase', 'view'), false) or public.os_stock_handler() or public.os_is_top_exec();
revoke all on public.purchase_order_list from anon, public;
grant select on public.purchase_order_list to authenticated;

-- Close vendor links when a purchase order is fully received or cancelled
create or replace function public.os_trg_po_close_links()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.status in ('received', 'cancelled') and old.status is distinct from new.status then
    update public.vendor_links set closed_at = now() where ref_type = 'purchase_order' and ref_id = new.id and closed_at is null;
  end if;
  return new;
end;
$$;
drop trigger if exists os_po_close_links on public.purchase_orders;
create trigger os_po_close_links after update of status on public.purchase_orders
  for each row execute function public.os_trg_po_close_links();

-- Plan outside work for orders whose materials lists are already locked
do $$
declare o record;
begin
  for o in select id from public.orders where bom_status = 'locked' and status <> 'cancelled' loop
    perform public.os_jobwork_plan(o.id);
  end loop;
end $$;
