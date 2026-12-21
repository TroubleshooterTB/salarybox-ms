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
