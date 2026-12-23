-- STEP 03 of 10 · adds Minimal Stroke OS tables (new tables only; SalaryBox tables are not changed).
-- Paste ALL of this file into a NEW query in the LIVE SQL Editor and press Run. It is all-or-nothing: if anything fails,
-- nothing from this step stays. Then run the next step. Files: 20261226100000_phase2b_costing.sql, 20261226110000_phase2b_fixes.sql, 20261227100000_phase2c_bom_npd.sql

begin;

create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text);

-- ═════ 20261226100000_phase2b_costing.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261226100000') then raise exception 'Step already run: 20261226100000_phase2b_costing.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 2b · Costing
-- A rate master with history (proposed by Purchase / Cost Accountant, approved by the GM or MD), cost sheets whose
-- totals are always computed here from current rates, costing requests from Sales to the Cost Accountant with a
-- 24-hour target, scheduled MRP changes, and the margin floor on quotes (below the floor needs the GM or MD).
-- Cost, rates and margins are readable only with the costing permission. Sales sees prices, never cost.
-- Additive only: new tables, new columns on ERP tables. No SalaryBox table is touched.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, numbering, attachments
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('costing.factory_expense_pct', '8', 'General factory expense added to the cost total (%)'),
  ('costing.transport_pct', '1.5', 'Transport added to the price (% of the cost total)'),
  ('costing.gst_pct', '18', 'GST used to turn the price into an MRP (%)'),
  ('costing.mrp_round', '100', 'Suggested MRPs are rounded up to this many rupees'),
  ('costing.default_multiplier', '3.8', 'Price = grand total × multiplier + transport, when no brand or category rule matches'),
  ('costing.default_floor_pct', '30', 'Minimum margin when no brand or category floor matches (%)'),
  ('costing.wastage_default', '{"metal": 10, "weave": 10, "fabric": 0, "process": 0, "labour": 0, "other": 0}',
   'Default wastage % by material kind (a material or a sheet line can override it)'),
  ('costing.channels', '[{"code": "showroom", "name": "Showroom", "discount_pct": 31.5, "extra_loss_pct": 10},
                         {"code": "projects", "name": "Projects", "discount_pct": 55},
                         {"code": "franchise", "name": "Franchise", "discount_pct": 57},
                         {"code": "dealer", "name": "Dealer", "discount_pct": 50}]',
   'Channel discounts off the price before GST, used for channel prices and margins'),
  ('costing.sla_hours', '24', 'Hours the Cost Accountant has to price a costing request'),
  ('costing.sla_urgent_hours', '8', 'Hours for an urgent costing request'),
  ('costing.escalate_after_hours', '12', 'Hours after the first overdue alert before the MD is told'),
  ('costing.approval_value', '500000', 'A priced request worth at least this much (MRP × qty) needs the GM or MD'),
  ('costing.price_change_days', '7', 'Days of notice before an approved MRP change takes effect')
on conflict (key) do nothing;

insert into public.number_series (code, name, format, per_brand) values
  ('costing_request', 'Costing request', 'CR/{FY}/{SEQ}', false)
on conflict (code) do nothing;

insert into public.attachment_entity_types (entity_type, module_code, table_name) values
  ('costing_request', 'sales.quotes', null),
  ('cost_sheet', 'costing', null)
on conflict (entity_type) do nothing;

create or replace function public.os_cset(p_key text, p_default numeric)
returns numeric
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((select (value #>> '{}')::numeric from public.os_settings where key = p_key), p_default);
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Rate master, multipliers, floors
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.cost_materials (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null,
  kind text not null default 'other' check (kind in ('metal', 'weave', 'fabric', 'process', 'labour', 'other')),
  unit text not null default 'kg' check (unit in ('kg', 'm', 'pc', 'sqft', 'set', 'lot')),
  wastage_pct numeric(5,2) check (wastage_pct between 0 and 100),      -- null: the kind's default
  finish_option_id uuid references public.finish_options(id) on delete set null,
  is_active boolean not null default true,
  notes text,
  legacy_ref text unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

create table if not exists public.cost_rates (
  id uuid primary key default gen_random_uuid(),
  material_id uuid not null references public.cost_materials(id) on delete cascade,
  rate numeric(12,2) not null check (rate >= 0),
  effective_from date not null default current_date,
  status text not null default 'proposed' check (status in ('proposed', 'approved', 'rejected')),
  note text,
  proposed_by uuid references public.profiles(id) on delete set null,
  proposed_at timestamptz not null default now(),
  decided_by uuid references public.profiles(id) on delete set null,
  decided_at timestamptz,
  decision_note text,
  applied_at timestamptz,                               -- sheets were recalculated once the rate took effect
  legacy_ref text unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index if not exists cost_rates_material on public.cost_rates (material_id, status, effective_from desc);

-- Price multiplier: the most specific rule wins (price group, then brand + category, then brand, then the default)
create table if not exists public.cost_multipliers (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid references public.brands(id) on delete cascade,
  category_id uuid references public.product_categories(id) on delete cascade,
  price_group text,
  multiplier numeric(6,3) not null check (multiplier between 1 and 20),
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create unique index if not exists cost_multipliers_key on public.cost_multipliers
  (coalesce(brand_id, '00000000-0000-0000-0000-000000000000'), coalesce(category_id, '00000000-0000-0000-0000-000000000000'),
   coalesce(price_group, ''));

create table if not exists public.margin_floors (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid not null references public.brands(id) on delete cascade,
  category_id uuid references public.product_categories(id) on delete cascade,
  min_margin_pct numeric(5,2) not null check (min_margin_pct between 0 and 95),
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create unique index if not exists margin_floors_key on public.margin_floors
  (brand_id, coalesce(category_id, '00000000-0000-0000-0000-000000000000'));

insert into public.cost_multipliers (brand_id, multiplier, note)
select b.id, 3.8, 'Starting rule from the cost sheet' from public.brands b
where b.code in ('MS', 'LU', 'UJ') and not exists (select 1 from public.cost_multipliers m where m.brand_id = b.id and m.category_id is null and m.price_group is null);
insert into public.cost_multipliers (price_group, multiplier, note)
select 'alu_framing', 2.8, 'Aluminium framing range (Sheet1 of the cost sheet)'
where not exists (select 1 from public.cost_multipliers where price_group = 'alu_framing' and brand_id is null and category_id is null);
insert into public.margin_floors (brand_id, min_margin_pct, note)
select b.id, 30, 'Starting floor' from public.brands b
where b.code in ('MS', 'LU', 'UJ') and not exists (select 1 from public.margin_floors f where f.brand_id = b.id and f.category_id is null);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Cost sheets
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.cost_heads (
  code text primary key check (code ~ '^[a-z_]+$'),
  name text not null,
  sort int not null default 100,
  is_active boolean not null default true
);
insert into public.cost_heads (code, name, sort) values
  ('cushion', 'Cushion', 10), ('interlock', 'Interlock', 20), ('powder_coating', 'Powder coating', 30),
  ('paint', 'Paint', 40), ('polish', 'Polish', 50), ('wood_work', 'Wood work', 60),
  ('hardware', 'Hardware / rope fittings', 70), ('glass', 'Glass', 80), ('stone', 'Stone', 90),
  ('labour_fabrication', 'Labour: fabrication', 100), ('labour_weaving', 'Labour: wicker / rope', 110),
  ('labour_special', 'Labour: special', 120), ('accessory_loading', 'Accessory loading', 130),
  ('special_accessories', 'Special accessories', 140), ('special_hardware', 'Special accessories / hardware', 150),
  ('plant_maintenance', 'Plant & machinery maintenance', 160), ('depreciation', 'Plant & machinery depreciation', 170),
  ('other', 'Other', 900)
on conflict (code) do nothing;

create table if not exists public.cost_sheets (
  id uuid primary key default gen_random_uuid(),
  family_id uuid,                                       -- all versions of one sheet share it (the first version's id)
  version int not null default 1,
  kind text not null default 'standard' check (kind in ('standard', 'custom')),
  source text not null default 'manual' check (source in ('excel', 'manual', 'request')),
  status text not null default 'draft' check (status in ('draft', 'submitted', 'approved', 'superseded', 'rejected')),
  name text not null,
  type_label text,
  size_label text,
  dims jsonb not null default '{}',
  product_id uuid references public.products(id) on delete set null,
  brand_id uuid references public.brands(id),
  category_id uuid references public.product_categories(id) on delete set null,
  price_group text,
  image_path text,                                      -- os-catalogue bucket (imported photo)
  notes text,
  -- computed here from the lines and current rates (never typed)
  material_cost numeric(14,2) not null default 0,
  fixed_cost numeric(14,2) not null default 0,
  total_cost numeric(14,2) not null default 0,
  factory_expense numeric(14,2) not null default 0,
  transport numeric(14,2) not null default 0,
  grand_total numeric(14,2) not null default 0,
  unit_cost numeric(14,2) not null default 0,           -- grand total + transport
  multiplier numeric(6,3),
  price numeric(14,2) not null default 0,               -- before GST
  suggested_mrp numeric(14,2) not null default 0,
  computed_at timestamptz,
  -- snapshot when approved
  approved_unit_cost numeric(14,2),
  approved_mrp numeric(14,2),
  approved_at timestamptz,
  approved_by uuid references public.profiles(id) on delete set null,
  submitted_at timestamptz,
  submitted_by uuid references public.profiles(id) on delete set null,
  decision_note text,
  -- reference figures kept from the Excel sheet
  excel_total numeric(14,2),
  excel_grand_total numeric(14,2),
  excel_price numeric(14,2),
  zoho_cost text,
  suggested_price_ref text,
  legacy_ref text unique,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index if not exists cost_sheets_product on public.cost_sheets (product_id, status);
create index if not exists cost_sheets_family on public.cost_sheets (family_id, version desc);

create table if not exists public.cost_sheet_lines (
  id uuid primary key default gen_random_uuid(),
  sheet_id uuid not null references public.cost_sheets(id) on delete cascade,
  sort int not null default 100,
  line_type text not null check (line_type in ('material', 'fixed')),
  material_id uuid references public.cost_materials(id),
  qty numeric(12,3),
  wastage_pct numeric(5,2) check (wastage_pct between 0 and 100),
  head_code text references public.cost_heads(code),
  amount numeric(14,2),
  note text,
  check ((line_type = 'material' and material_id is not null and qty is not null and qty >= 0)
      or (line_type = 'fixed' and head_code is not null and amount is not null and amount >= 0))
);
create index if not exists cost_sheet_lines_sheet on public.cost_sheet_lines (sheet_id, sort);
create index if not exists cost_sheet_lines_material on public.cost_sheet_lines (material_id);

-- Scheduled MRP changes: quotes already sent keep their price, booked orders never change
create table if not exists public.product_price_changes (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  sheet_id uuid references public.cost_sheets(id) on delete set null,
  old_mrp numeric(14,2),
  new_mrp numeric(14,2) not null check (new_mrp > 0),
  effective_on date not null,
  status text not null default 'scheduled' check (status in ('scheduled', 'applied', 'cancelled')),
  note text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  applied_at timestamptz,
  cancelled_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index if not exists product_price_changes_due on public.product_price_changes (status, effective_on);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Costing requests (Sales → Cost Accountant)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.costing_requests (
  id uuid primary key default gen_random_uuid(),
  number text unique,
  status text not null default 'new' check (status in
    ('new', 'in_progress', 'need_info', 'waiting_approval', 'costed', 'approved', 'cancelled')),
  title text not null,
  brand_id uuid references public.brands(id),
  lead_id uuid references public.leads(id) on delete set null,
  quote_id uuid references public.quotes(id) on delete set null,
  base_product_id uuid references public.products(id) on delete set null,
  similar_to text,
  dims jsonb not null default '{}',
  qty numeric(10,2) not null default 1 check (qty > 0),
  materials jsonb not null default '{}',                -- frame, weave, fabric, finish, top, cushion (as text)
  notes text,
  required_by date,
  urgent boolean not null default false,
  expected_discount_pct numeric(5,2) check (expected_discount_pct between 0 and 100),
  requested_by uuid references public.profiles(id) on delete set null default auth.uid(),
  assigned_to uuid references public.profiles(id) on delete set null,
  engineer_id uuid references public.profiles(id) on delete set null,
  due_at timestamptz,
  paused_at timestamptz,
  escalation_level int not null default 0,
  sheet_id uuid references public.cost_sheets(id) on delete set null,
  offered_unit_mrp numeric(14,2),
  price_note text,
  approval_reason text,
  priced_by uuid references public.profiles(id) on delete set null,
  priced_at timestamptz,
  decided_by uuid references public.profiles(id) on delete set null,
  decided_at timestamptz,
  decision_note text,
  used_quote_id uuid references public.quotes(id) on delete set null,
  used_at timestamptz,
  cancel_reason text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index if not exists costing_requests_open on public.costing_requests (status, due_at);
create index if not exists costing_requests_requester on public.costing_requests (requested_by, status);
create index if not exists costing_requests_assignee on public.costing_requests (assigned_to, status);

create table if not exists public.costing_request_events (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.costing_requests(id) on delete cascade,
  kind text not null check (kind in ('created', 'comment', 'need_info', 'info_given', 'assigned', 'tagged', 'started',
    'priced', 'to_approval', 'approved', 'declined', 'cancelled', 'used', 'overdue', 'escalated')),
  body text,
  internal boolean not null default false,              -- costing staff only
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now()
);
create index if not exists costing_request_events_request on public.costing_request_events (request_id, created_at);

-- Quote and order links. The planned cost of an order line sits in its own table, readable only with costing.
alter table public.quote_lines add column if not exists cost_sheet_id uuid references public.cost_sheets(id) on delete set null;
alter table public.quote_lines add column if not exists costing_request_id uuid references public.costing_requests(id) on delete set null;
alter table public.order_lines add column if not exists cost_sheet_id uuid references public.cost_sheets(id) on delete set null;

create table if not exists public.order_line_costs (
  order_line_id uuid primary key references public.order_lines(id) on delete cascade,
  cost_sheet_id uuid references public.cost_sheets(id) on delete set null,
  planned_unit_cost numeric(14,2),
  created_at timestamptz not null default now()
);

-- Margin check per quote (numbers stay here, away from Sales); quotes carry only the outcome
alter table public.quotes add column if not exists approval_reason text check (approval_reason in ('discount', 'pricing', 'both'));
alter table public.quotes add column if not exists pricing_check text not null default 'ok'
  check (pricing_check in ('ok', 'needs_approval', 'approved'));
alter table public.quote_approvals add column if not exists reason text not null default 'discount'
  check (reason in ('discount', 'pricing', 'both'));

create table if not exists public.quote_pricing (
  quote_id uuid primary key references public.quotes(id) on delete cascade,
  min_margin_pct numeric(7,2),
  below_floor boolean not null default false,
  lines_without_cost int not null default 0,
  approved_margin_pct numeric(7,2),
  approved_by uuid references public.profiles(id) on delete set null,
  approved_at timestamptz,
  computed_at timestamptz not null default now()
);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Access helpers and row security
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_costing_viewer(p_user uuid default null)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(p_user, auth.uid()) is not null
     and coalesce(public.os_has_permission('costing', 'view', coalesce(p_user, auth.uid())), false);
$$;

-- Edits cost sheets: costing edit rights, except the Purchase Manager (rates only)
create or replace function public.os_costing_editor()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and (public.os_is_top_exec()
    or (coalesce(public.os_has_permission('costing', 'edit'), false)
        and public.os_my_role_code() is distinct from 'purchase_manager'));
$$;

-- Proposes rates: Purchase Manager, Cost Accountant, GM/MD
create or replace function public.os_rate_proposer()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and (public.os_is_top_exec()
    or (coalesce(public.os_has_permission('costing', 'edit'), false)
        and public.os_my_role_code() in ('purchase_manager', 'cost_accountant')));
$$;

-- Handles costing requests (assign, ask, price): Cost Accountant and GM/MD
create or replace function public.os_costing_handler()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and (public.os_is_top_exec() or coalesce(public.os_has_permission('costing', 'approve'), false));
$$;

create or replace function public.os_costing_request_visible(p_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.costing_requests r where r.id = p_id and auth.uid() is not null
    and (r.requested_by = auth.uid() or r.assigned_to = auth.uid() or r.engineer_id = auth.uid()
         or public.os_costing_viewer()
         or public.os_can_see_owned('sales.quotes', r.requested_by, r.brand_id)));
$$;

alter table public.cost_materials enable row level security;
alter table public.cost_rates enable row level security;
alter table public.cost_multipliers enable row level security;
alter table public.margin_floors enable row level security;
alter table public.cost_heads enable row level security;
alter table public.cost_sheets enable row level security;
alter table public.cost_sheet_lines enable row level security;
alter table public.product_price_changes enable row level security;
alter table public.costing_requests enable row level security;
alter table public.costing_request_events enable row level security;
alter table public.order_line_costs enable row level security;
alter table public.quote_pricing enable row level security;

revoke all on public.cost_materials, public.cost_rates, public.cost_multipliers, public.margin_floors, public.cost_heads,
  public.cost_sheets, public.cost_sheet_lines, public.product_price_changes, public.costing_requests,
  public.costing_request_events, public.order_line_costs, public.quote_pricing from anon, authenticated;

do $$
declare t text;
begin
  foreach t in array array['cost_materials', 'cost_rates', 'cost_multipliers', 'margin_floors', 'cost_sheets',
                           'cost_sheet_lines', 'product_price_changes', 'order_line_costs'] loop
    execute format('grant select on public.%I to authenticated', t);
    execute format('drop policy if exists "Read: costing" on public.%I', t);
    execute format('create policy "Read: costing" on public.%I for select to authenticated using (public.os_costing_viewer())', t);
  end loop;
end $$;
grant select on public.cost_heads to authenticated;
drop policy if exists "Read: staff" on public.cost_heads;
create policy "Read: staff" on public.cost_heads for select to authenticated using (true);
-- Requests, their events and quote pricing are read through the views below (they apply their own rules)

do $$
declare t text;
begin
  foreach t in array array['cost_materials', 'cost_rates', 'cost_multipliers', 'margin_floors', 'cost_sheets',
                           'product_price_changes', 'costing_requests'] loop
    execute format('drop trigger if exists os_audit on public.%I', t);
    execute format('create trigger os_audit after insert or update or delete on public.%I for each row execute function public.os_audit_trigger(''id'')', t);
    execute format('drop trigger if exists os_touch on public.%I', t);
    execute format('create trigger os_touch before update on public.%I for each row execute function public.os_touch_updated()', t);
  end loop;
end $$;

-- Files on costing requests (Sales and costing staff) and on cost sheets (costing staff)
create or replace function public.os_entity_visible(p_entity_type text, p_entity_id uuid, p_action text default 'view')
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  t public.attachment_entity_types;
  o public.orders;
  j public.design_jobs;
  cr public.costing_requests;
begin
  if auth.uid() is null then
    return false;
  end if;
  if p_entity_type = 'order' then
    select * into o from public.orders where id = p_entity_id;
    if not found then return false; end if;
    return coalesce(case p_action
      when 'view' then public.os_can_see_owned('sales.orders', o.salesperson_id, o.brand_id)
                       or public.os_order_sales_side(o.salesperson_id, o.brand_id)
      when 'delete' then coalesce(public.os_has_permission('accounts', 'approve'), false)
                         or public.os_permission_scope('sales.orders', 'edit') is not distinct from 'all'
      else o.status <> 'cancelled' and (public.os_order_sales_side(o.salesperson_id, o.brand_id)
                                        or public.os_is_doc_verifier())
    end, false);
  end if;
  if p_entity_type = 'design_job' then
    select * into j from public.design_jobs where id = p_entity_id;
    if not found then return false; end if;
    select * into o from public.orders where id = j.order_id;
    return coalesce(case p_action
      when 'view' then public.os_design_job_visible(j.id)
      when 'delete' then public.os_design_is_lead()
      else j.status <> 'cancelled' and (public.os_design_can_edit(j.id)
                                        or public.os_order_sales_side(o.salesperson_id, o.brand_id))
    end, false);
  end if;
  if p_entity_type = 'costing_request' then
    select * into cr from public.costing_requests where id = p_entity_id;
    if not found then return false; end if;
    return coalesce(case p_action
      when 'view' then public.os_costing_request_visible(cr.id)
      when 'delete' then cr.requested_by = auth.uid() or public.os_costing_handler()
      else cr.status <> 'cancelled' and (cr.requested_by = auth.uid() or public.os_costing_editor()
                                         or public.os_can_act_owned('sales.quotes', 'edit', cr.requested_by, cr.brand_id))
    end, false);
  end if;
  if p_entity_type = 'cost_sheet' then
    return exists (select 1 from public.cost_sheets s where s.id = p_entity_id)
       and case p_action when 'view' then public.os_costing_viewer() else public.os_costing_editor() end;
  end if;
  select * into t from public.attachment_entity_types where entity_type = p_entity_type;
  if not found or not public.os_has_permission(t.module_code, p_action) then
    return false;
  end if;
  return case t.table_name
    when 'leads' then exists (select 1 from public.leads l where l.id = p_entity_id
                              and public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id))
    when 'quotes' then exists (select 1 from public.quotes q where q.id = p_entity_id
                               and public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id))
    when 'contacts' then exists (select 1 from public.contacts c where c.id = p_entity_id
                                 and (public.os_permission_scope('sales.leads', 'view') = 'all'
                                      or public.os_has_permission('accounts', 'view')))
    when 'products' then exists (select 1 from public.products x where x.id = p_entity_id)
    when 'finish_options' then exists (select 1 from public.finish_options x where x.id = p_entity_id)
    else t.table_name is null
  end;
end;
$$;
revoke all on function public.os_entity_visible(text, uuid, text) from public, anon;
grant execute on function public.os_entity_visible(text, uuid, text) to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Notifications
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('costing.request_escalated', 'costing', 'Costing request escalated', 'A costing request is still not priced 12 hours after its target', true, 43),
  ('costing.need_info', 'costing', 'Costing needs information', 'The Cost Accountant asked a question about your request', false, 44),
  ('costing.info_given', 'costing', 'Costing information given', 'Sales answered a question on a costing request', false, 45),
  ('costing.tagged', 'costing', 'Technical input needed', 'You were tagged on a costing request for weights, labour or process', false, 46),
  ('costing.to_approve', 'costing', 'Costing price to approve', 'A priced request is below the margin floor or above the value limit', true, 47),
  ('costing.decided', 'costing', 'Costing price decided', 'The GM or MD approved or declined a priced request', false, 48),
  ('costing.rate_to_approve', 'costing', 'Rate change to approve', 'A new material or process rate was proposed', false, 49),
  ('costing.rate_changed', 'costing', 'Rate changed', 'An approved rate changed costs and margins', false, 51),
  ('costing.sheet_to_approve', 'costing', 'Cost sheet to approve', 'A cost sheet was submitted for approval', false, 52),
  ('costing.price_change', 'costing', 'MRP change scheduled', 'A product MRP changes on its effective date', false, 53),
  ('sales.pricing_approval', 'sales.quotes', 'Quote below margin floor', 'A quote is priced below the margin floor and needs the GM or MD', true, 32)
on conflict (key) do nothing;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('costing.request_escalated', 'role', 'md', '{in_app,push,email}'),
  ('costing.need_info', 'owner', null, '{in_app,push}'),
  ('costing.info_given', 'owner', null, '{in_app,push}'),
  ('costing.tagged', 'owner', null, '{in_app,push}'),
  ('costing.to_approve', 'role', 'gm', '{in_app,push}'),
  ('costing.to_approve', 'role', 'md', '{in_app}'),
  ('costing.decided', 'owner', null, '{in_app,push}'),
  ('costing.rate_to_approve', 'role', 'gm', '{in_app,push}'),
  ('costing.rate_changed', 'role', 'cost_accountant', '{in_app}'),
  ('costing.sheet_to_approve', 'role', 'gm', '{in_app,push}'),
  ('costing.price_change', 'role', 'sales_head', '{in_app}'),
  ('costing.price_change', 'role', 'cost_accountant', '{in_app}'),
  ('sales.pricing_approval', 'role', 'gm', '{in_app,push}'),
  ('sales.pricing_approval', 'role', 'md', '{in_app}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key);

-- The first overdue alert also goes to the assigned Cost Accountant
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select 'costing.request_overdue', 'owner', null, '{in_app,push}'
where not exists (select 1 from public.notification_rules where event_key = 'costing.request_overdue' and audience_type = 'owner');

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Calculation
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_material_rate(p_material uuid, p_on date default current_date)
returns numeric
language sql
stable
security definer
set search_path = public
as $$
  -- rates are costing data: the server (no user) and costing staff only
  select r.rate from public.cost_rates r
  where r.material_id = p_material and r.status = 'approved' and r.effective_from <= p_on
    and (auth.uid() is null or public.os_costing_viewer())
  order by r.effective_from desc, r.decided_at desc nulls last limit 1;
$$;

create or replace function public.os_material_wastage(p_material uuid, p_line_wastage numeric)
returns numeric
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(p_line_wastage, m.wastage_pct,
                  (select (value ->> m.kind)::numeric from public.os_settings where key = 'costing.wastage_default'), 0)
  from public.cost_materials m where m.id = p_material and (auth.uid() is null or public.os_costing_viewer());
$$;

create or replace function public.os_cost_multiplier(p_brand uuid, p_category uuid, p_group text)
returns numeric
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select multiplier from public.cost_multipliers where p_group is not null and price_group = p_group
       and (brand_id = p_brand or brand_id is null) order by brand_id is null limit 1),
    (select multiplier from public.cost_multipliers where brand_id = p_brand and category_id = p_category and price_group is null),
    (select multiplier from public.cost_multipliers where brand_id = p_brand and category_id is null and price_group is null),
    public.os_cset('costing.default_multiplier', 3.8));
$$;

create or replace function public.os_margin_floor(p_brand uuid, p_category uuid)
returns numeric
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select min_margin_pct from public.margin_floors where brand_id = p_brand and category_id = p_category),
    (select min_margin_pct from public.margin_floors where brand_id = p_brand and category_id is null),
    public.os_cset('costing.default_floor_pct', 30));
$$;

-- Unit MRP (GST included) → margin % for a unit cost, after a discount off MRP
create or replace function public.os_margin_at(p_mrp numeric, p_unit_cost numeric, p_discount_pct numeric default 0)
returns numeric
language sql
stable
security definer
set search_path = public
as $$
  select case when coalesce(p_mrp, 0) <= 0 then null else
    round(((p_mrp * (1 - coalesce(p_discount_pct, 0) / 100) / (1 + public.os_cset('costing.gst_pct', 18) / 100)) - p_unit_cost)
          / (p_mrp * (1 - coalesce(p_discount_pct, 0) / 100) / (1 + public.os_cset('costing.gst_pct', 18) / 100)) * 100, 2) end;
$$;

-- The full breakdown of a sheet from its lines and today's rates (also used to refresh the stored figures)
create or replace function public.os_cost_sheet_calc(p_sheet uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  s public.cost_sheets;
  l record;
  v_lines jsonb := '[]';
  v_mat numeric := 0;
  v_fix numeric := 0;
  v_total numeric;
  v_fx numeric;
  v_tr numeric;
  v_grand numeric;
  v_unit numeric;
  v_mult numeric;
  v_price numeric;
  v_gst numeric := public.os_cset('costing.gst_pct', 18);
  v_round numeric := greatest(public.os_cset('costing.mrp_round', 100), 1);
  v_mrp numeric;
  v_rate numeric;
  v_w numeric;
  v_cost numeric;
  v_missing int := 0;
  v_channels jsonb := '[]';
  ch jsonb;
  v_basis numeric;
  v_net numeric;
  v_cur_mrp numeric;
begin
  select * into s from public.cost_sheets where id = p_sheet;
  if not found then return null; end if;
  for l in select cl.*, m.code as m_code, m.name as m_name, m.unit as m_unit, m.kind as m_kind, h.name as head_name
           from public.cost_sheet_lines cl
           left join public.cost_materials m on m.id = cl.material_id
           left join public.cost_heads h on h.code = cl.head_code
           where cl.sheet_id = p_sheet order by cl.sort, cl.id loop
    if l.line_type = 'material' then
      v_rate := public.os_material_rate(l.material_id);
      v_w := public.os_material_wastage(l.material_id, l.wastage_pct);
      if v_rate is null then v_missing := v_missing + 1; end if;
      v_cost := round(l.qty * (1 + v_w / 100) * coalesce(v_rate, 0), 2);
      v_mat := v_mat + v_cost;
      v_lines := v_lines || jsonb_build_object('id', l.id, 'line_type', 'material', 'sort', l.sort,
        'material_id', l.material_id, 'code', l.m_code, 'name', l.m_name, 'unit', l.m_unit, 'kind', l.m_kind,
        'qty', l.qty, 'wastage_pct', v_w, 'wastage_override', l.wastage_pct, 'rate', v_rate,
        'total_qty', round(l.qty * (1 + v_w / 100), 3), 'cost', v_cost, 'note', l.note);
    else
      v_fix := v_fix + l.amount;
      v_lines := v_lines || jsonb_build_object('id', l.id, 'line_type', 'fixed', 'sort', l.sort,
        'head_code', l.head_code, 'name', l.head_name, 'cost', l.amount, 'note', l.note);
    end if;
  end loop;
  v_total := v_mat + v_fix;
  v_fx := round(v_total * public.os_cset('costing.factory_expense_pct', 8) / 100, 2);
  v_tr := round(v_total * public.os_cset('costing.transport_pct', 1.5) / 100, 2);
  v_grand := v_total + v_fx;
  v_unit := v_grand + v_tr;
  v_mult := public.os_cost_multiplier(s.brand_id, s.category_id, s.price_group);
  v_price := round(v_grand * v_mult + v_tr, 2);
  v_mrp := ceil(v_price * (1 + v_gst / 100) / v_round) * v_round;
  select mrp into v_cur_mrp from public.products where id = s.product_id;

  -- channel prices and margins on the suggested MRP and on today's product MRP
  for ch in select * from jsonb_array_elements(coalesce((select value from public.os_settings where key = 'costing.channels'), '[]')) loop
    v_basis := v_mrp / (1 + v_gst / 100);
    v_net := round(v_basis * (1 - coalesce((ch->>'discount_pct')::numeric, 0) / 100)
                           * (1 - coalesce((ch->>'extra_loss_pct')::numeric, 0) / 100), 2);
    v_channels := v_channels || jsonb_build_object('code', ch->>'code', 'name', ch->>'name',
      'discount_pct', (ch->>'discount_pct')::numeric, 'extra_loss_pct', (ch->>'extra_loss_pct')::numeric,
      'net', v_net, 'margin_pct', case when v_net > 0 then round((v_net - v_unit) / v_net * 100, 2) end,
      'net_current', case when v_cur_mrp > 0 then round(v_cur_mrp / (1 + v_gst / 100)
                       * (1 - coalesce((ch->>'discount_pct')::numeric, 0) / 100)
                       * (1 - coalesce((ch->>'extra_loss_pct')::numeric, 0) / 100), 2) end);
  end loop;
  select coalesce(jsonb_agg(c || jsonb_build_object('margin_current',
           case when (c->>'net_current')::numeric > 0
                then round(((c->>'net_current')::numeric - v_unit) / (c->>'net_current')::numeric * 100, 2) end)), '[]')
    into v_channels from jsonb_array_elements(v_channels) c;

  return jsonb_build_object(
    'lines', v_lines, 'material_cost', v_mat, 'fixed_cost', v_fix, 'total_cost', v_total,
    'factory_expense', v_fx, 'transport', v_tr, 'grand_total', v_grand, 'unit_cost', v_unit,
    'multiplier', v_mult, 'price', v_price, 'gst_pct', v_gst, 'suggested_mrp', v_mrp,
    'current_mrp', v_cur_mrp, 'margin_at_mrp', public.os_margin_at(v_mrp, v_unit),
    'margin_at_current_mrp', public.os_margin_at(v_cur_mrp, v_unit),
    'floor_pct', public.os_margin_floor(s.brand_id, s.category_id),
    'channels', v_channels, 'missing_rates', v_missing,
    'approved_unit_cost', s.approved_unit_cost, 'approved_mrp', s.approved_mrp,
    'variance', case when s.approved_unit_cost is not null then v_unit - s.approved_unit_cost end);
end;
$$;

create or replace function public.os_cost_sheet_refresh(p_sheet uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare c jsonb;
begin
  c := public.os_cost_sheet_calc(p_sheet);
  if c is null then return; end if;
  update public.cost_sheets set
    material_cost = (c->>'material_cost')::numeric, fixed_cost = (c->>'fixed_cost')::numeric,
    total_cost = (c->>'total_cost')::numeric, factory_expense = (c->>'factory_expense')::numeric,
    transport = (c->>'transport')::numeric, grand_total = (c->>'grand_total')::numeric,
    unit_cost = (c->>'unit_cost')::numeric, multiplier = (c->>'multiplier')::numeric,
    price = (c->>'price')::numeric, suggested_mrp = (c->>'suggested_mrp')::numeric, computed_at = now()
  where id = p_sheet;
end;
$$;

-- Recalculate every sheet that uses a material (after a rate takes effect), or all sheets (after a setting change)
create or replace function public.os_cost_sheets_refresh(p_material uuid default null)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
  n int := 0;
begin
  for r in select s.id from public.cost_sheets s
           where s.status <> 'superseded'
             and (p_material is null or exists (select 1 from public.cost_sheet_lines l where l.sheet_id = s.id and l.material_id = p_material)) loop
    perform public.os_cost_sheet_refresh(r.id);
    n := n + 1;
  end loop;
  return n;
end;
$$;

-- The sheet as the costing screens show it
create or replace function public.os_cost_sheet_view(p_sheet uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  s public.cost_sheets;
  v jsonb;
begin
  if not public.os_costing_viewer() then
    raise exception 'Costing is not part of your access' using errcode = '42501';
  end if;
  select * into s from public.cost_sheets where id = p_sheet;
  if not found then raise exception 'Cost sheet not found'; end if;
  v := to_jsonb(s) || public.os_cost_sheet_calc(p_sheet);
  return v || jsonb_build_object(
    'product', (select jsonb_build_object('id', p.id, 'name', p.name, 'code', coalesce(p.code, p.legacy_code), 'mrp', p.mrp)
                from public.products p where p.id = s.product_id),
    'brand_code', (select code from public.brands where id = s.brand_id),
    'category_name', (select coalesce(full_name, name) from public.product_categories where id = s.category_id),
    'request', (select jsonb_build_object('id', r.id, 'number', r.number, 'status', r.status)
                from public.costing_requests r where r.sheet_id = s.id limit 1),
    'versions', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'version', x.version, 'status', x.status,
                   'unit_cost', x.unit_cost, 'approved_unit_cost', x.approved_unit_cost, 'approved_mrp', x.approved_mrp,
                   'approved_at', x.approved_at, 'created_at', x.created_at) order by x.version desc), '[]')
                 from public.cost_sheets x where x.family_id = s.family_id),
    'price_changes', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'old_mrp', c.old_mrp, 'new_mrp', c.new_mrp,
                        'effective_on', c.effective_on, 'status', c.status) order by c.created_at desc), '[]')
                      from public.product_price_changes c where c.product_id = s.product_id),
    'can_edit', public.os_costing_editor() and s.status in ('draft', 'rejected'),
    'can_submit', public.os_costing_editor() and s.status in ('draft', 'rejected') and s.kind = 'standard',
    'can_decide', public.os_is_top_exec() and s.status = 'submitted' and s.kind = 'standard',
    'can_new_version', public.os_costing_editor() and s.status in ('approved', 'superseded')
                       and not exists (select 1 from public.cost_sheets x where x.family_id = s.family_id
                                       and x.status in ('draft', 'submitted', 'rejected')),
    'can_price_change', public.os_is_top_exec() and s.status = 'approved' and s.product_id is not null,
    'is_top_exec', public.os_is_top_exec());
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Rate master RPCs
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_material_save(p_id uuid, p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid := p_id;
  v_code text := upper(nullif(btrim(p->>'code'), ''));
begin
  if not public.os_rate_proposer() and not public.os_costing_editor() then
    raise exception 'You cannot change the rate master' using errcode = '42501';
  end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Give the material a name'; end if;
  if v_id is null then
    if v_code is null then
      v_code := upper(left(regexp_replace(p->>'name', '[^A-Za-z0-9]+', '-', 'g'), 24)) || '-' || to_char(now(), 'MISS');
    end if;
    insert into public.cost_materials (code, name, kind, unit, wastage_pct, finish_option_id, notes, updated_by)
    values (v_code, btrim(p->>'name'), coalesce(nullif(p->>'kind', ''), 'other'), coalesce(nullif(p->>'unit', ''), 'kg'),
            nullif(p->>'wastage_pct', '')::numeric, nullif(p->>'finish_option_id', '')::uuid,
            nullif(btrim(p->>'notes'), ''), auth.uid())
    returning id into v_id;
  else
    update public.cost_materials set
      code = coalesce(v_code, code),
      name = btrim(p->>'name'),
      kind = coalesce(nullif(p->>'kind', ''), kind),
      unit = coalesce(nullif(p->>'unit', ''), unit),
      wastage_pct = case when p ? 'wastage_pct' then nullif(p->>'wastage_pct', '')::numeric else wastage_pct end,
      finish_option_id = case when p ? 'finish_option_id' then nullif(p->>'finish_option_id', '')::uuid else finish_option_id end,
      notes = case when p ? 'notes' then nullif(btrim(p->>'notes'), '') else notes end,
      is_active = coalesce((p->>'is_active')::boolean, is_active)
    where id = v_id;
    if not found then raise exception 'Material not found'; end if;
    -- wastage changes the cost of every sheet using it
    perform public.os_cost_sheets_refresh(v_id);
  end if;
  return v_id;
end;
$$;

create or replace function public.os_rate_propose(p_material uuid, p_rate numeric, p_effective date default null, p_note text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  m public.cost_materials;
  v_id uuid;
begin
  if not public.os_rate_proposer() then
    raise exception 'Only Purchase, the Cost Accountant, the GM or the MD can propose rates' using errcode = '42501';
  end if;
  select * into m from public.cost_materials where id = p_material;
  if not found then raise exception 'Material not found'; end if;
  if p_rate is null or p_rate < 0 then raise exception 'Enter a rate of 0 or more'; end if;
  if coalesce(p_effective, current_date) < current_date then raise exception 'A new rate cannot start in the past'; end if;
  insert into public.cost_rates (material_id, rate, effective_from, note, proposed_by, updated_by)
  values (p_material, round(p_rate, 2), coalesce(p_effective, current_date), nullif(btrim(p_note), ''), auth.uid(), auth.uid())
  returning id into v_id;
  perform public.os_notify('costing.rate_to_approve', 'Rate to approve · ' || m.name,
    'Proposed ₹' || round(p_rate, 2) || ' per ' || m.unit || ' (now ' ||
    coalesce('₹' || public.os_material_rate(p_material)::text, 'no rate') || ')', '/costing/rates', null, null, null);
  return v_id;
end;
$$;

-- What a proposed rate would do to each sheet that uses it
create or replace function public.os_rate_impact(p_rate uuid)
returns table (sheet_id uuid, sheet_name text, type_label text, product_name text, status text, unit_cost numeric,
               new_unit_cost numeric, delta numeric, current_mrp numeric, margin_now numeric, margin_new numeric)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  r public.cost_rates;
  v_old numeric;
  v_k numeric := 1 + public.os_cset('costing.factory_expense_pct', 8) / 100 + public.os_cset('costing.transport_pct', 1.5) / 100;
begin
  if not public.os_costing_viewer() then
    raise exception 'Costing is not part of your access' using errcode = '42501';
  end if;
  select * into r from public.cost_rates where id = p_rate;
  if not found then raise exception 'Rate not found'; end if;
  v_old := coalesce(public.os_material_rate(r.material_id), 0);
  return query
  select s.id, s.name, s.type_label, p.name, s.status, s.unit_cost,
         round(s.unit_cost + d.qd * (r.rate - v_old) * v_k, 2),
         round(d.qd * (r.rate - v_old) * v_k, 2),
         coalesce(p.mrp, s.approved_mrp),
         public.os_margin_at(coalesce(p.mrp, s.approved_mrp), s.unit_cost),
         public.os_margin_at(coalesce(p.mrp, s.approved_mrp), s.unit_cost + d.qd * (r.rate - v_old) * v_k)
  from public.cost_sheets s
  join lateral (select sum(l.qty * (1 + public.os_material_wastage(l.material_id, l.wastage_pct) / 100)) as qd
                from public.cost_sheet_lines l where l.sheet_id = s.id and l.material_id = r.material_id) d on d.qd is not null
  left join public.products p on p.id = s.product_id
  where s.status in ('approved', 'draft', 'submitted')
  order by abs(d.qd * (r.rate - v_old)) desc;
end;
$$;

create or replace function public.os_rate_decide(p_rate uuid, p_approve boolean, p_note text default null)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.cost_rates;
  m public.cost_materials;
  n int := 0;
begin
  if not public.os_is_top_exec() then
    raise exception 'Only the GM or MD approve rates' using errcode = '42501';
  end if;
  select * into r from public.cost_rates where id = p_rate for update;
  if not found or r.status <> 'proposed' then raise exception 'This rate is no longer waiting'; end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Add a reason for declining'; end if;
  select * into m from public.cost_materials where id = r.material_id;
  update public.cost_rates set status = case when p_approve then 'approved' else 'rejected' end,
    decided_by = auth.uid(), decided_at = now(), decision_note = nullif(btrim(p_note), ''),
    applied_at = case when p_approve and r.effective_from <= current_date then now() end
  where id = p_rate;
  if p_approve and r.effective_from <= current_date then
    n := public.os_cost_sheets_refresh(r.material_id);
  end if;
  if p_approve then
    perform public.os_notify('costing.rate_changed', 'Rate approved · ' || m.name,
      '₹' || r.rate || ' per ' || m.unit || ' from ' || to_char(r.effective_from, 'DD Mon YYYY') ||
      case when n > 0 then '. ' || n || ' cost sheets recalculated.' else '' end, '/costing/rates', null, null, null);
  end if;
  return n;
end;
$$;

-- Multipliers and floors: GM/MD only
create or replace function public.os_cost_multiplier_save(p_id uuid, p_brand uuid, p_category uuid, p_group text,
                                                         p_multiplier numeric, p_note text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare v_id uuid := p_id;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD change multipliers' using errcode = '42501'; end if;
  if p_multiplier is null or p_multiplier < 1 then raise exception 'The multiplier must be at least 1'; end if;
  if v_id is null then
    insert into public.cost_multipliers (brand_id, category_id, price_group, multiplier, note, updated_by)
    values (p_brand, p_category, nullif(btrim(p_group), ''), p_multiplier, nullif(btrim(p_note), ''), auth.uid())
    returning id into v_id;
  else
    update public.cost_multipliers set brand_id = p_brand, category_id = p_category, price_group = nullif(btrim(p_group), ''),
      multiplier = p_multiplier, note = nullif(btrim(p_note), '') where id = v_id;
  end if;
  perform public.os_cost_sheets_refresh(null);
  return v_id;
end;
$$;

create or replace function public.os_cost_multiplier_delete(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD change multipliers' using errcode = '42501'; end if;
  delete from public.cost_multipliers where id = p_id;
  perform public.os_cost_sheets_refresh(null);
end;
$$;

create or replace function public.os_margin_floor_save(p_id uuid, p_brand uuid, p_category uuid, p_pct numeric, p_note text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare v_id uuid := p_id;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD change margin floors' using errcode = '42501'; end if;
  if p_brand is null then raise exception 'Pick a brand'; end if;
  if p_pct is null or p_pct < 0 or p_pct > 95 then raise exception 'The floor must be between 0 and 95%%'; end if;
  if v_id is null then
    insert into public.margin_floors (brand_id, category_id, min_margin_pct, note, updated_by)
    values (p_brand, p_category, p_pct, nullif(btrim(p_note), ''), auth.uid()) returning id into v_id;
  else
    update public.margin_floors set brand_id = p_brand, category_id = p_category, min_margin_pct = p_pct,
      note = nullif(btrim(p_note), '') where id = v_id;
  end if;
  return v_id;
end;
$$;

create or replace function public.os_margin_floor_delete(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD change margin floors' using errcode = '42501'; end if;
  delete from public.margin_floors where id = p_id and category_id is not null;   -- the brand-wide floor stays
end;
$$;

create or replace function public.os_costing_setting_set(p_key text, p_value jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD change costing settings' using errcode = '42501'; end if;
  if p_key not like 'costing.%' or not exists (select 1 from public.os_settings where key = p_key) then
    raise exception 'Unknown costing setting';
  end if;
  if p_key in ('costing.wastage_default', 'costing.channels') then
    if jsonb_typeof(p_value) not in ('object', 'array') then raise exception 'This setting needs a list'; end if;
  elsif jsonb_typeof(p_value) <> 'number' or (p_value #>> '{}')::numeric < 0 then
    raise exception 'Enter a number of 0 or more';
  end if;
  update public.os_settings set value = p_value, updated_at = now(), updated_by = auth.uid() where key = p_key;
  if p_key in ('costing.factory_expense_pct', 'costing.transport_pct', 'costing.gst_pct', 'costing.mrp_round',
               'costing.default_multiplier', 'costing.wastage_default') then
    perform public.os_cost_sheets_refresh(null);
  end if;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Cost sheet RPCs
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_cost_sheet_lines_copy(p_from uuid, p_to uuid)
returns void
language sql
security definer
set search_path = public
as $$
  insert into public.cost_sheet_lines (sheet_id, sort, line_type, material_id, qty, wastage_pct, head_code, amount, note)
  select p_to, sort, line_type, material_id, qty, wastage_pct, head_code, amount, note
  from public.cost_sheet_lines where sheet_id = p_from;
$$;

create or replace function public.os_cost_sheet_save(p_sheet uuid, p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  s public.cost_sheets;
  v_id uuid := p_sheet;
  ln jsonb;
  v_sort int := 0;
  v_type text;
begin
  if not public.os_costing_editor() then
    raise exception 'You cannot edit cost sheets' using errcode = '42501';
  end if;
  if v_id is null then
    if nullif(btrim(p->>'name'), '') is null then raise exception 'Give the sheet a name'; end if;
    insert into public.cost_sheets (name, type_label, size_label, dims, product_id, brand_id, category_id, price_group,
                                    notes, kind, source, created_by, updated_by)
    values (btrim(p->>'name'), nullif(btrim(p->>'type_label'), ''), nullif(btrim(p->>'size_label'), ''),
            coalesce(p->'dims', '{}'), nullif(p->>'product_id', '')::uuid,
            coalesce(nullif(p->>'brand_id', '')::uuid, (select brand_id from public.products where id = nullif(p->>'product_id', '')::uuid),
                     (select id from public.brands where code = 'MS')),
            coalesce(nullif(p->>'category_id', '')::uuid, (select category_id from public.products where id = nullif(p->>'product_id', '')::uuid)),
            nullif(btrim(p->>'price_group'), ''), nullif(btrim(p->>'notes'), ''), 'standard', 'manual', auth.uid(), auth.uid())
    returning id into v_id;
    update public.cost_sheets set family_id = v_id where id = v_id;
  else
    select * into s from public.cost_sheets where id = v_id for update;
    if not found then raise exception 'Cost sheet not found'; end if;
    if s.status not in ('draft', 'rejected') then
      raise exception 'Only a draft can be changed. Start a new version instead.';
    end if;
    update public.cost_sheets set
      status = 'draft',
      name = coalesce(nullif(btrim(p->>'name'), ''), name),
      type_label = case when p ? 'type_label' then nullif(btrim(p->>'type_label'), '') else type_label end,
      size_label = case when p ? 'size_label' then nullif(btrim(p->>'size_label'), '') else size_label end,
      dims = coalesce(p->'dims', dims),
      product_id = case when p ? 'product_id' then nullif(p->>'product_id', '')::uuid else product_id end,
      brand_id = coalesce(nullif(p->>'brand_id', '')::uuid, brand_id),
      category_id = case when p ? 'category_id' then nullif(p->>'category_id', '')::uuid else category_id end,
      price_group = case when p ? 'price_group' then nullif(btrim(p->>'price_group'), '') else price_group end,
      notes = case when p ? 'notes' then nullif(btrim(p->>'notes'), '') else notes end
    where id = v_id;
  end if;

  if p ? 'lines' then
    delete from public.cost_sheet_lines where sheet_id = v_id;
    for ln in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
      v_sort := v_sort + 10;
      v_type := coalesce(nullif(ln->>'line_type', ''), case when ln ? 'material_id' then 'material' else 'fixed' end);
      if v_type = 'material' then
        if nullif(ln->>'material_id', '') is null then continue; end if;
        if coalesce(nullif(ln->>'qty', '')::numeric, 0) < 0 then raise exception 'Quantities cannot be negative'; end if;
        insert into public.cost_sheet_lines (sheet_id, sort, line_type, material_id, qty, wastage_pct, note)
        values (v_id, v_sort, 'material', (ln->>'material_id')::uuid, coalesce(nullif(ln->>'qty', '')::numeric, 0),
                nullif(ln->>'wastage_pct', '')::numeric, nullif(btrim(ln->>'note'), ''));
      elsif v_type = 'fixed' then
        if nullif(ln->>'head_code', '') is null then continue; end if;
        if coalesce(nullif(ln->>'amount', '')::numeric, 0) < 0 then raise exception 'Amounts cannot be negative'; end if;
        insert into public.cost_sheet_lines (sheet_id, sort, line_type, head_code, amount, note)
        values (v_id, v_sort, 'fixed', ln->>'head_code', coalesce(nullif(ln->>'amount', '')::numeric, 0),
                nullif(btrim(ln->>'note'), ''));
      else
        raise exception 'Unknown line type';
      end if;
    end loop;
  end if;
  perform public.os_cost_sheet_refresh(v_id);
  return v_id;
end;
$$;

create or replace function public.os_cost_sheet_new_version(p_sheet uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  s public.cost_sheets;
  v_id uuid;
begin
  if not public.os_costing_editor() then raise exception 'You cannot edit cost sheets' using errcode = '42501'; end if;
  select * into s from public.cost_sheets where id = p_sheet;
  if not found then raise exception 'Cost sheet not found'; end if;
  if exists (select 1 from public.cost_sheets where family_id = s.family_id and status in ('draft', 'submitted', 'rejected')) then
    raise exception 'This sheet already has a version being worked on';
  end if;
  insert into public.cost_sheets (family_id, version, kind, source, status, name, type_label, size_label, dims, product_id,
                                  brand_id, category_id, price_group, image_path, notes, created_by, updated_by)
  select s.family_id, (select max(version) + 1 from public.cost_sheets where family_id = s.family_id), s.kind, 'manual',
         'draft', s.name, s.type_label, s.size_label, s.dims, s.product_id, s.brand_id, s.category_id, s.price_group,
         s.image_path, s.notes, auth.uid(), auth.uid()
  returning id into v_id;
  perform public.os_cost_sheet_lines_copy(p_sheet, v_id);
  perform public.os_cost_sheet_refresh(v_id);
  return v_id;
end;
$$;

create or replace function public.os_cost_sheet_submit(p_sheet uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare s public.cost_sheets;
begin
  if not public.os_costing_editor() then raise exception 'You cannot edit cost sheets' using errcode = '42501'; end if;
  select * into s from public.cost_sheets where id = p_sheet for update;
  if not found or s.status not in ('draft', 'rejected') or s.kind <> 'standard' then
    raise exception 'Only a draft standard sheet can be submitted';
  end if;
  if not exists (select 1 from public.cost_sheet_lines where sheet_id = p_sheet) then raise exception 'Add at least one line'; end if;
  perform public.os_cost_sheet_refresh(p_sheet);
  update public.cost_sheets set status = 'submitted', submitted_at = now(), submitted_by = auth.uid() where id = p_sheet;
  perform public.os_notify('costing.sheet_to_approve', 'Cost sheet to approve · ' || s.name,
    coalesce(s.type_label, ''), '/costing/sheets/' || p_sheet, null, 'cost_sheet', p_sheet);
end;
$$;

-- Approve (snapshot; the earlier approved version is superseded) or send back. Optionally schedule the new MRP.
create or replace function public.os_cost_sheet_decide(p_sheet uuid, p_approve boolean, p_note text default null,
                                                     p_new_mrp numeric default null, p_effective date default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare s public.cost_sheets;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD approve cost sheets' using errcode = '42501'; end if;
  select * into s from public.cost_sheets where id = p_sheet for update;
  if not found or s.status <> 'submitted' then raise exception 'This sheet is not waiting for approval'; end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Add a reason for sending it back'; end if;
  perform public.os_cost_sheet_refresh(p_sheet);
  select * into s from public.cost_sheets where id = p_sheet;
  if p_approve then
    update public.cost_sheets set status = 'superseded' where family_id = s.family_id and id <> s.id and status = 'approved';
    update public.cost_sheets set status = 'approved', approved_at = now(), approved_by = auth.uid(),
      approved_unit_cost = unit_cost, approved_mrp = coalesce(p_new_mrp, suggested_mrp),
      decision_note = nullif(btrim(p_note), '')
    where id = p_sheet;
    if p_new_mrp is not null and s.product_id is not null then
      perform public.os_price_change_schedule(s.product_id, p_new_mrp, p_effective, p_sheet, p_note);
    end if;
  else
    update public.cost_sheets set status = 'rejected', decision_note = nullif(btrim(p_note), '') where id = p_sheet;
  end if;
end;
$$;

create or replace function public.os_price_change_schedule(p_product uuid, p_new_mrp numeric, p_effective date default null,
                                                         p_sheet uuid default null, p_note text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  pr public.products;
  v_id uuid;
  v_on date := coalesce(p_effective, current_date + public.os_cset('costing.price_change_days', 7)::int);
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD change MRPs' using errcode = '42501'; end if;
  select * into pr from public.products where id = p_product;
  if not found then raise exception 'Product not found'; end if;
  if p_new_mrp is null or p_new_mrp <= 0 then raise exception 'Enter the new MRP'; end if;
  if v_on < current_date then raise exception 'The new MRP cannot start in the past'; end if;
  update public.product_price_changes set status = 'cancelled', cancelled_by = auth.uid()
  where product_id = p_product and status = 'scheduled';
  insert into public.product_price_changes (product_id, sheet_id, old_mrp, new_mrp, effective_on, note, created_by, updated_by)
  values (p_product, p_sheet, pr.mrp, round(p_new_mrp, 0), v_on, nullif(btrim(p_note), ''), auth.uid(), auth.uid())
  returning id into v_id;
  perform public.os_notify('costing.price_change', 'MRP change · ' || pr.name,
    coalesce('₹' || pr.mrp::text, 'no MRP') || ' → ₹' || round(p_new_mrp, 0) || ' from ' || to_char(v_on, 'DD Mon YYYY'),
    '/costing/prices', null, null, null);
  -- a change effective today is applied at once
  if v_on <= current_date then
    update public.products set mrp = round(p_new_mrp, 0) where id = p_product;
    update public.product_price_changes set status = 'applied', applied_at = now() where id = v_id;
  end if;
  return v_id;
end;
$$;

create or replace function public.os_price_change_cancel(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD change MRPs' using errcode = '42501'; end if;
  update public.product_price_changes set status = 'cancelled', cancelled_by = auth.uid()
  where id = p_id and status = 'scheduled';
  if not found then raise exception 'This change is no longer scheduled'; end if;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 10. Costing request RPCs
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_costing_pick_accountant()
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select ua.user_id from public.user_access ua
  join public.role_templates rt on rt.id = ua.role_template_id
  join public.profiles p on p.id = ua.user_id
  where ua.is_active and rt.code = 'cost_accountant' and lower(coalesce(p.status, 'active')) = 'active'
  order by (select count(*) from public.costing_requests r where r.assigned_to = ua.user_id
            and r.status in ('new', 'in_progress', 'need_info')), p.full_name
  limit 1;
$$;

create or replace function public.os_costing_event(p_request uuid, p_kind text, p_body text default null, p_internal boolean default false)
returns void
language sql
security definer
set search_path = public
as $$
  insert into public.costing_request_events (request_id, kind, body, internal, created_by)
  values (p_request, p_kind, nullif(btrim(p_body), ''), p_internal, auth.uid());
$$;

create or replace function public.os_costing_request_create(p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  l public.leads;
  q public.quotes;
  v_id uuid;
  v_to uuid;
  v_urgent boolean := coalesce((p->>'urgent')::boolean, false);
  v_brand uuid;
  v_number text;
begin
  if me is null or not (coalesce(public.os_has_permission('sales.quotes', 'create'), false) or public.os_costing_handler()) then
    raise exception 'You cannot ask for costing' using errcode = '42501';
  end if;
  if nullif(btrim(p->>'title'), '') is null then raise exception 'Say what the item is'; end if;
  if nullif(p->>'lead_id', '') is not null then
    select * into l from public.leads where id = (p->>'lead_id')::uuid and deleted_at is null;
    if not found or not public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id) then raise exception 'Lead not found'; end if;
  end if;
  if nullif(p->>'quote_id', '') is not null then
    select * into q from public.quotes where id = (p->>'quote_id')::uuid;
    if not found or not public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id) then raise exception 'Quote not found'; end if;
    if l.id is null and q.lead_id is not null then select * into l from public.leads where id = q.lead_id; end if;
  end if;
  v_brand := coalesce(nullif(p->>'brand_id', '')::uuid, q.brand_id, l.brand_id, (select id from public.brands where code = 'MS'));
  v_to := public.os_costing_pick_accountant();
  v_number := public.next_document_number('costing_request');
  insert into public.costing_requests (number, title, brand_id, lead_id, quote_id, base_product_id, similar_to, dims, qty,
                                       materials, notes, required_by, urgent, expected_discount_pct, requested_by,
                                       assigned_to, due_at, updated_by)
  values (v_number, btrim(p->>'title'), v_brand, l.id, q.id, nullif(p->>'base_product_id', '')::uuid,
          nullif(btrim(p->>'similar_to'), ''), coalesce(p->'dims', '{}'), coalesce(nullif(p->>'qty', '')::numeric, 1),
          coalesce(p->'materials', '{}'), nullif(btrim(p->>'notes'), ''), nullif(p->>'required_by', '')::date, v_urgent,
          nullif(p->>'expected_discount_pct', '')::numeric, me, v_to,
          now() + make_interval(hours => case when v_urgent then public.os_cset('costing.sla_urgent_hours', 8)
                                              else public.os_cset('costing.sla_hours', 24) end::int), me)
  returning id into v_id;
  perform public.os_costing_event(v_id, 'created', null);
  perform public.os_notify('costing.request_new',
    case when v_urgent then 'Urgent costing · ' else 'Costing request · ' end || v_number || ' · ' || btrim(p->>'title'),
    coalesce(nullif(btrim(p->>'similar_to'), ''), ''), '/costing/requests/' || v_id, v_to, 'costing_request', v_id);
  return v_id;
end;
$$;

create or replace function public.os_costing_request_assign(p_request uuid, p_user uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare r public.costing_requests;
begin
  if not public.os_costing_handler() then raise exception 'Only the Cost Accountant, GM or MD assign requests' using errcode = '42501'; end if;
  select * into r from public.costing_requests where id = p_request for update;
  if not found or r.status in ('cancelled', 'costed', 'approved') then raise exception 'This request is closed'; end if;
  if not exists (select 1 from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
                 where ua.user_id = p_user and ua.is_active and rt.code in ('cost_accountant', 'gm', 'md')) then
    raise exception 'Pick a Cost Accountant';
  end if;
  update public.costing_requests set assigned_to = p_user where id = p_request;
  perform public.os_costing_event(p_request, 'assigned', (select full_name from public.profiles where id = p_user), true);
  perform public.os_notify('costing.request_new', 'Costing request · ' || r.number || ' · ' || r.title, 'Assigned to you',
    '/costing/requests/' || p_request, p_user, 'costing_request', p_request);
end;
$$;

-- The Production Engineer gives weights, labour and process when tagged
create or replace function public.os_costing_request_tag(p_request uuid, p_user uuid, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare r public.costing_requests;
begin
  if not public.os_costing_handler() then raise exception 'Only the Cost Accountant, GM or MD tag engineers' using errcode = '42501'; end if;
  select * into r from public.costing_requests where id = p_request for update;
  if not found or r.status in ('cancelled', 'costed', 'approved') then raise exception 'This request is closed'; end if;
  if p_user is not null and not coalesce(public.os_has_permission('costing', 'edit', p_user), false) then
    raise exception 'This person has no costing access';
  end if;
  update public.costing_requests set engineer_id = p_user where id = p_request;
  if p_user is not null then
    perform public.os_costing_event(p_request, 'tagged', coalesce((select full_name from public.profiles where id = p_user), '') ||
      coalesce(': ' || nullif(btrim(p_note), ''), ''), true);
    perform public.os_notify('costing.tagged', 'Technical input · ' || r.number || ' · ' || r.title, nullif(btrim(p_note), ''),
      '/costing/requests/' || p_request, p_user, 'costing_request', p_request);
  end if;
end;
$$;

-- Start the cost sheet for a request: a copy of a similar sheet, or blank
create or replace function public.os_costing_request_start(p_request uuid, p_from_sheet uuid default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.costing_requests;
  f public.cost_sheets;
  v_id uuid;
begin
  if not public.os_costing_handler() and not public.os_costing_editor() then
    raise exception 'You cannot cost requests' using errcode = '42501';
  end if;
  select * into r from public.costing_requests where id = p_request for update;
  if not found or r.status not in ('new', 'in_progress', 'need_info') then raise exception 'This request is not open for costing'; end if;
  if p_from_sheet is not null then
    select * into f from public.cost_sheets where id = p_from_sheet;
    if not found then raise exception 'Cost sheet not found'; end if;
  end if;
  -- an existing draft is replaced only when starting again from another sheet
  if r.sheet_id is not null then
    if p_from_sheet is null then return r.sheet_id; end if;
    delete from public.cost_sheets where id = r.sheet_id and status = 'draft' and source = 'request';
  end if;
  insert into public.cost_sheets (kind, source, status, name, type_label, size_label, dims, product_id, brand_id, category_id,
                                  price_group, notes, created_by, updated_by)
  values ('custom', 'request', 'draft', r.number || ' · ' || r.title, f.type_label,
          coalesce(public.os_dims_text(r.dims), f.size_label), r.dims, null, r.brand_id,
          coalesce(f.category_id, (select category_id from public.products where id = r.base_product_id)),
          f.price_group, null, auth.uid(), auth.uid())
  returning id into v_id;
  update public.cost_sheets set family_id = v_id where id = v_id;
  if p_from_sheet is not null then perform public.os_cost_sheet_lines_copy(p_from_sheet, v_id); end if;
  perform public.os_cost_sheet_refresh(v_id);
  update public.costing_requests set sheet_id = v_id,
    status = case when status = 'new' then 'in_progress' else status end,
    assigned_to = coalesce(assigned_to, auth.uid())
  where id = p_request;
  perform public.os_costing_event(p_request, 'started',
    case when p_from_sheet is not null then 'From ' || f.name || coalesce(' · ' || f.type_label, '') else 'Blank sheet' end, true);
  return v_id;
end;
$$;

create or replace function public.os_dims_text(d jsonb)
returns text
language sql
immutable
as $$
  select nullif(concat_ws(' × ',
    case when d->>'w' is not null then 'W ' || (d->>'w') end, case when d->>'d' is not null then 'D ' || (d->>'d') end,
    case when d->>'h' is not null then 'H ' || (d->>'h') end, case when d->>'sh' is not null then 'SH ' || (d->>'sh') end,
    case when d->>'bh' is not null then 'BH ' || (d->>'bh') end, case when d->>'dia' is not null then 'Dia ' || (d->>'dia') end), '');
$$;

create or replace function public.os_costing_request_ask(p_request uuid, p_question text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare r public.costing_requests;
begin
  if not public.os_costing_handler() and not public.os_costing_editor() then
    raise exception 'You cannot cost requests' using errcode = '42501';
  end if;
  if nullif(btrim(p_question), '') is null then raise exception 'Write the question'; end if;
  select * into r from public.costing_requests where id = p_request for update;
  if not found or r.status not in ('new', 'in_progress', 'need_info') then raise exception 'This request is not open'; end if;
  update public.costing_requests set status = 'need_info', paused_at = coalesce(paused_at, now()) where id = p_request;
  perform public.os_costing_event(p_request, 'need_info', p_question);
  perform public.os_notify('costing.need_info', 'Question on ' || r.number || ' · ' || r.title, btrim(p_question),
    '/sales/costing/' || p_request, r.requested_by, 'costing_request', p_request);
end;
$$;

-- Sales answers (the 24-hour clock resumes) or adds a comment; costing staff may add internal notes
create or replace function public.os_costing_request_comment(p_request uuid, p_body text, p_internal boolean default false)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.costing_requests;
  v_costing boolean := public.os_costing_viewer();
  v_sales boolean;
begin
  if nullif(btrim(p_body), '') is null then raise exception 'Write something'; end if;
  select * into r from public.costing_requests where id = p_request for update;
  if not found or not public.os_costing_request_visible(p_request) then raise exception 'Request not found'; end if;
  v_sales := r.requested_by = auth.uid() or public.os_can_act_owned('sales.quotes', 'edit', r.requested_by, r.brand_id);
  if not v_sales and not v_costing then raise exception 'You cannot comment here' using errcode = '42501'; end if;
  if p_internal and not v_costing then raise exception 'Internal notes are for costing staff' using errcode = '42501'; end if;
  if r.status = 'need_info' and v_sales and not p_internal then
    update public.costing_requests set status = 'in_progress',
      due_at = due_at + (now() - coalesce(paused_at, now())), paused_at = null where id = p_request;
    perform public.os_costing_event(p_request, 'info_given', p_body);
    perform public.os_notify('costing.info_given', 'Answer on ' || r.number || ' · ' || r.title, btrim(p_body),
      '/costing/requests/' || p_request, r.assigned_to, 'costing_request', p_request);
  else
    perform public.os_costing_event(p_request, 'comment', p_body, coalesce(p_internal, false));
    if not p_internal and v_costing and not v_sales then
      perform public.os_notify('costing.need_info', 'Comment on ' || r.number || ' · ' || r.title, btrim(p_body),
        '/sales/costing/' || p_request, r.requested_by, 'costing_request', p_request);
    elsif not p_internal and v_sales and r.assigned_to is not null then
      perform public.os_notify('costing.info_given', 'Comment on ' || r.number || ' · ' || r.title, btrim(p_body),
        '/costing/requests/' || p_request, r.assigned_to, 'costing_request', p_request);
    end if;
  end if;
end;
$$;

-- Price the request. GM/MD approve when the price is under the floor (after the discount Sales expects) or the
-- request is worth the approval value or more; otherwise the price goes straight back to Sales.
create or replace function public.os_costing_request_price(p_request uuid, p_unit_mrp numeric, p_note text default null)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.costing_requests;
  s public.cost_sheets;
  v_margin numeric;
  v_floor numeric;
  v_reason text;
begin
  if not public.os_costing_handler() then raise exception 'Only the Cost Accountant, GM or MD price requests' using errcode = '42501'; end if;
  select * into r from public.costing_requests where id = p_request for update;
  if not found or r.status not in ('new', 'in_progress', 'need_info') then raise exception 'This request is not open'; end if;
  if r.sheet_id is null then raise exception 'Start the cost sheet first'; end if;
  if not exists (select 1 from public.cost_sheet_lines where sheet_id = r.sheet_id) then raise exception 'The cost sheet has no lines'; end if;
  if p_unit_mrp is null or p_unit_mrp <= 0 then raise exception 'Enter the unit MRP'; end if;
  perform public.os_cost_sheet_refresh(r.sheet_id);
  select * into s from public.cost_sheets where id = r.sheet_id;
  v_margin := public.os_margin_at(p_unit_mrp, s.unit_cost, r.expected_discount_pct);
  v_floor := public.os_margin_floor(r.brand_id, s.category_id);
  v_reason := nullif(concat_ws(', ',
    case when v_margin < v_floor then 'below the ' || v_floor || '% floor' end,
    case when p_unit_mrp * r.qty >= public.os_cset('costing.approval_value', 500000)
         then 'worth ₹' || to_char(p_unit_mrp * r.qty, 'FM99,99,99,999') end), '');
  if public.os_is_top_exec() then v_reason := null; end if;   -- the GM or MD pricing it is the approval
  update public.cost_sheets set status = case when v_reason is null then 'approved' else 'submitted' end,
    approved_unit_cost = case when v_reason is null then unit_cost end,
    approved_mrp = case when v_reason is null then round(p_unit_mrp, 0) end,
    approved_at = case when v_reason is null then now() end,
    approved_by = case when v_reason is null then auth.uid() end,
    submitted_at = now(), submitted_by = auth.uid()
  where id = r.sheet_id;
  update public.costing_requests set offered_unit_mrp = round(p_unit_mrp, 0), price_note = nullif(btrim(p_note), ''),
    priced_by = auth.uid(), priced_at = now(), approval_reason = v_reason, paused_at = null,
    status = case when v_reason is null then 'costed' else 'waiting_approval' end
  where id = p_request;
  if v_reason is null then
    perform public.os_costing_event(p_request, 'priced', '₹' || round(p_unit_mrp, 0) || ' per piece' || coalesce('. ' || nullif(btrim(p_note), ''), ''));
    perform public.os_notify('costing.request_done', 'Price ready · ' || r.number || ' · ' || r.title,
      '₹' || round(p_unit_mrp, 0) || ' per piece', '/sales/costing/' || p_request, r.requested_by, 'costing_request', p_request);
  else
    perform public.os_costing_event(p_request, 'to_approval', v_reason, true);
    perform public.os_notify('costing.to_approve', 'Price to approve · ' || r.number || ' · ' || r.title, v_reason,
      '/costing/requests/' || p_request, r.assigned_to, 'costing_request', p_request);
  end if;
  return case when v_reason is null then 'costed' else 'waiting_approval' end;
end;
$$;

create or replace function public.os_costing_request_decide(p_request uuid, p_approve boolean, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare r public.costing_requests;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD approve this price' using errcode = '42501'; end if;
  select * into r from public.costing_requests where id = p_request for update;
  if not found or r.status <> 'waiting_approval' then raise exception 'This request is not waiting for approval'; end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Add a reason for declining'; end if;
  if p_approve then
    update public.cost_sheets set status = 'approved', approved_unit_cost = unit_cost, approved_mrp = r.offered_unit_mrp,
      approved_at = now(), approved_by = auth.uid(), decision_note = nullif(btrim(p_note), '') where id = r.sheet_id;
    update public.costing_requests set status = 'approved', decided_by = auth.uid(), decided_at = now(),
      decision_note = nullif(btrim(p_note), '') where id = p_request;
    perform public.os_costing_event(p_request, 'approved', p_note);
    perform public.os_notify('costing.request_done', 'Price ready · ' || r.number || ' · ' || r.title,
      '₹' || r.offered_unit_mrp || ' per piece', '/sales/costing/' || p_request, r.requested_by, 'costing_request', p_request);
  else
    update public.cost_sheets set status = 'draft', decision_note = nullif(btrim(p_note), '') where id = r.sheet_id;
    update public.costing_requests set status = 'in_progress', decided_by = auth.uid(), decided_at = now(),
      decision_note = nullif(btrim(p_note), ''), offered_unit_mrp = null where id = p_request;
    perform public.os_costing_event(p_request, 'declined', p_note, true);
  end if;
  perform public.os_notify('costing.decided',
    case when p_approve then 'Price approved · ' else 'Price declined · ' end || r.number,
    nullif(btrim(p_note), ''), '/costing/requests/' || p_request, r.assigned_to, 'costing_request', p_request);
end;
$$;

create or replace function public.os_costing_request_cancel(p_request uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare r public.costing_requests;
begin
  select * into r from public.costing_requests where id = p_request for update;
  if not found or not public.os_costing_request_visible(p_request) then raise exception 'Request not found'; end if;
  if not (r.requested_by = auth.uid() or public.os_costing_handler()
          or public.os_can_act_owned('sales.quotes', 'edit', r.requested_by, r.brand_id)) then
    raise exception 'You cannot cancel this request' using errcode = '42501';
  end if;
  if r.status = 'cancelled' then raise exception 'Already cancelled'; end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'Add a reason'; end if;
  update public.costing_requests set status = 'cancelled', cancel_reason = btrim(p_reason), paused_at = null where id = p_request;
  delete from public.cost_sheets where id = r.sheet_id and status = 'draft' and source = 'request'
    and not exists (select 1 from public.quote_lines where cost_sheet_id = r.sheet_id);
  perform public.os_costing_event(p_request, 'cancelled', p_reason);
end;
$$;

-- Add the priced item to a draft quote (Sales). The line keeps its cost sheet for the margin check and the order.
create or replace function public.os_costing_request_use(p_request uuid, p_quote uuid default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.costing_requests;
  q public.quotes;
  v_line uuid;
begin
  select * into r from public.costing_requests where id = p_request;
  if not found or not public.os_costing_request_visible(p_request) then raise exception 'Request not found'; end if;
  if r.status not in ('costed', 'approved') then raise exception 'This request has no approved price yet'; end if;
  select * into q from public.quotes where id = coalesce(p_quote, r.quote_id) for update;
  if not found then raise exception 'Pick the quote to add it to'; end if;
  if not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
    raise exception 'You do not have permission to change this quote' using errcode = '42501';
  end if;
  if q.state <> 'draft' then raise exception 'Only a draft quote can take new items. Make a revision first.'; end if;
  if q.approval_status = 'pending' then raise exception 'Waiting for approval. Withdraw the request to edit.'; end if;
  insert into public.quote_lines (quote_id, sort, line_kind, product_id, brand_id, description, qty, unit_mrp, discount_pct,
                                  amount, dims, customisation_required, customisation_note, gst_rate, cost_sheet_id, costing_request_id)
  values (p_quote, coalesce((select max(sort) from public.quote_lines where quote_id = q.id), 0) + 10, 'product', null,
          r.brand_id, r.title, r.qty, r.offered_unit_mrp, 0, round(r.qty * r.offered_unit_mrp, 0), r.dims, true,
          coalesce(nullif(concat_ws('. ', r.similar_to, nullif(r.notes, '')), ''), 'Custom item ' || r.number),
          18, r.sheet_id, r.id)
  returning id into v_line;
  update public.costing_requests set used_quote_id = q.id, used_at = now(), quote_id = coalesce(quote_id, q.id) where id = p_request;
  perform public.os_costing_event(p_request, 'used', coalesce(q.number, 'quote'));
  perform public.os_quote_recalc(q.id);
  return v_line;
end;
$$;

-- People for the assign and tag pickers
create or replace function public.os_costing_people()
returns table (id uuid, full_name text, role_code text, role_name text, open_requests bigint)
language sql
stable
security definer
set search_path = public
as $$
  select p.id, p.full_name, rt.code, rt.name,
         (select count(*) from public.costing_requests r where (r.assigned_to = p.id or r.engineer_id = p.id)
            and r.status in ('new', 'in_progress', 'need_info'))
  from public.user_access ua
  join public.role_templates rt on rt.id = ua.role_template_id
  join public.profiles p on p.id = ua.user_id and lower(coalesce(p.status, 'active')) = 'active'
  where ua.is_active and rt.code in ('cost_accountant', 'production_engineer') and public.os_costing_viewer()
  order by rt.code, p.full_name;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 11. Quotes: keep cost sheet links, margin floor, approvals
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Unit cost for a quote line: its own cost sheet (a costed custom item), else the product's approved sheet
create or replace function public.os_line_unit_cost(p_product uuid, p_sheet uuid)
returns numeric
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select nullif(unit_cost, 0) from public.cost_sheets where id = p_sheet),
    (select nullif(s.unit_cost, 0) from public.cost_sheets s where s.product_id = p_product and s.status = 'approved'
      order by s.approved_at desc nulls last limit 1));
$$;

create or replace function public.os_quote_pricing_refresh(p_quote uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  q public.quotes;
  v_min numeric;
  v_below boolean;
  v_nocost int;
begin
  select * into q from public.quotes where id = p_quote;
  with x as (
    select l.id, public.os_line_unit_cost(l.product_id, l.cost_sheet_id) as unit_cost,
           case when q.price_includes_gst then l.amount / (1 + l.gst_rate / 100) else l.amount end as net,
           l.qty, public.os_margin_floor(coalesce(l.brand_id, q.brand_id), p.category_id) as floor_pct
    from public.quote_lines l left join public.products p on p.id = l.product_id
    where l.quote_id = p_quote and l.line_kind = 'product' and coalesce(l.unit_mrp, 0) > 0
  ), m as (
    select x.*, case when x.unit_cost is not null and x.net > 0
                     then (x.net - x.unit_cost * x.qty) / x.net * 100 end as margin from x)
  select min(margin), coalesce(bool_or(margin < floor_pct), false), count(*) filter (where unit_cost is null)
    into v_min, v_below, v_nocost from m;
  insert into public.quote_pricing as qp (quote_id, min_margin_pct, below_floor, lines_without_cost, computed_at)
  values (p_quote, round(v_min, 2), v_below, v_nocost, now())
  on conflict (quote_id) do update set min_margin_pct = excluded.min_margin_pct, below_floor = excluded.below_floor,
    lines_without_cost = excluded.lines_without_cost, computed_at = now();
  return v_below;
end;
$$;

create or replace function public.os_quote_recalc(p_quote uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  q public.quotes;
  qp public.quote_pricing;
  v_max numeric;
  v_limit numeric;
  v_below boolean;
  v_d text;
  v_p text;
begin
  select * into q from public.quotes where id = p_quote for update;
  select coalesce(max(discount_pct) filter (where unit_mrp > 0), 0) into v_max
  from public.quote_lines where quote_id = p_quote and line_kind = 'product';
  update public.quotes set
    total_mrp = coalesce((select sum(qty * unit_mrp) from public.quote_lines where quote_id = p_quote and line_kind = 'product'), 0),
    amount_total = coalesce((select sum(case when q.price_includes_gst then amount else round(amount * (1 + gst_rate / 100), 0) end)
                             from public.quote_lines where quote_id = p_quote and line_kind = 'product'), 0),
    amount_untaxed = coalesce((select sum(case when q.price_includes_gst then round(amount / (1 + gst_rate / 100), 2) else amount end)
                               from public.quote_lines where quote_id = p_quote and line_kind = 'product'), 0),
    max_line_discount = v_max
  where id = p_quote;
  update public.quotes set discount_pct = case when total_mrp > 0 then round((1 - (select coalesce(sum(amount), 0)
      from public.quote_lines where quote_id = p_quote and line_kind = 'product') / total_mrp) * 100, 2) else 0 end
  where id = p_quote;
  v_limit := greatest(public.os_discount_limit(q.salesperson_id), public.os_discount_limit(auth.uid()));

  -- margin floor: below it needs the GM or MD, even within the discount ladder (not when they make the quote)
  v_below := public.os_quote_pricing_refresh(p_quote);
  select * into qp from public.quote_pricing where quote_id = p_quote;
  v_d := case when v_max <= v_limit then 'none'
              when q.approved_discount_pct is not null and v_max <= q.approved_discount_pct then 'approved'
              else 'needed' end;
  v_p := case when not v_below or public.os_is_top_exec(q.salesperson_id) or public.os_is_top_exec(auth.uid()) then 'none'
              when qp.approved_margin_pct is not null and qp.min_margin_pct >= qp.approved_margin_pct - 0.01 then 'approved'
              else 'needed' end;
  update public.quotes set
    approval_status = case when 'needed' in (v_d, v_p) then 'needed' when 'approved' in (v_d, v_p) then 'approved' else 'not_needed' end,
    approval_reason = case when v_d = 'needed' and v_p = 'needed' then 'both' when v_d = 'needed' then 'discount'
                           when v_p = 'needed' then 'pricing' end,
    pricing_check = case v_p when 'none' then 'ok' when 'approved' then 'approved' else 'needs_approval' end
  where id = p_quote;
end;
$$;

create or replace function public.os_quote_request_approval(p_quote uuid, p_note text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  q public.quotes;
  v_id uuid;
begin
  select * into q from public.quotes where id = p_quote for update;
  if not found then raise exception 'Quote not found'; end if;
  if not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
    raise exception 'You do not have permission to change this quote' using errcode = '42501';
  end if;
  if q.approval_status not in ('needed', 'rejected') then raise exception 'This quote does not need approval'; end if;
  insert into public.quote_approvals (quote_id, requested_pct, requested_by, request_note, reason)
  values (p_quote, q.max_line_discount, me, nullif(btrim(p_note), ''), coalesce(q.approval_reason, 'discount')) returning id into v_id;
  update public.quotes set approval_status = 'pending' where id = p_quote;
  if coalesce(q.approval_reason, 'discount') in ('pricing', 'both') then
    perform public.os_notify('sales.pricing_approval', 'Pricing needs approval · ' || coalesce(q.number, 'quote'),
      nullif(btrim(p_note), ''), '/sales/approvals', q.salesperson_id, 'quote', q.id);
  end if;
  if coalesce(q.approval_reason, 'discount') in ('discount', 'both') then
    perform public.os_notify('sales.discount_approval',
      'Discount ' || q.max_line_discount || '% needs approval · ' || coalesce(q.number, 'quote'),
      nullif(btrim(p_note), ''), '/sales/approvals', q.salesperson_id, 'quote', q.id);
  end if;
  return v_id;
end;
$$;

create or replace function public.os_quote_decide(p_approval uuid, p_approve boolean, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  a public.quote_approvals;
  q public.quotes;
begin
  select * into a from public.quote_approvals where id = p_approval for update;
  if not found or a.status <> 'pending' then raise exception 'This request is no longer waiting'; end if;
  select * into q from public.quotes where id = a.quote_id for update;
  if not public.os_can_act_owned('sales.quotes', 'approve', q.salesperson_id, q.brand_id) then
    raise exception 'You cannot approve quotes for this person' using errcode = '42501';
  end if;
  if p_approve and a.reason in ('pricing', 'both') and not public.os_is_top_exec(me) then
    raise exception 'This quote is below the margin floor. Only the GM or MD can approve it.' using errcode = '42501';
  end if;
  if p_approve and a.reason in ('discount', 'both') and public.os_discount_limit(me) < a.requested_pct then
    raise exception 'This discount is above your limit of % percent. It needs someone higher up.', public.os_discount_limit(me)
      using errcode = '42501';
  end if;
  if a.requested_by = me and p_approve then
    raise exception 'You cannot approve your own request' using errcode = '42501';
  end if;
  if not p_approve and nullif(btrim(p_note), '') is null then
    raise exception 'Add a reason for declining';
  end if;
  update public.quote_approvals set status = case when p_approve then 'approved' else 'rejected' end,
    decided_by = me, decided_at = now(), decision_note = nullif(btrim(p_note), '')
  where id = p_approval;
  update public.quotes set
    approval_status = case when p_approve then 'approved' else 'rejected' end,
    approved_discount_pct = case when p_approve then greatest(a.requested_pct, coalesce(approved_discount_pct, 0)) else approved_discount_pct end,
    pricing_check = case when p_approve and a.reason in ('pricing', 'both') then 'approved' else pricing_check end
  where id = q.id;
  if p_approve and a.reason in ('pricing', 'both') then
    update public.quote_pricing set approved_margin_pct = min_margin_pct, approved_by = me, approved_at = now()
    where quote_id = q.id;
  end if;
  perform public.os_notify('sales.discount_decided',
    case when p_approve then 'Approved · ' else 'Declined · ' end || coalesce(q.number, 'quote'),
    nullif(btrim(p_note), ''), '/sales/quotes/' || q.id, q.salesperson_id, 'quote', q.id);
end;
$$;

-- Margin per line for approvers and costing staff only (others get no rows)
create or replace function public.os_quote_margin(p_quote uuid)
returns table (line_id uuid, description text, qty numeric, net_amount numeric, unit_cost numeric, cost_total numeric,
               margin_pct numeric, floor_pct numeric, below boolean, has_cost boolean, from_request boolean)
language plpgsql
stable
security definer
set search_path = public
as $$
declare q public.quotes;
begin
  select * into q from public.quotes where id = p_quote;
  if not found or not (public.os_costing_viewer() or public.os_is_top_exec()) then return; end if;
  return query
  select l.id, l.description, l.qty, round(x.net, 2), round(x.uc, 2), round(x.uc * l.qty, 2),
         case when x.uc is not null and x.net > 0 then round((x.net - x.uc * l.qty) / x.net * 100, 2) end,
         x.fl,
         coalesce(x.uc is not null and x.net > 0 and (x.net - x.uc * l.qty) / x.net * 100 < x.fl, false),
         x.uc is not null, l.cost_sheet_id is not null
  from public.quote_lines l
  left join public.products p on p.id = l.product_id
  cross join lateral (select public.os_line_unit_cost(l.product_id, l.cost_sheet_id) as uc,
                             case when q.price_includes_gst then l.amount / (1 + l.gst_rate / 100) else l.amount end as net,
                             public.os_margin_floor(coalesce(l.brand_id, q.brand_id), p.category_id) as fl) x
  where l.quote_id = p_quote and l.line_kind = 'product'
  order by l.sort;
end;
$$;

-- Sales keeps the cost sheet link of a costed item when the quote is saved (lines are rewritten on every save)
create or replace function public.os_quote_save(p_quote uuid, p jsonb)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  q public.quotes;
  ln jsonb;
  st jsonb;
  ch record;
  v_line uuid;
  v_set uuid;
  v_sort int := 0;
  v_ssort int;
  pr public.products;
  v_mrp numeric;
  v_qty numeric;
  v_disc numeric;
  v_kind text;
  v_max numeric := 0;
  v_status text;
  v_sheet uuid;
  v_req uuid;
begin
  select * into q from public.quotes where id = p_quote for update;
  if not found then raise exception 'Quote not found'; end if;
  if not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
    raise exception 'You do not have permission to change this quote' using errcode = '42501';
  end if;
  if q.state <> 'draft' then raise exception 'Only a draft can be changed. Make a revision instead.'; end if;
  if q.approval_status = 'pending' then raise exception 'Waiting for discount approval. Withdraw the request to edit.'; end if;

  update public.quotes set
    show_gst = coalesce((p->>'show_gst')::boolean, show_gst),
    show_total = coalesce((p->>'show_total')::boolean, show_total),
    show_unit_discounted = coalesce((p->>'show_unit_discounted')::boolean, show_unit_discounted),
    show_discount_total = coalesce((p->>'show_discount_total')::boolean, show_discount_total),
    cover_page = coalesce((p->>'cover_page')::boolean, cover_page),
    notes = case when p ? 'notes' then nullif(btrim(p->>'notes'), '') else notes end,
    site_city = case when p ? 'site_city' then nullif(btrim(p->>'site_city'), '') else site_city end,
    advance_pct = case when p ? 'advance_pct' then least(greatest(coalesce(nullif(p->>'advance_pct', '')::numeric, advance_pct), 0), 100) else advance_pct end,
    valid_until = case when p ? 'valid_until' and nullif(p->>'valid_until', '') is not null
                       then least((p->>'valid_until')::date, coalesce(quote_date, current_date) + 90) else valid_until end
  where id = p_quote;

  if p ? 'lines' then
    delete from public.quote_lines where quote_id = p_quote;
    for ln in select * from jsonb_array_elements(coalesce(p->'lines', '[]'::jsonb)) loop
      v_sort := v_sort + 10;
      v_kind := coalesce(nullif(ln->>'line_kind', ''), 'product');
      if v_kind not in ('product', 'section', 'note') then raise exception 'Unknown line type'; end if;
      if v_kind <> 'product' then
        insert into public.quote_lines (quote_id, sort, line_kind, description, qty, unit_mrp, discount_pct, amount, option_group)
        values (p_quote, v_sort, v_kind, nullif(btrim(ln->>'description'), ''), 0, null, 0, null, nullif(btrim(ln->>'option_group'), ''));
        continue;
      end if;
      pr := null;
      if nullif(ln->>'product_id', '') is not null then
        select * into pr from public.products where id = (ln->>'product_id')::uuid;
        if not found then raise exception 'A product on this quote no longer exists'; end if;
      end if;
      -- a costed item keeps its sheet only if that sheet was priced for Sales
      v_sheet := null;
      v_req := null;
      if nullif(ln->>'cost_sheet_id', '') is not null then
        select s.id, r.id into v_sheet, v_req from public.cost_sheets s
        left join public.costing_requests r on r.sheet_id = s.id and r.status in ('costed', 'approved')
        where s.id = (ln->>'cost_sheet_id')::uuid and (s.status = 'approved' or r.id is not null);
      end if;
      v_qty := coalesce(nullif(ln->>'qty', '')::numeric, 1);
      if v_qty <= 0 then raise exception 'Quantity must be more than 0'; end if;
      v_mrp := round(coalesce(nullif(ln->>'unit_mrp', '')::numeric, pr.mrp, 0), 2);
      if v_mrp < 0 then raise exception 'MRP cannot be negative'; end if;
      v_disc := round(coalesce(nullif(ln->>'discount_pct', '')::numeric, 0), 2);
      if v_disc < 0 or v_disc > 100 then raise exception 'Discount must be between 0 and 100%%'; end if;
      if v_mrp > 0 then v_max := greatest(v_max, v_disc); end if;

      insert into public.quote_lines (quote_id, sort, line_kind, product_id, brand_id, description, qty, unit_mrp,
                                      discount_pct, amount, dims, placement, customisation_required,
                                      customisation_note, option_group, mrp_overridden, gst_rate, cost_sheet_id, costing_request_id)
      values (p_quote, v_sort, 'product', pr.id, coalesce(pr.brand_id, nullif(ln->>'brand_id', '')::uuid),
              coalesce(nullif(btrim(ln->>'description'), ''), pr.name, 'Item'), v_qty, v_mrp, v_disc,
              round(v_qty * v_mrp * (1 - v_disc / 100), 0), coalesce(ln->'dims', '{}'::jsonb),
              nullif(btrim(ln->>'placement'), ''), nullif(btrim(ln->>'customisation_note'), '') is not null or v_sheet is not null,
              nullif(btrim(ln->>'customisation_note'), ''), nullif(btrim(ln->>'option_group'), ''),
              pr.id is not null and pr.mrp is not null and v_mrp <> pr.mrp, coalesce(pr.gst_rate, 18), v_sheet,
              coalesce(v_req, nullif(ln->>'costing_request_id', '')::uuid))
      returning id into v_line;

      v_ssort := 0;
      for st in select * from jsonb_array_elements(coalesce(ln->'sets', '[]'::jsonb)) loop
        v_ssort := v_ssort + 1;
        insert into public.quote_line_material_sets (line_id, qty, sort, note)
        values (v_line, coalesce(nullif(st->>'qty', '')::numeric, v_qty), v_ssort, nullif(btrim(st->>'note'), ''))
        returning id into v_set;
        for ch in select key, value from jsonb_each_text(coalesce(st->'choices', '{}'::jsonb)) loop
          if nullif(ch.value, '') is not null then
            insert into public.quote_material_choices (set_id, slot_key, finish_option_id)
            values (v_set, ch.key, ch.value::uuid);
          end if;
        end loop;
      end loop;
    end loop;
  end if;

  perform public.os_quote_recalc(p_quote);
  select approval_status into v_status from public.quotes where id = p_quote;
  return v_status;
end;
$$;

-- Revisions and Selection → Primary keep the links too
create or replace function public.os_quote_lines_keep_cost()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  -- os_quote_derive copies lines without these columns: take them from the line it copied
  if new.cost_sheet_id is null and new.line_kind = 'product' and new.product_id is null and new.unit_mrp is not null then
    select l.cost_sheet_id, l.costing_request_id into new.cost_sheet_id, new.costing_request_id
    from public.quote_lines l
    join public.quotes q on q.id = new.quote_id and l.quote_id = q.parent_quote_id
    where l.cost_sheet_id is not null and l.description is not distinct from new.description
      and l.unit_mrp = new.unit_mrp and l.dims = new.dims
    order by l.sort limit 1;
  end if;
  return new;
end;
$$;
drop trigger if exists os_keep_cost on public.quote_lines;
create trigger os_keep_cost before insert on public.quote_lines for each row execute function public.os_quote_lines_keep_cost();

-- Order lines take their cost sheet from the quote line (or the product's approved sheet); the planned cost is frozen
create or replace function public.os_order_line_cost()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sheet uuid;
begin
  if new.line_kind <> 'product' then return null; end if;
  v_sheet := coalesce(new.cost_sheet_id, (select cost_sheet_id from public.quote_lines where id = new.quote_line_id),
    (select s.id from public.cost_sheets s where s.product_id = new.product_id and s.status = 'approved'
     order by s.approved_at desc nulls last limit 1));
  if v_sheet is not null and new.cost_sheet_id is null then
    update public.order_lines set cost_sheet_id = v_sheet where id = new.id;
  end if;
  insert into public.order_line_costs (order_line_id, cost_sheet_id, planned_unit_cost)
  values (new.id, v_sheet, (select nullif(unit_cost, 0) from public.cost_sheets where id = v_sheet))
  on conflict (order_line_id) do nothing;
  return null;
end;
$$;
drop trigger if exists os_line_cost on public.order_lines;
create trigger os_line_cost after insert on public.order_lines for each row execute function public.os_order_line_cost();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 12. Sweep (5-minute cron): request targets, rates that took effect, MRP changes that are due
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_costing_sweep()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
  n_over int := 0;
  n_esc int := 0;
  n_rate int := 0;
  n_price int := 0;
begin
  for r in select * from public.costing_requests
           where status in ('new', 'in_progress') and paused_at is null and due_at < now() and escalation_level = 0
           limit 200 loop
    perform public.os_notify('costing.request_overdue', 'Overdue costing · ' || r.number || ' · ' || r.title,
      'Target was ' || to_char(r.due_at at time zone 'Asia/Kolkata', 'DD Mon HH24:MI'),
      '/costing/requests/' || r.id, r.assigned_to, 'costing_request', r.id);
    update public.costing_requests set escalation_level = 1 where id = r.id;
    insert into public.costing_request_events (request_id, kind, body, internal) values (r.id, 'overdue', null, true);
    n_over := n_over + 1;
  end loop;
  for r in select * from public.costing_requests
           where status in ('new', 'in_progress') and paused_at is null and escalation_level = 1
             and due_at + make_interval(hours => public.os_cset('costing.escalate_after_hours', 12)::int) < now()
           limit 200 loop
    perform public.os_notify('costing.request_escalated', 'Costing still not priced · ' || r.number || ' · ' || r.title,
      'Target was ' || to_char(r.due_at at time zone 'Asia/Kolkata', 'DD Mon HH24:MI'),
      '/costing/requests/' || r.id, r.assigned_to, 'costing_request', r.id);
    update public.costing_requests set escalation_level = 2 where id = r.id;
    insert into public.costing_request_events (request_id, kind, body, internal) values (r.id, 'escalated', null, true);
    n_esc := n_esc + 1;
  end loop;
  for r in select * from public.cost_rates where status = 'approved' and applied_at is null and effective_from <= current_date loop
    perform public.os_cost_sheets_refresh(r.material_id);
    update public.cost_rates set applied_at = now() where id = r.id;
    n_rate := n_rate + 1;
  end loop;
  for r in select * from public.product_price_changes where status = 'scheduled' and effective_on <= current_date loop
    update public.products set mrp = r.new_mrp where id = r.product_id;
    update public.product_price_changes set status = 'applied', applied_at = now() where id = r.id;
    n_price := n_price + 1;
  end loop;
  return jsonb_build_object('overdue', n_over, 'escalated', n_esc, 'rates', n_rate, 'prices', n_price);
end;
$$;

-- After an import: compute every imported sheet and take the approved snapshot (service role only)
create or replace function public.os_costing_import_finish()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare n int;
begin
  update public.cost_sheets set family_id = id where family_id is null;
  n := public.os_cost_sheets_refresh(null);
  update public.cost_sheets set approved_unit_cost = unit_cost, approved_mrp = suggested_mrp, approved_at = coalesce(approved_at, now())
  where source = 'excel' and status = 'approved' and approved_unit_cost is null;
  update public.cost_rates set applied_at = now() where status = 'approved' and applied_at is null and effective_from <= current_date;
  return jsonb_build_object('sheets', n, 'materials', (select count(*) from public.cost_materials),
    'rates', (select count(*) from public.cost_rates where status = 'approved'));
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 13. Views
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Sales side: status and price only, never cost
create or replace view public.costing_request_list as
select r.id, r.number, r.status, r.title, r.brand_id, b.code as brand_code, r.lead_id, l.title as lead_title,
       c.name as contact_name, r.quote_id, q.number as quote_number, r.base_product_id, bp.name as base_product_name,
       coalesce(bp.code, bp.legacy_code) as base_product_code, r.similar_to, r.dims, public.os_dims_text(r.dims) as dims_text,
       r.qty, r.materials, r.notes, r.required_by, r.urgent, r.expected_discount_pct,
       r.requested_by, rp.full_name as requested_by_name, r.assigned_to, ap.full_name as assigned_name,
       r.engineer_id, ep.full_name as engineer_name, r.due_at, r.paused_at,
       (r.status in ('new', 'in_progress') and r.paused_at is null and r.due_at < now()) as overdue,
       case when r.status in ('costed', 'approved') then r.offered_unit_mrp end as unit_mrp,
       case when r.status in ('costed', 'approved') then r.price_note end as price_note,
       r.priced_at, r.used_quote_id, uq.number as used_quote_number, r.used_at, r.cancel_reason, r.created_at, r.updated_at,
       case when r.status in ('costed', 'approved') then r.sheet_id end as sheet_id,
       (r.requested_by = auth.uid()) as mine,
       (r.status <> 'cancelled' and (r.requested_by = auth.uid() or public.os_costing_handler()
         or public.os_can_act_owned('sales.quotes', 'edit', r.requested_by, r.brand_id))) as can_cancel,
       (r.status in ('costed', 'approved') and (r.requested_by = auth.uid()
         or public.os_can_act_owned('sales.quotes', 'edit', r.requested_by, r.brand_id))) as can_use,
       (r.requested_by = auth.uid() or public.os_can_act_owned('sales.quotes', 'edit', r.requested_by, r.brand_id)) as is_sales_side,
       public.os_costing_viewer() as is_costing
from public.costing_requests r
left join public.brands b on b.id = r.brand_id
left join public.leads l on l.id = r.lead_id
left join public.contacts c on c.id = l.contact_id
left join public.quotes q on q.id = r.quote_id
left join public.quotes uq on uq.id = r.used_quote_id
left join public.products bp on bp.id = r.base_product_id
left join public.profiles rp on rp.id = r.requested_by
left join public.profiles ap on ap.id = r.assigned_to
left join public.profiles ep on ep.id = r.engineer_id
where public.os_costing_request_visible(r.id);

create or replace view public.costing_request_event_list as
select e.id, e.request_id, e.kind, e.body, e.internal, e.created_by, p.full_name as created_by_name, e.created_at
from public.costing_request_events e
left join public.profiles p on p.id = e.created_by
where public.os_costing_request_visible(e.request_id) and (not e.internal or public.os_costing_viewer());

-- Costing side: the queue with cost and margin
create or replace view public.costing_queue as
select r.id, r.number, r.status, r.title, b.code as brand_code, r.qty, r.urgent, r.required_by, r.due_at, r.paused_at,
       (r.status in ('new', 'in_progress') and r.paused_at is null and r.due_at < now()) as overdue,
       r.escalation_level, r.requested_by, rp.full_name as requested_by_name, r.assigned_to, ap.full_name as assigned_name,
       r.engineer_id, ep.full_name as engineer_name, r.sheet_id, s.unit_cost, s.suggested_mrp, r.offered_unit_mrp,
       public.os_margin_at(r.offered_unit_mrp, s.unit_cost, r.expected_discount_pct) as margin_pct,
       coalesce((select f.min_margin_pct from public.margin_floors f where f.brand_id = r.brand_id and f.category_id = s.category_id),
                (select f.min_margin_pct from public.margin_floors f where f.brand_id = r.brand_id and f.category_id is null),
                (select (value #>> '{}')::numeric from public.os_settings where key = 'costing.default_floor_pct'), 30) as floor_pct,
       r.approval_reason, r.expected_discount_pct,
       r.priced_at, extract(epoch from (r.priced_at - r.created_at)) / 3600 as turnaround_hours, r.created_at,
       (r.assigned_to = auth.uid()) as mine, (r.engineer_id = auth.uid()) as tagged_me
from public.costing_requests r
left join public.brands b on b.id = r.brand_id
left join public.cost_sheets s on s.id = r.sheet_id
left join public.profiles rp on rp.id = r.requested_by
left join public.profiles ap on ap.id = r.assigned_to
left join public.profiles ep on ep.id = r.engineer_id
where public.os_costing_viewer();

create or replace view public.cost_sheet_list as
select s.id, s.family_id, s.version, s.kind, s.source, s.status, s.name, s.type_label, s.size_label, s.product_id,
       p.name as product_name, coalesce(p.code, p.legacy_code) as product_code, p.mrp as current_mrp, s.brand_id,
       b.code as brand_code, s.category_id, coalesce(pc.full_name, pc.name) as category_name, s.price_group, s.image_path,
       s.total_cost, s.grand_total, s.unit_cost, s.multiplier, s.price, s.suggested_mrp, s.approved_unit_cost, s.approved_mrp,
       case when s.approved_unit_cost is not null then s.unit_cost - s.approved_unit_cost end as variance,
       public.os_margin_at(coalesce(p.mrp, s.approved_mrp, s.suggested_mrp), s.unit_cost) as margin_at_mrp,
       s.excel_total, s.excel_grand_total, s.excel_price,
       case when s.excel_total is not null then round(s.total_cost - s.excel_total, 2) end as excel_diff,
       (s.kind = 'standard' and s.product_id is null) as needs_product_link,
       s.approved_at, s.computed_at, s.created_at, s.updated_at
from public.cost_sheets s
left join public.products p on p.id = s.product_id
left join public.brands b on b.id = s.brand_id
left join public.product_categories pc on pc.id = s.category_id
where public.os_costing_viewer();

create or replace view public.cost_material_list as
select m.id, m.code, m.name, m.kind, m.unit, m.wastage_pct,
       public.os_material_wastage(m.id, null) as wastage_used, m.finish_option_id, fo.name as finish_option_name,
       m.is_active, m.notes, public.os_material_rate(m.id) as rate,
       (select r.effective_from from public.cost_rates r where r.material_id = m.id and r.status = 'approved'
          and r.effective_from <= current_date order by r.effective_from desc limit 1) as rate_from,
       (select count(*) from public.cost_rates r where r.material_id = m.id and r.status = 'proposed') as proposed,
       (select count(distinct l.sheet_id) from public.cost_sheet_lines l join public.cost_sheets s on s.id = l.sheet_id
          where l.material_id = m.id and s.status <> 'superseded') as sheet_count
from public.cost_materials m
left join public.finish_options fo on fo.id = m.finish_option_id
where public.os_costing_viewer();

create or replace view public.cost_rate_list as
select r.id, r.material_id, m.code as material_code, m.name as material_name, m.unit, r.rate, r.effective_from, r.status,
       r.note, r.proposed_by, pp.full_name as proposed_by_name, r.proposed_at, r.decided_by, dp.full_name as decided_by_name,
       r.decided_at, r.decision_note, r.applied_at, public.os_material_rate(r.material_id) as current_rate
from public.cost_rates r
join public.cost_materials m on m.id = r.material_id
left join public.profiles pp on pp.id = r.proposed_by
left join public.profiles dp on dp.id = r.decided_by
where public.os_costing_viewer();

create or replace view public.price_change_list as
select c.id, c.product_id, p.name as product_name, coalesce(p.code, p.legacy_code) as product_code, b.code as brand_code,
       p.mrp as current_mrp, c.old_mrp, c.new_mrp, c.effective_on, c.status, c.note, c.sheet_id, c.created_by,
       cp.full_name as created_by_name, c.created_at, c.applied_at
from public.product_price_changes c
join public.products p on p.id = c.product_id
left join public.brands b on b.id = p.brand_id
left join public.profiles cp on cp.id = c.created_by
where public.os_costing_viewer() or public.os_is_top_exec()
   or coalesce(public.os_has_permission('sales.quotes', 'view'), false);   -- Sales may see upcoming MRPs

revoke all on public.costing_request_list, public.costing_request_event_list, public.costing_queue, public.cost_sheet_list,
  public.cost_material_list, public.cost_rate_list, public.price_change_list from anon, public;
grant select on public.costing_request_list, public.costing_request_event_list, public.costing_queue, public.cost_sheet_list,
  public.cost_material_list, public.cost_rate_list, public.price_change_list to authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 14. Function grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$
declare
  f text;
begin
  foreach f in array array[
    'os_costing_viewer(uuid)', 'os_costing_editor()', 'os_rate_proposer()', 'os_costing_handler()',
    'os_costing_request_visible(uuid)', 'os_cost_sheet_view(uuid)', 'os_material_save(uuid, jsonb)',
    'os_rate_propose(uuid, numeric, date, text)', 'os_rate_impact(uuid)', 'os_rate_decide(uuid, boolean, text)',
    'os_cost_multiplier_save(uuid, uuid, uuid, text, numeric, text)', 'os_cost_multiplier_delete(uuid)',
    'os_margin_floor_save(uuid, uuid, uuid, numeric, text)', 'os_margin_floor_delete(uuid)',
    'os_costing_setting_set(text, jsonb)', 'os_cost_sheet_save(uuid, jsonb)', 'os_cost_sheet_new_version(uuid)',
    'os_cost_sheet_submit(uuid)', 'os_cost_sheet_decide(uuid, boolean, text, numeric, date)',
    'os_price_change_schedule(uuid, numeric, date, uuid, text)', 'os_price_change_cancel(uuid)',
    'os_costing_request_create(jsonb)', 'os_costing_request_assign(uuid, uuid)', 'os_costing_request_tag(uuid, uuid, text)',
    'os_costing_request_start(uuid, uuid)', 'os_costing_request_ask(uuid, text)',
    'os_costing_request_comment(uuid, text, boolean)', 'os_costing_request_price(uuid, numeric, text)',
    'os_costing_request_decide(uuid, boolean, text)', 'os_costing_request_cancel(uuid, text)',
    'os_costing_request_use(uuid, uuid)', 'os_costing_people()', 'os_quote_margin(uuid)',
    'os_quote_save(uuid, jsonb)', 'os_quote_request_approval(uuid, text)', 'os_quote_decide(uuid, boolean, text)',
    'os_dims_text(jsonb)', 'os_entity_visible(text, uuid, text)',
    -- used inside the costing views (the rate lookups return nothing to people without costing)
    'os_margin_at(numeric, numeric, numeric)', 'os_material_rate(uuid, date)', 'os_material_wastage(uuid, numeric)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated, service_role', f);
  end loop;
  foreach f in array array[
    'os_cset(text, numeric)', 'os_cost_multiplier(uuid, uuid, text)', 'os_margin_floor(uuid, uuid)',
    'os_cost_sheet_calc(uuid)', 'os_cost_sheet_refresh(uuid)', 'os_cost_sheets_refresh(uuid)',
    'os_cost_sheet_lines_copy(uuid, uuid)', 'os_costing_pick_accountant()', 'os_costing_event(uuid, text, text, boolean)',
    'os_line_unit_cost(uuid, uuid)', 'os_quote_pricing_refresh(uuid)', 'os_quote_recalc(uuid)',
    'os_quote_lines_keep_cost()', 'os_order_line_cost()', 'os_costing_sweep()', 'os_costing_import_finish()'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;

insert into supabase_migrations.schema_migrations (version, name) values ('20261226100000', 'phase2b_costing');

-- ═════ 20261226110000_phase2b_fixes.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261226110000') then raise exception 'Step already run: 20261226110000_phase2b_fixes.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 2b follow-up (staging only): fixes found while building the costing screens.
-- 1. "Use in quotation" without an explicit quote adds the item to the request's own quote.
-- 2. The approvals list says whether a request is about the discount or the pricing (margin floor), and only the
--    GM or MD can decide a pricing request.
-- 3. The quote list shows the pricing check, so the quote builder can say "needs approval (pricing)".
-- Additive only; no SalaryBox table is touched.

create or replace function public.os_costing_request_use(p_request uuid, p_quote uuid default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.costing_requests;
  q public.quotes;
  v_line uuid;
begin
  select * into r from public.costing_requests where id = p_request;
  if not found or not public.os_costing_request_visible(p_request) then raise exception 'Request not found'; end if;
  if r.status not in ('costed', 'approved') then raise exception 'This request has no approved price yet'; end if;
  select * into q from public.quotes where id = coalesce(p_quote, r.quote_id) for update;
  if not found then raise exception 'Pick the quote to add it to'; end if;
  if not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
    raise exception 'You do not have permission to change this quote' using errcode = '42501';
  end if;
  if q.state <> 'draft' then raise exception 'Only a draft quote can take new items. Make a revision first.'; end if;
  if q.approval_status = 'pending' then raise exception 'Waiting for approval. Withdraw the request to edit.'; end if;
  insert into public.quote_lines (quote_id, sort, line_kind, product_id, brand_id, description, qty, unit_mrp, discount_pct,
                                  amount, dims, customisation_required, customisation_note, gst_rate, cost_sheet_id, costing_request_id)
  values (q.id, coalesce((select max(sort) from public.quote_lines where quote_id = q.id), 0) + 10, 'product', null,
          r.brand_id, r.title, r.qty, r.offered_unit_mrp, 0, round(r.qty * r.offered_unit_mrp, 0), r.dims, true,
          coalesce(nullif(concat_ws('. ', r.similar_to, nullif(r.notes, '')), ''), 'Custom item ' || r.number),
          18, r.sheet_id, r.id)
  returning id into v_line;
  update public.costing_requests set used_quote_id = q.id, used_at = now(), quote_id = coalesce(quote_id, q.id) where id = p_request;
  perform public.os_costing_event(p_request, 'used', coalesce(q.number, 'quote'));
  perform public.os_quote_recalc(q.id);
  return v_line;
end;
$$;

drop function if exists public.os_my_quote_approvals();
create function public.os_my_quote_approvals()
returns table (approval_id uuid, quote_id uuid, quote_number text, quote_type text, brand_code text,
               salesperson_name text, contact_name text, amount_total numeric, total_mrp numeric,
               requested_pct numeric, request_note text, requested_at timestamptz, can_decide boolean,
               reason text, is_top_exec boolean)
language sql
stable
security definer
set search_path = public
as $$
  select a.id, q.id, q.number, q.quote_type, b.code, sp.full_name, c.name, q.amount_total, q.total_mrp,
         a.requested_pct, a.request_note, a.created_at,
         a.requested_by is distinct from auth.uid()
           and (a.reason not in ('pricing', 'both') or public.os_is_top_exec(auth.uid()))
           and (a.reason = 'pricing' or public.os_discount_limit(auth.uid()) >= a.requested_pct),
         a.reason, public.os_is_top_exec(auth.uid())
  from public.quote_approvals a
  join public.quotes q on q.id = a.quote_id
  left join public.brands b on b.id = q.brand_id
  left join public.profiles sp on sp.id = q.salesperson_id
  left join public.contacts c on c.id = q.contact_id
  where a.status = 'pending'
    and public.os_can_act_owned('sales.quotes', 'approve', q.salesperson_id, q.brand_id)
  order by a.created_at;
$$;
revoke all on function public.os_my_quote_approvals() from public, anon;
grant execute on function public.os_my_quote_approvals() to authenticated, service_role;

create or replace view public.sales_quote_list as
select
  q.id, q.number, q.legacy_number, q.quote_type, q.state, q.revision, q.parent_quote_id,
  q.lead_id, l.title as lead_title, q.contact_id, c.name as contact_name, coalesce(q.site_city, c.city) as city,
  q.salesperson_id, coalesce(sp.full_name, q.legacy_salesperson_name) as salesperson_name,
  q.brand_id, b.code as brand_code, b.name as brand_name, q.segment_code,
  q.quote_date, q.valid_until, q.total_mrp, q.discount_pct, q.amount_untaxed, q.amount_total,
  q.max_line_discount, q.approval_status, q.approved_discount_pct, q.sent_at, q.archived, q.scope,
  q.created_at, q.updated_at,
  sp.phone_number as salesperson_phone, sp.job_title as salesperson_title,
  case when c.is_company then c.gstin end as contact_gstin, c.is_company as contact_is_company,
  q.show_gst, q.show_total, q.show_unit_discounted, q.show_discount_total, q.cover_page, q.advance_pct, q.notes,
  q.price_includes_gst, q.site_city, q.legacy_salesperson_name,
  o.id as order_id, coalesce(o.number, o.legacy_number) as order_ref, o.status as order_status,
  o.materials_status as order_materials_status,
  q.approval_reason, q.pricing_check
from public.quotes q
left join public.leads l on l.id = q.lead_id
left join public.contacts c on c.id = q.contact_id
left join public.profiles sp on sp.id = q.salesperson_id
left join public.brands b on b.id = q.brand_id
left join public.orders o on o.quote_id = q.id
where public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id);
revoke all on public.sales_quote_list from anon, public;
grant select on public.sales_quote_list to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20261226110000', 'phase2b_fixes');

-- ═════ 20261227100000_phase2c_bom_npd.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261227100000') then raise exception 'Step already run: 20261227100000_phase2c_bom_npd.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 2c · Bills of materials, routes and new product development
-- Every product line of a released order gets a bill of materials (BOM) and a route, drafted from its cost sheet and
-- the customer's material sets. The Production Engineer checks them; design freeze locks them (or the Production
-- Engineer locks them for orders with only standard items). Work centres and route templates say which steps a
-- product goes through and whether each is in-house or job work. New products move through stage-gates from idea to
-- a published catalogue product, with a prototype built as an internal order.
-- BOMs hold quantities and shades only; rupee values stay in the costing tables. Additive only: no SalaryBox table
-- is touched.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, numbering, permissions
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('production.bom_roles', '["production_engineer", "factory_manager", "production_manager"]',
   'Role templates that edit, check and lock BOMs, routes, work centres and route templates'),
  ('npd.signoff_roles', '["factory_manager", "production_engineer"]',
   'Role templates that sign off a new product before the MD')
on conflict (key) do nothing;

insert into public.number_series (code, name, format, per_brand) values
  ('prototype', 'Prototype order', 'PR/{FY}/{SEQ}', false),
  ('npd_idea', 'New product idea', 'NPD/{FY}/{SEQ}', false)
on conflict (code) do nothing;

insert into public.attachment_entity_types (entity_type, module_code, table_name) values
  ('npd_idea', 'design', null)
on conflict (entity_type) do nothing;

-- Purchase sees what orders need; the Production Engineer and Factory Manager see design work
insert into public.role_template_permissions (role_template_id, module_code, action, scope)
select rt.id, g.module_code, a.action, 'all'
from (values
  ('purchase_manager', 'production', array['view']),
  ('factory_manager', 'design', array['view'])
) as g(code, module_code, actions)
join public.role_templates rt on rt.code = g.code
cross join unnest(g.actions) as a(action)
on conflict do nothing;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.orders add column if not exists order_kind text not null default 'customer'
  check (order_kind in ('customer', 'prototype', 'exhibition'));
alter table public.orders add column if not exists bom_status text not null default 'none'
  check (bom_status in ('none', 'draft', 'checked', 'locked'));

alter table public.order_events drop constraint if exists order_events_kind_check;
alter table public.order_events add constraint order_events_kind_check check (kind in
  ('booked', 'payment', 'payment_verified', 'payment_rejected', 'po_submitted', 'po_verified', 'po_rejected',
   'materials_saved', 'materials_approved', 'materials_reopened', 'site_saved', 'ready', 'released', 'override',
   'cancelled', 'note', 'imported',
   'tasks_created', 'task_done', 'task_skipped', 'design_assigned', 'design_output', 'design_approved',
   'design_declined', 'design_frozen', 'design_reopened', 'change_requested', 'change_decided',
   'bom_drafted', 'bom_checked', 'bom_locked', 'bom_reopened'));

alter table public.kickoff_task_templates drop constraint if exists kickoff_task_templates_condition_check;
alter table public.kickoff_task_templates add constraint kickoff_task_templates_condition_check check (condition in
  ('always', 'custom_lines', 'standard_only', 'project', 'installation', 'swing_ceiling', 'customer', 'prototype'));

-- Where work happens. The canonical process order is the sort; routes follow it.
create table if not exists public.work_centres (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[a-z_]+$'),
  name text not null,
  plant_id uuid references public.plants(id),
  process text,
  default_mode text not null default 'in_house' check (default_mode in ('in_house', 'job_work', 'bought')),
  sort int not null default 100,
  is_active boolean not null default true,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

insert into public.work_centres (code, name, plant_id, process, default_mode, sort)
select v.code, v.name, (select id from public.plants where code = 'A'), v.process, v.mode, v.sort
from (values
  ('cutting', 'Cutting', 'Tube and sheet cutting, grinding', 'in_house', 10),
  ('fabrication', 'Fabrication / welding', 'Frame fabrication and welding', 'in_house', 20),
  ('pretreatment', 'Pretreatment', 'Sandblast / phosphate / galvanising before coating', 'job_work', 30),
  ('powder_coating', 'Powder coating', 'Powder coating or paint', 'job_work', 40),
  ('wood_work', 'Wood work & polish', 'Wooden frames, tops, backs and polish', 'job_work', 50),
  ('weaving', 'Weaving', 'Wicker and rope weaving', 'in_house', 60),
  ('cushions', 'Cushions & stitching', 'Foam, cushions and covers', 'job_work', 70),
  ('glass_stone', 'Glass / stone', 'Tops and inserts bought in to size', 'bought', 75),
  ('assembly', 'Assembly', 'Final assembly and fittings', 'in_house', 80),
  ('qc', 'QC', 'Final quality check', 'in_house', 90),
  ('packing', 'Packing', 'Packing and box labels', 'in_house', 100)
) as v(code, name, process, mode, sort)
on conflict (code) do nothing;

-- Route templates: the most specific match wins (category, then keyword in the name or type, then brand, then default)
create table if not exists public.route_templates (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  category_id uuid references public.product_categories(id) on delete set null,
  brand_id uuid references public.brands(id) on delete set null,
  keywords text[] not null default '{}',                 -- matched against the sheet type, sheet name or line text
  product_type text check (product_type in ('made', 'traded', 'spare', 'service')),
  is_default boolean not null default false,
  priority int not null default 100,                     -- lower wins among equal matches
  is_active boolean not null default true,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

create table if not exists public.route_template_steps (
  id uuid primary key default gen_random_uuid(),
  template_id uuid not null references public.route_templates(id) on delete cascade,
  work_centre_id uuid not null references public.work_centres(id),
  mode text check (mode in ('in_house', 'job_work', 'bought')),   -- null: the work centre's default
  std_days numeric(5,1) not null default 1 check (std_days >= 0),
  note text,
  unique (template_id, work_centre_id)
);

do $$
declare
  v_id uuid;
  t record;
begin
  if exists (select 1 from public.route_templates) then return; end if;
  for t in select * from (values
    ('Swing', array['swing', 'jhula', 'jula'], null::text, false, 10,
     array['cutting', 'fabrication', 'pretreatment', 'powder_coating', 'weaving', 'cushions', 'assembly', 'qc', 'packing']),
    ('Table with top', array['table', 'counter', 'bar unit'], null, false, 20,
     array['cutting', 'fabrication', 'pretreatment', 'powder_coating', 'glass_stone', 'assembly', 'qc', 'packing']),
    ('Seating with weave', array['sofa', 'seater', 'chair', 'lounger', 'bench', 'day bed', 'daybed', 'stool', 'ottoman'], null, false, 30,
     array['cutting', 'fabrication', 'pretreatment', 'powder_coating', 'weaving', 'cushions', 'assembly', 'qc', 'packing']),
    ('Traded item', array[]::text[], 'traded', false, 5, array['qc', 'packing']),
    ('Frame only (default)', array[]::text[], null, true, 900,
     array['cutting', 'fabrication', 'pretreatment', 'powder_coating', 'assembly', 'qc', 'packing'])
  ) as x(name, keywords, product_type, is_default, priority, steps) loop
    insert into public.route_templates (name, keywords, product_type, is_default, priority)
    values (t.name, t.keywords, t.product_type, t.is_default, t.priority) returning id into v_id;
    insert into public.route_template_steps (template_id, work_centre_id, std_days)
    select v_id, w.id, case w.code when 'weaving' then 3 when 'cushions' then 3 when 'powder_coating' then 2
                                   when 'fabrication' then 2 when 'glass_stone' then 4 else 1 end
    from public.work_centres w where w.code = any (t.steps);
  end loop;
end $$;

-- One BOM per product order line (versions kept; only one is current)
create table if not exists public.order_boms (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  order_line_id uuid not null references public.order_lines(id) on delete cascade,
  version int not null default 1,
  is_current boolean not null default true,
  status text not null default 'draft' check (status in ('draft', 'checked', 'locked', 'superseded')),
  source_sheet_id uuid references public.cost_sheets(id) on delete set null,
  route_template_id uuid references public.route_templates(id) on delete set null,
  issues text[] not null default '{}',
  note text,
  drafted_at timestamptz not null default now(),
  checked_by uuid references public.profiles(id) on delete set null,
  checked_at timestamptz,
  locked_by uuid references public.profiles(id) on delete set null,
  locked_at timestamptz,
  reopened_reason text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (order_line_id, version)
);
create unique index if not exists order_boms_current on public.order_boms (order_line_id) where is_current;
create index if not exists order_boms_order on public.order_boms (order_id, is_current);

create table if not exists public.order_bom_lines (
  id uuid primary key default gen_random_uuid(),
  bom_id uuid not null references public.order_boms(id) on delete cascade,
  sort int not null default 100,
  kind text not null check (kind in ('material', 'bought', 'shade')),
  material_id uuid references public.cost_materials(id),
  head_code text references public.cost_heads(code),
  description text,
  finish_option_id uuid references public.finish_options(id),
  slot_key text references public.material_slots(key),
  material_set_id uuid references public.quote_line_material_sets(id) on delete set null,
  set_label text,                                        -- "Set 1 of 3"
  set_qty numeric(12,3) not null default 1,
  qty_per_unit numeric(12,3),
  wastage_pct numeric(5,2) check (wastage_pct between 0 and 100),
  total_qty numeric(14,3),
  unit text,
  note text,
  check (kind <> 'material' or material_id is not null)
);
create index if not exists order_bom_lines_bom on public.order_bom_lines (bom_id, sort);

create table if not exists public.order_route_steps (
  id uuid primary key default gen_random_uuid(),
  bom_id uuid not null references public.order_boms(id) on delete cascade,
  seq int not null,
  work_centre_id uuid not null references public.work_centres(id),
  mode text not null check (mode in ('in_house', 'job_work', 'bought')),
  plant_id uuid references public.plants(id),
  planned_days numeric(5,1) not null default 1 check (planned_days >= 0),
  note text
);
create index if not exists order_route_steps_bom on public.order_route_steps (bom_id, seq);

-- New product development
create table if not exists public.npd_ideas (
  id uuid primary key default gen_random_uuid(),
  number text unique,
  title text not null,
  description text,
  brand_id uuid references public.brands(id),
  category_id uuid references public.product_categories(id) on delete set null,
  target_mrp numeric(12,2),
  expected_per_month int,
  proposed_by uuid references public.profiles(id) on delete set null,
  owner_id uuid references public.profiles(id) on delete set null,          -- Design Lead or designer driving it
  status text not null default 'submitted'
    check (status in ('submitted', 'rejected', 'in_development', 'published', 'dropped')),
  stage text not null default 'concept'
    check (stage in ('concept', 'drawing', 'prototype', 'costing', 'signoff', 'publish')),
  drawing_attachment_id uuid references public.attachments(id) on delete set null,
  prototype_order_id uuid references public.orders(id) on delete set null,
  cost_sheet_id uuid references public.cost_sheets(id) on delete set null,
  product_id uuid references public.products(id) on delete set null,
  packing_notes text,
  qc_notes text,
  decision_note text,
  shortlisted_at timestamptz,
  published_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index if not exists npd_ideas_status on public.npd_ideas (status, stage);
create index if not exists npd_ideas_proposer on public.npd_ideas (proposed_by);

create table if not exists public.npd_events (
  id uuid primary key default gen_random_uuid(),
  idea_id uuid not null references public.npd_ideas(id) on delete cascade,
  kind text not null check (kind in ('submitted', 'shortlisted', 'rejected', 'stage', 'back', 'comment', 'drawing',
                                     'prototype', 'sheet', 'signoff', 'published', 'dropped', 'edited')),
  body text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists npd_events_idea on public.npd_events (idea_id, created_at);

create table if not exists public.npd_signoffs (
  id uuid primary key default gen_random_uuid(),
  idea_id uuid not null references public.npd_ideas(id) on delete cascade,
  role_code text not null,
  approved boolean not null,
  note text,
  signed_by uuid references public.profiles(id) on delete set null,
  signed_at timestamptz not null default now(),
  round int not null default 1
);
create index if not exists npd_signoffs_idea on public.npd_signoffs (idea_id, round, role_code, signed_at desc);
alter table public.npd_ideas add column if not exists signoff_round int not null default 1;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Who sees and does what
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_setting_list(p_key text)
returns text[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((select array_agg(x)
                   from public.os_settings st,
                        jsonb_array_elements_text(case when jsonb_typeof(st.value) = 'array' then st.value else '[]'::jsonb end) x
                   where st.key = p_key), '{}');
$$;

-- Reads BOMs and routes: production, design, purchase, operations, costing, the top
create or replace function public.os_bom_viewer()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and (
    coalesce(public.os_has_permission('production', 'view'), false)
    or coalesce(public.os_has_permission('design', 'view'), false)
    or coalesce(public.os_has_permission('purchase', 'view'), false)
    or public.os_is_ops_manager() or public.os_costing_viewer() or public.os_is_top_exec());
$$;

-- Edits, checks and locks BOMs, routes, work centres and templates
create or replace function public.os_bom_editor()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and (public.os_my_role_code() = any (public.os_setting_list('production.bom_roles'))
                                     or public.os_is_top_exec());
$$;

create or replace function public.os_npd_lead()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and (public.os_design_is_lead() or public.os_is_top_exec());
$$;

create or replace function public.os_npd_signer_role()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select case
    when public.os_my_role_code() = 'md' or public.is_super_admin(auth.uid()) then 'md'
    when public.os_my_role_code() = any (public.os_setting_list('npd.signoff_roles')) then public.os_my_role_code()
  end;
$$;

create or replace function public.os_npd_visible(p_idea uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.npd_ideas i where i.id = p_idea and auth.uid() is not null
                 and (i.proposed_by = auth.uid() or i.owner_id = auth.uid()
                      or coalesce(public.os_has_permission('design', 'view'), false)
                      or public.os_npd_signer_role() is not null or public.os_costing_viewer()
                      or public.os_is_top_exec()));
$$;

revoke all on function public.os_setting_list(text), public.os_bom_viewer(), public.os_bom_editor(), public.os_npd_lead(),
  public.os_npd_signer_role(), public.os_npd_visible(uuid) from public, anon;
grant execute on function public.os_setting_list(text), public.os_bom_viewer(), public.os_bom_editor(), public.os_npd_lead(),
  public.os_npd_signer_role(), public.os_npd_visible(uuid) to authenticated, service_role;

-- Files: NPD ideas (proposer, lead, signers); everything else as in Phase 2b
create or replace function public.os_entity_visible(p_entity_type text, p_entity_id uuid, p_action text default 'view')
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  t public.attachment_entity_types;
  o public.orders;
  j public.design_jobs;
  cr public.costing_requests;
  ni public.npd_ideas;
begin
  if auth.uid() is null then
    return false;
  end if;
  if p_entity_type = 'order' then
    select * into o from public.orders where id = p_entity_id;
    if not found then return false; end if;
    return coalesce(case p_action
      when 'view' then public.os_can_see_owned('sales.orders', o.salesperson_id, o.brand_id)
                       or public.os_order_sales_side(o.salesperson_id, o.brand_id)
      when 'delete' then coalesce(public.os_has_permission('accounts', 'approve'), false)
                         or public.os_permission_scope('sales.orders', 'edit') is not distinct from 'all'
      else o.status <> 'cancelled' and (public.os_order_sales_side(o.salesperson_id, o.brand_id)
                                        or public.os_is_doc_verifier())
    end, false);
  end if;
  if p_entity_type = 'design_job' then
    select * into j from public.design_jobs where id = p_entity_id;
    if not found then return false; end if;
    select * into o from public.orders where id = j.order_id;
    return coalesce(case p_action
      when 'view' then public.os_design_job_visible(j.id)
      when 'delete' then public.os_design_is_lead()
      else j.status <> 'cancelled' and (public.os_design_can_edit(j.id)
                                        or public.os_order_sales_side(o.salesperson_id, o.brand_id))
    end, false);
  end if;
  if p_entity_type = 'costing_request' then
    select * into cr from public.costing_requests where id = p_entity_id;
    if not found then return false; end if;
    return coalesce(case p_action
      when 'view' then public.os_costing_request_visible(cr.id)
      when 'delete' then cr.requested_by = auth.uid() or public.os_costing_handler()
      else cr.status <> 'cancelled' and (cr.requested_by = auth.uid() or public.os_costing_editor()
                                         or public.os_can_act_owned('sales.quotes', 'edit', cr.requested_by, cr.brand_id))
    end, false);
  end if;
  if p_entity_type = 'cost_sheet' then
    return exists (select 1 from public.cost_sheets s where s.id = p_entity_id)
       and case p_action when 'view' then public.os_costing_viewer() else public.os_costing_editor() end;
  end if;
  if p_entity_type = 'npd_idea' then
    select * into ni from public.npd_ideas where id = p_entity_id;
    if not found then return false; end if;
    return coalesce(case p_action
      when 'view' then public.os_npd_visible(ni.id)
      when 'delete' then public.os_npd_lead()
      else ni.status not in ('published', 'dropped', 'rejected')
           and (ni.proposed_by = auth.uid() or ni.owner_id = auth.uid() or public.os_npd_lead()
                or coalesce(public.os_has_permission('design', 'edit'), false))
    end, false);
  end if;
  select * into t from public.attachment_entity_types where entity_type = p_entity_type;
  if not found or not public.os_has_permission(t.module_code, p_action) then
    return false;
  end if;
  return case t.table_name
    when 'leads' then exists (select 1 from public.leads l where l.id = p_entity_id
                              and public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id))
    when 'quotes' then exists (select 1 from public.quotes q where q.id = p_entity_id
                               and public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id))
    when 'contacts' then exists (select 1 from public.contacts c where c.id = p_entity_id
                                 and (public.os_permission_scope('sales.leads', 'view') = 'all'
                                      or public.os_has_permission('accounts', 'view')))
    when 'products' then exists (select 1 from public.products x where x.id = p_entity_id)
    when 'finish_options' then exists (select 1 from public.finish_options x where x.id = p_entity_id)
    else t.table_name is null
  end;
end;
$$;
revoke all on function public.os_entity_visible(text, uuid, text) from public, anon;
grant execute on function public.os_entity_visible(text, uuid, text) to authenticated, service_role;

alter table public.work_centres enable row level security;
alter table public.route_templates enable row level security;
alter table public.route_template_steps enable row level security;
alter table public.order_boms enable row level security;
alter table public.order_bom_lines enable row level security;
alter table public.order_route_steps enable row level security;
alter table public.npd_ideas enable row level security;
alter table public.npd_events enable row level security;
alter table public.npd_signoffs enable row level security;
revoke all on public.work_centres, public.route_templates, public.route_template_steps, public.order_boms,
  public.order_bom_lines, public.order_route_steps, public.npd_ideas, public.npd_events, public.npd_signoffs
  from anon, authenticated;

-- Work centres and templates are reference data for staff; everything else is read through the views below
grant select on public.work_centres, public.route_templates, public.route_template_steps to authenticated;
drop policy if exists "Read: staff" on public.work_centres;
create policy "Read: staff" on public.work_centres for select to authenticated
  using (public.os_my_role_code() is not null or public.is_super_admin(auth.uid()));
drop policy if exists "Read: staff" on public.route_templates;
create policy "Read: staff" on public.route_templates for select to authenticated
  using (public.os_my_role_code() is not null or public.is_super_admin(auth.uid()));
drop policy if exists "Read: staff" on public.route_template_steps;
create policy "Read: staff" on public.route_template_steps for select to authenticated
  using (public.os_my_role_code() is not null or public.is_super_admin(auth.uid()));

do $$
declare t text;
begin
  foreach t in array array['work_centres', 'route_templates', 'order_boms', 'npd_ideas', 'npd_signoffs'] loop
    execute format('drop trigger if exists os_audit on public.%I', t);
    execute format('create trigger os_audit after insert or update or delete on public.%I for each row execute function public.os_audit_trigger(''id'')', t);
  end loop;
  foreach t in array array['work_centres', 'route_templates', 'order_boms', 'npd_ideas'] loop
    execute format('drop trigger if exists os_touch on public.%I', t);
    execute format('create trigger os_touch before update on public.%I for each row execute function public.os_touch_updated()', t);
  end loop;
end $$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Notifications and the kickoff task
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('bom.no_sheet', 'production', 'Line without a cost sheet', 'A BOM could not be drafted: the line has no cost sheet', false, 91),
  ('bom.locked', 'production', 'BOM locked', 'An order''s BOMs are locked; purchase and production can plan', false, 92),
  ('bom.reopened', 'production', 'BOM reopened', 'An approved change reopened a locked BOM', true, 93),
  ('npd.submitted', 'design', 'New product idea', 'Someone submitted an idea for a new product', false, 94),
  ('npd.decided', 'design', 'Idea shortlisted or rejected', 'The Design Lead decided on an idea', false, 95),
  ('npd.stage', 'design', 'Idea moved stage', 'A new product moved to its next stage', false, 96),
  ('npd.signoff_needed', 'design', 'New product to sign off', 'A new product waits for your sign-off', false, 97),
  ('npd.published', 'design', 'New product published', 'A new product is in the catalogue', false, 98)
on conflict (key) do nothing;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('bom.no_sheet', 'role', 'production_engineer', '{in_app,push}'),
  ('bom.no_sheet', 'role', 'cost_accountant', '{in_app}'),
  ('bom.locked', 'role', 'production_manager', '{in_app,push}'),
  ('bom.locked', 'role', 'purchase_manager', '{in_app}'),
  ('bom.reopened', 'role', 'production_engineer', '{in_app,push}'),
  ('bom.reopened', 'role', 'production_manager', '{in_app}'),
  ('npd.submitted', 'role', 'design_lead', '{in_app,push}'),
  ('npd.decided', 'owner', null, '{in_app,push}'),
  ('npd.stage', 'owner', null, '{in_app}'),
  ('npd.signoff_needed', 'owner', null, '{in_app,push}'),
  ('npd.published', 'owner', null, '{in_app,push}'),
  ('npd.published', 'role', 'sales_head', '{in_app}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key);

insert into public.kickoff_task_templates (department_code, title, description, assign_role, trigger_on, condition, due_days, sort)
select 'production', 'Check BOM and route',
  'Check each line''s bill of materials (quantities and shades) and its route; fix what the draft could not fill.',
  'production_engineer', 'release', 'always', 2, 25
where not exists (select 1 from public.kickoff_task_templates where title = 'Check BOM and route');

-- Prototypes are not dispatched to a customer
update public.kickoff_task_templates set condition = 'customer'
where title = 'Pencil a dispatch slot' and condition = 'always';

create or replace function public.os_kickoff_condition(p_order uuid, p_condition text)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  o public.orders;
  has_custom boolean;
begin
  select * into o from public.orders where id = p_order;
  select exists (select 1 from public.order_lines l where l.order_id = p_order and public.os_line_needs_design(l))
    into has_custom;
  return case p_condition
    when 'always' then true
    when 'customer' then o.order_kind = 'customer'
    when 'prototype' then o.order_kind = 'prototype'
    when 'custom_lines' then has_custom and o.order_kind = 'customer'
    when 'standard_only' then not has_custom or o.order_kind <> 'customer'
    when 'project' then o.segment_code in ('b2b', 'hospitality', 'institutional', 'pmc')
    when 'installation' then coalesce(o.installation_needed, false)
    when 'swing_ceiling' then o.swing_hanging = 'ceiling'
    else false
  end;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Drafting a BOM and route
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_bom_wastage(p_material uuid, p_override numeric)
returns numeric
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(p_override, m.wastage_pct,
    (select (value ->> m.kind)::numeric from public.os_settings where key = 'costing.wastage_default'), 0)
  from public.cost_materials m where m.id = p_material;
$$;

-- Which route template fits a line
create or replace function public.os_route_template_for(p_line uuid, p_sheet uuid)
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  with l as (
    select ol.*, p.category_id, p.product_type, lower(concat_ws(' ', ol.description, p.name, s.name, s.type_label)) as txt
    from public.order_lines ol
    left join public.products p on p.id = ol.product_id
    left join public.cost_sheets s on s.id = p_sheet
    where ol.id = p_line
  )
  select t.id from public.route_templates t, l
  where t.is_active
    and (t.product_type is null or t.product_type = coalesce(l.product_type, 'made'))
    and (t.category_id is null or t.category_id = l.category_id)
    and (t.brand_id is null or t.brand_id = l.brand_id)
    and (cardinality(t.keywords) = 0 or exists (select 1 from unnest(t.keywords) k where l.txt like '%' || lower(k) || '%'))
    and (t.is_default or t.category_id is not null or t.brand_id is not null or cardinality(t.keywords) > 0
         or t.product_type is not null)
  order by (t.product_type is not null and t.product_type = coalesce(l.product_type, 'made')) desc,
           (t.category_id is not null) desc, (cardinality(t.keywords) > 0) desc, (t.brand_id is not null) desc,
           t.is_default, t.priority
  limit 1;
$$;

-- Fill a draft BOM's lines and route from its sheet, the line's material sets and the route template
create or replace function public.os_bom_fill(p_bom uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  b public.order_boms;
  ol public.order_lines;
  p public.products;
  v_sheet uuid;
  v_tpl uuid;
  v_issues text[] := '{}';
  v_total_sets numeric;
  st record;
  sl record;
  v_shade uuid;
  v_slot text;
  n int := 0;
  v_seq int := 0;
  v_note text;
begin
  select * into b from public.order_boms where id = p_bom;
  select * into ol from public.order_lines where id = b.order_line_id;
  select * into p from public.products where id = ol.product_id;
  delete from public.order_bom_lines where bom_id = p_bom;
  delete from public.order_route_steps where bom_id = p_bom;

  v_sheet := coalesce(ol.cost_sheet_id,
    (select s.id from public.cost_sheets s where s.product_id = ol.product_id and s.status = 'approved'
     order by s.approved_at desc nulls last limit 1));

  -- the line's material sets (one virtual set for the whole quantity when there are none)
  create temporary table if not exists pg_temp.bom_sets (set_id uuid, sort int, qty numeric, label text) on commit drop;
  delete from pg_temp.bom_sets;
  insert into pg_temp.bom_sets
  select s.id, row_number() over (order by s.sort, s.created_at), s.qty, null
  from public.quote_line_material_sets s where ol.quote_line_id is not null and s.line_id = ol.quote_line_id;
  if not found then
    insert into pg_temp.bom_sets values (null, 1, ol.qty, null);
  else
    update pg_temp.bom_sets x set label = 'Set ' || x.sort || ' of ' || (select count(*) from pg_temp.bom_sets);
    select sum(qty) into v_total_sets from pg_temp.bom_sets;
    if v_total_sets <> ol.qty then
      v_issues := v_issues || ('Material sets cover ' || trim_scale(v_total_sets) || ' of ' || trim_scale(ol.qty) || ' pieces');
    end if;
  end if;

  if coalesce(p.product_type, 'made') = 'traded' then
    insert into public.order_bom_lines (bom_id, sort, kind, description, set_qty, qty_per_unit, total_qty, unit, note)
    values (p_bom, 10, 'bought', coalesce(p.name, ol.description), ol.qty, 1, ol.qty, 'pc', 'Traded item: buy from the vendor');
  elsif v_sheet is null then
    v_issues := v_issues || 'No cost sheet: add the materials by hand or ask Costing for a sheet'::text;
  else
    for st in select * from pg_temp.bom_sets order by sort loop
      -- weighed and measured materials
      for sl in
        select l.*, m.kind as m_kind, m.unit as m_unit, m.name as m_name
        from public.cost_sheet_lines l join public.cost_materials m on m.id = l.material_id
        where l.sheet_id = v_sheet and l.line_type = 'material' and m.kind in ('metal', 'weave', 'fabric', 'other')
        order by l.sort
      loop
        v_shade := null; v_slot := null;
        if st.set_id is not null and sl.m_kind in ('fabric', 'weave') then
          select c.finish_option_id, c.slot_key into v_shade, v_slot
          from public.quote_material_choices c join public.material_slots ms on ms.key = c.slot_key
          where c.set_id = st.set_id
            and ms.family_code = case sl.m_kind when 'fabric' then 'fabric' else 'wicker_rope' end
          order by ms.sort limit 1;
        end if;
        n := n + 1;
        insert into public.order_bom_lines (bom_id, sort, kind, material_id, description, finish_option_id, slot_key,
                                            material_set_id, set_label, set_qty, qty_per_unit, wastage_pct, total_qty, unit)
        values (p_bom, st.sort * 1000 + n, 'material', sl.material_id, sl.m_name, v_shade, v_slot, st.set_id, st.label,
                st.qty, sl.qty, public.os_bom_wastage(sl.material_id, sl.wastage_pct),
                round(sl.qty * (1 + public.os_bom_wastage(sl.material_id, sl.wastage_pct) / 100) * st.qty, 3), sl.m_unit);
      end loop;
      -- other shades the customer chose (a second fabric, pillows, a second rope): quantity is split by hand
      insert into public.order_bom_lines (bom_id, sort, kind, description, finish_option_id, slot_key, material_set_id,
                                          set_label, set_qty, note)
      select p_bom, st.sort * 1000 + 500 + ms.sort, 'shade', ms.name, c.finish_option_id, c.slot_key, st.set_id, st.label,
             st.qty, 'Split the quantity for this shade'
      from public.quote_material_choices c join public.material_slots ms on ms.key = c.slot_key
      where st.set_id is not null and c.set_id = st.set_id
        and ms.family_code in ('fabric', 'wicker_rope', 'wood_type', 'stone', 'glass')
        and not exists (select 1 from public.order_bom_lines x where x.bom_id = p_bom and x.material_set_id = st.set_id
                        and x.slot_key = c.slot_key);
      -- bought-in items from the sheet's fixed heads
      insert into public.order_bom_lines (bom_id, sort, kind, head_code, description, finish_option_id, slot_key,
                                          material_set_id, set_label, set_qty, qty_per_unit, total_qty, unit, note)
      select p_bom, st.sort * 1000 + 800 + h.sort, 'bought', l.head_code, h.name,
             (select c.finish_option_id from public.quote_material_choices c
              where st.set_id is not null and c.set_id = st.set_id and c.slot_key = l.head_code),
             case when l.head_code in ('glass', 'stone') and st.set_id is not null
                  and exists (select 1 from public.quote_material_choices c where c.set_id = st.set_id and c.slot_key = l.head_code)
                  then l.head_code end,
             st.set_id, st.label, st.qty, 1, st.qty, 'set', l.note
      from public.cost_sheet_lines l join public.cost_heads h on h.code = l.head_code
      where l.sheet_id = v_sheet and l.line_type = 'fixed' and coalesce(l.amount, 0) > 0
        and l.head_code in ('hardware', 'glass', 'stone', 'special_accessories', 'special_hardware', 'interlock');
    end loop;
  end if;

  -- route: the template's steps plus the processes the sheet pays for, in process order
  v_tpl := public.os_route_template_for(ol.id, v_sheet);
  for sl in
    with wanted as (
      select ts.work_centre_id, ts.mode, ts.std_days from public.route_template_steps ts where ts.template_id = v_tpl
      union
      select w.id, null, 1
      from public.cost_sheet_lines l
      join public.work_centres w on w.code = case l.head_code
        when 'powder_coating' then 'powder_coating' when 'paint' then 'powder_coating'
        when 'polish' then 'wood_work' when 'wood_work' then 'wood_work'
        when 'cushion' then 'cushions' when 'labour_fabrication' then 'fabrication'
        when 'labour_weaving' then 'weaving' when 'glass' then 'glass_stone' when 'stone' then 'glass_stone' end
      where v_sheet is not null and l.sheet_id = v_sheet and l.line_type = 'fixed' and coalesce(l.amount, 0) > 0
    )
    select w.id, w.code, coalesce(max(x.mode), w.default_mode) as mode, w.plant_id, max(x.std_days) as days, w.sort
    from wanted x join public.work_centres w on w.id = x.work_centre_id and w.is_active
    group by w.id, w.code, w.default_mode, w.plant_id, w.sort
    order by w.sort
  loop
    v_seq := v_seq + 1;
    v_note := case sl.code
      when 'powder_coating' then (select 'Colour: ' || string_agg(distinct coalesce(f.code || ' ', '') || f.name, ', ')
                                  from pg_temp.bom_sets s join public.quote_material_choices c on c.set_id = s.set_id
                                  join public.finish_options f on f.id = c.finish_option_id where c.slot_key = 'powder_coat')
      when 'weaving' then (select 'Pattern: ' || string_agg(distinct f.name, ', ')
                           from pg_temp.bom_sets s join public.quote_material_choices c on c.set_id = s.set_id
                           join public.finish_options f on f.id = c.finish_option_id where c.slot_key = 'weaving_pattern')
      when 'wood_work' then (select string_agg(distinct f.name, ', ')
                             from pg_temp.bom_sets s join public.quote_material_choices c on c.set_id = s.set_id
                             join public.finish_options f on f.id = c.finish_option_id
                             where c.slot_key in ('wood_type', 'wood_polish', 'polish_type'))
    end;
    insert into public.order_route_steps (bom_id, seq, work_centre_id, mode, plant_id, planned_days, note)
    values (p_bom, v_seq, sl.id, sl.mode, sl.plant_id, coalesce(sl.days, 1), v_note);
  end loop;
  if v_tpl is null then v_issues := v_issues || 'No route template matched: add the steps by hand'::text; end if;
  if nullif(btrim(ol.customisation_note), '') is not null then
    v_issues := v_issues || ('Customisation: ' || left(btrim(ol.customisation_note), 120));
  end if;

  update public.order_boms set source_sheet_id = v_sheet, route_template_id = v_tpl, issues = v_issues,
         drafted_at = now(), status = 'draft', checked_by = null, checked_at = null
  where id = p_bom;
end;
$$;

-- Recompute the order's BOM status from its current BOMs
create or replace function public.os_order_bom_refresh(p_order uuid)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v text;
begin
  select case when count(*) = 0 then 'none'
              when bool_and(status = 'locked') then 'locked'
              when bool_and(status in ('checked', 'locked')) then 'checked'
              else 'draft' end
    into v
  from public.order_boms where order_id = p_order and is_current;
  update public.orders set bom_status = v where id = p_order and bom_status is distinct from v;
  return v;
end;
$$;

-- Draft BOMs for every product line of an order that has none yet (run at release)
create or replace function public.os_bom_draft_order(p_order uuid)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.orders;
  l record;
  v_id uuid;
  n int := 0;
  n_nosheet int := 0;
begin
  select * into o from public.orders where id = p_order;
  for l in select ol.* from public.order_lines ol where ol.order_id = p_order and ol.line_kind = 'product'
           and not exists (select 1 from public.order_boms b where b.order_line_id = ol.id) order by ol.sort loop
    insert into public.order_boms (order_id, order_line_id) values (p_order, l.id) returning id into v_id;
    perform public.os_bom_fill(v_id);
    n := n + 1;
    if (select source_sheet_id is null and not exists (select 1 from public.order_bom_lines x where x.bom_id = v_id)
        from public.order_boms where id = v_id) then
      n_nosheet := n_nosheet + 1;
    end if;
  end loop;
  if n > 0 then
    perform public.os_order_bom_refresh(p_order);
    perform public.os_order_event(p_order, 'bom_drafted', n || ' BOM' || case when n = 1 then '' else 's' end || ' drafted'
      || case when n_nosheet > 0 then ', ' || n_nosheet || ' without a cost sheet' else '' end);
    if n_nosheet > 0 then
      perform public.os_notify('bom.no_sheet', 'No cost sheet · ' || coalesce(o.number, 'order'),
        n_nosheet || ' line(s) need their materials added by hand', '/production/orders/' || p_order, null, 'order', p_order);
    end if;
  end if;
  return n;
end;
$$;

-- Kickoff (Phase 2a) now drafts BOMs too; prototypes skip design and customer tasks
create or replace function public.os_kickoff_start(p_order uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job uuid;
  v_kind text;
begin
  select order_kind into v_kind from public.orders where id = p_order;
  if v_kind = 'customer' then
    v_job := public.os_design_start(p_order);
  else
    update public.orders set design_status = 'not_needed' where id = p_order;
  end if;
  update public.orders set status = case when v_job is null then 'in_production' else 'in_design' end
  where id = p_order and status = 'released';
  perform public.os_bom_draft_order(p_order);
  perform public.os_kickoff_tasks(p_order, 'release');
end;
$$;

revoke all on function public.os_bom_wastage(uuid, numeric), public.os_route_template_for(uuid, uuid),
  public.os_bom_fill(uuid), public.os_order_bom_refresh(uuid), public.os_bom_draft_order(uuid)
  from public, anon, authenticated;
grant execute on function public.os_bom_wastage(uuid, numeric), public.os_route_template_for(uuid, uuid),
  public.os_bom_fill(uuid), public.os_order_bom_refresh(uuid), public.os_bom_draft_order(uuid) to service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Working on BOMs
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_bom_require_edit(p_bom uuid)
returns public.order_boms
language plpgsql
security definer
set search_path = public
as $$
declare
  b public.order_boms;
begin
  if not public.os_bom_editor() then
    raise exception 'Only the Production Engineer or Factory Manager can change BOMs' using errcode = '42501';
  end if;
  select * into b from public.order_boms where id = p_bom for update;
  if not found then raise exception 'BOM not found'; end if;
  if not b.is_current then raise exception 'This is an old version of the BOM'; end if;
  if b.status = 'locked' then
    raise exception 'This BOM is locked. Changes go through a change request on the order.';
  end if;
  if exists (select 1 from public.orders o where o.id = b.order_id and o.status = 'cancelled') then
    raise exception 'The order is cancelled';
  end if;
  return b;
end;
$$;

-- Save lines and steps (replaces both); a checked BOM goes back to draft
create or replace function public.os_bom_save(p_bom uuid, p jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  b public.order_boms;
  x jsonb;
  i int := 0;
  v_w numeric;
begin
  b := public.os_bom_require_edit(p_bom);
  if p ? 'lines' then
    delete from public.order_bom_lines where bom_id = p_bom;
    for x in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
      i := i + 1;
      if (x->>'kind') not in ('material', 'bought', 'shade') then raise exception 'Unknown line kind'; end if;
      if x->>'kind' = 'material' and nullif(x->>'material_id', '') is null then raise exception 'Pick the material on line %', i; end if;
      if x->>'kind' <> 'material' and nullif(btrim(x->>'description'), '') is null and nullif(x->>'finish_option_id', '') is null then
        raise exception 'Describe line %', i;
      end if;
      v_w := case when x->>'kind' = 'material'
                  then public.os_bom_wastage((x->>'material_id')::uuid, nullif(x->>'wastage_pct', '')::numeric) end;
      insert into public.order_bom_lines (bom_id, sort, kind, material_id, head_code, description, finish_option_id, slot_key,
        material_set_id, set_label, set_qty, qty_per_unit, wastage_pct, total_qty, unit, note)
      values (p_bom, i * 10, x->>'kind', nullif(x->>'material_id', '')::uuid, nullif(x->>'head_code', ''),
        coalesce(nullif(btrim(x->>'description'), ''),
                 (select name from public.cost_materials where id = nullif(x->>'material_id', '')::uuid)),
        nullif(x->>'finish_option_id', '')::uuid, nullif(x->>'slot_key', ''), nullif(x->>'material_set_id', '')::uuid,
        nullif(x->>'set_label', ''), coalesce(nullif(x->>'set_qty', '')::numeric, 1),
        nullif(x->>'qty_per_unit', '')::numeric, v_w,
        case when nullif(x->>'qty_per_unit', '') is not null
             then round((x->>'qty_per_unit')::numeric * (1 + coalesce(v_w, 0) / 100) * coalesce(nullif(x->>'set_qty', '')::numeric, 1), 3)
             else nullif(x->>'total_qty', '')::numeric end,
        coalesce(nullif(x->>'unit', ''), (select unit from public.cost_materials where id = nullif(x->>'material_id', '')::uuid)),
        nullif(btrim(x->>'note'), ''));
    end loop;
  end if;
  if p ? 'steps' then
    delete from public.order_route_steps where bom_id = p_bom;
    i := 0;
    for x in select * from jsonb_array_elements(coalesce(p->'steps', '[]')) loop
      i := i + 1;
      insert into public.order_route_steps (bom_id, seq, work_centre_id, mode, plant_id, planned_days, note)
      select p_bom, i, w.id, coalesce(nullif(x->>'mode', ''), w.default_mode),
             coalesce(nullif(x->>'plant_id', '')::uuid, w.plant_id), coalesce(nullif(x->>'planned_days', '')::numeric, 1),
             nullif(btrim(x->>'note'), '')
      from public.work_centres w where w.id = (x->>'work_centre_id')::uuid;
      if not found then raise exception 'Unknown work centre on step %', i; end if;
    end loop;
  end if;
  update public.order_boms set note = case when p ? 'note' then nullif(btrim(p->>'note'), '') else note end,
         issues = case when p ? 'issues' then array(select jsonb_array_elements_text(p->'issues')) else issues end,
         status = 'draft', checked_by = null, checked_at = null
  where id = p_bom;
  perform public.os_order_bom_refresh(b.order_id);
end;
$$;

-- Throw the draft away and rebuild it from the sheet and material sets
create or replace function public.os_bom_redraft(p_bom uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  b public.order_boms;
begin
  b := public.os_bom_require_edit(p_bom);
  perform public.os_bom_fill(p_bom);
  perform public.os_order_bom_refresh(b.order_id);
end;
$$;

create or replace function public.os_bom_check(p_bom uuid, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  b public.order_boms;
  o public.orders;
  v text;
begin
  b := public.os_bom_require_edit(p_bom);
  if not exists (select 1 from public.order_bom_lines where bom_id = p_bom and kind in ('material', 'bought')) then
    raise exception 'Add the materials before checking';
  end if;
  if not exists (select 1 from public.order_route_steps where bom_id = p_bom) then
    raise exception 'Add the route steps before checking';
  end if;
  if exists (select 1 from public.order_bom_lines where bom_id = p_bom and kind = 'material' and coalesce(total_qty, 0) <= 0) then
    raise exception 'Every material line needs a quantity';
  end if;
  update public.order_boms set status = 'checked', checked_by = auth.uid(), checked_at = now(),
         note = coalesce(nullif(btrim(p_note), ''), note)
  where id = p_bom;
  v := public.os_order_bom_refresh(b.order_id);
  select * into o from public.orders where id = b.order_id;
  perform public.os_order_event(b.order_id, 'bom_checked',
    'BOM checked: ' || coalesce((select nullif(btrim(description), '') from public.order_lines where id = b.order_line_id), 'line'));
  if v = 'checked' then
    -- every line is checked: close the kickoff task
    update public.order_tasks set status = 'done', done_by = auth.uid(), done_at = now(), note = 'All BOMs checked'
    where order_id = b.order_id and status = 'open' and title = 'Check BOM and route';
  end if;
end;
$$;

-- Lock an order's BOMs without a design freeze (orders with only standard lines, and prototypes)
create or replace function public.os_bom_lock_order(p_order uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.orders;
begin
  if not public.os_bom_editor() then
    raise exception 'Only the Production Engineer or Factory Manager can lock BOMs' using errcode = '42501';
  end if;
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if o.design_status <> 'not_needed' then
    raise exception 'This order has a design job: its BOMs lock when the Design Lead freezes the design';
  end if;
  if not exists (select 1 from public.order_boms where order_id = p_order and is_current) then
    raise exception 'This order has no BOMs';
  end if;
  if exists (select 1 from public.order_boms where order_id = p_order and is_current and status = 'draft') then
    raise exception 'Check every BOM first';
  end if;
  perform public.os_bom_lock_internal(p_order);
end;
$$;

create or replace function public.os_bom_lock_internal(p_order uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.orders;
  n int;
begin
  update public.order_boms set status = 'locked', locked_by = auth.uid(), locked_at = now()
  where order_id = p_order and is_current and status = 'checked';
  get diagnostics n = row_count;
  perform public.os_order_bom_refresh(p_order);
  if n > 0 then
    select * into o from public.orders where id = p_order;
    perform public.os_order_event(p_order, 'bom_locked', n || ' BOM' || case when n = 1 then '' else 's' end || ' locked');
    perform public.os_notify('bom.locked', 'BOMs locked · ' || coalesce(o.number, 'order'),
      'Materials and routes are final; purchase and production can plan', '/production/orders/' || p_order,
      null, 'order', p_order);
  end if;
end;
$$;

-- A new draft version, copied from the current one (after an approved change)
create or replace function public.os_bom_reopen_internal(p_bom uuid, p_reason text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  b public.order_boms;
  v_new uuid;
begin
  select * into b from public.order_boms where id = p_bom for update;
  if not b.is_current or b.status = 'draft' then return b.id; end if;
  update public.order_boms set is_current = false, status = 'superseded' where id = p_bom;
  insert into public.order_boms (order_id, order_line_id, version, source_sheet_id, route_template_id, issues, note,
                                 reopened_reason)
  values (b.order_id, b.order_line_id, b.version + 1, b.source_sheet_id, b.route_template_id,
          array[('Reopened: ' || left(coalesce(p_reason, ''), 140))], b.note, p_reason)
  returning id into v_new;
  insert into public.order_bom_lines (bom_id, sort, kind, material_id, head_code, description, finish_option_id, slot_key,
    material_set_id, set_label, set_qty, qty_per_unit, wastage_pct, total_qty, unit, note)
  select v_new, sort, kind, material_id, head_code, description, finish_option_id, slot_key, material_set_id, set_label,
         set_qty, qty_per_unit, wastage_pct, total_qty, unit, note
  from public.order_bom_lines where bom_id = p_bom;
  insert into public.order_route_steps (bom_id, seq, work_centre_id, mode, plant_id, planned_days, note)
  select v_new, seq, work_centre_id, mode, plant_id, planned_days, note from public.order_route_steps where bom_id = p_bom;
  return v_new;
end;
$$;

-- The GM, MD or Factory Manager can reopen a locked BOM directly (with a reason); otherwise it is a change request
create or replace function public.os_bom_reopen(p_bom uuid, p_reason text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  b public.order_boms;
  v uuid;
begin
  if not (public.os_is_top_exec() or public.os_my_role_code() = 'factory_manager') then
    raise exception 'Only the Factory Manager, GM or MD can reopen a locked BOM' using errcode = '42501';
  end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'Say why the BOM is reopened'; end if;
  select * into b from public.order_boms where id = p_bom;
  if not found or not b.is_current then raise exception 'BOM not found'; end if;
  v := public.os_bom_reopen_internal(p_bom, btrim(p_reason));
  perform public.os_order_bom_refresh(b.order_id);
  perform public.os_order_event(b.order_id, 'bom_reopened', 'BOM reopened: ' || btrim(p_reason));
  perform public.os_notify('bom.reopened', 'BOM reopened · ' || coalesce((select number from public.orders where id = b.order_id), 'order'),
    btrim(p_reason), '/production/boms/' || v, null, 'order', b.order_id);
  return v;
end;
$$;

-- Design freeze (Phase 2a) now needs every BOM checked, and locks them
create or replace function public.os_design_freeze_missing(p_job uuid)
returns text[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(msg order by msg), '{}') from (
    select coalesce(nullif(btrim(ol.description), ''), 'Line') || ': customer drawing not approved' as msg
    from public.design_job_lines jl join public.order_lines ol on ol.id = jl.order_line_id
    where jl.job_id = p_job and jl.needs_customer_drawing
      and not exists (select 1 from public.design_outputs d where d.job_id = p_job and d.order_line_id = jl.order_line_id
                      and d.kind in ('customer_drawing', 'render') and d.status = 'approved')
    union all
    select coalesce(nullif(btrim(ol.description), ''), 'Line') || ': technical drawing not approved'
    from public.design_job_lines jl join public.order_lines ol on ol.id = jl.order_line_id
    where jl.job_id = p_job and jl.needs_technical_drawing
      and not exists (select 1 from public.design_outputs d where d.job_id = p_job and d.order_line_id = jl.order_line_id
                      and d.kind = 'technical_drawing' and d.status = 'approved')
    union all
    select 'Change request waiting for Operations: ' || left(cr.description, 60)
    from public.order_change_requests cr join public.design_jobs j on j.order_id = cr.order_id
    where j.id = p_job and cr.status = 'open'
    union all
    select coalesce(nullif(btrim(ol.description), ''), 'Line') || ': BOM not checked by the Production Engineer'
    from public.design_jobs j
    join public.order_lines ol on ol.order_id = j.order_id and ol.line_kind = 'product'
    left join public.order_boms b on b.order_line_id = ol.id and b.is_current
    where j.id = p_job and coalesce(b.status, 'draft') = 'draft'
  ) s;
$$;

create or replace function public.os_design_frozen_lock_bom()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.status = 'frozen' and old.status is distinct from 'frozen' then
    perform public.os_bom_lock_internal(new.order_id);
  end if;
  return null;
end;
$$;
drop trigger if exists os_frozen_lock_bom on public.design_jobs;
create trigger os_frozen_lock_bom after update of status on public.design_jobs
  for each row execute function public.os_design_frozen_lock_bom();

-- An approved change reopens the affected BOMs (the line, or every line when the change is for the whole order)
create or replace function public.os_change_reopen_bom()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  b record;
  v uuid;
  n int := 0;
begin
  if new.status = 'approved' and old.status = 'open' then
    for b in select * from public.order_boms where order_id = new.order_id and is_current and status in ('checked', 'locked')
             and (new.order_line_id is null or order_line_id = new.order_line_id) loop
      v := public.os_bom_reopen_internal(b.id, 'Change: ' || left(new.description, 120));
      n := n + 1;
    end loop;
    if n > 0 then
      perform public.os_order_bom_refresh(new.order_id);
      perform public.os_order_event(new.order_id, 'bom_reopened', n || ' BOM(s) reopened for an approved change');
      perform public.os_notify('bom.reopened', 'BOM reopened · ' || coalesce((select number from public.orders where id = new.order_id), 'order'),
        left(new.description, 140), '/production/orders/' || new.order_id, null, 'order', new.order_id);
    end if;
  end if;
  return null;
end;
$$;
drop trigger if exists os_change_reopen_bom on public.order_change_requests;
create trigger os_change_reopen_bom after update of status on public.order_change_requests
  for each row execute function public.os_change_reopen_bom();

revoke all on function public.os_bom_require_edit(uuid), public.os_bom_lock_internal(uuid),
  public.os_bom_reopen_internal(uuid, text), public.os_design_frozen_lock_bom(), public.os_change_reopen_bom()
  from public, anon, authenticated;
grant execute on function public.os_bom_require_edit(uuid), public.os_bom_lock_internal(uuid),
  public.os_bom_reopen_internal(uuid, text) to service_role;
revoke all on function public.os_bom_save(uuid, jsonb), public.os_bom_redraft(uuid), public.os_bom_check(uuid, text),
  public.os_bom_lock_order(uuid), public.os_bom_reopen(uuid, text) from public, anon;
grant execute on function public.os_bom_save(uuid, jsonb), public.os_bom_redraft(uuid), public.os_bom_check(uuid, text),
  public.os_bom_lock_order(uuid), public.os_bom_reopen(uuid, text) to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Work centres and route templates
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_work_centre_save(p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_bom_editor() then raise exception 'Only production planning can edit work centres' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Name the work centre'; end if;
  if v_id is null then
    insert into public.work_centres (code, name, plant_id, process, default_mode, sort, notes)
    values (lower(regexp_replace(coalesce(nullif(p->>'code', ''), p->>'name'), '[^A-Za-z]+', '_', 'g')),
            btrim(p->>'name'), nullif(p->>'plant_id', '')::uuid, nullif(btrim(p->>'process'), ''),
            coalesce(nullif(p->>'default_mode', ''), 'in_house'), coalesce(nullif(p->>'sort', '')::int, 100),
            nullif(btrim(p->>'notes'), ''))
    returning id into v_id;
  else
    update public.work_centres set name = btrim(p->>'name'), plant_id = nullif(p->>'plant_id', '')::uuid,
           process = nullif(btrim(p->>'process'), ''), default_mode = coalesce(nullif(p->>'default_mode', ''), default_mode),
           sort = coalesce(nullif(p->>'sort', '')::int, sort), notes = nullif(btrim(p->>'notes'), ''),
           is_active = coalesce((p->>'is_active')::boolean, is_active)
    where id = v_id;
    if not found then raise exception 'Work centre not found'; end if;
  end if;
  return v_id;
end;
$$;

create or replace function public.os_route_template_save(p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
  x jsonb;
begin
  if not public.os_bom_editor() then raise exception 'Only production planning can edit route templates' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Name the template'; end if;
  if v_id is null then
    insert into public.route_templates (name) values (btrim(p->>'name')) returning id into v_id;
  end if;
  update public.route_templates set name = btrim(p->>'name'),
         category_id = nullif(p->>'category_id', '')::uuid, brand_id = nullif(p->>'brand_id', '')::uuid,
         keywords = coalesce(array(select lower(btrim(k)) from jsonb_array_elements_text(coalesce(p->'keywords', '[]')) k
                                   where btrim(k) <> ''), '{}'),
         product_type = nullif(p->>'product_type', ''), is_default = coalesce((p->>'is_default')::boolean, false),
         priority = coalesce(nullif(p->>'priority', '')::int, 100), is_active = coalesce((p->>'is_active')::boolean, true),
         notes = nullif(btrim(p->>'notes'), '')
  where id = v_id;
  if not found then raise exception 'Template not found'; end if;
  if p ? 'steps' then
    delete from public.route_template_steps where template_id = v_id;
    for x in select * from jsonb_array_elements(coalesce(p->'steps', '[]')) loop
      insert into public.route_template_steps (template_id, work_centre_id, mode, std_days, note)
      values (v_id, (x->>'work_centre_id')::uuid, nullif(x->>'mode', ''), coalesce(nullif(x->>'std_days', '')::numeric, 1),
              nullif(btrim(x->>'note'), ''))
      on conflict (template_id, work_centre_id) do nothing;
    end loop;
  end if;
  return v_id;
end;
$$;

revoke all on function public.os_work_centre_save(jsonb), public.os_route_template_save(jsonb) from public, anon;
grant execute on function public.os_work_centre_save(jsonb), public.os_route_template_save(jsonb) to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. New product development
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_npd_event(p_idea uuid, p_kind text, p_body text default null)
returns void
language sql
security definer
set search_path = public
as $$
  insert into public.npd_events (idea_id, kind, body, created_by) values (p_idea, p_kind, p_body, auth.uid());
$$;

create or replace function public.os_npd_submit(p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
begin
  if public.os_my_role_code() is null and not public.is_super_admin(auth.uid()) then
    raise exception 'Only staff can submit ideas' using errcode = '42501';
  end if;
  if nullif(btrim(p->>'title'), '') is null then raise exception 'Give the idea a name'; end if;
  insert into public.npd_ideas (number, title, description, brand_id, category_id, target_mrp, expected_per_month, proposed_by)
  values (public.next_document_number('npd_idea'), btrim(p->>'title'), nullif(btrim(p->>'description'), ''),
          nullif(p->>'brand_id', '')::uuid, nullif(p->>'category_id', '')::uuid, nullif(p->>'target_mrp', '')::numeric,
          nullif(p->>'expected_per_month', '')::int, auth.uid())
  returning id into v_id;
  perform public.os_npd_event(v_id, 'submitted', btrim(p->>'title'));
  perform public.os_notify('npd.submitted', 'New product idea · ' || btrim(p->>'title'),
    left(coalesce(nullif(btrim(p->>'description'), ''), ''), 140), '/design/npd/' || v_id, null, 'npd_idea', v_id);
  return v_id;
end;
$$;

-- Edit details: the proposer while it waits; the lead (or owner) until it is published
create or replace function public.os_npd_update(p_idea uuid, p jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  i public.npd_ideas;
begin
  select * into i from public.npd_ideas where id = p_idea for update;
  if not found then raise exception 'Idea not found'; end if;
  if not ((i.status = 'submitted' and i.proposed_by = auth.uid())
          or (i.status in ('submitted', 'in_development') and (public.os_npd_lead() or i.owner_id = auth.uid()))) then
    raise exception 'You cannot edit this idea now' using errcode = '42501';
  end if;
  if p ? 'title' and nullif(btrim(p->>'title'), '') is null then raise exception 'Give the idea a name'; end if;
  update public.npd_ideas set
    title = case when p ? 'title' then btrim(p->>'title') else title end,
    description = case when p ? 'description' then nullif(btrim(p->>'description'), '') else description end,
    brand_id = case when p ? 'brand_id' then nullif(p->>'brand_id', '')::uuid else brand_id end,
    category_id = case when p ? 'category_id' then nullif(p->>'category_id', '')::uuid else category_id end,
    target_mrp = case when p ? 'target_mrp' then nullif(p->>'target_mrp', '')::numeric else target_mrp end,
    expected_per_month = case when p ? 'expected_per_month' then nullif(p->>'expected_per_month', '')::int else expected_per_month end,
    packing_notes = case when p ? 'packing_notes' then nullif(btrim(p->>'packing_notes'), '') else packing_notes end,
    qc_notes = case when p ? 'qc_notes' then nullif(btrim(p->>'qc_notes'), '') else qc_notes end,
    owner_id = case when p ? 'owner_id' and public.os_npd_lead() then nullif(p->>'owner_id', '')::uuid else owner_id end
  where id = p_idea;
end;
$$;

create or replace function public.os_npd_comment(p_idea uuid, p_body text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_npd_visible(p_idea) then raise exception 'You cannot see this idea' using errcode = '42501'; end if;
  if nullif(btrim(p_body), '') is null then raise exception 'Write the comment'; end if;
  perform public.os_npd_event(p_idea, 'comment', btrim(p_body));
end;
$$;

create or replace function public.os_npd_shortlist(p_idea uuid, p_approve boolean, p_note text default null,
                                                   p_owner uuid default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  i public.npd_ideas;
begin
  if not public.os_npd_lead() then raise exception 'Only the Design Lead shortlists ideas' using errcode = '42501'; end if;
  select * into i from public.npd_ideas where id = p_idea for update;
  if not found then raise exception 'Idea not found'; end if;
  if i.status <> 'submitted' then raise exception 'This idea is already decided'; end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Say why the idea is not taken up'; end if;
  update public.npd_ideas set status = case when p_approve then 'in_development' else 'rejected' end,
         stage = 'concept', shortlisted_at = case when p_approve then now() end,
         owner_id = case when p_approve then coalesce(p_owner, auth.uid()) end,
         decision_note = nullif(btrim(p_note), '')
  where id = p_idea;
  perform public.os_npd_event(p_idea, case when p_approve then 'shortlisted' else 'rejected' end, nullif(btrim(p_note), ''));
  perform public.os_notify('npd.decided',
    case when p_approve then 'Idea shortlisted · ' else 'Idea not taken up · ' end || i.title,
    nullif(btrim(p_note), ''), '/ideas/' || p_idea, i.proposed_by, 'npd_idea', p_idea);
end;
$$;

-- What is still missing to leave the current stage
create or replace function public.os_npd_gate(p_idea uuid)
returns text[]
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  i public.npd_ideas;
  m text[] := '{}';
  r text;
begin
  select * into i from public.npd_ideas where id = p_idea;
  if not found then return array['Idea not found']; end if;
  if i.stage = 'concept' then
    if nullif(btrim(i.description), '') is null then m := m || 'Write the brief'::text; end if;
    if not exists (select 1 from public.attachments a where a.entity_type = 'npd_idea' and a.entity_id = p_idea) then
      m := m || 'Add at least one photo, sketch or reference'::text;
    end if;
  elsif i.stage = 'drawing' then
    if i.drawing_attachment_id is null then m := m || 'Mark the approved technical drawing'::text; end if;
  elsif i.stage = 'prototype' then
    if i.prototype_order_id is null then m := m || 'Create the prototype order'::text;
    elsif coalesce((select bom_status from public.orders where id = i.prototype_order_id), 'none') <> 'locked' then
      m := m || 'Lock the prototype''s BOM and route'::text;
    end if;
  elsif i.stage = 'costing' then
    if i.cost_sheet_id is null then m := m || 'Link the cost sheet'::text;
    elsif coalesce((select status from public.cost_sheets where id = i.cost_sheet_id), '') <> 'approved' then
      m := m || 'The cost sheet is not approved yet'::text;
    end if;
  elsif i.stage = 'signoff' then
    foreach r in array public.os_setting_list('npd.signoff_roles') || array['md'] loop
      if not coalesce((select s.approved from public.npd_signoffs s where s.idea_id = p_idea and s.round = i.signoff_round
                       and s.role_code = r order by s.signed_at desc limit 1), false) then
        m := m || ('Sign-off: ' || coalesce((select name from public.role_templates where code = r), r));
      end if;
    end loop;
  elsif i.stage = 'publish' then
    m := m || 'Publish to the catalogue'::text;
  end if;
  return m;
end;
$$;

create or replace function public.os_npd_require_lead(p_idea uuid)
returns public.npd_ideas
language plpgsql
security definer
set search_path = public
as $$
declare
  i public.npd_ideas;
begin
  select * into i from public.npd_ideas where id = p_idea for update;
  if not found then raise exception 'Idea not found'; end if;
  if not (public.os_npd_lead() or (i.owner_id = auth.uid() and coalesce(public.os_has_permission('design', 'edit'), false))) then
    raise exception 'Only the Design Lead or the idea''s owner can do this' using errcode = '42501';
  end if;
  if i.status <> 'in_development' then raise exception 'This idea is not in development'; end if;
  return i;
end;
$$;

create or replace function public.os_npd_advance(p_idea uuid, p_note text default null)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  i public.npd_ideas;
  m text[];
  v_next text;
  r text;
begin
  i := public.os_npd_require_lead(p_idea);
  if i.stage = 'publish' then raise exception 'Publish it from the publish form'; end if;
  m := public.os_npd_gate(p_idea);
  if cardinality(m) > 0 then raise exception 'Not ready: %', array_to_string(m, '; '); end if;
  v_next := case i.stage when 'concept' then 'drawing' when 'drawing' then 'prototype' when 'prototype' then 'costing'
                         when 'costing' then 'signoff' when 'signoff' then 'publish' end;
  update public.npd_ideas set stage = v_next where id = p_idea;
  perform public.os_npd_event(p_idea, 'stage', 'Moved to ' || v_next || coalesce(': ' || nullif(btrim(p_note), ''), ''));
  perform public.os_notify('npd.stage', i.title || ' · ' || v_next, nullif(btrim(p_note), ''), '/ideas/' || p_idea,
    i.proposed_by, 'npd_idea', p_idea);
  if v_next = 'signoff' then
    foreach r in array public.os_setting_list('npd.signoff_roles') loop
      perform public.os_notify('npd.signoff_needed', 'Sign off · ' || i.title, 'New product waiting for your sign-off',
        '/design/npd/' || p_idea, public.os_pick_person(array[r]), 'npd_idea', p_idea);
    end loop;
  end if;
  return v_next;
end;
$$;

-- Send it back to an earlier stage (e.g. the prototype failed)
create or replace function public.os_npd_back(p_idea uuid, p_stage text, p_note text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  i public.npd_ideas;
  stages text[] := array['concept', 'drawing', 'prototype', 'costing', 'signoff', 'publish'];
begin
  i := public.os_npd_require_lead(p_idea);
  if nullif(btrim(p_note), '') is null then raise exception 'Say why it goes back'; end if;
  if array_position(stages, p_stage) is null or array_position(stages, p_stage) >= array_position(stages, i.stage) then
    raise exception 'Pick an earlier stage';
  end if;
  update public.npd_ideas set stage = p_stage,
         signoff_round = case when i.stage in ('signoff', 'publish') then signoff_round + 1 else signoff_round end
  where id = p_idea;
  perform public.os_npd_event(p_idea, 'back', 'Back to ' || p_stage || ': ' || btrim(p_note));
end;
$$;

create or replace function public.os_npd_set_drawing(p_idea uuid, p_attachment uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  i public.npd_ideas;
begin
  i := public.os_npd_require_lead(p_idea);
  if not public.os_npd_lead() then raise exception 'Only the Design Lead approves the technical drawing' using errcode = '42501'; end if;
  if p_attachment is not null and not exists (select 1 from public.attachments where id = p_attachment
                                              and entity_type = 'npd_idea' and entity_id = p_idea) then
    raise exception 'That file is not on this idea';
  end if;
  update public.npd_ideas set drawing_attachment_id = p_attachment where id = p_idea;
  perform public.os_npd_event(p_idea, 'drawing', case when p_attachment is null then 'Drawing approval removed'
    else 'Technical drawing approved: ' || coalesce((select filename from public.attachments where id = p_attachment), 'file') end);
end;
$$;

-- The prototype is a real order (kind prototype): one line, released at once, BOM and route drafted like any order
create or replace function public.os_npd_prototype_create(p_idea uuid, p_qty numeric default 1, p_note text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  i public.npd_ideas;
  v_order uuid;
begin
  i := public.os_npd_require_lead(p_idea);
  if i.stage <> 'prototype' then raise exception 'The idea is not at the prototype stage'; end if;
  if i.prototype_order_id is not null
     and exists (select 1 from public.orders where id = i.prototype_order_id and status <> 'cancelled') then
    raise exception 'This idea already has a prototype order';
  end if;
  insert into public.orders (number, order_kind, brand_id, status, amount_total, advance_pct, advance_due, site_notes,
                             released_at, released_by, release_checks, created_by)
  values (public.next_document_number('prototype'), 'prototype', i.brand_id, 'released', 0, 0, 0,
          coalesce(nullif(btrim(p_note), ''), 'Prototype for ' || i.number), now(), auth.uid(),
          jsonb_build_object('all_ok', true, 'not_applicable', 'prototype'), auth.uid())
  returning id into v_order;
  insert into public.order_lines (order_id, sort, line_kind, brand_id, description, qty, unit_mrp, amount, customisation_note)
  values (v_order, 10, 'product', i.brand_id, i.title, greatest(coalesce(p_qty, 1), 1), 0, 0,
          'Prototype ' || i.number);
  update public.npd_ideas set prototype_order_id = v_order where id = p_idea;
  perform public.os_order_event(v_order, 'released', 'Prototype order for ' || i.number || ' · ' || i.title);
  perform public.os_kickoff_start(v_order);
  perform public.os_npd_event(p_idea, 'prototype', 'Prototype order ' || (select number from public.orders where id = v_order));
  return v_order;
end;
$$;

create or replace function public.os_npd_link_sheet(p_idea uuid, p_sheet uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  i public.npd_ideas;
begin
  select * into i from public.npd_ideas where id = p_idea for update;
  if not found then raise exception 'Idea not found'; end if;
  if not (public.os_npd_lead() or public.os_costing_editor()) then
    raise exception 'Only the Design Lead or Costing can link the cost sheet' using errcode = '42501';
  end if;
  if i.status <> 'in_development' then raise exception 'This idea is not in development'; end if;
  if p_sheet is not null and not exists (select 1 from public.cost_sheets where id = p_sheet and kind = 'standard') then
    raise exception 'Pick a standard cost sheet';
  end if;
  update public.npd_ideas set cost_sheet_id = p_sheet where id = p_idea;
  perform public.os_npd_event(p_idea, 'sheet', case when p_sheet is null then 'Cost sheet unlinked'
    else 'Cost sheet: ' || (select name from public.cost_sheets where id = p_sheet) end);
end;
$$;

create or replace function public.os_npd_signoff(p_idea uuid, p_approve boolean, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  i public.npd_ideas;
  v_role text := public.os_npd_signer_role();
  r text;
begin
  if v_role is null then raise exception 'Only the Factory Manager, Production Engineer and MD sign off new products'
    using errcode = '42501'; end if;
  select * into i from public.npd_ideas where id = p_idea for update;
  if not found then raise exception 'Idea not found'; end if;
  if i.status <> 'in_development' or i.stage <> 'signoff' then raise exception 'This idea is not waiting for sign-off'; end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Say what needs to change'; end if;
  if v_role = 'md' then
    foreach r in array public.os_setting_list('npd.signoff_roles') loop
      if not coalesce((select s.approved from public.npd_signoffs s where s.idea_id = p_idea and s.round = i.signoff_round
                       and s.role_code = r order by s.signed_at desc limit 1), false) then
        raise exception 'The MD signs after the Factory Manager and Production Engineer';
      end if;
    end loop;
  end if;
  insert into public.npd_signoffs (idea_id, role_code, approved, note, signed_by, round)
  values (p_idea, v_role, p_approve, nullif(btrim(p_note), ''), auth.uid(), i.signoff_round);
  perform public.os_npd_event(p_idea, 'signoff',
    coalesce((select name from public.role_templates where code = v_role), v_role)
    || case when p_approve then ' signed off' else ' asked for changes' end || coalesce(': ' || nullif(btrim(p_note), ''), ''));
  if v_role <> 'md' and p_approve and not exists (
      select 1 from unnest(public.os_setting_list('npd.signoff_roles')) r2
      where not coalesce((select s.approved from public.npd_signoffs s where s.idea_id = p_idea and s.round = i.signoff_round
                          and s.role_code = r2 order by s.signed_at desc limit 1), false)) then
    perform public.os_notify('npd.signoff_needed', 'Sign off · ' || i.title, 'Factory and engineering have signed off',
      '/design/npd/' || p_idea, public.os_pick_person(array['md']), 'npd_idea', p_idea);
  end if;
  perform public.os_notify('npd.stage', i.title || ' · sign-off', coalesce(nullif(btrim(p_note), ''),
    case when p_approve then 'Signed off' else 'Changes asked' end), '/design/npd/' || p_idea, i.owner_id, 'npd_idea', p_idea);
end;
$$;

-- A product code like MS-REVA-SWING (unique)
create or replace function public.os_product_code_suggest(p_brand uuid, p_name text)
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_base text;
  v text;
  n int := 1;
begin
  v_base := coalesce((select code from public.brands where id = p_brand), 'MS') || '-'
            || left(trim(both '-' from regexp_replace(upper(coalesce(p_name, 'ITEM')), '[^A-Z0-9]+', '-', 'g')), 30);
  v := v_base;
  while exists (select 1 from public.products where code = v) loop
    n := n + 1;
    v := v_base || '-' || n;
  end loop;
  return v;
end;
$$;

create or replace function public.os_npd_publish(p_idea uuid, p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  i public.npd_ideas;
  s public.cost_sheets;
  v_product uuid;
  v_name text;
  v_mrp numeric;
  v_code text;
begin
  i := public.os_npd_require_lead(p_idea);
  if not public.os_npd_lead() then raise exception 'Only the Design Lead publishes new products' using errcode = '42501'; end if;
  if i.stage <> 'publish' then raise exception 'The idea has not passed sign-off'; end if;
  select * into s from public.cost_sheets where id = i.cost_sheet_id;
  v_name := coalesce(nullif(btrim(p->>'name'), ''), i.title);
  v_mrp := coalesce(nullif(p->>'mrp', '')::numeric, s.approved_mrp, nullif(s.suggested_mrp, 0));
  if v_mrp is null or v_mrp <= 0 then raise exception 'Set the MRP'; end if;
  v_code := coalesce(nullif(upper(btrim(p->>'code')), ''), public.os_product_code_suggest(coalesce(nullif(p->>'brand_id', '')::uuid, i.brand_id), v_name));
  if exists (select 1 from public.products where code = v_code) then raise exception 'Code % is already used', v_code; end if;
  insert into public.products (code, name, description, brand_id, series_id, collection_id, category_id, product_type, mrp,
                               dims, image_path, is_catalogue, source)
  values (v_code, v_name, coalesce(nullif(btrim(p->>'description'), ''), i.description),
          coalesce(nullif(p->>'brand_id', '')::uuid, i.brand_id, s.brand_id), nullif(p->>'series_id', '')::uuid,
          nullif(p->>'collection_id', '')::uuid, coalesce(nullif(p->>'category_id', '')::uuid, i.category_id, s.category_id),
          'made', v_mrp, coalesce(s.dims, '{}'), coalesce(nullif(p->>'image_path', ''), s.image_path), true, 'manual')
  returning id into v_product;
  insert into public.product_material_slots (product_id, slot_key)
  select v_product, k from jsonb_array_elements_text(coalesce(p->'slots', '[]')) k
  where exists (select 1 from public.material_slots ms where ms.key = k)
  on conflict do nothing;
  update public.cost_sheets set product_id = v_product where id = i.cost_sheet_id and product_id is null;
  update public.npd_ideas set status = 'published', product_id = v_product, published_at = now() where id = p_idea;
  perform public.os_npd_event(p_idea, 'published', v_code || ' · ' || v_name || ' at MRP ' || v_mrp);
  perform public.os_notify('npd.published', 'New product · ' || v_name, v_code || ' is in the catalogue',
    '/ideas/' || p_idea, i.proposed_by, 'npd_idea', p_idea);
  return v_product;
end;
$$;

create or replace function public.os_npd_drop(p_idea uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  i public.npd_ideas;
begin
  i := public.os_npd_require_lead(p_idea);
  if nullif(btrim(p_reason), '') is null then raise exception 'Say why the idea is dropped'; end if;
  update public.npd_ideas set status = 'dropped', decision_note = btrim(p_reason) where id = p_idea;
  perform public.os_npd_event(p_idea, 'dropped', btrim(p_reason));
  perform public.os_notify('npd.decided', 'Idea dropped · ' || i.title, btrim(p_reason), '/ideas/' || p_idea,
    i.proposed_by, 'npd_idea', p_idea);
end;
$$;

revoke all on function public.os_npd_event(uuid, text, text), public.os_npd_require_lead(uuid) from public, anon, authenticated;
grant execute on function public.os_npd_event(uuid, text, text), public.os_npd_require_lead(uuid) to service_role;
revoke all on function public.os_npd_submit(jsonb), public.os_npd_update(uuid, jsonb), public.os_npd_comment(uuid, text),
  public.os_npd_shortlist(uuid, boolean, text, uuid), public.os_npd_gate(uuid), public.os_npd_advance(uuid, text),
  public.os_npd_back(uuid, text, text), public.os_npd_set_drawing(uuid, uuid), public.os_npd_prototype_create(uuid, numeric, text),
  public.os_npd_link_sheet(uuid, uuid), public.os_npd_signoff(uuid, boolean, text), public.os_product_code_suggest(uuid, text),
  public.os_npd_publish(uuid, jsonb), public.os_npd_drop(uuid, text) from public, anon;
grant execute on function public.os_npd_submit(jsonb), public.os_npd_update(uuid, jsonb), public.os_npd_comment(uuid, text),
  public.os_npd_shortlist(uuid, boolean, text, uuid), public.os_npd_gate(uuid), public.os_npd_advance(uuid, text),
  public.os_npd_back(uuid, text, text), public.os_npd_set_drawing(uuid, uuid), public.os_npd_prototype_create(uuid, numeric, text),
  public.os_npd_link_sheet(uuid, uuid), public.os_npd_signoff(uuid, boolean, text), public.os_product_code_suggest(uuid, text),
  public.os_npd_publish(uuid, jsonb), public.os_npd_drop(uuid, text) to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Lists the app reads
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace view public.production_bom_list as
select
  b.id, b.order_id, o.number as order_number, o.order_kind, o.status as order_status, o.design_status, o.bom_status,
  o.brand_id, br.code as brand_code, c.name as contact_name,
  b.order_line_id, ol.sort as line_sort, ol.description as line_description, ol.qty as line_qty, ol.dims as line_dims,
  ol.customisation_note, ol.product_id, p.name as product_name, p.code as product_code, p.image_path as product_image,
  b.version, b.status, b.source_sheet_id, s.name as sheet_name, s.type_label as sheet_type,
  b.route_template_id, rt.name as route_template_name, b.issues, b.note, b.drafted_at,
  b.checked_by, cp.full_name as checked_by_name, b.checked_at, b.locked_by, lp.full_name as locked_by_name, b.locked_at,
  b.reopened_reason,
  (select count(*)::int from public.order_bom_lines x where x.bom_id = b.id) as line_count,
  (select count(*)::int from public.order_route_steps x where x.bom_id = b.id) as step_count,
  (select min(t.due_at) from public.order_tasks t where t.order_id = b.order_id and t.status = 'open'
     and t.title = 'Check BOM and route') as check_due_at,
  public.os_bom_editor() as can_edit,
  (public.os_is_top_exec() or public.os_my_role_code() = 'factory_manager') as can_reopen
from public.order_boms b
join public.orders o on o.id = b.order_id
join public.order_lines ol on ol.id = b.order_line_id
left join public.products p on p.id = ol.product_id
left join public.cost_sheets s on s.id = b.source_sheet_id
left join public.route_templates rt on rt.id = b.route_template_id
left join public.brands br on br.id = o.brand_id
left join public.contacts c on c.id = o.contact_id
left join public.profiles cp on cp.id = b.checked_by
left join public.profiles lp on lp.id = b.locked_by
where b.is_current and public.os_bom_viewer();
revoke all on public.production_bom_list from anon, public;
grant select on public.production_bom_list to authenticated;

create or replace view public.order_bom_versions as
select b.id, b.order_line_id, b.version, b.status, b.is_current, b.drafted_at, b.checked_at, b.locked_at, b.reopened_reason
from public.order_boms b where public.os_bom_viewer();
revoke all on public.order_bom_versions from anon, public;
grant select on public.order_bom_versions to authenticated;

create or replace view public.order_bom_line_list as
select
  x.id, x.bom_id, x.sort, x.kind, x.material_id, m.code as material_code, m.name as material_name, m.kind as material_kind,
  x.head_code, h.name as head_name, x.description, x.finish_option_id, f.code as shade_code, f.name as shade_name,
  f.family_code as shade_family, f.image_path as shade_image, f.maker as shade_maker,
  x.slot_key, ms.name as slot_name, x.material_set_id, x.set_label, x.set_qty, x.qty_per_unit, x.wastage_pct,
  x.total_qty, x.unit, x.note
from public.order_bom_lines x
left join public.cost_materials m on m.id = x.material_id
left join public.cost_heads h on h.code = x.head_code
left join public.finish_options f on f.id = x.finish_option_id
left join public.material_slots ms on ms.key = x.slot_key
where public.os_bom_viewer();
revoke all on public.order_bom_line_list from anon, public;
grant select on public.order_bom_line_list to authenticated;

create or replace view public.order_route_step_list as
select r.id, r.bom_id, r.seq, r.work_centre_id, w.code as work_centre_code, w.name as work_centre_name, r.mode,
       r.plant_id, pl.code as plant_code, r.planned_days, r.note
from public.order_route_steps r
join public.work_centres w on w.id = r.work_centre_id
left join public.plants pl on pl.id = r.plant_id
where public.os_bom_viewer();
revoke all on public.order_route_step_list from anon, public;
grant select on public.order_route_step_list to authenticated;

-- What each order needs to buy or issue (Purchase MRP reads this in Phase 3)
create or replace view public.order_material_needs as
select b.order_id, o.number as order_number, o.bom_status, x.kind, x.material_id, m.name as material_name,
       x.head_code, coalesce(m.name, h.name, x.description) as item_name, x.finish_option_id,
       f.code as shade_code, f.name as shade_name, coalesce(x.unit, m.unit) as unit,
       sum(x.total_qty) as total_qty, bool_and(b.status = 'locked') as locked
from public.order_boms b
join public.orders o on o.id = b.order_id
join public.order_bom_lines x on x.bom_id = b.id
left join public.cost_materials m on m.id = x.material_id
left join public.cost_heads h on h.code = x.head_code
left join public.finish_options f on f.id = x.finish_option_id
where b.is_current and o.status <> 'cancelled' and x.kind in ('material', 'bought') and public.os_bom_viewer()
group by b.order_id, o.number, o.bom_status, x.kind, x.material_id, m.name, x.head_code, h.name, x.description,
         x.finish_option_id, f.code, f.name, x.unit, m.unit;
revoke all on public.order_material_needs from anon, public;
grant select on public.order_material_needs to authenticated;

create or replace view public.work_centre_list as
select w.*, pl.code as plant_code, pl.name as plant_name,
       (select count(*)::int from public.route_template_steps s where s.work_centre_id = w.id) as template_count
from public.work_centres w left join public.plants pl on pl.id = w.plant_id
where public.os_my_role_code() is not null or public.is_super_admin(auth.uid());
revoke all on public.work_centre_list from anon, public;
grant select on public.work_centre_list to authenticated;

create or replace view public.route_template_list as
select t.*, pc.name as category_name, b.code as brand_code,
       coalesce((select jsonb_agg(jsonb_build_object('work_centre_id', s.work_centre_id, 'work_centre_name', w.name,
                                                     'code', w.code, 'mode', coalesce(s.mode, w.default_mode),
                                                     'std_days', s.std_days, 'note', s.note) order by w.sort)
                 from public.route_template_steps s join public.work_centres w on w.id = s.work_centre_id
                 where s.template_id = t.id), '[]') as steps
from public.route_templates t
left join public.product_categories pc on pc.id = t.category_id
left join public.brands b on b.id = t.brand_id
where public.os_my_role_code() is not null or public.is_super_admin(auth.uid());
revoke all on public.route_template_list from anon, public;
grant select on public.route_template_list to authenticated;

create or replace view public.npd_idea_list as
select i.id, i.number, i.title, i.description, i.brand_id, b.code as brand_code, b.name as brand_name,
       i.category_id, pc.name as category_name, i.target_mrp, i.expected_per_month,
       i.proposed_by, pp.full_name as proposed_by_name, i.owner_id, op.full_name as owner_name,
       i.status, i.stage, i.drawing_attachment_id, i.prototype_order_id, po.number as prototype_number,
       po.bom_status as prototype_bom_status, i.cost_sheet_id,
       case when public.os_costing_viewer() or public.os_is_top_exec() then cs.name end as cost_sheet_name,
       cs.status as cost_sheet_status,
       case when public.os_costing_viewer() or public.os_is_top_exec() or public.os_npd_lead() then cs.approved_mrp end as sheet_mrp,
       i.product_id, pr.code as product_code, pr.name as product_name, i.packing_notes, i.qc_notes, i.decision_note,
       i.signoff_round, i.shortlisted_at, i.published_at, i.created_at, i.updated_at,
       public.os_npd_gate(i.id) as gate_missing,
       public.os_npd_lead() as can_lead,
       (i.owner_id = auth.uid() and coalesce(public.os_has_permission('design', 'edit'), false)) as is_owner,
       public.os_npd_signer_role() as my_signer_role,
       public.os_costing_editor() as can_link_sheet
from public.npd_ideas i
left join public.brands b on b.id = i.brand_id
left join public.product_categories pc on pc.id = i.category_id
left join public.profiles pp on pp.id = i.proposed_by
left join public.profiles op on op.id = i.owner_id
left join public.orders po on po.id = i.prototype_order_id
left join public.cost_sheets cs on cs.id = i.cost_sheet_id
left join public.products pr on pr.id = i.product_id
where public.os_npd_visible(i.id);
revoke all on public.npd_idea_list from anon, public;
grant select on public.npd_idea_list to authenticated;

create or replace view public.npd_event_list as
select e.id, e.idea_id, e.kind, e.body, e.created_by, p.full_name as created_by_name, e.created_at
from public.npd_events e left join public.profiles p on p.id = e.created_by
where public.os_npd_visible(e.idea_id);
revoke all on public.npd_event_list from anon, public;
grant select on public.npd_event_list to authenticated;

create or replace view public.npd_signoff_list as
select s.id, s.idea_id, s.role_code, rt.name as role_name, s.approved, s.note, s.signed_by, p.full_name as signed_by_name,
       s.signed_at, s.round
from public.npd_signoffs s
left join public.role_templates rt on rt.code = s.role_code
left join public.profiles p on p.id = s.signed_by
where public.os_npd_visible(s.idea_id);
revoke all on public.npd_signoff_list from anon, public;
grant select on public.npd_signoff_list to authenticated;

-- The order list (Phase 1b) gains the order kind and BOM status (new columns at the end)
create or replace view public.sales_order_list as
select
  o.id, o.number, o.legacy_number, o.quote_id, q.number as quote_number, coalesce(q.number, q.legacy_number) as quote_ref,
  o.lead_id, l.title as lead_title, o.contact_id, c.name as contact_name,
  o.salesperson_id, coalesce(sp.full_name, o.legacy_salesperson_name) as salesperson_name,
  o.brand_id, b.code as brand_code, b.name as brand_name, o.segment_code,
  o.order_date, o.status, o.price_includes_gst, o.total_mrp, o.amount_untaxed, o.amount_total,
  o.advance_pct, o.advance_due, o.paid_verified, o.paid_pending,
  greatest(o.amount_total - o.paid_verified, 0) as balance_due,
  o.site_address, o.site_city, o.site_pincode, o.site_contact_name,
  case when public.os_phone_visible(o.salesperson_id) then o.site_contact_phone
       else public.os_mask_phone(o.site_contact_phone) end as site_contact_phone,
  public.os_phone_visible(o.salesperson_id) as phone_visible,
  o.site_ready_date, o.site_access, o.installation_needed, o.swing_hanging, o.site_notes,
  o.po_kind, o.po_ref, o.po_attachment_id, o.po_status, o.po_submitted_at, o.po_verified_at, o.po_note,
  o.materials_status, o.materials_method, o.materials_proof_id, o.materials_approved_at,
  o.released_at, o.release_override, o.release_reason, o.cancelled_at, o.cancel_reason,
  o.imported, o.legacy_stage, o.scope, o.created_at, o.updated_at,
  (o.paid_verified >= o.advance_due) as advance_ok,
  (o.po_status = 'verified') as po_ok,
  (o.materials_status = 'approved') as materials_ok,
  (case when o.status = 'booked' then cardinality(public.os_order_site_missing(o.id)) = 0 end) as site_ok,
  (select count(*)::int from public.order_payments p where p.order_id = o.id and p.status = 'pending') as payments_pending,
  public.os_order_has_uj(o.id) as has_uj,
  o.order_kind, o.bom_status, o.design_status
from public.orders o
left join public.quotes q on q.id = o.quote_id
left join public.leads l on l.id = o.lead_id
left join public.contacts c on c.id = o.contact_id
left join public.profiles sp on sp.id = o.salesperson_id
left join public.brands b on b.id = o.brand_id
where public.os_can_see_owned('sales.orders', o.salesperson_id, o.brand_id)
   or public.os_order_sales_side(o.salesperson_id, o.brand_id);
revoke all on public.sales_order_list from anon, public;
grant select on public.sales_order_list to authenticated;

-- Production planning: orders with BOMs (customer orders and prototypes)
create or replace view public.production_order_list as
select o.id, o.number, o.order_kind, o.status, o.design_status, o.bom_status, o.brand_id, b.code as brand_code,
       c.name as contact_name, o.released_at, o.design_frozen_at,
       (select count(*)::int from public.order_boms x where x.order_id = o.id and x.is_current) as bom_count,
       (select count(*)::int from public.order_boms x where x.order_id = o.id and x.is_current and x.status = 'draft') as draft_count,
       (select count(*)::int from public.order_boms x where x.order_id = o.id and x.is_current and cardinality(x.issues) > 0
          and x.status = 'draft') as issue_count,
       (select min(t.due_at) from public.order_tasks t where t.order_id = o.id and t.status = 'open'
          and t.title = 'Check BOM and route') as check_due_at,
       (select t.assigned_to from public.order_tasks t where t.order_id = o.id and t.status = 'open'
          and t.title = 'Check BOM and route' limit 1) as check_assigned_to,
       (select n.id from public.npd_ideas n where n.prototype_order_id = o.id limit 1) as npd_idea_id
from public.orders o
left join public.brands b on b.id = o.brand_id
left join public.contacts c on c.id = o.contact_id
where o.bom_status <> 'none' and public.os_bom_viewer();
revoke all on public.production_order_list from anon, public;
grant select on public.production_order_list to authenticated;

-- Materials the BOM editor can pick (names and units only: rates stay in costing)
create or replace view public.bom_material_options as
select m.id, m.code, m.name, m.kind, m.unit, m.wastage_pct
from public.cost_materials m
where m.is_active and public.os_bom_viewer();
revoke all on public.bom_material_options from anon, public;
grant select on public.bom_material_options to authenticated;

-- Orders already released and still open get their BOMs now (imported Odoo orders are left alone)
do $$
declare r record;
begin
  for r in select id from public.orders where not imported and order_kind = 'customer'
           and status in ('released', 'in_design', 'in_production') loop
    perform public.os_bom_draft_order(r.id);
  end loop;
end $$;

insert into supabase_migrations.schema_migrations (version, name) values ('20261227100000', 'phase2c_bom_npd');

commit;
select 'Step 03 of 10 done' as result;
