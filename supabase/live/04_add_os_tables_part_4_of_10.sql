-- STEP 04 of 10 · adds Minimal Stroke OS tables (new tables only; SalaryBox tables are not changed).
-- Paste ALL of this file into a NEW query in the LIVE SQL Editor and press Run. It is all-or-nothing: if anything fails,
-- nothing from this step stays. Then run the next step. Files: 20261228100000_phase3a_purchase_stock.sql, 20261228110000_phase3a_screens.sql, 20261228120000_plain_words.sql, 20261229100000_phase3b_outside_work.sql

begin;

create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text);

-- ═════ 20261228100000_phase3a_purchase_stock.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261228100000') then raise exception 'Step already run: 20261228100000_phase3a_purchase_stock.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 3a · Purchase and stock
-- Stock items are the costing materials (one list for costing, BOMs and stock); shades are tracked as lots. Stock is a
-- ledger of moves between locations, valued at weighted average cost. Locked BOMs reserve stock; the planning run
-- turns what is still short into purchase requests; purchase orders need the Purchase Manager's approval; goods come
-- in against the PO into QC hold, and only what passes QC reaches the store.
-- Rates and PO values are visible to purchase, costing, accounts and the GM/MD only; the floor sees quantities.
-- Additive only: no SalaryBox table is touched.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, numbering, permissions, files
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('purchase.mrp_every_minutes', '60', 'How often the sweep reruns material planning (minutes)'),
  ('purchase.last_mrp_at', 'null', 'When material planning last ran (set by the system)'),
  ('purchase.need_by_default_days', '7', 'Days after the BOM lock that a material is needed when the route says nothing')
on conflict (key) do nothing;

insert into public.number_series (code, name, format, per_brand) values
  ('purchase_order', 'Purchase order', 'PO/{FY}/{SEQ}', false),
  ('goods_receipt', 'Goods receipt', 'GRN/{FY}/{SEQ}', false)
on conflict (code) do nothing;

insert into public.attachment_entity_types (entity_type, module_code, table_name) values
  ('purchase_order', 'purchase', null),
  ('goods_receipt', 'inventory', null)
on conflict (entity_type) do nothing;

-- QC checks goods inward; the Production Engineer sees stock (quantities only)
insert into public.role_template_permissions (role_template_id, module_code, action, scope)
select rt.id, g.module_code, a.action, g.scope
from (values
  ('qc_supervisor', 'inventory', array['view', 'edit'], 'plant'),
  ('production_engineer', 'inventory', array['view'], 'plant')
) as g(code, module_code, actions, scope)
join public.role_templates rt on rt.code = g.code
cross join unnest(g.actions) as a(action)
on conflict do nothing;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Items: the costing materials gain stock fields; bought hardware and traded goods are new kinds
alter table public.cost_materials drop constraint if exists cost_materials_kind_check;
alter table public.cost_materials add constraint cost_materials_kind_check
  check (kind in ('metal', 'weave', 'fabric', 'process', 'labour', 'other', 'bought', 'traded'));
alter table public.cost_materials drop constraint if exists cost_materials_unit_check;
alter table public.cost_materials add constraint cost_materials_unit_check
  check (unit in ('kg', 'm', 'pc', 'sqft', 'set', 'lot', 'nos', 'ltr'));
alter table public.cost_materials add column if not exists is_stocked boolean;
alter table public.cost_materials add column if not exists track_lots boolean not null default false;
alter table public.cost_materials add column if not exists purchase_unit text;
alter table public.cost_materials add column if not exists purchase_factor numeric(12,4) not null default 1
  check (purchase_factor > 0);                                     -- stock units in one purchase unit
alter table public.cost_materials add column if not exists reorder_min numeric(14,3) check (reorder_min >= 0);
alter table public.cost_materials add column if not exists reorder_max numeric(14,3) check (reorder_max >= 0);
alter table public.cost_materials add column if not exists hsn text;
alter table public.cost_materials add column if not exists gst_pct numeric(5,2) not null default 18;
alter table public.cost_materials add column if not exists product_id uuid references public.products(id) on delete set null;
alter table public.cost_materials add column if not exists below_min_notified_at timestamptz;
update public.cost_materials set is_stocked = kind in ('metal', 'weave', 'fabric', 'bought', 'traded') where is_stocked is null;
update public.cost_materials set track_lots = true where kind in ('weave', 'fabric') and not track_lots;
alter table public.cost_materials alter column is_stocked set not null;
alter table public.cost_materials alter column is_stocked drop default;
alter table public.cost_materials alter column track_lots drop default;

-- New items: stocked unless a process, labour or overhead line; fabric and weave tracked by shade batch
create or replace function public.os_trg_item_defaults()
returns trigger
language plpgsql
as $$
begin
  new.is_stocked := coalesce(new.is_stocked, new.kind in ('metal', 'weave', 'fabric', 'bought', 'traded'));
  new.track_lots := coalesce(new.track_lots, new.kind in ('weave', 'fabric'));
  return new;
end;
$$;
drop trigger if exists os_item_defaults on public.cost_materials;
create trigger os_item_defaults before insert on public.cost_materials
  for each row execute function public.os_trg_item_defaults();

-- Vendors are contacts of kind vendor; their purchase details live here
create table if not exists public.vendor_profiles (
  contact_id uuid primary key references public.contacts(id) on delete cascade,
  pan text,
  payment_days int not null default 30 check (payment_days >= 0),
  is_msme boolean not null default false,
  udyam_no text,
  lead_days int not null default 7 check (lead_days >= 0),
  contact_person text,
  bank_name text,                                                  -- Accounts only
  bank_account text,
  bank_ifsc text,
  is_active boolean not null default true,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

create table if not exists public.vendor_items (
  id uuid primary key default gen_random_uuid(),
  vendor_id uuid not null references public.contacts(id) on delete cascade,
  item_id uuid not null references public.cost_materials(id) on delete cascade,
  vendor_code text,
  rate numeric(14,2) check (rate >= 0),                            -- agreed rate per stock unit, before GST
  min_qty numeric(14,3) check (min_qty >= 0),
  lead_days int check (lead_days >= 0),
  preferred boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (vendor_id, item_id)
);
create unique index if not exists vendor_items_one_preferred on public.vendor_items (item_id) where preferred;

create table if not exists public.stock_locations (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null,
  kind text not null check (kind in ('store', 'qc', 'wip', 'fg', 'vendor', 'return', 'scrap', 'adjust',
                                     'showroom', 'partner', 'job_work')),
  plant_id uuid references public.plants(id),
  is_active boolean not null default true,
  sort int not null default 100,
  created_at timestamptz not null default now()
);
insert into public.stock_locations (code, name, kind, plant_id, sort)
select p.code || '-' || x.suffix, p.name || ' · ' || x.label, x.kind, p.id, x.sort
from public.plants p
cross join (values ('RM', 'Raw material store', 'store', 10), ('QC', 'QC hold', 'qc', 20),
                   ('WIP', 'Work in progress', 'wip', 30), ('FG', 'Finished goods', 'fg', 40)) as x(suffix, label, kind, sort)
on conflict (code) do nothing;
insert into public.stock_locations (code, name, kind, sort) values
  ('VENDOR', 'Vendors (goods coming in)', 'vendor', 900),
  ('RETURN', 'Returned to vendor', 'return', 910),
  ('SCRAP', 'Scrap', 'scrap', 920),
  ('ADJUST', 'Stock adjustments and opening stock', 'adjust', 930)
on conflict (code) do nothing;

create table if not exists public.stock_lots (
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null references public.cost_materials(id),
  finish_option_id uuid references public.finish_options(id),     -- the shade
  lot_no text not null,
  vendor_id uuid references public.contacts(id),
  vendor_batch text,
  received_on date not null default current_date,
  note text,
  created_at timestamptz not null default now(),
  unique (item_id, lot_no)
);

create table if not exists public.stock_moves (
  id uuid primary key default gen_random_uuid(),
  moved_at timestamptz not null default now(),
  item_id uuid not null references public.cost_materials(id),
  lot_id uuid references public.stock_lots(id),
  qty numeric(14,3) not null check (qty > 0),
  from_location uuid not null references public.stock_locations(id),
  to_location uuid not null references public.stock_locations(id),
  unit_cost numeric(14,4),
  reason text not null check (reason in ('receipt', 'qc_pass', 'qc_reject', 'issue', 'return', 'adjust', 'opening', 'transfer', 'scrap')),
  order_id uuid references public.orders(id) on delete set null,
  ref_type text,
  ref_id uuid,
  note text,
  created_by uuid,
  check (from_location <> to_location)
);
create index if not exists stock_moves_item on public.stock_moves (item_id, lot_id);
create index if not exists stock_moves_order on public.stock_moves (order_id) where order_id is not null;

create table if not exists public.stock_item_costs (
  item_id uuid primary key references public.cost_materials(id) on delete cascade,
  avg_cost numeric(14,4) not null default 0,
  updated_at timestamptz not null default now()
);

create table if not exists public.stock_reservations (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  item_id uuid not null references public.cost_materials(id),
  finish_option_id uuid references public.finish_options(id),
  lot_id uuid references public.stock_lots(id),
  qty numeric(14,3) not null default 0 check (qty >= 0),          -- still held in the store
  issued_qty numeric(14,3) not null default 0 check (issued_qty >= 0),
  status text not null default 'active' check (status in ('active', 'done', 'released')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists stock_reservations_order on public.stock_reservations (order_id, item_id);
create index if not exists stock_reservations_lot on public.stock_reservations (lot_id) where status = 'active';

create table if not exists public.purchase_orders (
  id uuid primary key default gen_random_uuid(),
  number text unique,
  vendor_id uuid not null references public.contacts(id),
  plant_id uuid references public.plants(id),
  status text not null default 'draft'
    check (status in ('draft', 'to_approve', 'approved', 'sent', 'partial', 'received', 'cancelled')),
  order_date date not null default current_date,
  due_date date,
  notes text,
  subtotal numeric(14,2) not null default 0,
  gst_amount numeric(14,2) not null default 0,
  total numeric(14,2) not null default 0,
  flags text[] not null default '{}',
  submitted_by uuid, submitted_at timestamptz,
  approved_by uuid, approved_at timestamptz, approval_note text,
  sent_at timestamptz, sent_via text,
  cancelled_at timestamptz, cancel_reason text,
  late_notified_at timestamptz,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.purchase_order_lines (
  id uuid primary key default gen_random_uuid(),
  po_id uuid not null references public.purchase_orders(id) on delete cascade,
  sort int not null default 10,
  item_id uuid references public.cost_materials(id),               -- null: a one-off bought item for an order
  finish_option_id uuid references public.finish_options(id),
  head_code text,
  description text,
  vendor_code text,
  qty numeric(14,3) not null check (qty > 0),
  unit text,
  rate numeric(14,2) not null default 0 check (rate >= 0),
  agreed_rate numeric(14,2),
  gst_pct numeric(5,2) not null default 18,
  amount numeric(14,2) not null default 0,
  due_date date,
  order_id uuid references public.orders(id) on delete set null,
  received_qty numeric(14,3) not null default 0,
  accepted_qty numeric(14,3) not null default 0,
  rejected_qty numeric(14,3) not null default 0
);
create index if not exists purchase_order_lines_po on public.purchase_order_lines (po_id);

create table if not exists public.purchase_requests (
  id uuid primary key default gen_random_uuid(),
  order_id uuid references public.orders(id) on delete cascade,
  item_id uuid references public.cost_materials(id),
  finish_option_id uuid references public.finish_options(id),
  head_code text,
  description text,
  qty numeric(14,3) not null check (qty > 0),
  unit text,
  need_by date,
  vendor_id uuid references public.contacts(id),
  rate numeric(14,2),
  source text not null default 'manual' check (source in ('mrp', 'reorder', 'manual')),
  status text not null default 'open' check (status in ('open', 'on_po', 'cancelled')),
  po_line_id uuid references public.purchase_order_lines(id) on delete set null,
  note text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists purchase_requests_open on public.purchase_requests (status, order_id);

create table if not exists public.goods_receipts (
  id uuid primary key default gen_random_uuid(),
  number text unique,
  po_id uuid not null references public.purchase_orders(id),
  received_at timestamptz not null default now(),
  challan_ref text,
  note text,
  status text not null default 'in_qc' check (status in ('in_qc', 'done')),
  received_by uuid,
  created_at timestamptz not null default now()
);

create table if not exists public.goods_receipt_lines (
  id uuid primary key default gen_random_uuid(),
  grn_id uuid not null references public.goods_receipts(id) on delete cascade,
  po_line_id uuid not null references public.purchase_order_lines(id),
  qty numeric(14,3) not null check (qty > 0),
  lot_id uuid references public.stock_lots(id),
  passed_qty numeric(14,3) not null default 0,
  rejected_qty numeric(14,3) not null default 0,
  qc_status text not null default 'pending' check (qc_status in ('pending', 'done')),
  qc_note text,
  qc_by uuid, qc_at timestamptz
);

do $$
declare t text;
begin
  foreach t in array array['vendor_profiles', 'vendor_items', 'stock_locations', 'stock_lots', 'stock_moves',
                           'stock_item_costs', 'stock_reservations', 'purchase_orders', 'purchase_order_lines',
                           'purchase_requests', 'goods_receipts', 'goods_receipt_lines'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;

alter table public.order_events drop constraint if exists order_events_kind_check;
alter table public.order_events add constraint order_events_kind_check check (kind in
  ('booked', 'payment', 'payment_verified', 'payment_rejected', 'po_submitted', 'po_verified', 'po_rejected',
   'materials_saved', 'materials_approved', 'materials_reopened', 'site_saved', 'ready', 'released', 'override',
   'cancelled', 'note', 'imported',
   'tasks_created', 'task_done', 'task_skipped', 'design_assigned', 'design_output', 'design_approved',
   'design_declined', 'design_frozen', 'design_reopened', 'change_requested', 'change_decided',
   'bom_drafted', 'bom_checked', 'bom_locked', 'bom_reopened',
   'materials_reserved', 'materials_ready', 'materials_issued'));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Who may do what
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Rates and PO values
create or replace function public.os_purchase_rates_viewer()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and (
    coalesce(public.os_has_permission('purchase', 'edit'), false)
    or coalesce(public.os_has_permission('purchase', 'approve'), false)
    or coalesce(public.os_has_permission('accounts', 'view'), false)
    or public.os_costing_viewer() or public.os_is_top_exec());
$$;

create or replace function public.os_stock_viewer()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and (
    coalesce(public.os_has_permission('inventory', 'view'), false)
    or coalesce(public.os_has_permission('purchase', 'view'), false)
    or public.os_bom_viewer() or public.os_is_top_exec());
$$;

create or replace function public.os_stock_handler()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and (coalesce(public.os_has_permission('inventory', 'edit'), false) or public.os_is_top_exec());
$$;

create or replace function public.os_purchase_editor()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and (coalesce(public.os_has_permission('purchase', 'edit'), false) or public.os_is_top_exec());
$$;

create or replace function public.os_purchase_approver()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and coalesce(public.os_has_permission('purchase', 'approve'), false);
$$;

revoke all on function public.os_purchase_rates_viewer(), public.os_stock_viewer(), public.os_stock_handler(),
  public.os_purchase_editor(), public.os_purchase_approver() from public, anon;
grant execute on function public.os_purchase_rates_viewer(), public.os_stock_viewer(), public.os_stock_handler(),
  public.os_purchase_editor(), public.os_purchase_approver() to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Notifications and kickoff
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('purchase.request_new', 'purchase', 'Materials to buy', 'Planning found materials to buy for released orders', false, 100),
  ('purchase.po_to_approve', 'purchase', 'PO to approve', 'A purchase order waits for approval', false, 101),
  ('purchase.po_decided', 'purchase', 'PO approved or returned', 'Your purchase order was approved or sent back', false, 102),
  ('purchase.po_late', 'purchase', 'PO late', 'A purchase order is past its due date', false, 103),
  ('stock.received', 'inventory', 'Goods received', 'Goods came in against a PO and wait for QC', false, 104),
  ('stock.qc_failed', 'inventory', 'Goods rejected at QC', 'Part of a delivery failed QC', true, 105),
  ('stock.below_min', 'inventory', 'Stock below minimum', 'An item fell below its minimum stock', false, 106),
  ('stock.materials_ready', 'inventory', 'Materials ready for an order', 'Everything an order needs is reserved in the store', false, 107)
on conflict (key) do nothing;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('purchase.request_new', 'role', 'purchase_manager', '{in_app}'),
  ('purchase.po_to_approve', 'role', 'purchase_manager', '{in_app,push}'),
  ('purchase.po_decided', 'owner', null, '{in_app,push}'),
  ('purchase.po_late', 'role', 'purchase_manager', '{in_app,push}'),
  ('stock.received', 'role', 'stores_keeper', '{in_app,push}'),
  ('stock.received', 'role', 'qc_supervisor', '{in_app}'),
  ('stock.qc_failed', 'role', 'purchase_manager', '{in_app,push}'),
  ('stock.below_min', 'role', 'purchase_manager', '{in_app}'),
  ('stock.materials_ready', 'role', 'production_manager', '{in_app,push}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. The stock ledger
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Quantity of an item (and lot) at a location
create or replace function public.os_stock_qty(p_item uuid, p_lot uuid, p_location uuid)
returns numeric
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(sum(case when m.to_location = p_location then m.qty else -m.qty end), 0)
  from public.stock_moves m
  where m.item_id = p_item and m.lot_id is not distinct from p_lot
    and (m.to_location = p_location or m.from_location = p_location);
$$;

-- On hand in the internal locations that hold real stock (store, QC hold, WIP, FG)
create or replace function public.os_stock_internal_qty(p_item uuid)
returns numeric
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(sum(case when lt.kind in ('store', 'qc') then m.qty else 0 end)
                - sum(case when lf.kind in ('store', 'qc') then m.qty else 0 end), 0)
  from public.stock_moves m
  join public.stock_locations lt on lt.id = m.to_location
  join public.stock_locations lf on lf.id = m.from_location
  where m.item_id = p_item;
$$;

-- Every move goes through here: no negative stock in a real location; receipts update the weighted average cost
create or replace function public.os_stock_move(
  p_item uuid, p_lot uuid, p_qty numeric, p_from uuid, p_to uuid, p_reason text,
  p_cost numeric default null, p_order uuid default null, p_ref_type text default null, p_ref_id uuid default null,
  p_note text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  lf public.stock_locations;
  lt public.stock_locations;
  v_have numeric;
  v_avg numeric;
  v_onhand numeric;
  v_cost numeric;
  v_id uuid;
begin
  if p_qty is null or p_qty <= 0 then raise exception 'Quantity must be more than zero'; end if;
  perform pg_advisory_xact_lock(hashtext('stock:' || p_item::text));
  select * into lf from public.stock_locations where id = p_from;
  select * into lt from public.stock_locations where id = p_to;
  if lf.id is null or lt.id is null then raise exception 'Unknown stock location'; end if;
  if lf.kind not in ('vendor', 'adjust') then
    v_have := public.os_stock_qty(p_item, p_lot, p_from);
    if v_have < p_qty then
      raise exception 'Only % in % (asked for %)', round(v_have, 3), lf.name, round(p_qty, 3);
    end if;
  end if;
  select avg_cost into v_avg from public.stock_item_costs where item_id = p_item;
  v_cost := coalesce(p_cost, v_avg, 0);
  if p_reason in ('receipt', 'opening') or (p_reason = 'adjust' and lf.kind = 'adjust' and p_cost is not null) then
    v_onhand := public.os_stock_internal_qty(p_item);
    insert into public.stock_item_costs (item_id, avg_cost) values (p_item, v_cost)
    on conflict (item_id) do update set
      avg_cost = case when v_onhand + p_qty > 0
                      then round((greatest(v_onhand, 0) * stock_item_costs.avg_cost + p_qty * v_cost) / (greatest(v_onhand, 0) + p_qty), 4)
                      else v_cost end,
      updated_at = now();
  end if;
  insert into public.stock_moves (item_id, lot_id, qty, from_location, to_location, unit_cost, reason, order_id,
                                  ref_type, ref_id, note, created_by)
  values (p_item, p_lot, round(p_qty, 3), p_from, p_to, v_cost, p_reason, p_order, p_ref_type, p_ref_id,
          nullif(btrim(p_note), ''), auth.uid())
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.os_location(p_code text)
returns uuid
language sql
stable
security definer
set search_path = public
as $$ select id from public.stock_locations where code = p_code; $$;

create or replace function public.os_default_plant()
returns uuid
language sql
stable
security definer
set search_path = public
as $$ select id from public.plants where is_active order by code limit 1; $$;

-- The plant's location of a kind (store, qc, wip …)
create or replace function public.os_plant_location(p_plant uuid, p_kind text)
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select id from public.stock_locations
  where kind = p_kind and is_active and plant_id = coalesce(p_plant, public.os_default_plant())
  order by sort limit 1;
$$;

revoke all on function public.os_stock_qty(uuid, uuid, uuid), public.os_stock_internal_qty(uuid),
  public.os_stock_move(uuid, uuid, numeric, uuid, uuid, text, numeric, uuid, text, uuid, text),
  public.os_location(text), public.os_default_plant(), public.os_plant_location(uuid, text)
  from public, anon, authenticated;
grant execute on function public.os_stock_qty(uuid, uuid, uuid), public.os_stock_internal_qty(uuid),
  public.os_stock_move(uuid, uuid, numeric, uuid, uuid, text, numeric, uuid, text, uuid, text),
  public.os_location(text), public.os_default_plant(), public.os_plant_location(uuid, text) to service_role;

-- Free stock in store locations for an item (and lot), after active reservations
create or replace function public.os_stock_free(p_item uuid, p_lot uuid)
returns numeric
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((select sum(public.os_stock_qty(p_item, p_lot, l.id)) from public.stock_locations l where l.kind = 'store'), 0)
       - coalesce((select sum(r.qty) from public.stock_reservations r
                   where r.item_id = p_item and r.lot_id is not distinct from p_lot and r.status = 'active'), 0);
$$;
revoke all on function public.os_stock_free(uuid, uuid) from public, anon, authenticated;
grant execute on function public.os_stock_free(uuid, uuid) to service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. What each order needs, and reserving it
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Stocked materials a locked order needs, by item and shade
create or replace view public.os_order_item_needs as
select b.order_id, x.material_id as item_id, x.finish_option_id, sum(x.total_qty) as qty
from public.order_boms b
join public.orders o on o.id = b.order_id
join public.order_bom_lines x on x.bom_id = b.id
join public.cost_materials m on m.id = x.material_id
where b.is_current and b.status = 'locked' and x.kind = 'material' and m.is_stocked and coalesce(x.total_qty, 0) > 0
  and o.status not in ('cancelled', 'dispatched', 'delivered', 'closed')
group by b.order_id, x.material_id, x.finish_option_id;
revoke all on public.os_order_item_needs from anon, authenticated, public;

-- Hold store stock for an order: one lot per shade where one lot covers it, else the biggest lots first
create or replace function public.os_stock_reserve_order(p_order uuid)
returns numeric
language plpgsql
security definer
set search_path = public
as $$
declare
  n record;
  l record;
  m public.cost_materials;
  v_short numeric;
  v_take numeric;
  v_free numeric;
  v_total_short numeric := 0;
  o public.orders;
  v_ready boolean;
begin
  select * into o from public.orders where id = p_order;
  if not found then return 0; end if;
  -- Drop what is held beyond the current need (the BOM may have changed)
  update public.stock_reservations r set status = 'released', qty = 0, updated_at = now()
  where r.order_id = p_order and r.status = 'active'
    and not exists (select 1 from public.os_order_item_needs x where x.order_id = p_order and x.item_id = r.item_id
                    and x.finish_option_id is not distinct from r.finish_option_id);
  for n in select * from public.os_order_item_needs where order_id = p_order loop
    select * into m from public.cost_materials where id = n.item_id;
    v_short := n.qty - coalesce((select sum(r.qty + r.issued_qty) from public.stock_reservations r
                                 where r.order_id = p_order and r.item_id = n.item_id and r.status in ('active', 'done')
                                   and r.finish_option_id is not distinct from n.finish_option_id), 0);
    if v_short < 0 then
      -- Need went down: give back from the active holds
      for l in select * from public.stock_reservations r where r.order_id = p_order and r.item_id = n.item_id
               and r.status = 'active' and r.finish_option_id is not distinct from n.finish_option_id order by r.qty loop
        v_take := least(l.qty, -v_short);
        update public.stock_reservations set qty = qty - v_take,
               status = case when qty - v_take <= 0 and issued_qty = 0 then 'released'
                             when qty - v_take <= 0 then 'done' else status end, updated_at = now()
        where id = l.id;
        v_short := v_short + v_take;
        exit when v_short >= 0;
      end loop;
      continue;
    end if;
    if v_short = 0 then continue; end if;
    -- Candidate lots: right shade when the item is shade-tracked; lots this order already holds come first, then a
    -- single lot that covers the rest, then the biggest
    for l in
      select lot.id as lot_id, public.os_stock_free(n.item_id, lot.id) as free,
             exists (select 1 from public.stock_reservations r where r.order_id = p_order and r.lot_id = lot.id and r.status <> 'released') as held
      from (select sl.id from public.stock_lots sl
            where sl.item_id = n.item_id and (not m.track_lots or sl.finish_option_id is not distinct from n.finish_option_id)
            union all select null where not m.track_lots) lot
      order by 3 desc, (public.os_stock_free(n.item_id, lot.id) >= v_short) desc, 2 desc
    loop
      exit when v_short <= 0;
      v_free := l.free;
      continue when v_free <= 0;
      v_take := least(v_free, v_short);
      update public.stock_reservations set qty = qty + v_take, status = 'active', updated_at = now()
      where order_id = p_order and item_id = n.item_id and lot_id is not distinct from l.lot_id
        and finish_option_id is not distinct from n.finish_option_id and status in ('active', 'done');
      if not found then
        insert into public.stock_reservations (order_id, item_id, finish_option_id, lot_id, qty)
        values (p_order, n.item_id, n.finish_option_id, l.lot_id, v_take);
      end if;
      v_short := v_short - v_take;
    end loop;
    v_total_short := v_total_short + greatest(v_short, 0);
  end loop;

  -- Everything held (and bought-in lines received)? Close the purchase kickoff task and tell production once
  v_ready := exists (select 1 from public.os_order_item_needs where order_id = p_order)
    and v_total_short = 0
    and not exists (select 1 from public.purchase_requests pr where pr.order_id = p_order and pr.item_id is null
                    and pr.status = 'open')
    and not exists (select 1 from public.purchase_order_lines pl join public.purchase_orders po on po.id = pl.po_id
                    where pl.order_id = p_order and pl.item_id is null and po.status not in ('cancelled', 'draft')
                      and pl.accepted_qty < pl.qty);
  if v_ready and not exists (select 1 from public.order_events where order_id = p_order and kind = 'materials_ready') then
    update public.order_tasks set status = 'done', done_at = now(), done_by = null,
           note = 'Closed by the system: every material is in the store for this order'
    where order_id = p_order and status = 'open' and department_code = 'purchase'
      and title = 'Check materials and raise purchase requests';
    perform public.os_order_event(p_order, 'materials_ready', 'All materials reserved in the store');
    perform public.os_notify('stock.materials_ready', 'Materials ready · ' || coalesce(o.number, 'order'),
      'Everything this order needs is reserved in the store', '/production/orders/' || p_order, null, 'order', p_order);
  end if;
  return v_total_short;
end;
$$;

-- After goods pass QC: give the new stock to orders waiting for that item, oldest lock first
create or replace function public.os_stock_reserve_waiting(p_item uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare r record;
begin
  for r in select distinct n.order_id, o.released_at
           from public.os_order_item_needs n join public.orders o on o.id = n.order_id
           where n.item_id = p_item order by o.released_at nulls last loop
    perform public.os_stock_reserve_order(r.order_id);
  end loop;
end;
$$;

revoke all on function public.os_stock_reserve_order(uuid), public.os_stock_reserve_waiting(uuid) from public, anon, authenticated;
grant execute on function public.os_stock_reserve_order(uuid), public.os_stock_reserve_waiting(uuid) to service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Material planning: what is still short becomes purchase requests
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Preferred vendor for an item: the one marked preferred, else the lowest agreed rate
create or replace function public.os_item_vendor(p_item uuid)
returns public.vendor_items
language sql
stable
security definer
set search_path = public
as $$
  select vi.* from public.vendor_items vi
  join public.vendor_profiles vp on vp.contact_id = vi.vendor_id and vp.is_active
  where vi.item_id = p_item
  order by vi.preferred desc, vi.rate nulls last limit 1;
$$;

-- When an order needs an item: the BOM lock date plus the planned days of the route steps before the step that
-- uses it (cutting for metal, weaving for weave, cushions for fabric, assembly for bought and traded)
create or replace function public.os_need_by(p_order uuid, p_kind text)
returns date
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_start date;
  v_days numeric;
  v_wc text := case p_kind when 'metal' then 'cutting' when 'weave' then 'weaving' when 'fabric' then 'cushions'
                           else 'assembly' end;
begin
  select coalesce(max(b.locked_at)::date, current_date) into v_start from public.order_boms b where b.order_id = p_order and b.is_current;
  select min(before.days) into v_days
  from (select b.id,
               coalesce(sum(r.planned_days) filter (where r.seq < (select min(r2.seq) from public.order_route_steps r2
                                                                    join public.work_centres w2 on w2.id = r2.work_centre_id
                                                                    where r2.bom_id = b.id and w2.code = v_wc)), null) as days
        from public.order_boms b join public.order_route_steps r on r.bom_id = b.id
        where b.order_id = p_order and b.is_current group by b.id) before;
  if v_days is null then
    v_days := coalesce((select (value #>> '{}')::numeric from public.os_settings where key = 'purchase.need_by_default_days'), 7);
  end if;
  return v_start + greatest(v_days, 1)::int;
end;
$$;

-- p_order null: every open order plus reorder levels
create or replace function public.os_mrp_core(p_order uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
  v_short numeric;
  v_on_po numeric;
  v_open public.purchase_requests;
  vi public.vendor_items;
  m public.cost_materials;
  v_new int := 0;
  v_upd int := 0;
  v_drop int := 0;
  v_free numeric;
  v_incoming numeric;
begin
  -- Reserve first, so the shortfall is what the store cannot cover
  for r in select distinct order_id from public.os_order_item_needs where p_order is null or order_id = p_order loop
    perform public.os_stock_reserve_order(r.order_id);
  end loop;

  -- Stocked materials, per order, item and shade
  for r in
    select n.order_id, n.item_id, n.finish_option_id, n.qty,
           coalesce((select sum(x.qty + x.issued_qty) from public.stock_reservations x where x.order_id = n.order_id
                     and x.item_id = n.item_id and x.finish_option_id is not distinct from n.finish_option_id
                     and x.status in ('active', 'done')), 0) as held
    from public.os_order_item_needs n where p_order is null or n.order_id = p_order
  loop
    select * into m from public.cost_materials where id = r.item_id;
    select coalesce(sum(pl.qty - pl.accepted_qty - pl.rejected_qty), 0) into v_on_po
    from public.purchase_order_lines pl join public.purchase_orders po on po.id = pl.po_id
    where pl.order_id = r.order_id and pl.item_id = r.item_id and pl.finish_option_id is not distinct from r.finish_option_id
      and po.status not in ('cancelled', 'received');
    v_short := round(r.qty - r.held - greatest(v_on_po, 0), 3);
    select * into v_open from public.purchase_requests where order_id = r.order_id and item_id = r.item_id
      and finish_option_id is not distinct from r.finish_option_id and status = 'open' limit 1;
    if v_short > 0 then
      if v_open.id is null then
        vi := public.os_item_vendor(r.item_id);
        insert into public.purchase_requests (order_id, item_id, finish_option_id, qty, unit, need_by, vendor_id, rate, source)
        values (r.order_id, r.item_id, r.finish_option_id, v_short, m.unit, public.os_need_by(r.order_id, m.kind),
                vi.vendor_id, vi.rate, 'mrp');
        v_new := v_new + 1;
      elsif v_open.qty <> v_short then
        update public.purchase_requests set qty = v_short, updated_at = now() where id = v_open.id;
        v_upd := v_upd + 1;
      end if;
    elsif v_open.id is not null then
      update public.purchase_requests set status = 'cancelled', note = 'No longer short', updated_at = now() where id = v_open.id;
      v_drop := v_drop + 1;
    end if;
  end loop;

  -- Bought-in lines without a stock item (hardware, glass, stone …): one request per order and line
  for r in
    select b.order_id, x.head_code, coalesce(x.description, h.name) as description, coalesce(x.unit, 'nos') as unit,
           sum(x.total_qty) as qty
    from public.order_boms b
    join public.orders o on o.id = b.order_id
    join public.order_bom_lines x on x.bom_id = b.id
    left join public.cost_heads h on h.code = x.head_code
    where b.is_current and b.status = 'locked' and x.kind = 'bought' and x.material_id is null
      and coalesce(x.total_qty, 0) > 0 and o.status not in ('cancelled', 'dispatched', 'delivered', 'closed')
      and (p_order is null or b.order_id = p_order)
    group by b.order_id, x.head_code, coalesce(x.description, h.name), coalesce(x.unit, 'nos')
  loop
    v_short := r.qty - coalesce((select sum(pr.qty) from public.purchase_requests pr where pr.order_id = r.order_id
                                 and pr.item_id is null and pr.description is not distinct from r.description
                                 and pr.status in ('open', 'on_po')), 0);
    if v_short > 0 then
      select * into v_open from public.purchase_requests where order_id = r.order_id and item_id is null
        and description is not distinct from r.description and status = 'open' limit 1;
      if v_open.id is null then
        insert into public.purchase_requests (order_id, head_code, description, qty, unit, need_by, source)
        values (r.order_id, r.head_code, r.description, v_short, r.unit, public.os_need_by(r.order_id, 'bought'), 'mrp');
        v_new := v_new + 1;
      else
        update public.purchase_requests set qty = qty + v_short, updated_at = now() where id = v_open.id;
        v_upd := v_upd + 1;
      end if;
    end if;
  end loop;

  -- Reorder levels (whole run only)
  if p_order is null then
    for m in select * from public.cost_materials where is_stocked and is_active and reorder_min is not null loop
      v_free := coalesce((select sum(public.os_stock_free(m.id, sl.id)) from public.stock_lots sl where sl.item_id = m.id), 0)
              + public.os_stock_free(m.id, null);
      select coalesce(sum(pl.qty - pl.accepted_qty - pl.rejected_qty), 0) into v_incoming
      from public.purchase_order_lines pl join public.purchase_orders po on po.id = pl.po_id
      where pl.item_id = m.id and pl.order_id is null and po.status not in ('cancelled', 'received');
      v_incoming := v_incoming + coalesce((select sum(qty) from public.purchase_requests where item_id = m.id
                                           and order_id is null and status = 'open'), 0);
      if v_free + v_incoming < m.reorder_min then
        vi := public.os_item_vendor(m.id);
        insert into public.purchase_requests (item_id, qty, unit, need_by, vendor_id, rate, source, note)
        values (m.id, greatest(coalesce(m.reorder_max, m.reorder_min) - v_free - v_incoming, m.reorder_min - v_free - v_incoming),
                m.unit, current_date + coalesce(vi.lead_days, 7), vi.vendor_id, vi.rate, 'reorder', 'Below the minimum stock');
        v_new := v_new + 1;
        if m.below_min_notified_at is null then
          perform public.os_notify('stock.below_min', 'Below minimum · ' || m.name,
            'Free stock ' || round(v_free, 2) || ' ' || m.unit || ', minimum ' || m.reorder_min, '/purchase/items/' || m.id,
            null, null, null);
          update public.cost_materials set below_min_notified_at = now() where id = m.id;
        end if;
      elsif v_free >= m.reorder_min and m.below_min_notified_at is not null then
        update public.cost_materials set below_min_notified_at = null where id = m.id;
      end if;
    end loop;
    update public.os_settings set value = to_jsonb(now()) where key = 'purchase.last_mrp_at';
  end if;

  if v_new > 0 then
    perform public.os_notify('purchase.request_new', v_new || ' material' || case when v_new = 1 then '' else 's' end || ' to buy',
      'Planning found new shortfalls', '/purchase/requests', null, null, null);
  end if;
  return jsonb_build_object('new', v_new, 'updated', v_upd, 'cancelled', v_drop);
end;
$$;

create or replace function public.os_mrp_run()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is not null and not public.os_purchase_editor() then
    raise exception 'Only purchase can run material planning' using errcode = '42501';
  end if;
  return public.os_mrp_core(null);
end;
$$;

revoke all on function public.os_item_vendor(uuid), public.os_need_by(uuid, text), public.os_mrp_core(uuid)
  from public, anon, authenticated;
grant execute on function public.os_item_vendor(uuid), public.os_need_by(uuid, text), public.os_mrp_core(uuid) to service_role;
revoke all on function public.os_mrp_run() from public, anon;
grant execute on function public.os_mrp_run() to authenticated, service_role;

-- A BOM lock reserves stock and plans the order; a cancelled order gives its stock and requests back
create or replace function public.os_trg_order_materials()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.status = 'cancelled' and old.status is distinct from 'cancelled' then
    update public.stock_reservations set status = 'released', qty = 0, updated_at = now()
    where order_id = new.id and status = 'active';
    update public.purchase_requests set status = 'cancelled', note = 'Order cancelled', updated_at = now()
    where order_id = new.id and status = 'open';
  elsif new.bom_status = 'locked' and old.bom_status is distinct from 'locked' then
    perform public.os_mrp_core(new.id);
  end if;
  return new;
end;
$$;
drop trigger if exists os_order_materials on public.orders;
create trigger os_order_materials after update of bom_status, status on public.orders
  for each row execute function public.os_trg_order_materials();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Vendors and items
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_vendor_save(p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
  v_acc boolean := coalesce(public.os_has_permission('accounts', 'edit'), false) or public.os_is_top_exec();
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can edit vendors' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Name the vendor'; end if;
  if v_id is null then
    insert into public.contacts (kind, is_company, name, phone, email, street, city, state, pincode, gstin, notes)
    values ('vendor', true, btrim(p->>'name'), nullif(btrim(p->>'phone'), ''), nullif(btrim(p->>'email'), ''),
            nullif(btrim(p->>'street'), ''), nullif(btrim(p->>'city'), ''), nullif(btrim(p->>'state'), ''),
            nullif(btrim(p->>'pincode'), ''), nullif(upper(btrim(p->>'gstin')), ''), nullif(btrim(p->>'notes'), ''))
    returning id into v_id;
  else
    update public.contacts set name = btrim(p->>'name'), phone = nullif(btrim(p->>'phone'), ''),
           email = nullif(btrim(p->>'email'), ''), street = nullif(btrim(p->>'street'), ''), city = nullif(btrim(p->>'city'), ''),
           state = nullif(btrim(p->>'state'), ''), pincode = nullif(btrim(p->>'pincode'), ''),
           gstin = nullif(upper(btrim(p->>'gstin')), ''), notes = nullif(btrim(p->>'notes'), '')
    where id = v_id and kind = 'vendor';
    if not found then raise exception 'Vendor not found'; end if;
  end if;
  insert into public.vendor_profiles (contact_id) values (v_id) on conflict do nothing;
  update public.vendor_profiles set
    pan = nullif(upper(btrim(p->>'pan')), ''), payment_days = coalesce(nullif(p->>'payment_days', '')::int, payment_days),
    is_msme = coalesce((p->>'is_msme')::boolean, is_msme), udyam_no = nullif(btrim(p->>'udyam_no'), ''),
    lead_days = coalesce(nullif(p->>'lead_days', '')::int, lead_days), contact_person = nullif(btrim(p->>'contact_person'), ''),
    is_active = coalesce((p->>'is_active')::boolean, is_active),
    bank_name = case when v_acc and p ? 'bank_name' then nullif(btrim(p->>'bank_name'), '') else bank_name end,
    bank_account = case when v_acc and p ? 'bank_account' then nullif(btrim(p->>'bank_account'), '') else bank_account end,
    bank_ifsc = case when v_acc and p ? 'bank_ifsc' then nullif(upper(btrim(p->>'bank_ifsc')), '') else bank_ifsc end,
    updated_at = now(), updated_by = auth.uid()
  where contact_id = v_id;
  return v_id;
end;
$$;

-- What a vendor supplies and at what agreed rate. A changed rate is also proposed to costing (approved there).
create or replace function public.os_vendor_item_save(p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
  v_old numeric;
  v_rate numeric := nullif(p->>'rate', '')::numeric;
  v_item uuid := (p->>'item_id')::uuid;
  v_vendor uuid := (p->>'vendor_id')::uuid;
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can edit vendor rates' using errcode = '42501'; end if;
  if not exists (select 1 from public.vendor_profiles where contact_id = v_vendor) then raise exception 'Vendor not found'; end if;
  if not exists (select 1 from public.cost_materials where id = v_item) then raise exception 'Item not found'; end if;
  select rate into v_old from public.vendor_items where vendor_id = v_vendor and item_id = v_item;
  if coalesce((p->>'preferred')::boolean, false) then
    update public.vendor_items set preferred = false where item_id = v_item and vendor_id <> v_vendor;
  end if;
  insert into public.vendor_items (vendor_id, item_id, vendor_code, rate, min_qty, lead_days, preferred, updated_by)
  values (v_vendor, v_item, nullif(btrim(p->>'vendor_code'), ''), v_rate, nullif(p->>'min_qty', '')::numeric,
          nullif(p->>'lead_days', '')::int, coalesce((p->>'preferred')::boolean, false), auth.uid())
  on conflict (vendor_id, item_id) do update set vendor_code = excluded.vendor_code, rate = excluded.rate,
     min_qty = excluded.min_qty, lead_days = excluded.lead_days, preferred = excluded.preferred,
     updated_at = now(), updated_by = auth.uid()
  returning id into v_id;
  -- Keep costing in step: a new agreed rate on the preferred vendor is proposed as a cost rate
  if v_rate is not null and v_rate is distinct from v_old
     and (select preferred from public.vendor_items where id = v_id)
     and not exists (select 1 from public.cost_rates where material_id = v_item and status = 'proposed') then
    insert into public.cost_rates (material_id, rate, effective_from, status, note, proposed_by)
    values (v_item, v_rate, current_date, 'proposed',
            'Agreed with ' || (select name from public.contacts where id = v_vendor), auth.uid());
  end if;
  return v_id;
end;
$$;

create or replace function public.os_vendor_item_remove(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can edit vendor rates' using errcode = '42501'; end if;
  delete from public.vendor_items where id = p_id;
end;
$$;

-- Stock fields on an item; a new bought or traded item can be added here too
create or replace function public.os_item_save(p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not (public.os_purchase_editor() or coalesce(public.os_has_permission('inventory', 'approve'), false)) then
    raise exception 'Only purchase can edit stock items' using errcode = '42501';
  end if;
  if v_id is null then
    if coalesce(p->>'kind', '') not in ('bought', 'traded', 'other') then
      raise exception 'New materials with a costing rate are added in Costing; here add bought or traded items';
    end if;
    if nullif(btrim(p->>'name'), '') is null then raise exception 'Name the item'; end if;
    insert into public.cost_materials (code, name, kind, unit, is_stocked)
    values (upper(coalesce(nullif(btrim(p->>'code'), ''), 'ITM-' || substr(md5(random()::text), 1, 6))), btrim(p->>'name'),
            p->>'kind', coalesce(nullif(p->>'unit', ''), 'nos'), true)
    returning id into v_id;
  end if;
  update public.cost_materials set
    name = coalesce(nullif(btrim(p->>'name'), ''), name),
    is_stocked = coalesce((p->>'is_stocked')::boolean, is_stocked),
    track_lots = coalesce((p->>'track_lots')::boolean, track_lots),
    purchase_unit = case when p ? 'purchase_unit' then nullif(btrim(p->>'purchase_unit'), '') else purchase_unit end,
    purchase_factor = coalesce(nullif(p->>'purchase_factor', '')::numeric, purchase_factor),
    reorder_min = case when p ? 'reorder_min' then nullif(p->>'reorder_min', '')::numeric else reorder_min end,
    reorder_max = case when p ? 'reorder_max' then nullif(p->>'reorder_max', '')::numeric else reorder_max end,
    hsn = case when p ? 'hsn' then nullif(btrim(p->>'hsn'), '') else hsn end,
    gst_pct = coalesce(nullif(p->>'gst_pct', '')::numeric, gst_pct),
    product_id = case when p ? 'product_id' then nullif(p->>'product_id', '')::uuid else product_id end,
    is_active = coalesce((p->>'is_active')::boolean, is_active),
    updated_at = now()
  where id = v_id;
  if not found then raise exception 'Item not found'; end if;
  return v_id;
end;
$$;

revoke all on function public.os_vendor_save(jsonb), public.os_vendor_item_save(jsonb), public.os_vendor_item_remove(uuid),
  public.os_item_save(jsonb) from public, anon;
grant execute on function public.os_vendor_save(jsonb), public.os_vendor_item_save(jsonb), public.os_vendor_item_remove(uuid),
  public.os_item_save(jsonb) to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Purchase requests and purchase orders
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_purchase_request_add(p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
  m public.cost_materials;
  vi public.vendor_items;
begin
  if not (public.os_purchase_editor() or coalesce(public.os_has_permission('purchase', 'create'), false)) then
    raise exception 'You cannot raise purchase requests' using errcode = '42501';
  end if;
  if coalesce(nullif(p->>'qty', '')::numeric, 0) <= 0 then raise exception 'Enter the quantity'; end if;
  if nullif(p->>'item_id', '') is not null then
    select * into m from public.cost_materials where id = (p->>'item_id')::uuid;
    if not found then raise exception 'Item not found'; end if;
    vi := public.os_item_vendor(m.id);
  elsif nullif(btrim(p->>'description'), '') is null then
    raise exception 'Pick an item or describe what to buy';
  end if;
  insert into public.purchase_requests (order_id, item_id, finish_option_id, description, qty, unit, need_by, vendor_id, rate,
                                        source, note, created_by)
  values (nullif(p->>'order_id', '')::uuid, m.id, nullif(p->>'finish_option_id', '')::uuid, nullif(btrim(p->>'description'), ''),
          (p->>'qty')::numeric, coalesce(m.unit, nullif(p->>'unit', ''), 'nos'),
          coalesce(nullif(p->>'need_by', '')::date, current_date + coalesce(vi.lead_days, 7)),
          coalesce(nullif(p->>'vendor_id', '')::uuid, vi.vendor_id), vi.rate, 'manual', nullif(btrim(p->>'note'), ''), auth.uid())
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.os_purchase_request_update(p_id uuid, p jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can change requests' using errcode = '42501'; end if;
  update public.purchase_requests set
    vendor_id = case when p ? 'vendor_id' then nullif(p->>'vendor_id', '')::uuid else vendor_id end,
    qty = coalesce(nullif(p->>'qty', '')::numeric, qty),
    need_by = coalesce(nullif(p->>'need_by', '')::date, need_by),
    status = case when (p->>'cancel')::boolean then 'cancelled' else status end,
    note = case when p ? 'note' then nullif(btrim(p->>'note'), '') else note end,
    rate = case when p ? 'vendor_id' then (select rate from public.vendor_items vi where vi.vendor_id = nullif(p->>'vendor_id', '')::uuid
                                          and vi.item_id = purchase_requests.item_id) else rate end,
    updated_at = now()
  where id = p_id and status = 'open';
  if not found then raise exception 'Only open requests can change'; end if;
end;
$$;

-- Totals and the approver's flags (no agreed rate, or above it)
create or replace function public.os_po_refresh(p_po uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_flags text[];
begin
  update public.purchase_order_lines set amount = round(qty * rate, 2) where po_id = p_po;
  select coalesce(array_agg(f order by f), '{}') into v_flags from (
    select distinct case when l.rate = 0 then 'No rate entered: ' || coalesce(m.name, l.description)
                         when l.item_id is not null and l.agreed_rate is null then 'No agreed rate: ' || coalesce(m.name, l.description)
                         when l.agreed_rate is not null and l.rate > l.agreed_rate
                           then 'Above the agreed rate: ' || coalesce(m.name, l.description) || ' (' || l.rate || ' vs ' || l.agreed_rate || ')'
                    end as f
    from public.purchase_order_lines l left join public.cost_materials m on m.id = l.item_id
    where l.po_id = p_po) x where f is not null;
  update public.purchase_orders po set
    subtotal = coalesce((select sum(amount) from public.purchase_order_lines where po_id = p_po), 0),
    gst_amount = coalesce((select sum(round(amount * gst_pct / 100, 2)) from public.purchase_order_lines where po_id = p_po), 0),
    flags = v_flags,
    due_date = coalesce((select min(due_date) from public.purchase_order_lines where po_id = p_po), po.due_date),
    updated_at = now()
  where id = p_po;
  update public.purchase_orders set total = subtotal + gst_amount where id = p_po;
end;
$$;
revoke all on function public.os_po_refresh(uuid) from public, anon, authenticated;
grant execute on function public.os_po_refresh(uuid) to service_role;

-- Draft POs from open requests, one per vendor
create or replace function public.os_po_from_requests(p_requests uuid[], p_vendor uuid default null)
returns uuid[]
language plpgsql
security definer
set search_path = public
as $$
declare
  v record;
  r record;
  vi public.vendor_items;
  v_po uuid;
  v_out uuid[] := '{}';
  v_sort int;
  v_qty numeric;
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can make POs' using errcode = '42501'; end if;
  if exists (select 1 from public.purchase_requests where id = any (p_requests) and status <> 'open') then
    raise exception 'Some requests are already on a PO or cancelled';
  end if;
  if exists (select 1 from public.purchase_requests where id = any (p_requests) and coalesce(p_vendor, vendor_id) is null) then
    raise exception 'Pick a vendor for every request';
  end if;
  for v in select coalesce(p_vendor, vendor_id) as vendor_id from public.purchase_requests where id = any (p_requests)
           group by 1 loop
    insert into public.purchase_orders (vendor_id, plant_id, created_by)
    values (v.vendor_id, public.os_default_plant(), auth.uid()) returning id into v_po;
    v_sort := 0;
    for r in select * from public.purchase_requests where id = any (p_requests) and coalesce(p_vendor, vendor_id) = v.vendor_id
             order by need_by nulls last loop
      v_sort := v_sort + 10;
      select * into vi from public.vendor_items where vendor_id = v.vendor_id and item_id = r.item_id;
      v_qty := greatest(r.qty, coalesce(vi.min_qty, 0));
      insert into public.purchase_order_lines (po_id, sort, item_id, finish_option_id, head_code, description, vendor_code,
                                               qty, unit, rate, agreed_rate, gst_pct, due_date, order_id)
      select v_po, v_sort, r.item_id, r.finish_option_id, r.head_code,
             coalesce(r.description, m.name) || coalesce(' · ' || nullif(concat_ws(' ', f.code, f.name), ''), ''),
             coalesce(f.vendor_code, vi.vendor_code), v_qty, r.unit, coalesce(vi.rate, r.rate, 0), vi.rate,
             coalesce(m.gst_pct, 18), r.need_by, r.order_id
      from (select 1) one
      left join public.cost_materials m on m.id = r.item_id
      left join public.finish_options f on f.id = r.finish_option_id
      returning id into r.po_line_id;
      update public.purchase_requests set status = 'on_po', po_line_id = r.po_line_id, vendor_id = v.vendor_id, updated_at = now()
      where id = r.id;
    end loop;
    perform public.os_po_refresh(v_po);
    v_out := v_out || v_po;
  end loop;
  return v_out;
end;
$$;

-- Edit a draft (or a PO sent back): vendor, dates, notes and lines
create or replace function public.os_po_save(p_po uuid, p jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  po public.purchase_orders;
  x jsonb;
  i int := 0;
  vi public.vendor_items;
  v_keep uuid[] := '{}';
  v_line uuid;
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can edit POs' using errcode = '42501'; end if;
  select * into po from public.purchase_orders where id = p_po for update;
  if not found then raise exception 'PO not found'; end if;
  if po.status <> 'draft' then raise exception 'Only a draft PO can change'; end if;
  update public.purchase_orders set
    vendor_id = coalesce(nullif(p->>'vendor_id', '')::uuid, vendor_id),
    notes = case when p ? 'notes' then nullif(btrim(p->>'notes'), '') else notes end,
    due_date = case when p ? 'due_date' then nullif(p->>'due_date', '')::date else due_date end
  where id = p_po returning * into po;
  if p ? 'lines' then
    for x in select * from jsonb_array_elements(p->'lines') loop
      i := i + 1;
      if coalesce(nullif(x->>'qty', '')::numeric, 0) <= 0 then raise exception 'Enter the quantity on line %', i; end if;
      vi := null;
      select * into vi from public.vendor_items where vendor_id = po.vendor_id and item_id = nullif(x->>'item_id', '')::uuid;
      v_line := nullif(x->>'id', '')::uuid;
      if v_line is not null then
        update public.purchase_order_lines set sort = i * 10, qty = (x->>'qty')::numeric,
               rate = coalesce(nullif(x->>'rate', '')::numeric, rate), due_date = coalesce(nullif(x->>'due_date', '')::date, due_date),
               description = coalesce(nullif(btrim(x->>'description'), ''), description), agreed_rate = vi.rate,
               vendor_code = coalesce(nullif(btrim(x->>'vendor_code'), ''), vendor_code)
        where id = v_line and po_id = p_po;
      else
        if nullif(x->>'item_id', '') is null and nullif(btrim(x->>'description'), '') is null then
          raise exception 'Pick an item or describe line %', i;
        end if;
        insert into public.purchase_order_lines (po_id, sort, item_id, finish_option_id, description, vendor_code, qty, unit,
                                                 rate, agreed_rate, gst_pct, due_date, order_id)
        select p_po, i * 10, m.id, nullif(x->>'finish_option_id', '')::uuid, coalesce(nullif(btrim(x->>'description'), ''), m.name),
               coalesce(nullif(btrim(x->>'vendor_code'), ''), vi.vendor_code), (x->>'qty')::numeric,
               coalesce(m.unit, nullif(x->>'unit', ''), 'nos'), coalesce(nullif(x->>'rate', '')::numeric, vi.rate, 0), vi.rate,
               coalesce(m.gst_pct, 18), coalesce(nullif(x->>'due_date', '')::date, current_date + coalesce(vi.lead_days, 7)),
               nullif(x->>'order_id', '')::uuid
        from (select 1) one left join public.cost_materials m on m.id = nullif(x->>'item_id', '')::uuid
        returning id into v_line;
      end if;
      v_keep := v_keep || v_line;
    end loop;
    -- Lines taken off the PO send their requests back to the open list
    update public.purchase_requests set status = 'open', po_line_id = null, updated_at = now()
    where po_line_id in (select id from public.purchase_order_lines where po_id = p_po and not (id = any (v_keep)));
    delete from public.purchase_order_lines where po_id = p_po and not (id = any (v_keep));
  end if;
  -- A changed vendor re-reads the agreed rates
  update public.purchase_order_lines l set agreed_rate = vi2.rate
  from public.vendor_items vi2 where l.po_id = p_po and vi2.vendor_id = po.vendor_id and vi2.item_id = l.item_id;
  update public.purchase_order_lines l set agreed_rate = null
  where l.po_id = p_po and not exists (select 1 from public.vendor_items vi2 where vi2.vendor_id = po.vendor_id and vi2.item_id = l.item_id);
  perform public.os_po_refresh(p_po);
end;
$$;

create or replace function public.os_po_submit(p_po uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  po public.purchase_orders;
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can submit POs' using errcode = '42501'; end if;
  select * into po from public.purchase_orders where id = p_po for update;
  if po.status <> 'draft' then raise exception 'Only a draft PO can be submitted'; end if;
  if not exists (select 1 from public.purchase_order_lines where po_id = p_po) then raise exception 'The PO has no lines'; end if;
  update public.purchase_orders set status = 'to_approve', submitted_by = auth.uid(), submitted_at = now(),
         number = coalesce(number, public.next_document_number('purchase_order'))
  where id = p_po returning * into po;
  perform public.os_notify('purchase.po_to_approve', 'PO to approve · ' || po.number,
    (select name from public.contacts where id = po.vendor_id) || ' · ₹' || to_char(po.total, 'FM99,99,99,990')
    || case when cardinality(po.flags) > 0 then ' · ' || cardinality(po.flags) || ' flag(s)' else '' end,
    '/purchase/orders/' || p_po, null, 'purchase_order', p_po);
end;
$$;

-- Every PO needs the Purchase Manager's approval; sending back returns it to draft
create or replace function public.os_po_decide(p_po uuid, p_approve boolean, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  po public.purchase_orders;
begin
  if not public.os_purchase_approver() then raise exception 'Only the Purchase Manager approves POs' using errcode = '42501'; end if;
  select * into po from public.purchase_orders where id = p_po for update;
  if po.status <> 'to_approve' then raise exception 'This PO is not waiting for approval'; end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Say what to change'; end if;
  if p_approve and cardinality(po.flags) > 0 and nullif(btrim(p_note), '') is null then
    raise exception 'This PO has flags (%); add a note to approve it anyway', array_to_string(po.flags, '; ');
  end if;
  update public.purchase_orders set status = case when p_approve then 'approved' else 'draft' end,
         approved_by = case when p_approve then auth.uid() end, approved_at = case when p_approve then now() end,
         approval_note = nullif(btrim(p_note), '')
  where id = p_po;
  perform public.os_notify('purchase.po_decided', case when p_approve then 'PO approved · ' else 'PO sent back · ' end || po.number,
    nullif(btrim(p_note), ''), '/purchase/orders/' || p_po, coalesce(po.submitted_by, po.created_by), 'purchase_order', p_po);
end;
$$;

create or replace function public.os_po_mark_sent(p_po uuid, p_via text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can send POs' using errcode = '42501'; end if;
  update public.purchase_orders set status = 'sent', sent_at = now(), sent_via = coalesce(nullif(btrim(p_via), ''), 'whatsapp')
  where id = p_po and status in ('approved', 'sent');
  if not found then raise exception 'Approve the PO before sending it'; end if;
end;
$$;

create or replace function public.os_po_cancel(p_po uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can cancel POs' using errcode = '42501'; end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'Say why the PO is cancelled'; end if;
  if exists (select 1 from public.goods_receipts where po_id = p_po) then
    raise exception 'Goods were received against this PO; it cannot be cancelled';
  end if;
  update public.purchase_orders set status = 'cancelled', cancelled_at = now(), cancel_reason = btrim(p_reason)
  where id = p_po and status not in ('cancelled', 'received');
  if not found then raise exception 'This PO cannot be cancelled'; end if;
  update public.purchase_requests set status = 'open', po_line_id = null, updated_at = now()
  where po_line_id in (select id from public.purchase_order_lines where po_id = p_po);
end;
$$;

revoke all on function public.os_purchase_request_add(jsonb), public.os_purchase_request_update(uuid, jsonb),
  public.os_po_from_requests(uuid[], uuid), public.os_po_save(uuid, jsonb), public.os_po_submit(uuid),
  public.os_po_decide(uuid, boolean, text), public.os_po_mark_sent(uuid, text), public.os_po_cancel(uuid, text) from public, anon;
grant execute on function public.os_purchase_request_add(jsonb), public.os_purchase_request_update(uuid, jsonb),
  public.os_po_from_requests(uuid[], uuid), public.os_po_save(uuid, jsonb), public.os_po_submit(uuid),
  public.os_po_decide(uuid, boolean, text), public.os_po_mark_sent(uuid, text), public.os_po_cancel(uuid, text)
  to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 10. Goods inward, QC, issue and adjustments
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Receive against a PO into QC hold. Shade-tracked items get a lot per line.
create or replace function public.os_grn_create(p_po uuid, p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  po public.purchase_orders;
  pl public.purchase_order_lines;
  m public.cost_materials;
  x jsonb;
  v_grn uuid;
  v_lot uuid;
  v_qty numeric;
  v_qc uuid;
  v_n int := 0;
begin
  if not public.os_stock_handler() then raise exception 'Only the stores can receive goods' using errcode = '42501'; end if;
  select * into po from public.purchase_orders where id = p_po for update;
  if not found then raise exception 'PO not found'; end if;
  if po.status not in ('approved', 'sent', 'partial') then raise exception 'Goods can only come in against an approved PO'; end if;
  v_qc := public.os_plant_location(po.plant_id, 'qc');
  insert into public.goods_receipts (number, po_id, challan_ref, note, received_by)
  values (public.next_document_number('goods_receipt'), p_po, nullif(btrim(p->>'challan_ref'), ''), nullif(btrim(p->>'note'), ''), auth.uid())
  returning id into v_grn;
  for x in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
    v_qty := nullif(x->>'qty', '')::numeric;
    continue when coalesce(v_qty, 0) <= 0;
    select * into pl from public.purchase_order_lines where id = (x->>'po_line_id')::uuid and po_id = p_po for update;
    if not found then raise exception 'That line is not on this PO'; end if;
    if pl.received_qty - pl.rejected_qty + v_qty > pl.qty * 1.1 then
      raise exception 'More than 10%% over the ordered quantity on %', pl.description;
    end if;
    v_lot := null;
    if pl.item_id is not null then
      select * into m from public.cost_materials where id = pl.item_id;
      if m.track_lots or nullif(btrim(x->>'vendor_batch'), '') is not null then
        insert into public.stock_lots (item_id, finish_option_id, lot_no, vendor_id, vendor_batch)
        values (pl.item_id, pl.finish_option_id,
                (select number from public.goods_receipts where id = v_grn) || '-' || (v_n + 1),
                po.vendor_id, nullif(btrim(x->>'vendor_batch'), ''))
        returning id into v_lot;
      end if;
      if m.is_stocked then
        perform public.os_stock_move(pl.item_id, v_lot, v_qty, public.os_location('VENDOR'), v_qc, 'receipt', pl.rate,
                                     pl.order_id, 'goods_receipt', v_grn, null);
      end if;
    end if;
    insert into public.goods_receipt_lines (grn_id, po_line_id, qty, lot_id) values (v_grn, pl.id, v_qty, v_lot);
    update public.purchase_order_lines set received_qty = received_qty + v_qty where id = pl.id;
    v_n := v_n + 1;
  end loop;
  if v_n = 0 then raise exception 'Enter what came in'; end if;
  update public.purchase_orders set status = 'partial' where id = p_po;
  perform public.os_notify('stock.received', 'Goods in QC · ' || po.number,
    (select name from public.contacts where id = po.vendor_id) || ' · ' || v_n || ' line' || case when v_n = 1 then '' else 's' end,
    '/stores/qc', null, 'goods_receipt', v_grn);
  return v_grn;
end;
$$;

-- Pass and reject what is in QC hold for one receipt line
create or replace function public.os_grn_qc(p_line uuid, p_pass numeric, p_reject numeric, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  gl public.goods_receipt_lines;
  g public.goods_receipts;
  pl public.purchase_order_lines;
  po public.purchase_orders;
  m public.cost_materials;
  v_qc uuid;
begin
  if not public.os_stock_handler() then raise exception 'Only the stores or QC can pass goods' using errcode = '42501'; end if;
  select * into gl from public.goods_receipt_lines where id = p_line for update;
  if not found then raise exception 'Receipt line not found'; end if;
  if gl.qc_status = 'done' then raise exception 'QC is already done for this line'; end if;
  p_pass := coalesce(p_pass, 0); p_reject := coalesce(p_reject, 0);
  if p_pass < 0 or p_reject < 0 or p_pass + p_reject <> gl.qty then
    raise exception 'Passed and rejected must add up to the % received', gl.qty;
  end if;
  if p_reject > 0 and nullif(btrim(p_note), '') is null then raise exception 'Say why goods were rejected'; end if;
  select * into g from public.goods_receipts where id = gl.grn_id;
  select * into pl from public.purchase_order_lines where id = gl.po_line_id for update;
  select * into po from public.purchase_orders where id = pl.po_id for update;
  v_qc := public.os_plant_location(po.plant_id, 'qc');
  select * into m from public.cost_materials where id = pl.item_id;
  if m.id is not null and m.is_stocked then
    if p_pass > 0 then
      perform public.os_stock_move(m.id, gl.lot_id, p_pass, v_qc, public.os_plant_location(po.plant_id, 'store'), 'qc_pass',
                                   null, pl.order_id, 'goods_receipt', g.id, p_note);
    end if;
    if p_reject > 0 then
      perform public.os_stock_move(m.id, gl.lot_id, p_reject, v_qc, public.os_location('RETURN'), 'qc_reject',
                                   null, pl.order_id, 'goods_receipt', g.id, p_note);
    end if;
  end if;
  update public.goods_receipt_lines set passed_qty = p_pass, rejected_qty = p_reject, qc_status = 'done',
         qc_note = nullif(btrim(p_note), ''), qc_by = auth.uid(), qc_at = now()
  where id = p_line;
  update public.purchase_order_lines set accepted_qty = accepted_qty + p_pass, rejected_qty = rejected_qty + p_reject where id = pl.id;
  if not exists (select 1 from public.goods_receipt_lines where grn_id = g.id and qc_status = 'pending') then
    update public.goods_receipts set status = 'done' where id = g.id;
  end if;
  -- Fully accepted: the PO is received; rejected quantities stay open to be resent
  if not exists (select 1 from public.purchase_order_lines where po_id = po.id and accepted_qty < qty) then
    update public.purchase_orders set status = 'received' where id = po.id;
  end if;
  if p_reject > 0 then
    perform public.os_notify('stock.qc_failed', 'Rejected at QC · ' || po.number,
      p_reject || ' ' || coalesce(pl.unit, '') || ' of ' || pl.description || ': ' || btrim(p_note), '/purchase/orders/' || po.id,
      null, 'purchase_order', po.id);
  end if;
  if m.id is not null and m.is_stocked and p_pass > 0 then
    perform public.os_stock_reserve_waiting(m.id);
  elsif pl.order_id is not null then
    perform public.os_stock_reserve_order(pl.order_id);
  end if;
end;
$$;

-- Issue held stock to an order (store → WIP) and take returns back. Job cards (Phase 4) will call these.
create or replace function public.os_stock_issue(p_order uuid, p_item uuid, p_lot uuid, p_qty numeric, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.orders;
  r public.stock_reservations;
  v_left numeric := p_qty;
  v_take numeric;
  v_store uuid;
begin
  if not public.os_stock_handler() then raise exception 'Only the stores can issue stock' using errcode = '42501'; end if;
  select * into o from public.orders where id = p_order;
  if not found or o.status = 'cancelled' then raise exception 'Order not found or cancelled'; end if;
  v_store := public.os_plant_location(null, 'store');
  -- Take from this order's hold first; anything beyond it must be free stock
  for r in select * from public.stock_reservations where order_id = p_order and item_id = p_item
           and lot_id is not distinct from p_lot and status = 'active' and qty > 0 for update loop
    v_take := least(r.qty, v_left);
    update public.stock_reservations set qty = qty - v_take, issued_qty = issued_qty + v_take,
           status = case when qty - v_take <= 0 then 'done' else status end, updated_at = now()
    where id = r.id;
    v_left := v_left - v_take;
    exit when v_left <= 0;
  end loop;
  if v_left > 0 and public.os_stock_free(p_item, p_lot) < v_left then
    raise exception 'Only % free beyond this order''s hold', round(greatest(public.os_stock_free(p_item, p_lot), 0), 3);
  end if;
  perform public.os_stock_move(p_item, p_lot, p_qty, v_store, public.os_plant_location(null, 'wip'), 'issue', null, p_order,
                               'order', p_order, p_note);
  if v_left > 0 then
    insert into public.stock_reservations (order_id, item_id, finish_option_id, lot_id, qty, issued_qty, status)
    values (p_order, p_item, (select finish_option_id from public.stock_lots where id = p_lot), p_lot, 0, v_left, 'done');
  end if;
  perform public.os_order_event(p_order, 'materials_issued',
    round(p_qty, 3) || ' ' || (select unit from public.cost_materials where id = p_item) || ' ' ||
    (select name from public.cost_materials where id = p_item) || ' issued');
end;
$$;

create or replace function public.os_stock_return(p_order uuid, p_item uuid, p_lot uuid, p_qty numeric, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_issued numeric;
begin
  if not public.os_stock_handler() then raise exception 'Only the stores can take returns' using errcode = '42501'; end if;
  select coalesce(sum(case when reason = 'issue' then qty else -qty end), 0) into v_issued
  from public.stock_moves where order_id = p_order and item_id = p_item and lot_id is not distinct from p_lot
    and reason in ('issue', 'return');
  if p_qty > v_issued then raise exception 'Only % was issued to this order', round(v_issued, 3); end if;
  perform public.os_stock_move(p_item, p_lot, p_qty, public.os_plant_location(null, 'wip'), public.os_plant_location(null, 'store'),
                               'return', null, p_order, 'order', p_order, p_note);
  update public.stock_reservations set issued_qty = greatest(issued_qty - p_qty, 0), updated_at = now()
  where id = (select id from public.stock_reservations where order_id = p_order and item_id = p_item
              and lot_id is not distinct from p_lot and issued_qty > 0 order by updated_at desc limit 1);
end;
$$;

-- Opening stock and corrections (Purchase Manager / GM): a positive qty adds to a location, negative takes away
create or replace function public.os_stock_adjust(p_item uuid, p_shade uuid, p_lot uuid, p_location uuid, p_qty numeric,
                                                  p_cost numeric default null, p_reason text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  m public.cost_materials;
  v_lot uuid := p_lot;
  v_id uuid;
begin
  if not (coalesce(public.os_has_permission('inventory', 'approve'), false) or public.os_is_top_exec()) then
    raise exception 'Only the Purchase Manager or GM can adjust stock' using errcode = '42501';
  end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'Say why the stock is adjusted'; end if;
  if coalesce(p_qty, 0) = 0 then raise exception 'Enter the quantity'; end if;
  select * into m from public.cost_materials where id = p_item;
  if not found or not m.is_stocked then raise exception 'Not a stock item'; end if;
  if v_lot is null and m.track_lots then
    if p_qty < 0 then raise exception 'Pick the lot to take from'; end if;
    insert into public.stock_lots (item_id, finish_option_id, lot_no, note)
    values (p_item, p_shade, 'OPEN-' || to_char(now(), 'YYMMDD') || '-' || substr(md5(random()::text), 1, 4), btrim(p_reason))
    returning id into v_lot;
  end if;
  if p_qty > 0 then
    v_id := public.os_stock_move(p_item, v_lot, p_qty, public.os_location('ADJUST'), p_location,
                                 case when p_cost is not null then 'opening' else 'adjust' end, p_cost, null, null, null, p_reason);
    perform public.os_stock_reserve_waiting(p_item);
  else
    v_id := public.os_stock_move(p_item, v_lot, -p_qty, p_location, public.os_location('ADJUST'), 'adjust', null, null, null, null, p_reason);
  end if;
  return v_id;
end;
$$;

revoke all on function public.os_grn_create(uuid, jsonb), public.os_grn_qc(uuid, numeric, numeric, text),
  public.os_stock_issue(uuid, uuid, uuid, numeric, text), public.os_stock_return(uuid, uuid, uuid, numeric, text),
  public.os_stock_adjust(uuid, uuid, uuid, uuid, numeric, numeric, text) from public, anon;
grant execute on function public.os_grn_create(uuid, jsonb), public.os_grn_qc(uuid, numeric, numeric, text),
  public.os_stock_issue(uuid, uuid, uuid, numeric, text), public.os_stock_return(uuid, uuid, uuid, numeric, text),
  public.os_stock_adjust(uuid, uuid, uuid, uuid, numeric, numeric, text) to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 11. Sweep: planning every hour, late POs once
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_purchase_sweep()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_last timestamptz;
  v_every int;
  v_mrp jsonb := null;
  po record;
  v_late int := 0;
begin
  select nullif(value #>> '{}', 'null')::timestamptz into v_last from public.os_settings where key = 'purchase.last_mrp_at';
  select coalesce((value #>> '{}')::int, 60) into v_every from public.os_settings where key = 'purchase.mrp_every_minutes';
  if v_last is null or v_last < now() - make_interval(mins => coalesce(v_every, 60)) then
    v_mrp := public.os_mrp_core(null);
  end if;
  for po in select p.*, c.name as vendor_name from public.purchase_orders p join public.contacts c on c.id = p.vendor_id
            where p.status in ('approved', 'sent', 'partial') and p.due_date < current_date and p.late_notified_at is null loop
    perform public.os_notify('purchase.po_late', 'PO late · ' || po.number,
      po.vendor_name || ' was due ' || to_char(po.due_date, 'DD Mon'), '/purchase/orders/' || po.id, null, 'purchase_order', po.id);
    update public.purchase_orders set late_notified_at = now() where id = po.id;
    v_late := v_late + 1;
  end loop;
  return jsonb_build_object('mrp', v_mrp, 'late', v_late);
end;
$$;
revoke all on function public.os_purchase_sweep() from public, anon, authenticated;
grant execute on function public.os_purchase_sweep() to service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 12. Lists the app reads
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace view public.vendor_list as
select c.id, c.name, c.phone, c.email, c.street, c.city, c.state, c.pincode, c.gstin, c.notes,
       vp.pan, vp.payment_days, vp.is_msme, vp.udyam_no, vp.lead_days, vp.contact_person, vp.is_active,
       case when coalesce(public.os_has_permission('accounts', 'view'), false) or public.os_is_top_exec() then vp.bank_name end as bank_name,
       case when coalesce(public.os_has_permission('accounts', 'view'), false) or public.os_is_top_exec() then vp.bank_account end as bank_account,
       case when coalesce(public.os_has_permission('accounts', 'view'), false) or public.os_is_top_exec() then vp.bank_ifsc end as bank_ifsc,
       (select count(*)::int from public.vendor_items vi where vi.vendor_id = c.id) as item_count,
       (select count(*)::int from public.purchase_orders po where po.vendor_id = c.id and po.status in ('approved', 'sent', 'partial')) as open_pos,
       public.os_purchase_editor() as can_edit
from public.contacts c join public.vendor_profiles vp on vp.contact_id = c.id
where c.kind = 'vendor' and (coalesce(public.os_has_permission('purchase', 'view'), false) or public.os_is_top_exec());
revoke all on public.vendor_list from anon, public;
grant select on public.vendor_list to authenticated;

create or replace view public.vendor_item_list as
select vi.id, vi.vendor_id, c.name as vendor_name, vi.item_id, m.code as item_code, m.name as item_name, m.unit, vi.vendor_code,
       case when public.os_purchase_rates_viewer() then vi.rate end as rate, vi.min_qty, vi.lead_days, vi.preferred, vi.updated_at
from public.vendor_items vi join public.contacts c on c.id = vi.vendor_id join public.cost_materials m on m.id = vi.item_id
where coalesce(public.os_has_permission('purchase', 'view'), false) or public.os_is_top_exec();
revoke all on public.vendor_item_list from anon, public;
grant select on public.vendor_item_list to authenticated;

create or replace view public.stock_location_list as
select l.*, p.code as plant_code from public.stock_locations l left join public.plants p on p.id = l.plant_id
where public.os_stock_viewer();
revoke all on public.stock_location_list from anon, public;
grant select on public.stock_location_list to authenticated;

-- On hand per item, lot and real location
create or replace view public.stock_on_hand as
select x.item_id, m.code as item_code, m.name as item_name, m.unit, x.lot_id, sl.lot_no, sl.vendor_batch, sl.received_on,
       sl.finish_option_id, f.code as shade_code, f.name as shade_name, f.image_path as shade_image,
       x.location_id, l.code as location_code, l.name as location_name, l.kind as location_kind, x.qty,
       coalesce((select sum(r.qty) from public.stock_reservations r where r.item_id = x.item_id and r.lot_id is not distinct from x.lot_id
                 and r.status = 'active' and l.kind = 'store'), 0) as reserved
from (select item_id, lot_id, location_id, sum(q) as qty
      from (select item_id, lot_id, to_location as location_id, qty as q from public.stock_moves
            union all select item_id, lot_id, from_location, -qty from public.stock_moves) mv
      group by item_id, lot_id, location_id) x
join public.stock_locations l on l.id = x.location_id and l.kind in ('store', 'qc', 'wip', 'fg', 'showroom', 'partner', 'job_work')
join public.cost_materials m on m.id = x.item_id
left join public.stock_lots sl on sl.id = x.lot_id
left join public.finish_options f on f.id = sl.finish_option_id
where x.qty <> 0 and public.os_stock_viewer();
revoke all on public.stock_on_hand from anon, public;
grant select on public.stock_on_hand to authenticated;

create or replace view public.stock_item_list as
select m.id, m.code, m.name, m.kind, m.unit, m.is_stocked, m.track_lots, m.purchase_unit, m.purchase_factor, m.reorder_min,
       m.reorder_max, m.hsn, m.gst_pct, m.is_active, m.product_id, m.finish_option_id,
       coalesce(s.store_qty, 0) as store_qty, coalesce(s.qc_qty, 0) as qc_qty, coalesce(s.wip_qty, 0) as wip_qty,
       coalesce((select sum(r.qty) from public.stock_reservations r where r.item_id = m.id and r.status = 'active'), 0) as reserved_qty,
       coalesce((select sum(pl.qty - pl.accepted_qty - pl.rejected_qty) from public.purchase_order_lines pl
                 join public.purchase_orders po on po.id = pl.po_id
                 where pl.item_id = m.id and po.status in ('approved', 'sent', 'partial')), 0) as on_order_qty,
       coalesce((select sum(pr.qty) from public.purchase_requests pr where pr.item_id = m.id and pr.status = 'open'), 0) as requested_qty,
       case when public.os_purchase_rates_viewer() then c.avg_cost end as avg_cost,
       case when public.os_purchase_rates_viewer() then round(coalesce(s.store_qty + s.qc_qty, 0) * coalesce(c.avg_cost, 0), 2) end as stock_value,
       (m.reorder_min is not null and coalesce(s.store_qty, 0) < m.reorder_min) as below_min,
       (select vi.vendor_id from public.vendor_items vi where vi.item_id = m.id order by vi.preferred desc, vi.rate nulls last limit 1) as vendor_id,
       public.os_purchase_editor() as can_edit
from public.cost_materials m
left join (select mv.item_id,
                  sum(case when l.kind = 'store' then mv.q else 0 end) as store_qty,
                  sum(case when l.kind = 'qc' then mv.q else 0 end) as qc_qty,
                  sum(case when l.kind = 'wip' then mv.q else 0 end) as wip_qty
           from (select item_id, to_location as loc, qty as q from public.stock_moves
                 union all select item_id, from_location, -qty from public.stock_moves) mv
           join public.stock_locations l on l.id = mv.loc group by mv.item_id) s on s.item_id = m.id
left join public.stock_item_costs c on c.item_id = m.id
where m.kind not in ('process', 'labour') and public.os_stock_viewer();
revoke all on public.stock_item_list from anon, public;
grant select on public.stock_item_list to authenticated;

create or replace view public.stock_move_list as
select mv.id, mv.moved_at, mv.item_id, m.name as item_name, m.unit, mv.lot_id, sl.lot_no, f.code as shade_code, f.name as shade_name,
       mv.qty, mv.from_location, lf.name as from_name, mv.to_location, lt.name as to_name, mv.reason,
       case when public.os_purchase_rates_viewer() then mv.unit_cost end as unit_cost,
       mv.order_id, o.number as order_number, mv.ref_type, mv.ref_id, mv.note, p.full_name as created_by_name
from public.stock_moves mv
join public.cost_materials m on m.id = mv.item_id
join public.stock_locations lf on lf.id = mv.from_location
join public.stock_locations lt on lt.id = mv.to_location
left join public.stock_lots sl on sl.id = mv.lot_id
left join public.finish_options f on f.id = sl.finish_option_id
left join public.orders o on o.id = mv.order_id
left join public.profiles p on p.id = mv.created_by
where public.os_stock_viewer();
revoke all on public.stock_move_list from anon, public;
grant select on public.stock_move_list to authenticated;

create or replace view public.purchase_request_list as
select pr.id, pr.order_id, o.number as order_number, c.name as contact_name, pr.item_id, m.code as item_code,
       coalesce(m.name, pr.description) as item_name, m.kind as item_kind, pr.finish_option_id, f.code as shade_code, f.name as shade_name,
       f.image_path as shade_image, pr.head_code, pr.description, pr.qty, pr.unit, pr.need_by, pr.vendor_id, v.name as vendor_name,
       case when public.os_purchase_rates_viewer() then pr.rate end as rate, pr.source, pr.status, pr.po_line_id,
       pol.po_id, po.number as po_number, pr.note, pr.created_at, (pr.need_by < current_date and pr.status = 'open') as late
from public.purchase_requests pr
left join public.orders o on o.id = pr.order_id
left join public.contacts c on c.id = o.contact_id
left join public.cost_materials m on m.id = pr.item_id
left join public.finish_options f on f.id = pr.finish_option_id
left join public.contacts v on v.id = pr.vendor_id
left join public.purchase_order_lines pol on pol.id = pr.po_line_id
left join public.purchase_orders po on po.id = pol.po_id
where coalesce(public.os_has_permission('purchase', 'view'), false) or public.os_is_top_exec();
revoke all on public.purchase_request_list from anon, public;
grant select on public.purchase_request_list to authenticated;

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
       public.os_stock_handler() as can_receive, public.os_purchase_rates_viewer() as sees_rates
from public.purchase_orders po
join public.contacts c on c.id = po.vendor_id
left join public.plants pl on pl.id = po.plant_id
left join public.profiles sp on sp.id = po.submitted_by
left join public.profiles ap on ap.id = po.approved_by
left join public.profiles cp on cp.id = po.created_by
where coalesce(public.os_has_permission('purchase', 'view'), false) or public.os_stock_handler() or public.os_is_top_exec();
revoke all on public.purchase_order_list from anon, public;
grant select on public.purchase_order_list to authenticated;

create or replace view public.purchase_order_line_list as
select l.id, l.po_id, l.sort, l.item_id, m.code as item_code, m.track_lots, l.finish_option_id, f.code as shade_code,
       f.name as shade_name, f.image_path as shade_image, l.head_code, l.description, l.vendor_code, l.qty, l.unit,
       case when public.os_purchase_rates_viewer() then l.rate end as rate,
       case when public.os_purchase_rates_viewer() then l.agreed_rate end as agreed_rate,
       l.gst_pct, case when public.os_purchase_rates_viewer() then l.amount end as amount,
       l.due_date, l.order_id, o.number as order_number, l.received_qty, l.accepted_qty, l.rejected_qty,
       greatest(l.qty - l.accepted_qty - (l.received_qty - l.accepted_qty - l.rejected_qty), 0) as to_receive
from public.purchase_order_lines l
left join public.cost_materials m on m.id = l.item_id
left join public.finish_options f on f.id = l.finish_option_id
left join public.orders o on o.id = l.order_id
where coalesce(public.os_has_permission('purchase', 'view'), false) or public.os_stock_handler() or public.os_is_top_exec();
revoke all on public.purchase_order_line_list from anon, public;
grant select on public.purchase_order_line_list to authenticated;

create or replace view public.goods_receipt_line_list as
select gl.id, gl.grn_id, g.number as grn_number, g.received_at, g.challan_ref, g.note as grn_note, g.status as grn_status,
       rp.full_name as received_by_name, g.po_id, po.number as po_number, c.name as vendor_name,
       gl.po_line_id, l.description, l.item_id, l.unit, l.order_id, o.number as order_number, gl.qty, gl.lot_id, sl.lot_no,
       f.code as shade_code, f.name as shade_name, f.image_path as shade_image,
       gl.passed_qty, gl.rejected_qty, gl.qc_status, gl.qc_note, qp.full_name as qc_by_name, gl.qc_at
from public.goods_receipt_lines gl
join public.goods_receipts g on g.id = gl.grn_id
join public.purchase_orders po on po.id = g.po_id
join public.contacts c on c.id = po.vendor_id
join public.purchase_order_lines l on l.id = gl.po_line_id
left join public.orders o on o.id = l.order_id
left join public.stock_lots sl on sl.id = gl.lot_id
left join public.finish_options f on f.id = coalesce(sl.finish_option_id, l.finish_option_id)
left join public.profiles rp on rp.id = g.received_by
left join public.profiles qp on qp.id = gl.qc_by
where public.os_stock_viewer();
revoke all on public.goods_receipt_line_list from anon, public;
grant select on public.goods_receipt_line_list to authenticated;

-- Per order: what it needs, what is held or issued, what is short and when the PO is due. Quantities only.
create or replace view public.order_material_status as
select n.order_id, o.number as order_number, n.item_id, m.name as item_name, m.unit, n.finish_option_id,
       f.code as shade_code, f.name as shade_name, f.image_path as shade_image, n.qty as need_qty,
       coalesce(r.held, 0) as reserved_qty, coalesce(r.issued, 0) as issued_qty,
       greatest(n.qty - coalesce(r.held, 0) - coalesce(r.issued, 0), 0) as short_qty,
       coalesce(p.on_po, 0) as on_po_qty, p.due as po_due,
       (select string_agg(distinct sl.lot_no, ', ') from public.stock_reservations x join public.stock_lots sl on sl.id = x.lot_id
        where x.order_id = n.order_id and x.item_id = n.item_id and x.finish_option_id is not distinct from n.finish_option_id
          and x.status in ('active', 'done')) as lots
from public.os_order_item_needs n
join public.orders o on o.id = n.order_id
join public.cost_materials m on m.id = n.item_id
left join public.finish_options f on f.id = n.finish_option_id
left join lateral (select sum(x.qty) as held, sum(x.issued_qty) as issued from public.stock_reservations x
                   where x.order_id = n.order_id and x.item_id = n.item_id
                     and x.finish_option_id is not distinct from n.finish_option_id and x.status in ('active', 'done')) r on true
left join lateral (select sum(pl.qty - pl.accepted_qty - pl.rejected_qty) as on_po, min(coalesce(pl.due_date, po.due_date)) as due
                   from public.purchase_order_lines pl join public.purchase_orders po on po.id = pl.po_id
                   where pl.order_id = n.order_id and pl.item_id = n.item_id
                     and pl.finish_option_id is not distinct from n.finish_option_id
                     and po.status in ('approved', 'sent', 'partial')) p on true
where public.os_stock_viewer() or public.os_can_see_owned('sales.orders', o.salesperson_id, o.brand_id)
   or public.os_order_sales_side(o.salesperson_id, o.brand_id);
revoke all on public.order_material_status from anon, public;
grant select on public.order_material_status to authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 13. Orders already locked get their holds and requests now
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$
declare r record;
begin
  for r in select id from public.orders where bom_status = 'locked' and status not in ('cancelled', 'dispatched', 'delivered', 'closed') loop
    perform public.os_mrp_core(r.id);
  end loop;
end $$;

insert into supabase_migrations.schema_migrations (version, name) values ('20261228100000', 'phase3a_purchase_stock');

-- ═════ 20261228110000_phase3a_screens.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261228110000') then raise exception 'Step already run: 20261228110000_phase3a_screens.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 3a · for the screens: purchase order print details and terms; a stock correction may not take away
-- stock that is kept aside for orders.

insert into public.os_settings (key, value, description) values
  ('purchase.po_terms', jsonb_build_array(
     'Please quote our PO number on your delivery challan and invoice.',
     'Deliver to the address above by the due date. Tell us at once if the date will slip.',
     'Shade, size and material must match the vendor code on each line. Goods that fail our quality check are returned at your cost.',
     'Rates are before GST. GST is charged as shown.',
     'Payment as per agreed terms from the date of a correct invoice and accepted goods.'),
   'Terms printed on every purchase order')
on conflict (key) do nothing;

create or replace function public.os_po_print_settings()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select case when coalesce(public.os_has_permission('purchase', 'view'), false) or public.os_is_top_exec() then jsonb_build_object(
    'company', (select value from public.os_settings where key = 'company.profile'),
    'terms', (select value from public.os_settings where key = 'purchase.po_terms')) end;
$$;
revoke all on function public.os_po_print_settings() from public, anon;
grant execute on function public.os_po_print_settings() to authenticated, service_role;

-- Taking stock away from a store may not dip into what is kept aside for orders
create or replace function public.os_stock_adjust(p_item uuid, p_shade uuid, p_lot uuid, p_location uuid, p_qty numeric,
                                                  p_cost numeric default null, p_reason text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  m public.cost_materials;
  v_lot uuid := p_lot;
  v_id uuid;
  v_free numeric;
  v_lot_no text;
  v_n int := 1;
begin
  if not (coalesce(public.os_has_permission('inventory', 'approve'), false) or public.os_is_top_exec()) then
    raise exception 'Only the Purchase Manager or GM can adjust stock' using errcode = '42501';
  end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'Say why the stock is adjusted'; end if;
  if coalesce(p_qty, 0) = 0 then raise exception 'Enter the quantity'; end if;
  select * into m from public.cost_materials where id = p_item;
  if not found or not m.is_stocked then raise exception 'Not a stock item'; end if;
  if v_lot is null and m.track_lots then
    if p_qty < 0 then raise exception 'Pick the batch to take from'; end if;
    v_lot_no := 'Opening ' || to_char(current_date, 'DD Mon YYYY');
    while exists (select 1 from public.stock_lots where item_id = p_item and lot_no = v_lot_no) loop
      v_n := v_n + 1;
      v_lot_no := 'Opening ' || to_char(current_date, 'DD Mon YYYY') || ' (' || v_n || ')';
    end loop;
    insert into public.stock_lots (item_id, finish_option_id, lot_no, note)
    values (p_item, p_shade, v_lot_no, btrim(p_reason))
    returning id into v_lot;
  end if;
  if p_qty > 0 then
    v_id := public.os_stock_move(p_item, v_lot, p_qty, public.os_location('ADJUST'), p_location,
                                 case when p_cost is not null then 'opening' else 'adjust' end, p_cost, null, null, null, p_reason);
    perform public.os_stock_reserve_waiting(p_item);
  else
    if (select kind from public.stock_locations where id = p_location) = 'store' then
      v_free := public.os_stock_free(p_item, v_lot);
      if v_free < -p_qty then
        raise exception 'Only % is free; the rest is kept aside for orders', round(greatest(v_free, 0), 3);
      end if;
    end if;
    v_id := public.os_stock_move(p_item, v_lot, -p_qty, p_location, public.os_location('ADJUST'), 'adjust', null, null, null, null, p_reason);
  end if;
  return v_id;
end;
$$;

-- What is kept aside for each order, by batch: the stores give it to the factory from here
create or replace view public.order_stock_holds as
select r.id, r.order_id, o.number as order_number, c.name as contact_name, r.item_id, m.name as item_name, m.unit,
       r.lot_id, sl.lot_no, coalesce(sl.finish_option_id, r.finish_option_id) as finish_option_id, f.code as shade_code,
       f.name as shade_name, f.image_path as shade_image, r.qty as held_qty, r.issued_qty, r.status, r.updated_at
from public.stock_reservations r
join public.orders o on o.id = r.order_id
left join public.contacts c on c.id = o.contact_id
join public.cost_materials m on m.id = r.item_id
left join public.stock_lots sl on sl.id = r.lot_id
left join public.finish_options f on f.id = coalesce(sl.finish_option_id, r.finish_option_id)
where r.status in ('active', 'done') and (r.qty > 0 or r.issued_qty > 0) and public.os_stock_viewer();
revoke all on public.order_stock_holds from anon, public;
grant select on public.order_stock_holds to authenticated;

-- Draft POs from open requests, one per vendor; the vendor minimum applies to the item total, not each line
create or replace function public.os_po_from_requests(p_requests uuid[], p_vendor uuid default null)
returns uuid[]
language plpgsql
security definer
set search_path = public
as $$
declare
  v record;
  r record;
  vi public.vendor_items;
  v_po uuid;
  v_out uuid[] := '{}';
  v_sort int;
  v_qty numeric;
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can make POs' using errcode = '42501'; end if;
  if exists (select 1 from public.purchase_requests where id = any (p_requests) and status <> 'open') then
    raise exception 'Some requests are already on a PO or cancelled';
  end if;
  if exists (select 1 from public.purchase_requests where id = any (p_requests) and coalesce(p_vendor, vendor_id) is null) then
    raise exception 'Pick a vendor for every request';
  end if;
  for v in select coalesce(p_vendor, vendor_id) as vendor_id from public.purchase_requests where id = any (p_requests)
           group by 1 loop
    insert into public.purchase_orders (vendor_id, plant_id, created_by)
    values (v.vendor_id, public.os_default_plant(), auth.uid()) returning id into v_po;
    v_sort := 0;
    for r in select * from public.purchase_requests where id = any (p_requests) and coalesce(p_vendor, vendor_id) = v.vendor_id
             order by need_by nulls last loop
      v_sort := v_sort + 10;
      select * into vi from public.vendor_items where vendor_id = v.vendor_id and item_id = r.item_id;
      v_qty := r.qty;
      insert into public.purchase_order_lines (po_id, sort, item_id, finish_option_id, head_code, description, vendor_code,
                                               qty, unit, rate, agreed_rate, gst_pct, due_date, order_id)
      select v_po, v_sort, r.item_id, r.finish_option_id, r.head_code,
             coalesce(r.description, m.name) || coalesce(' · ' || nullif(concat_ws(' ', f.code, f.name), ''), ''),
             coalesce(f.vendor_code, vi.vendor_code), v_qty, r.unit, coalesce(vi.rate, r.rate, 0), vi.rate,
             coalesce(m.gst_pct, 18), r.need_by, r.order_id
      from (select 1) one
      left join public.cost_materials m on m.id = r.item_id
      left join public.finish_options f on f.id = r.finish_option_id
      returning id into r.po_line_id;
      update public.purchase_requests set status = 'on_po', po_line_id = r.po_line_id, vendor_id = v.vendor_id, updated_at = now()
      where id = r.id;
    end loop;
    -- The vendor's smallest order applies to the item's total on this PO: top up its last line
    update public.purchase_order_lines l set qty = l.qty + (x.min_qty - x.total)
    from (select distinct on (pl.item_id) pl.id, vi2.min_qty, sum(pl.qty) over (partition by pl.item_id) as total
          from public.purchase_order_lines pl
          join public.vendor_items vi2 on vi2.vendor_id = v.vendor_id and vi2.item_id = pl.item_id
          where pl.po_id = v_po and vi2.min_qty is not null
          order by pl.item_id, pl.sort desc) x
    where l.id = x.id and x.total < x.min_qty;
    perform public.os_po_refresh(v_po);
    v_out := v_out || v_po;
  end loop;
  return v_out;
end;
$$;

-- Per order (purchase orders not yet approved count too, flagged): what it needs, what is held or issued, what is short and when the PO is due. Quantities only.
create or replace view public.order_material_status as
select n.order_id, o.number as order_number, n.item_id, m.name as item_name, m.unit, n.finish_option_id,
       f.code as shade_code, f.name as shade_name, f.image_path as shade_image, n.qty as need_qty,
       coalesce(r.held, 0) as reserved_qty, coalesce(r.issued, 0) as issued_qty,
       greatest(n.qty - coalesce(r.held, 0) - coalesce(r.issued, 0), 0) as short_qty,
       coalesce(p.on_po, 0) as on_po_qty, p.due as po_due,
       (select string_agg(distinct sl.lot_no, ', ') from public.stock_reservations x join public.stock_lots sl on sl.id = x.lot_id
        where x.order_id = n.order_id and x.item_id = n.item_id and x.finish_option_id is not distinct from n.finish_option_id
          and x.status in ('active', 'done')) as lots,
       coalesce(p.waiting, false) as po_not_approved
from public.os_order_item_needs n
join public.orders o on o.id = n.order_id
join public.cost_materials m on m.id = n.item_id
left join public.finish_options f on f.id = n.finish_option_id
left join lateral (select sum(x.qty) as held, sum(x.issued_qty) as issued from public.stock_reservations x
                   where x.order_id = n.order_id and x.item_id = n.item_id
                     and x.finish_option_id is not distinct from n.finish_option_id and x.status in ('active', 'done')) r on true
left join lateral (select sum(pl.qty - pl.accepted_qty - pl.rejected_qty) as on_po, min(coalesce(pl.due_date, po.due_date)) as due,
                          bool_and(po.status in ('draft', 'to_approve')) as waiting
                   from public.purchase_order_lines pl join public.purchase_orders po on po.id = pl.po_id
                   where pl.order_id = n.order_id and pl.item_id = n.item_id
                     and pl.finish_option_id is not distinct from n.finish_option_id
                     and po.status in ('draft', 'to_approve', 'approved', 'sent', 'partial')) p on true
where public.os_stock_viewer() or public.os_can_see_owned('sales.orders', o.salesperson_id, o.brand_id)
   or public.os_order_sales_side(o.salesperson_id, o.brand_id);
revoke all on public.order_material_status from anon, public;
grant select on public.order_material_status to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20261228110000', 'phase3a_screens');

-- ═════ 20261228120000_plain_words.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261228120000') then raise exception 'Step already run: 20261228120000_plain_words.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Plain words in messages people read (user request, 21 Dec 2026).
-- Text-only change: swaps exact phrases in error messages, notification
-- titles, timeline entries, task templates and setting descriptions.
-- No logic, table or column changes. Code names stay as they are.

drop table if exists public.os_tmp_plain_phrases;
create table public.os_tmp_plain_phrases (ord int, old text, new text);

-- Phrases as they appear inside SQL string literals (quotes doubled).
insert into os_tmp_plain_phrases values
 (1,  'This order is not waiting for kickoff', 'This order is not waiting for its start-up checks'),
 (2,  'This order has a design job: its BOMs lock when the Design Lead freezes the design', 'This order has a design job: its materials lists lock when the Design Lead signs off the final design'),
 (3,  'This order has no BOMs', 'This order has no materials lists'),
 (4,  'This is an old version of the BOM', 'This is an old version of the materials list'),
 (5,  'This design is already frozen', 'This design is already signed off'),
 (6,  'This BOM is locked. Changes go through', 'This materials list is locked. Changes go through'),
 (7,  'The design is frozen', 'The final design is signed off'),
 (8,  'Say why the BOM is reopened', 'Say why the materials list is reopened'),
 (9,  'Ready for kickoff · ', 'Ready to start · '),
 (10, 'can lock BOMs', 'can lock materials lists'),
 (11, 'can change BOMs', 'can change materials lists'),
 (12, 'can reopen a locked BOM', 'can reopen a locked materials list'),
 (13, 'Only the Design Lead can freeze a design', 'Only the Design Lead can sign off the final design'),
 (14, 'can edit route templates', 'can edit making-step templates'),
 (15, 'Not ready to freeze: %', 'Not ready for the final design sign-off: %'),
 (16, 'Materials and routes are final', 'Materials lists and making steps are final'),
 (17, 'Material sets updated', 'Finish choices updated'),
 (18, 'Material sets for "%" add up to', 'Finish choices for "%" add up to'),
 (19, 'prototype''''s BOM and route', 'prototype''''s materials list and making steps'),
 (20, 'Everything this order needs is reserved in the store', 'Everything this order needs is kept aside in the store'),
 (21, 'Each material set needs a quantity', 'Each finish choice needs a quantity'),
 (22, 'Design job not found or frozen', 'Design job not found or already signed off'),
 (23, 'Design frozen; drawings locked for production', 'Final design signed off; drawings locked for production'),
 (24, 'Design frozen · ', 'Final design signed off · '),
 (25, 'Check every BOM first', 'Check every materials list first'),
 (26, 'Check BOM and route', 'Check materials list and making steps'),
 (27, 'BOMs locked · ', 'Materials lists locked · '),
 (28, 'BOM reopened · ', 'Materials list reopened · '),
 (29, 'BOM reopened: ', 'Materials list reopened: '),
 (30, 'BOM checked: ', 'Materials list checked: '),
 (31, 'BOM not found', 'Materials list not found'),
 (32, 'All materials reserved in the store', 'All materials kept aside in the store'),
 (33, 'All four kickoff checks are green', 'All four start-up checks are done'),
 (34, 'All BOMs checked', 'All materials lists checked'),
 (35, 'Add the route steps before checking', 'Add the making steps before checking'),
 (36, ': BOM not checked by the Production Engineer', ': materials list not checked by the Production Engineer'),
 (37, 'line(s) still need material sets for every piece', 'item(s) still need a finish choice for every piece'),
 (38, 'kickoff check(s) are still open. Only the GM or MD can release with checks open.', 'start-up check(s) are still open. Only the GM or MD can start the order before all checks are done.'),
 (39, ''' kickoff task''', ''' start-up task'''),
 (40, ''' after design freeze''', ''' after the final design sign-off'''),
 (41, ''' BOM(s) reopened for an approved change''', ''' materials list(s) reopened for an approved change'''),
 (42, ''' BOM'' || case', ''' materials list'' || case'),
 (43, 'Check materials and raise purchase requests', 'Check materials and list what to buy'),
 (44, '''Set '' || x.sort || '' of '' || (select count(*) from pg_temp.bom_sets)',
      '''Finish choice '' || x.sort || '' — '' || trim_scale(x.qty) || case when x.qty = 1 then '' piece'' else '' pieces'' end'),
 (45, 'Material sets cover ', 'Finish choices cover ');

do $$
declare
  f record; v record; ph record; d text; d0 text; opts text;
begin
  -- Functions: re-create only those whose text changed.
  for f in
    select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname like 'os\_%' and p.prokind = 'f'
  loop
    d0 := pg_get_functiondef(f.oid); d := d0;
    for ph in select * from os_tmp_plain_phrases order by ord loop d := replace(d, ph.old, ph.new); end loop;
    if d <> d0 then execute d; end if;
  end loop;

  -- Views that match task titles by text: same columns, same options.
  for v in
    select c.oid, c.relname, c.reloptions from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'v'
  loop
    d0 := pg_get_viewdef(v.oid); d := d0;
    for ph in select * from os_tmp_plain_phrases where ord in (26, 43) loop d := replace(d, ph.old, ph.new); end loop;
    if d <> d0 then
      opts := case when v.reloptions is null then '' else ' with (' || array_to_string(v.reloptions, ', ') || ')' end;
      execute format('create or replace view public.%I%s as %s', v.relname, opts, d);
    end if;
  end loop;
end $$;

-- Finish-choice labels already saved on materials lists ("Set 1 of 2" -> "Finish choice 1 — 3 pieces").
update public.order_bom_lines
set set_label = 'Finish choice ' || (regexp_match(set_label, '^Set (\d+) of \d+$'))[1] || ' — '
  || trim_scale(set_qty) || case when set_qty = 1 then ' piece' else ' pieces' end
where set_label ~ '^Set \d+ of \d+$' and set_qty is not null;

-- Task names on existing orders and in the templates.
update public.order_tasks set title = 'Check materials list and making steps' where title = 'Check BOM and route';
update public.order_tasks set title = 'Check materials and list what to buy' where title = 'Check materials and raise purchase requests';
update public.order_tasks set title = 'Plan production from the signed-off design' where title = 'Plan production from the frozen design';
update public.order_tasks set title = 'Start-up meeting with design, purchase, production and logistics' where title = 'Kickoff meeting with design, purchase, production and logistics';

update public.kickoff_task_templates set title = 'Check materials list and making steps',
  description = 'Check each item''s materials list (quantities and shades) and its making steps; fix what the draft could not fill.'
  where title = 'Check BOM and route';
update public.kickoff_task_templates set title = 'Check materials and list what to buy',
  description = 'Fabric, wicker/rope, aluminium, mild steel, foam and bought-in items for this order. One shade batch per colour, by our shade code.'
  where title = 'Check materials and raise purchase requests';
update public.kickoff_task_templates set title = 'Plan production from the signed-off design',
  description = 'The final design is signed off: plan the factory work and outside work from the approved technical drawings.'
  where title = 'Plan production from the frozen design';
update public.kickoff_task_templates set title = 'Start-up meeting with design, purchase, production and logistics',
  description = 'Project orders only. Agree the plan, delivery batches and dates; note action items on the order.'
  where title = 'Kickoff meeting with design, purchase, production and logistics';

-- Notification names people see in Studio and in their alerts.
update public.notification_events set name = v.name, description = v.description
from (values
  ('orders.po_to_verify', 'Customer''s purchase order to verify', 'The customer''s purchase order (PO) or signed quote was uploaded'),
  ('orders.po_decided', 'Customer''s purchase order checked', 'Admin or Accounts verified or declined the customer''s purchase order'),
  ('orders.ready_for_kickoff', 'Ready to start', 'All four start-up checks are done'),
  ('orders.task_assigned', 'Order start-up task for you', 'An order that has started needs something from your department'),
  ('orders.task_overdue', 'Start-up task overdue', 'A start-up task passed its due date'),
  ('design.frozen', 'Final design signed off', 'The order''s final design is signed off and moves to production planning'),
  ('costing.price_change', 'Price change scheduled', 'A product''s printed price (MRP) changes on its effective date'),
  ('bom.no_sheet', 'Item without a cost sheet', 'A materials list could not be drafted: the item has no cost sheet'),
  ('bom.locked', 'Materials lists locked', 'An order''s materials lists are locked; purchase and production can plan'),
  ('bom.reopened', 'Materials list reopened', 'An approved change reopened a locked materials list'),
  ('purchase.po_to_approve', 'Purchase order to approve', 'A purchase order (PO) waits for approval'),
  ('purchase.po_decided', 'Purchase order approved or sent back', 'Your purchase order was approved or sent back'),
  ('purchase.po_late', 'Purchase order late', 'A purchase order is past its due date'),
  ('stock.received', 'Delivery received', 'A delivery came in against a purchase order and waits for the quality check'),
  ('stock.qc_failed', 'Goods failed the quality check', 'Part of a delivery failed the quality check'),
  ('stock.materials_ready', 'Materials ready for an order', 'Everything an order needs is kept aside in the store')
) as v(key, name, description)
where notification_events.key = v.key;

update public.os_settings set description = 'Create start-up tasks for each department when an order starts' where key = 'kickoff.auto_tasks';
update public.os_settings set description = 'Role templates that edit, check and lock materials lists, making steps, work centres and making-step templates' where key = 'production.bom_roles';
update public.os_settings set description = 'Days after the materials list is locked that a material is needed when the making steps say nothing' where key = 'purchase.need_by_default_days';

-- Work centre shown on every materials list.
update public.work_centres set name = 'Quality check' where code = 'qc' and name = 'QC';

drop table if exists public.os_tmp_plain_phrases;

insert into supabase_migrations.schema_migrations (version, name) values ('20261228120000', 'plain_words');

-- ═════ 20261229100000_phase3b_outside_work.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261229100000') then raise exception 'Step already run: 20261229100000_phase3b_outside_work.sql is on live. Stop and tell Claude.'; end if; end $guard$;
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

insert into supabase_migrations.schema_migrations (version, name) values ('20261229100000', 'phase3b_outside_work');

commit;
select 'Step 04 of 10 done' as result;
