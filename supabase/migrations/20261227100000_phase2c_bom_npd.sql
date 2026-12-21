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
