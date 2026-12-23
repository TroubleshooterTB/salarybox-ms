-- STEP 01 of 10 · adds Minimal Stroke OS tables (new tables only; SalaryBox tables are not changed).
-- Paste ALL of this file into a NEW query in the LIVE SQL Editor and press Run. It is all-or-nothing: if anything fails,
-- nothing from this step stays. Then run the next step. Files: 20261221100000_phase0_foundation.sql, 20261221110000_phase0_catalogue_files_notify.sql, 20261222100000_phase1a_sales.sql, 20261222110000_phase1a_sales_lists.sql, 20261223100000_phase1b_orders.sql

begin;

create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text);

-- The four files that describe live as it already is: recorded as present, not run.
insert into supabase_migrations.schema_migrations (version, name) values ('20261220100000', 'salarybox_baseline') on conflict (version) do nothing;
insert into supabase_migrations.schema_migrations (version, name) values ('20261220110000', 'security_fix_exposed_tables') on conflict (version) do nothing;
insert into supabase_migrations.schema_migrations (version, name) values ('20261220120000', 'security_fix_2_access_rules') on conflict (version) do nothing;
insert into supabase_migrations.schema_migrations (version, name) values ('20261220130000', 'security_fix_3_payslips_photos') on conflict (version) do nothing;

-- ═════ 20261221100000_phase0_foundation.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261221100000') then raise exception 'Step already run: 20261221100000_phase0_foundation.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 0 foundation for Minimal Stroke OS (21 Dec 2026).
--
-- STAGING ONLY for now. It only ADDS new tables and functions; no SalaryBox table, policy or function changes.
-- At ERP launch it is applied to live as-is.
--
-- Contents:
--   1. Organisation: departments, brands, brand series, plants
--   2. Access: modules, role templates (the 33 JD roles + partner/architect/CA logins), per-role permissions,
--      each user's access record, per-user overrides; os_has_permission() / os_permission_scope() / os_my_permissions()
--   3. Feature switches: os_feature_flags + os_feature_enabled()
--   4. Document numbering: number_series + gap-free next_document_number()
--   5. Audit trail: os_audit_log (append-only, kept 8 years) + os_audit_trigger() on every table above
--
-- Rules of thumb used here:
--   * The Super Admin (profiles.role = 'Super Admin') can do everything and is the only one who changes access.
--   * Everyone logged in can read reference lists (brands, plants, departments, modules, series).
--   * Permission defaults below are a STARTING POINT taken from the signed JD pack; the Super Admin edits them in
--     Admin Studio.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 0. Helpers
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.is_super_admin(uid uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.profiles p where p.id = uid and p.role = 'Super Admin');
$$;
revoke all on function public.is_super_admin(uuid) from public, anon;
grant execute on function public.is_super_admin(uuid) to authenticated, service_role;

create or replace function public.os_touch_updated()
returns trigger
language plpgsql
as $$
begin
  new.updated_at := now();
  new.updated_by := coalesce(auth.uid(), new.updated_by);
  return new;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Organisation
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.departments (
  code text primary key check (code ~ '^[a-z_]+$'),
  name text not null,
  sort int not null default 100,
  is_active boolean not null default true,
  updated_at timestamptz not null default now(),
  updated_by uuid
);

create table if not exists public.brands (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[A-Z]{2,4}$'),      -- used in codes and document numbers: MS, LU, UJ
  name text not null,
  tagline text,
  instagram text,
  website text,
  logo_path text,                                               -- Supabase Storage path, set in Admin Studio
  accent_color text check (accent_color is null or accent_color ~ '^#[0-9a-fA-F]{6}$'),
  sort int not null default 100,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

-- A series (tier) fixes a brand's default material specification, e.g. Minimal Stroke Premium = Agora fabric,
-- Rehau wicker, Jindal aluminium frame.
create table if not exists public.brand_series (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid not null references public.brands(id) on delete restrict,
  code text not null check (code ~ '^[A-Z0-9]{2,6}$'),
  name text not null,
  display_name text,                                            -- e.g. "Suave" for Premium; one name used everywhere
  default_fabric_family text,
  default_weave_family text,
  default_frame_material text,
  sort int not null default 100,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (brand_id, code)
);

create table if not exists public.plants (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[A-Z0-9]{1,4}$'),
  name text not null,
  address text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

insert into public.departments (code, name, sort) values
  ('leadership', 'Leadership', 10),
  ('management', 'Management', 20),
  ('sales', 'Sales', 30),
  ('marketing', 'Marketing', 40),
  ('design', 'Design', 50),
  ('operations', 'Operations', 60),
  ('logistics', 'Logistics & Installation', 70),
  ('finance', 'Finance & Admin', 80),
  ('hr', 'Human Resources', 90),
  ('purchase', 'Purchase & Stores', 100),
  ('it_mis', 'IT & MIS', 110),
  ('factory', 'Factory', 120),
  ('quality', 'Quality', 130),
  ('partners', 'Partners (dealers, franchises, architects)', 140)
on conflict (code) do nothing;

insert into public.brands (code, name, tagline, instagram, website, sort) values
  ('MS', 'Minimal Stroke', 'Furniture & Beyond', '@minimalstroke_india', 'minimalstroke.com', 10),
  ('LU', 'Liso Urbano', 'Furniture Beyond Walls', '@lisourbano_india', null, 20),
  ('UJ', 'Urban Jula', 'Tradition Redefined, by Minimal Stroke', '@urbanjula_india', 'urban-jula.vercel.app', 30)
on conflict (code) do nothing;

insert into public.brand_series (brand_id, code, name, display_name, default_fabric_family, default_weave_family, default_frame_material, sort)
select b.id, s.code, s.name, s.display_name, s.fabric, s.weave, s.frame, s.sort
from (values
  ('MS', 'PREM', 'Premium',             'Suave', 'Agora (Spain)',          'Rehau wicker (Germany)',  'Virgin Jindal aluminium', 10),
  ('MS', 'PROJ', 'Project Series',      'Metro', 'Minimal Stroke fabric',  'Minimal Stroke wicker',   'Virgin Jindal aluminium', 20),
  ('UJ', 'MS',   'Minimal Stroke tier', null,    'Agora (Spain)',          'Rehau wicker (Germany)',  'Virgin Jindal aluminium', 10),
  ('UJ', 'LU',   'Liso Urbano tier',    null,    'Minimal Stroke fabric',  'Minimal Stroke wicker',   'M.S. (mild steel)',       20),
  ('LU', 'LU',   'Liso Urbano',         null,    'Minimal Stroke fabric',  'Minimal Stroke wicker',   'M.S. (mild steel)',       10)
) as s(brand, code, name, display_name, fabric, weave, frame, sort)
join public.brands b on b.code = s.brand
on conflict (brand_id, code) do nothing;

insert into public.plants (code, name) values
  ('A', 'Plant A'),
  ('B', 'Plant B (being set up)')
on conflict (code) do nothing;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Access
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.os_modules (
  code text primary key check (code ~ '^[a-z_]+(\.[a-z_]+)?$'),
  department_code text references public.departments(code),
  name text not null,
  description text,
  sort int not null default 100
);

insert into public.os_modules (code, department_code, name, description, sort) values
  ('studio.users',     'management', 'Users & access',          'Logins, role templates, overrides',                    10),
  ('studio.settings',  'management', 'Settings',                'Admin Studio settings, limits, rules',                 20),
  ('studio.audit',     'management', 'Audit trail',             'Who changed what, before and after',                   30),
  ('hr.self',          'hr',         'My HR (SalaryBox)',       'Own attendance, leave, payslips, profile',             40),
  ('hr.attendance',    'hr',         'Attendance & leave',      'Team attendance, leave, corrections',                  50),
  ('hr.payroll',       'hr',         'Payroll',                 'Salary runs, adjustments, loans',                      60),
  ('hr.recruitment',   'hr',         'Recruitment',             'Requisitions, candidates, offers',                     70),
  ('sales.leads',      'sales',      'Leads & pipeline',        'Lead inbox, follow-ups, pipeline',                     80),
  ('sales.quotes',     'sales',      'Quotations',              'Selection, Primary and Material-selection quotes',    90),
  ('sales.orders',     'sales',      'Orders',                  'Sales orders and the order timeline',                 100),
  ('sales.targets',    'sales',      'Targets & commission',    'Targets, achievement, commission',                    110),
  ('partners',         'partners',   'Network (partners)',      'Showrooms, dealers, franchises, architects',          120),
  ('marketing',        'marketing',  'Marketing',               'Campaigns, content, assets, broadcasts',              130),
  ('design',           'design',     'Design & NPD',            'Design jobs, drawings, approvals, new products',      140),
  ('costing',          'finance',    'Costing',                 'Rates, cost sheets, margins (hidden from others)',    150),
  ('purchase',         'purchase',   'Purchase',                'Requests, RFQs, purchase orders, vendors',            160),
  ('inventory',        'purchase',   'Inventory',               'Stock, lots, transfers, counts',                      170),
  ('production',       'factory',    'Production',              'Job cards, routes, job work, labour',                 180),
  ('qc',               'quality',    'Quality control',         'Inspections, rework, QC standards',                   190),
  ('dispatch',         'logistics',  'Dispatch',                'Packing, shipment booking, delivery',                 200),
  ('installation',     'logistics',  'Installation',            'Install calendar, site checks, sign-off',             210),
  ('accounts',         'finance',    'Accounts',                'Invoices, receipts, payables, Tally export',          220),
  ('service',          'operations', 'After-sales',             'Service tickets, warranty',                           230),
  ('mis.reports',      'it_mis',     'Reports & MIS',           'Dashboards, report builder, scheduled reports',       240)
on conflict (code) do nothing;

create table if not exists public.role_templates (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[a-z_]+$'),
  name text not null,
  department_code text references public.departments(code),
  user_type text not null default 'staff'
    check (user_type in ('staff', 'partner_owner', 'partner_staff', 'architect', 'external')),
  jd_no int,                                                    -- role number in the signed JD pack v1.0
  description text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

create table if not exists public.role_template_permissions (
  role_template_id uuid not null references public.role_templates(id) on delete cascade,
  module_code text not null references public.os_modules(code) on delete cascade,
  action text not null check (action in ('view', 'create', 'edit', 'approve', 'delete', 'export')),
  scope text not null default 'own' check (scope in ('own', 'team', 'branch', 'plant', 'brand', 'all')),
  primary key (role_template_id, module_code, action)
);

-- One row per login: which role template, department, brands, plants and branches the person works in.
create table if not exists public.user_access (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  user_type text not null default 'staff'
    check (user_type in ('staff', 'partner_owner', 'partner_staff', 'architect', 'external')),
  role_template_id uuid references public.role_templates(id) on delete set null,
  department_code text references public.departments(code),
  brand_ids uuid[] not null default '{}',                       -- empty = all brands
  plant_ids uuid[] not null default '{}',                       -- empty = all plants
  branch_names text[] not null default '{}',                    -- SalaryBox branch names; empty = all
  reports_to uuid references public.profiles(id) on delete set null,
  partner_id uuid,                                              -- set for partner logins (partners table comes in Phase 1)
  is_active boolean not null default true,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

create table if not exists public.user_permission_overrides (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  module_code text not null references public.os_modules(code) on delete cascade,
  action text not null check (action in ('view', 'create', 'edit', 'approve', 'delete', 'export')),
  effect text not null check (effect in ('grant', 'deny')),
  scope text not null default 'own' check (scope in ('own', 'team', 'branch', 'plant', 'brand', 'all')),
  reason text not null,
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  unique (user_id, module_code, action)
);

-- Role templates from the signed JD pack v1.0, plus logins for people outside the company.
insert into public.role_templates (code, name, department_code, user_type, jd_no) values
  ('md',                  'Managing Director',                   'leadership', 'staff', 1),
  ('gm',                  'General Manager',                     'management', 'staff', 2),
  ('sales_head',          'Sales Head',                          'sales',      'staff', 3),
  ('bdm',                 'Business Development Manager (BDM)',  'sales',      'staff', 4),
  ('store_manager',       'Store Manager (Showroom)',            'sales',      'staff', 5),
  ('asst_store_manager',  'Assistant Store Manager',             'sales',      'staff', 6),
  ('field_sales',         'Field Sales Executive',               'sales',      'staff', 7),
  ('digital_marketer',    'Digital Marketer',                    'marketing',  'staff', 8),
  ('social_media',        'Social Media Executive',              'marketing',  'staff', 9),
  ('design_lead',         'Product Design Lead',                 'design',     'staff', 10),
  ('product_designer',    'Product Designer',                    'design',     'staff', 11),
  ('jr_designer',         'Jr. Product Designer',                'design',     'staff', 12),
  ('om',                  'Operations Manager (OM)',             'operations', 'staff', 13),
  ('logistics_manager',   'Logistics Manager',                   'logistics',  'staff', 14),
  ('dispatch_exec',       'Dispatch & Packaging Executive',      'logistics',  'staff', 15),
  ('helper_loader',       'Helper / Loader',                     'logistics',  'staff', 16),
  ('install_lead',        'Installation Team Lead',              'logistics',  'staff', 17),
  ('installer',           'Installer',                           'logistics',  'staff', 18),
  ('accountant',          'Accountant',                          'finance',    'staff', 19),
  ('cost_accountant',     'Cost Accountant',                     'finance',    'staff', 20),
  ('admin_exec',          'Admin Executive',                     'finance',    'staff', 21),
  ('hr_manager',          'HR Manager',                          'hr',         'staff', 22),
  ('purchase_manager',    'Purchase Manager',                    'purchase',   'staff', 23),
  ('stores_keeper',       'Stores Keeper (Factory)',             'purchase',   'staff', 24),
  ('mis_exec',            'MIS Executive',                       'it_mis',     'staff', 25),
  ('developer',           'Developer',                           'it_mis',     'staff', 26),
  ('factory_manager',     'Factory Manager',                     'factory',    'staff', 27),
  ('factory_admin',       'Factory Admin',                       'factory',    'staff', 28),
  ('production_manager',  'Production Manager / PPC',            'factory',    'staff', 29),
  ('production_engineer', 'Production Engineer',                 'factory',    'staff', 30),
  ('qc_supervisor',       'QC Supervisor',                       'quality',    'staff', 31),
  ('line_supervisor',     'Line Supervisor',                     'factory',    'staff', 32),
  ('factory_worker',      'Factory Worker',                      'factory',    'staff', 33),
  ('partner_owner',       'Partner owner (dealer / franchise)',  'partners',   'partner_owner', null),
  ('partner_staff',       'Partner staff',                       'partners',   'partner_staff', null),
  ('architect',           'Architect / ID',                      'partners',   'architect',     null),
  ('ca_readonly',         'Chartered Accountant (read-only)',    'finance',    'external',      null)
on conflict (code) do nothing;

-- Starting permissions: (role, module, actions, scope). Only added when the role has none yet, so edits made in
-- Admin Studio are never overwritten by a re-run.
with defaults(role, module, actions, scope) as (values
  -- every staff role: own SalaryBox data
  ('*staff', 'hr.self', 'view,create', 'own'),
  ('md', '*', 'view,approve,export', 'all'),
  ('md', 'studio.audit', 'view', 'all'),
  ('gm', '*', 'view,create,edit,approve,delete,export', 'all'),
  ('sales_head', 'sales.leads', 'view,create,edit,approve,export', 'team'),
  ('sales_head', 'sales.quotes', 'view,create,edit,approve,export', 'team'),
  ('sales_head', 'sales.orders', 'view,create,edit,export', 'team'),
  ('sales_head', 'sales.targets', 'view,create,edit,approve', 'team'),
  ('sales_head', 'partners', 'view,create,edit', 'all'),
  ('sales_head', 'marketing', 'view', 'all'),
  ('sales_head', 'mis.reports', 'view,export', 'team'),
  ('bdm', 'sales.leads', 'view,create,edit,approve', 'team'),
  ('bdm', 'sales.quotes', 'view,create,edit,approve', 'team'),
  ('bdm', 'sales.orders', 'view,create', 'team'),
  ('bdm', 'sales.targets', 'view', 'team'),
  ('bdm', 'partners', 'view,create', 'all'),
  ('store_manager', 'sales.leads', 'view,create,edit,approve', 'branch'),
  ('store_manager', 'sales.quotes', 'view,create,edit,approve', 'branch'),
  ('store_manager', 'sales.orders', 'view,create', 'branch'),
  ('store_manager', 'sales.targets', 'view', 'branch'),
  ('asst_store_manager', 'sales.leads', 'view,create,edit', 'branch'),
  ('asst_store_manager', 'sales.quotes', 'view,create,edit', 'branch'),
  ('asst_store_manager', 'sales.orders', 'view', 'branch'),
  ('field_sales', 'sales.leads', 'view,create,edit', 'own'),
  ('field_sales', 'sales.quotes', 'view,create,edit', 'own'),
  ('field_sales', 'sales.orders', 'view', 'own'),
  ('field_sales', 'sales.targets', 'view', 'own'),
  ('digital_marketer', 'marketing', 'view,create,edit,approve,delete,export', 'all'),
  ('digital_marketer', 'sales.leads', 'view,create', 'all'),
  ('digital_marketer', 'mis.reports', 'view', 'all'),
  ('social_media', 'marketing', 'view,create,edit', 'all'),
  ('design_lead', 'design', 'view,create,edit,approve,delete,export', 'all'),
  ('design_lead', 'sales.orders', 'view', 'all'),
  ('design_lead', 'costing', 'view', 'all'),
  ('product_designer', 'design', 'view,create,edit', 'team'),
  ('product_designer', 'sales.orders', 'view', 'all'),
  ('jr_designer', 'design', 'view,create,edit', 'own'),
  ('om', 'sales.orders', 'view,edit,approve,export', 'all'),
  ('om', 'design', 'view', 'all'),
  ('om', 'purchase', 'view', 'all'),
  ('om', 'inventory', 'view', 'all'),
  ('om', 'production', 'view', 'all'),
  ('om', 'qc', 'view', 'all'),
  ('om', 'dispatch', 'view,approve', 'all'),
  ('om', 'installation', 'view,approve', 'all'),
  ('om', 'service', 'view,create,edit,approve', 'all'),
  ('om', 'mis.reports', 'view,export', 'all'),
  ('logistics_manager', 'dispatch', 'view,create,edit,approve,export', 'all'),
  ('logistics_manager', 'installation', 'view,create,edit,approve,export', 'all'),
  ('logistics_manager', 'sales.orders', 'view', 'all'),
  ('dispatch_exec', 'dispatch', 'view,create,edit', 'all'),
  ('helper_loader', 'dispatch', 'view', 'own'),
  ('install_lead', 'installation', 'view,create,edit', 'team'),
  ('install_lead', 'service', 'view,create', 'team'),
  ('installer', 'installation', 'view,edit', 'own'),
  ('accountant', 'accounts', 'view,create,edit,approve,delete,export', 'all'),
  ('accountant', 'sales.orders', 'view', 'all'),
  ('accountant', 'purchase', 'view', 'all'),
  ('accountant', 'partners', 'view', 'all'),
  ('accountant', 'hr.payroll', 'view,export', 'all'),
  ('accountant', 'mis.reports', 'view,export', 'all'),
  ('cost_accountant', 'costing', 'view,create,edit,approve,export', 'all'),
  ('cost_accountant', 'purchase', 'view', 'all'),
  ('cost_accountant', 'production', 'view', 'all'),
  ('admin_exec', 'accounts', 'view,create', 'all'),
  ('admin_exec', 'sales.orders', 'view', 'all'),
  ('admin_exec', 'purchase', 'view', 'all'),
  ('hr_manager', 'hr.attendance', 'view,create,edit,approve,export', 'all'),
  ('hr_manager', 'hr.payroll', 'view,create,edit,export', 'all'),
  ('hr_manager', 'hr.recruitment', 'view,create,edit,approve,export', 'all'),
  ('hr_manager', 'studio.users', 'view,create', 'all'),
  ('purchase_manager', 'purchase', 'view,create,edit,approve,delete,export', 'all'),
  ('purchase_manager', 'inventory', 'view,create,edit,approve,export', 'all'),
  ('purchase_manager', 'costing', 'view,edit', 'all'),
  ('stores_keeper', 'inventory', 'view,create,edit', 'plant'),
  ('stores_keeper', 'purchase', 'view', 'all'),
  ('mis_exec', 'mis.reports', 'view,create,edit,delete,export', 'all'),
  ('mis_exec', 'sales.leads', 'view,export', 'all'),
  ('mis_exec', 'sales.quotes', 'view,export', 'all'),
  ('mis_exec', 'sales.orders', 'view,export', 'all'),
  ('mis_exec', 'sales.targets', 'view,edit', 'all'),
  ('mis_exec', 'dispatch', 'view', 'all'),
  ('mis_exec', 'production', 'view', 'all'),
  ('developer', 'studio.settings', 'view,edit', 'all'),
  ('developer', 'mis.reports', 'view,create,edit', 'all'),
  ('factory_manager', 'production', 'view,create,edit,approve,delete,export', 'plant'),
  ('factory_manager', 'qc', 'view,create,edit,approve', 'plant'),
  ('factory_manager', 'inventory', 'view', 'plant'),
  ('factory_manager', 'purchase', 'view,create', 'plant'),
  ('factory_manager', 'dispatch', 'view', 'all'),
  ('factory_admin', 'production', 'view', 'plant'),
  ('factory_admin', 'inventory', 'view', 'plant'),
  ('factory_admin', 'purchase', 'view', 'all'),
  ('production_manager', 'production', 'view,create,edit,approve', 'plant'),
  ('production_manager', 'inventory', 'view', 'plant'),
  ('production_manager', 'qc', 'view', 'plant'),
  ('production_engineer', 'production', 'view,create,edit', 'plant'),
  ('production_engineer', 'qc', 'view,edit', 'plant'),
  ('production_engineer', 'costing', 'view,edit', 'all'),
  ('production_engineer', 'design', 'view', 'all'),
  ('qc_supervisor', 'qc', 'view,create,edit,approve', 'plant'),
  ('qc_supervisor', 'production', 'view', 'plant'),
  ('line_supervisor', 'production', 'view,create,edit', 'team'),
  ('line_supervisor', 'qc', 'view,create', 'team'),
  ('factory_worker', 'production', 'view,edit', 'own'),
  ('partner_owner', 'sales.leads', 'view,create,edit', 'own'),
  ('partner_owner', 'sales.quotes', 'view,create,edit', 'own'),
  ('partner_owner', 'sales.orders', 'view,create', 'own'),
  ('partner_owner', 'accounts', 'view', 'own'),
  ('partner_staff', 'sales.leads', 'view,create,edit', 'own'),
  ('partner_staff', 'sales.quotes', 'view,create,edit', 'own'),
  ('architect', 'sales.orders', 'view', 'own'),
  ('ca_readonly', 'accounts', 'view,export', 'all')
),
expanded as (
  select rt.id as role_template_id, m.code as module_code, trim(a) as action, d.scope
  from defaults d
  join public.role_templates rt
    on rt.code = d.role or (d.role = '*staff' and rt.user_type = 'staff')
  join public.os_modules m on m.code = d.module or d.module = '*'
  cross join lateral unnest(string_to_array(d.actions, ',')) a
)
insert into public.role_template_permissions (role_template_id, module_code, action, scope)
select distinct on (e.role_template_id, e.module_code, e.action) e.role_template_id, e.module_code, e.action, e.scope
from expanded e
where not exists (select 1 from public.role_template_permissions p where p.role_template_id = e.role_template_id)
order by e.role_template_id, e.module_code, e.action,
         array_position(array['own','team','branch','plant','brand','all'], e.scope) desc
on conflict do nothing;

-- Widest scope the user has for module + action, or null if none. Super Admin: 'all'. A deny override wins.
create or replace function public.os_permission_scope(p_module text, p_action text, p_user uuid default null)
returns text
language sql
stable
security definer
set search_path = public
as $$
  with u as (select coalesce(p_user, auth.uid()) as id),
  ov as (
    select o.effect, o.scope from public.user_permission_overrides o, u
    where o.user_id = u.id and o.module_code = p_module and o.action = p_action
      and (o.expires_at is null or o.expires_at > now())
  ),
  scopes as (
    select p.scope
    from u
    join public.user_access ua on ua.user_id = u.id and ua.is_active
    join public.role_templates rt on rt.id = ua.role_template_id and rt.is_active
    join public.role_template_permissions p on p.role_template_id = rt.id
    where p.module_code = p_module and p.action = p_action
    union all
    select scope from ov where effect = 'grant'
  )
  select case
    when (select id from u) is null then null
    when public.is_super_admin((select id from u)) then 'all'
    when exists (select 1 from ov where effect = 'deny') then null
    else (select s.scope from scopes s
          order by array_position(array['own','team','branch','plant','brand','all'], s.scope) desc limit 1)
  end;
$$;

create or replace function public.os_has_permission(p_module text, p_action text, p_user uuid default null)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.os_permission_scope(p_module, p_action, p_user) is not null;
$$;

-- Everything the logged-in user may do (used by the app to show and hide screens; the server still checks).
create or replace function public.os_my_permissions()
returns table (module_code text, action text, scope text)
language sql
stable
security definer
set search_path = public
as $$
  select m.code, a.action, public.os_permission_scope(m.code, a.action)
  from public.os_modules m
  cross join unnest(array['view','create','edit','approve','delete','export']) as a(action)
  where public.os_permission_scope(m.code, a.action) is not null
  order by m.sort, a.action;
$$;

revoke all on function public.os_permission_scope(text, text, uuid) from public, anon;
revoke all on function public.os_has_permission(text, text, uuid) from public, anon;
revoke all on function public.os_my_permissions() from public, anon;
grant execute on function public.os_permission_scope(text, text, uuid) to authenticated, service_role;
grant execute on function public.os_has_permission(text, text, uuid) to authenticated, service_role;
grant execute on function public.os_my_permissions() to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Feature switches (every ERP module starts OFF; switch on for test users, then a department, then everyone)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.os_feature_flags (
  key text primary key check (key ~ '^[a-z_]+$'),
  name text not null,
  description text,
  enabled boolean not null default false,                       -- on for everyone
  enabled_user_ids uuid[] not null default '{}',                -- on for these people (testers)
  enabled_departments text[] not null default '{}',             -- on for these departments
  updated_at timestamptz not null default now(),
  updated_by uuid
);

insert into public.os_feature_flags (key, name, description) values
  ('admin_studio',      'Admin Studio',             'Settings, users and access, brands and plants, numbering'),
  ('module_sales',      'Sales & CRM',              'Leads, pipeline, quotations, orders'),
  ('module_partners',   'Partner portal',           'Dealer, franchise and architect logins'),
  ('module_costing',    'Costing',                  'Rate master, cost sheets, costing requests'),
  ('module_design',     'Design & NPD',             'Design jobs, approvals, new products'),
  ('module_purchase',   'Purchase',                 'Purchase requests and orders'),
  ('module_inventory',  'Inventory',                'Stock, lots, transfers, counts'),
  ('module_production', 'Production',               'Job cards, job work, kiosk'),
  ('module_dispatch',   'Dispatch & installation',  'Packing, shipments, installation'),
  ('module_accounts',   'Accounts',                 'Invoices, receipts, Tally export'),
  ('module_service',    'After-sales',              'Service tickets and warranty'),
  ('module_marketing',  'Marketing',                'Campaigns, content, assets'),
  ('module_mis',        'Reports & MIS',            'Dashboards and report builder')
on conflict (key) do nothing;

-- On for this user? The Super Admin always sees every module (to test before anyone else).
create or replace function public.os_feature_enabled(p_key text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((
    select f.enabled
        or auth.uid() = any (f.enabled_user_ids)
        or exists (select 1 from public.user_access ua
                   where ua.user_id = auth.uid() and ua.is_active and ua.department_code = any (f.enabled_departments))
        or public.is_super_admin(auth.uid())
    from public.os_feature_flags f where f.key = p_key
  ), false);
$$;
revoke all on function public.os_feature_enabled(text) from public, anon;
grant execute on function public.os_feature_enabled(text) to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Document numbering: MS/QT/26-27/0045, INV/26-27/0123. Restarts every 1 April. No gaps.
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.number_series (
  code text primary key check (code ~ '^[a-z_]+$'),
  name text not null,
  format text not null,              -- tokens: {BRAND} {FY} (26-27) {YYYY} {SEQ}
  padding int not null default 4 check (padding between 1 and 8),
  per_brand boolean not null default false,
  reset_every text not null default 'fy' check (reset_every in ('fy', 'never')),
  is_active boolean not null default true,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (format like '%{SEQ}%'),
  check (not per_brand or format like '%{BRAND}%')
);

create table if not exists public.number_series_counters (
  series_code text not null references public.number_series(code) on delete restrict,
  brand_code text not null default '',
  period text not null,
  last_value bigint not null default 0,
  updated_at timestamptz not null default now(),
  primary key (series_code, brand_code, period)
);

insert into public.number_series (code, name, format, per_brand) values
  ('quote',            'Quotation',               '{BRAND}/QT/{FY}/{SEQ}',  true),
  ('sales_order',      'Sales order',             '{BRAND}/SO/{FY}/{SEQ}',  true),
  ('proforma',         'Proforma invoice',        '{BRAND}/PI/{FY}/{SEQ}',  true),
  ('tax_invoice',      'GST tax invoice',         'INV/{FY}/{SEQ}',         false),
  ('receipt_voucher',  'GST receipt voucher',     'RV/{FY}/{SEQ}',          false),
  ('refund_voucher',   'GST refund voucher',      'RF/{FY}/{SEQ}',          false),
  ('credit_note',      'Credit note',             'CN/{FY}/{SEQ}',          false),
  ('debit_note',       'Debit note',              'DN/{FY}/{SEQ}',          false),
  ('purchase_order',   'Purchase order',          'PO/{FY}/{SEQ}',          false),
  ('job_work_challan', 'Job-work challan',        'JWC/{FY}/{SEQ}',         false),
  ('delivery_challan', 'Delivery challan',        'DC/{FY}/{SEQ}',          false),
  ('job_card',         'Job card',                'JC/{FY}/{SEQ}',          false),
  ('service_ticket',   'Service ticket',          'ST/{FY}/{SEQ}',          false),
  ('hr_letter',        'HR letter',               'HR/{FY}/{SEQ}',          false)
on conflict (code) do nothing;

-- Indian financial year label for a date: 2026-12-21 -> '26-27', 2027-03-31 -> '26-27', 2027-04-01 -> '27-28'.
create or replace function public.financial_year_label(d date)
returns text
language sql
immutable
as $$
  select to_char(make_date(y, 1, 1), 'YY') || '-' || to_char(make_date(y + 1, 1, 1), 'YY')
  from (select case when extract(month from d) >= 4 then extract(year from d)::int
                    else extract(year from d)::int - 1 end as y) s;
$$;

-- Next number in a series. Call it inside the same transaction that saves the document: if that transaction is
-- rolled back, the number is released too, so there are no gaps. Only server code calls it (not the browser).
create or replace function public.next_document_number(p_series text, p_brand_code text default null, p_on date default current_date)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  s public.number_series;
  v_brand text := '';
  v_period text;
  v_seq bigint;
begin
  select * into s from public.number_series where code = p_series and is_active;
  if not found then
    raise exception 'Unknown or inactive number series: %', p_series;
  end if;
  if s.per_brand then
    if p_brand_code is null or not exists (select 1 from public.brands b where b.code = p_brand_code) then
      raise exception 'Series % needs a valid brand code', p_series;
    end if;
    v_brand := p_brand_code;
  end if;
  v_period := case when s.reset_every = 'fy' then public.financial_year_label(p_on) else 'all' end;

  insert into public.number_series_counters as c (series_code, brand_code, period, last_value)
  values (s.code, v_brand, v_period, 1)
  on conflict (series_code, brand_code, period)
  do update set last_value = c.last_value + 1, updated_at = now()
  returning c.last_value into v_seq;

  return replace(replace(replace(replace(s.format,
           '{BRAND}', v_brand),
           '{FY}', public.financial_year_label(p_on)),
           '{YYYY}', to_char(p_on, 'YYYY')),
           '{SEQ}', lpad(v_seq::text, s.padding, '0'));
end;
$$;
revoke all on function public.next_document_number(text, text, date) from public, anon, authenticated;
grant execute on function public.next_document_number(text, text, date) to service_role;

-- Preview of the next number without using it (for Admin Studio).
create or replace function public.preview_document_number(p_series text, p_brand_code text default null, p_on date default current_date)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select replace(replace(replace(replace(s.format,
           '{BRAND}', case when s.per_brand then coalesce(p_brand_code, 'MS') else '' end),
           '{FY}', public.financial_year_label(p_on)),
           '{YYYY}', to_char(p_on, 'YYYY')),
           '{SEQ}', lpad((coalesce((
             select c.last_value from public.number_series_counters c
             where c.series_code = s.code
               and c.brand_code = case when s.per_brand then coalesce(p_brand_code, 'MS') else '' end
               and c.period = case when s.reset_every = 'fy' then public.financial_year_label(p_on) else 'all' end
           ), 0) + 1)::text, s.padding, '0'))
  from public.number_series s where s.code = p_series;
$$;
revoke all on function public.preview_document_number(text, text, date) from public, anon;
grant execute on function public.preview_document_number(text, text, date) to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Audit trail (append-only; nobody can edit or delete entries)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.os_audit_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  actor uuid,                                                   -- null = server job or SQL Editor
  table_name text not null,
  record_id text,
  action text not null check (action in ('INSERT', 'UPDATE', 'DELETE')),
  changed_fields text[],
  old_values jsonb,
  new_values jsonb,
  reason text                                                    -- set with: select set_config('os.audit_reason', '...', true)
);
create index if not exists os_audit_log_table_record on public.os_audit_log (table_name, record_id, at desc);
create index if not exists os_audit_log_actor on public.os_audit_log (actor, at desc);

create or replace function public.os_audit_trigger()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  o jsonb := case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) end;
  n jsonb := case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) end;
  changed text[];
  rec text;
begin
  if tg_op = 'UPDATE' then
    select array_agg(k order by k) into changed
    from jsonb_object_keys(n) k
    where k not in ('updated_at', 'updated_by') and (o -> k) is distinct from (n -> k);
    if changed is null then
      return new;                                                -- nothing that matters changed
    end if;
  end if;
  rec := coalesce(n, o) ->> coalesce(tg_argv[0], 'id');
  insert into public.os_audit_log (actor, table_name, record_id, action, changed_fields, old_values, new_values, reason)
  values (auth.uid(), tg_table_name, rec, tg_op, changed, o, n, nullif(current_setting('os.audit_reason', true), ''));
  return coalesce(new, old);
end;
$$;

create or replace function public.os_audit_log_is_append_only()
returns trigger
language plpgsql
as $$
begin
  raise exception 'The audit trail cannot be changed or deleted' using errcode = '42501';
end;
$$;
drop trigger if exists os_audit_log_append_only on public.os_audit_log;
create trigger os_audit_log_append_only
  before update or delete on public.os_audit_log
  for each row execute function public.os_audit_log_is_append_only();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Triggers, row-level security, grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$
declare
  t record;
begin
  for t in select * from (values
      ('departments', 'code', true),
      ('brands', 'id', true),
      ('brand_series', 'id', true),
      ('plants', 'id', true),
      ('os_modules', 'code', false),
      ('role_templates', 'id', true),
      ('role_template_permissions', 'role_template_id', false),
      ('user_access', 'user_id', true),
      ('user_permission_overrides', 'id', false),
      ('os_feature_flags', 'key', true),
      ('number_series', 'code', true)
    ) as x(tbl, key_col, has_updated)
  loop
    execute format('drop trigger if exists os_audit on public.%I', t.tbl);
    execute format('create trigger os_audit after insert or update or delete on public.%I
                    for each row execute function public.os_audit_trigger(%L)', t.tbl, t.key_col);
    if t.has_updated then
      execute format('drop trigger if exists os_touch on public.%I', t.tbl);
      execute format('create trigger os_touch before update on public.%I
                      for each row execute function public.os_touch_updated()', t.tbl);
    end if;
    execute format('alter table public.%I enable row level security', t.tbl);
  end loop;
end $$;

alter table public.number_series_counters enable row level security;
alter table public.os_audit_log enable row level security;

-- Reference lists: everyone logged in reads; Super Admin (or Settings edit permission) changes.
do $$
declare
  t text;
begin
  foreach t in array array['departments', 'brands', 'brand_series', 'plants', 'os_modules', 'role_templates',
                           'role_template_permissions', 'number_series', 'os_feature_flags']
  loop
    execute format('drop policy if exists "Read: logged in" on public.%I', t);
    execute format('create policy "Read: logged in" on public.%I for select to authenticated using (true)', t);
  end loop;
  foreach t in array array['departments', 'brands', 'brand_series', 'plants', 'number_series', 'os_feature_flags']
  loop
    execute format('drop policy if exists "Change: settings editors" on public.%I', t);
    execute format('create policy "Change: settings editors" on public.%I for all to authenticated
                    using (public.os_has_permission(''studio.settings'', ''edit''))
                    with check (public.os_has_permission(''studio.settings'', ''edit''))', t);
  end loop;
  -- Who can do what: only the Super Admin changes it.
  foreach t in array array['os_modules', 'role_templates', 'role_template_permissions']
  loop
    execute format('drop policy if exists "Change: Super Admin" on public.%I', t);
    execute format('create policy "Change: Super Admin" on public.%I for all to authenticated
                    using (public.is_super_admin(auth.uid())) with check (public.is_super_admin(auth.uid()))', t);
  end loop;
end $$;

drop policy if exists "User access: own, Super Admin or users viewers" on public.user_access;
create policy "User access: own, Super Admin or users viewers" on public.user_access
  for select to authenticated
  using (user_id = auth.uid() or public.os_has_permission('studio.users', 'view'));
drop policy if exists "User access: Super Admin changes" on public.user_access;
create policy "User access: Super Admin changes" on public.user_access
  for all to authenticated
  using (public.is_super_admin(auth.uid())) with check (public.is_super_admin(auth.uid()));

drop policy if exists "Overrides: own, Super Admin or users viewers" on public.user_permission_overrides;
create policy "Overrides: own, Super Admin or users viewers" on public.user_permission_overrides
  for select to authenticated
  using (user_id = auth.uid() or public.os_has_permission('studio.users', 'view'));
drop policy if exists "Overrides: Super Admin changes" on public.user_permission_overrides;
create policy "Overrides: Super Admin changes" on public.user_permission_overrides
  for all to authenticated
  using (public.is_super_admin(auth.uid())) with check (public.is_super_admin(auth.uid()));

drop policy if exists "Counters: settings viewers read" on public.number_series_counters;
create policy "Counters: settings viewers read" on public.number_series_counters
  for select to authenticated using (public.os_has_permission('studio.settings', 'view'));

drop policy if exists "Audit: audit viewers read" on public.os_audit_log;
create policy "Audit: audit viewers read" on public.os_audit_log
  for select to authenticated using (public.os_has_permission('studio.audit', 'view'));

-- Table privileges: nothing for the public key; reads and changes for logged-in users go through the policies above.
revoke all on public.departments, public.brands, public.brand_series, public.plants, public.os_modules,
  public.role_templates, public.role_template_permissions, public.user_access, public.user_permission_overrides,
  public.os_feature_flags, public.number_series, public.number_series_counters, public.os_audit_log from anon;
revoke insert, update, delete, truncate on public.os_audit_log, public.number_series_counters from authenticated;
revoke update, delete, truncate on public.os_audit_log from service_role;

insert into supabase_migrations.schema_migrations (version, name) values ('20261221100000', 'phase0_foundation');

-- ═════ 20261221110000_phase0_catalogue_files_notify.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261221110000') then raise exception 'Step already run: 20261221110000_phase0_catalogue_files_notify.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Minimal Stroke OS · Phase 0 (part 2): catalogue, finish masters, CRM history, file attachments, notifications
--
--   * ADDITIVE ONLY. No SalaryBox table is changed. In-app alerts are written into the existing
--     public.notifications table (insert only), so the current bell shows them.
--   * Safe to run more than once.
--   * Imported Odoo records keep their Odoo id in legacy_odoo_id, so the importer can re-run (upsert).
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════

-- New access module: the product catalogue and finish masters (everyone on staff reads it; Design edits it).
insert into public.os_modules (code, department_code, name, description, sort) values
  ('catalogue', 'design', 'Catalogue & finishes', 'Products, collections, finish masters and swatches', 135)
on conflict (code) do nothing;

insert into public.role_template_permissions (role_template_id, module_code, action, scope)
select rt.id, 'catalogue', a.action, 'all'
from public.role_templates rt
cross join (values ('view')) a(action)
where rt.user_type = 'staff' and rt.code not in ('helper_loader', 'factory_worker')
on conflict do nothing;

insert into public.role_template_permissions (role_template_id, module_code, action, scope)
select rt.id, 'catalogue', a.action, 'all'
from public.role_templates rt
cross join (values ('create'), ('edit'), ('approve'), ('export')) a(action)
where rt.code in ('gm', 'design_lead')
on conflict do nothing;

insert into public.role_template_permissions (role_template_id, module_code, action, scope)
select rt.id, 'catalogue', a.action, 'all'
from public.role_templates rt
cross join (values ('create'), ('edit')) a(action)
where rt.code in ('product_designer', 'digital_marketer')
on conflict do nothing;

-- Small key/value settings used by the engines below (quiet hours, digest times …). Edited in Admin Studio.
create table if not exists public.os_settings (
  key text primary key check (key ~ '^[a-z_]+(\.[a-z_]+)*$'),
  value jsonb not null,
  description text,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
insert into public.os_settings (key, value, description) values
  ('notify.quiet_hours', '{"start": "20:00", "end": "09:00", "tz": "Asia/Kolkata"}',
   'Non-urgent push and email held between these times'),
  ('notify.digest_times', '["13:00", "18:00"]', 'When digest alerts are sent (India time)')
on conflict (key) do nothing;

-- Row visibility by permission scope, for records that have an owner (leads, quotes, later orders).
--   all → everything · brand → my brands · branch → owners in my branches · team → me and everyone under me
--   own / plant → mine only. Records with no owner yet (e.g. imported history) need the 'all' scope.
create or replace function public.os_can_see_owned(p_module text, p_owner uuid, p_brand uuid default null)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  s text := public.os_permission_scope(p_module, 'view');
  mine public.user_access;
begin
  if me is null or s is null then
    return false;
  end if;
  if s = 'all' or p_owner = me then
    return true;
  end if;
  if p_owner is null and s <> 'brand' then
    return false;
  end if;
  select * into mine from public.user_access where user_id = me;
  if s = 'brand' then
    return p_brand is not null and p_brand = any (coalesce(mine.brand_ids, '{}'));
  elsif s = 'branch' then
    return exists (
      select 1 from public.profiles p
      where p.id = p_owner
        and (coalesce(cardinality(mine.branch_names), 0) = 0
             or p.branch = any (mine.branch_names)
             or p.multiple_branches && mine.branch_names));
  elsif s = 'team' then
    return exists (
      with recursive under(id, depth) as (
        select ua.user_id, 1 from public.user_access ua where ua.reports_to = me
        union
        select ua.user_id, u.depth + 1 from public.user_access ua join under u on ua.reports_to = u.id where u.depth < 8
      )
      select 1 from under where id = p_owner);
  end if;
  return false;
end;
$$;
revoke all on function public.os_can_see_owned(text, uuid, uuid) from public, anon;
grant execute on function public.os_can_see_owned(text, uuid, uuid) to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Finish masters (fabric, wicker/rope, powder coat, …) and the material slots a product can have
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.finish_families (
  code text primary key check (code ~ '^[a-z_]+$'),
  name text not null,
  sort int not null default 100
);
insert into public.finish_families (code, name, sort) values
  ('fabric', 'Fabric', 10),
  ('wicker_rope', 'Wicker / rope', 20),
  ('weaving_pattern', 'Weaving pattern', 30),
  ('powder_coat', 'Powder coating', 40),
  ('wood_type', 'Wood type', 50),
  ('wood_polish', 'Wood polish', 60),
  ('polish_type', 'Polish type', 70),
  ('stone', 'Stone', 80),
  ('glass', 'Glass', 90)
on conflict (code) do nothing;

create table if not exists public.finish_options (
  id uuid primary key default gen_random_uuid(),
  family_code text not null references public.finish_families(code),
  code text,                                         -- our own-label shade code, e.g. MS 09 (set by Design)
  name text not null,
  maker text,                                        -- Agora, Rehau, Minimal Stroke (own label) …
  vendor_code text,                                  -- the vendor's code, printed on POs only
  notes text,
  image_path text,                                   -- Storage path in the os-catalogue bucket
  is_active boolean not null default true,
  is_discontinued boolean not null default false,
  sort int not null default 100,
  legacy_odoo_model text,
  legacy_odoo_id int,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (legacy_odoo_model, legacy_odoo_id)
);
create index if not exists finish_options_family on public.finish_options (family_code, is_active, name);

create table if not exists public.material_slots (
  key text primary key check (key ~ '^[a-z0-9_]+$'),
  family_code text not null references public.finish_families(code),
  name text not null,
  sort int not null default 100
);
insert into public.material_slots (key, family_code, name, sort) values
  ('base_fabric_1', 'fabric', 'Base fabric (primary)', 10),
  ('base_fabric_2', 'fabric', 'Base fabric (secondary)', 11),
  ('base_fabric_3', 'fabric', 'Base fabric (tertiary)', 12),
  ('base_piping_1', 'fabric', 'Base piping (primary)', 13),
  ('base_piping_2', 'fabric', 'Base piping (secondary)', 14),
  ('base_piping_3', 'fabric', 'Base piping (tertiary)', 15),
  ('back_fabric_1', 'fabric', 'Back fabric (primary)', 20),
  ('back_fabric_2', 'fabric', 'Back fabric (secondary)', 21),
  ('back_fabric_3', 'fabric', 'Back fabric (tertiary)', 22),
  ('back_piping_1', 'fabric', 'Back piping', 23),
  ('pillow_1', 'fabric', 'Pillow 1', 30),
  ('pillow_2', 'fabric', 'Pillow 2', 31),
  ('pillow_3', 'fabric', 'Pillow 3', 32),
  ('pillow_4', 'fabric', 'Pillow 4', 33),
  ('pillow_5', 'fabric', 'Pillow 5', 34),
  ('wicker_rope_1', 'wicker_rope', 'Wicker / rope (primary)', 40),
  ('wicker_rope_2', 'wicker_rope', 'Wicker / rope (secondary)', 41),
  ('wicker_rope_3', 'wicker_rope', 'Wicker / rope (tertiary)', 42),
  ('weaving_pattern', 'weaving_pattern', 'Weaving pattern', 50),
  ('powder_coat', 'powder_coat', 'Powder coating', 60),
  ('wood_type', 'wood_type', 'Wood type', 70),
  ('wood_polish', 'wood_polish', 'Wood polish', 71),
  ('polish_type', 'polish_type', 'Polish type', 72),
  ('stone', 'stone', 'Stone', 80),
  ('glass', 'glass', 'Glass', 90)
on conflict (key) do nothing;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Catalogue: brand → series → collection → product
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.product_categories (
  id uuid primary key default gen_random_uuid(),
  parent_id uuid references public.product_categories(id) on delete set null,
  name text not null,
  full_name text,
  hsn_code text,
  gst_rate numeric(5,2),
  sort int not null default 100,
  is_active boolean not null default true,
  legacy_odoo_id int unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

create table if not exists public.collections (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid not null references public.brands(id),
  series_id uuid references public.brand_series(id),
  code text not null check (code ~ '^[A-Z0-9]{2,10}$'),
  name text not null,
  tagline text,
  sort int not null default 100,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (brand_id, code)
);

create table if not exists public.products (
  id uuid primary key default gen_random_uuid(),
  code text unique,                                  -- generated, e.g. MS-REVA-2S (set during catalogue clean-up)
  legacy_code text,                                  -- Odoo internal reference, still searchable
  name text not null,
  description text,
  brand_id uuid references public.brands(id),
  series_id uuid references public.brand_series(id),
  collection_id uuid references public.collections(id),
  category_id uuid references public.product_categories(id),
  product_type text not null default 'made' check (product_type in ('made', 'traded', 'spare', 'service')),
  mrp numeric(12,2),
  price_includes_gst boolean not null default true,
  gst_rate numeric(5,2) not null default 18,
  hsn_code text,
  dims jsonb not null default '{}',                  -- {"l":..,"w":..,"h":..,"sh":..,"bh":..,"dia":..} in mm
  image_path text,                                   -- os-catalogue bucket
  is_catalogue boolean not null default false,       -- false = one-off quote item (kept for history)
  archived boolean not null default false,
  use_count int not null default 0,                  -- quote lines that used it (import metric)
  source text not null default 'manual' check (source in ('manual', 'odoo', 'cost_sheet', 'urban_jula')),
  legacy_odoo_id int unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index if not exists products_catalogue on public.products (is_catalogue, archived, name);
create index if not exists products_brand on public.products (brand_id, series_id, collection_id);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Contacts, leads, quotes (history from Odoo now; the live Sales module builds on these in Phase 1)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.contacts (
  id uuid primary key default gen_random_uuid(),
  kind text not null default 'customer'
    check (kind in ('customer', 'architect', 'interior_designer', 'partner', 'vendor', 'other')),
  is_company boolean not null default false,
  parent_id uuid references public.contacts(id) on delete set null,     -- person → company
  name text not null,
  job_title text,
  phone text,
  email text,
  street text,
  city text,
  state text,
  pincode text,
  country text default 'India',
  gstin text,
  lead_source text,
  client_type text,
  notes text,
  scope text not null default 'main' check (scope in ('main', 'archive')),  -- archive = Aparna, Wolf Indore
  archived boolean not null default false,
  legacy_odoo_id int unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index if not exists contacts_name on public.contacts (lower(name));
create index if not exists contacts_phone on public.contacts (phone);

create table if not exists public.leads (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  contact_id uuid references public.contacts(id) on delete set null,
  owner_id uuid references public.profiles(id) on delete set null,
  legacy_owner_name text,
  brand_id uuid references public.brands(id),
  segment text,
  source text,
  stage text,
  kind text not null default 'lead' check (kind in ('lead', 'opportunity')),
  city text,
  expected_value numeric(14,2),
  probability numeric(5,2),
  lost_reason text,
  deadline date,
  closed_at timestamptz,
  archived boolean not null default false,
  scope text not null default 'main' check (scope in ('main', 'archive')),
  legacy_odoo_id int unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index if not exists leads_owner on public.leads (owner_id, archived);

create table if not exists public.quotes (
  id uuid primary key default gen_random_uuid(),
  number text unique,                                -- new numbering (MS/QT/26-27/0001); null for imported
  legacy_number text,                                -- Odoo S01456
  lead_id uuid references public.leads(id) on delete set null,
  contact_id uuid references public.contacts(id) on delete set null,
  salesperson_id uuid references public.profiles(id) on delete set null,
  legacy_salesperson_name text,
  brand_id uuid references public.brands(id),        -- selling brand (header, T&C, prefix)
  quote_type text check (quote_type in ('selection', 'primary', 'for_approval', 'final_approved')),
  state text not null default 'draft' check (state in ('draft', 'sent', 'confirmed', 'cancelled')),
  quote_date date,
  valid_until date,
  price_includes_gst boolean not null default true,
  total_mrp numeric(14,2),
  discount_pct numeric(6,2),
  amount_untaxed numeric(14,2),
  amount_total numeric(14,2),
  site_city text,
  customer_ref text,
  archived boolean not null default false,
  scope text not null default 'main' check (scope in ('main', 'archive')),
  legacy_odoo_id int unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index if not exists quotes_salesperson on public.quotes (salesperson_id, state);
create index if not exists quotes_lead on public.quotes (lead_id);

create table if not exists public.quote_lines (
  id uuid primary key default gen_random_uuid(),
  quote_id uuid not null references public.quotes(id) on delete cascade,
  sort int not null default 0,
  line_kind text not null default 'product' check (line_kind in ('product', 'section', 'note')),
  product_id uuid references public.products(id),
  description text,
  qty numeric(12,3) not null default 1,
  unit_mrp numeric(12,2),
  discount_pct numeric(6,2) not null default 0,
  amount numeric(14,2),
  dims jsonb not null default '{}',
  placement text,
  customisation_required boolean not null default false,
  legacy_odoo_id int unique,
  created_at timestamptz not null default now()
);
create index if not exists quote_lines_quote on public.quote_lines (quote_id, sort);

-- One line can hold several material sets, each with its own quantity (e.g. 3 in Honey wicker, 5 in Balaji rope).
create table if not exists public.quote_line_material_sets (
  id uuid primary key default gen_random_uuid(),
  line_id uuid not null references public.quote_lines(id) on delete cascade,
  qty numeric(12,3) not null default 1,
  sort int not null default 0,
  note text,
  approved_at timestamptz,
  legacy_odoo_id int unique,
  created_at timestamptz not null default now()
);
create index if not exists quote_line_material_sets_line on public.quote_line_material_sets (line_id);

create table if not exists public.quote_material_choices (
  set_id uuid not null references public.quote_line_material_sets(id) on delete cascade,
  slot_key text not null references public.material_slots(key),
  finish_option_id uuid not null references public.finish_options(id),
  primary key (set_id, slot_key)
);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Import runs (reconciliation: counts read from the source vs written here)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.import_runs (
  id uuid primary key default gen_random_uuid(),
  source text not null,                              -- 'odoo', 'urban_jula', 'tally', 'cost_sheet'
  label text,
  masked boolean not null default false,             -- true on staging: customer details replaced
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  status text not null default 'running' check (status in ('running', 'ok', 'mismatch', 'failed')),
  counts jsonb not null default '{}',                -- {"leads": {"source": 1825, "written": 1825}, …}
  notes text
);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. File attachments (any record: lead, quote, order, partner, vendor, employee, …)
--    Upload flow: os_attachment_begin() checks access and reserves a path → the app uploads to that path
--    → os_attachment_commit(). Files are private; the app opens them with short-lived signed links.
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.attachment_entity_types (
  entity_type text primary key check (entity_type ~ '^[a-z_]+$'),
  module_code text not null references public.os_modules(code),
  table_name text                                    -- when set, the record must be visible to the user
);
insert into public.attachment_entity_types (entity_type, module_code, table_name) values
  ('lead', 'sales.leads', 'leads'),
  ('quote', 'sales.quotes', 'quotes'),
  ('contact', 'sales.leads', 'contacts'),
  ('product', 'catalogue', 'products'),
  ('finish_option', 'catalogue', 'finish_options'),
  ('order', 'sales.orders', null),
  ('partner', 'partners', null),
  ('vendor', 'purchase', null),
  ('employee', 'hr.attendance', null),
  ('design_job', 'design', null),
  ('company_document', 'studio.settings', null)
on conflict (entity_type) do nothing;

create table if not exists public.attachments (
  id uuid primary key default gen_random_uuid(),
  entity_type text not null references public.attachment_entity_types(entity_type),
  entity_id uuid not null,
  bucket text not null default 'os-files',
  path text not null unique,
  filename text not null,
  mime_type text,
  size_bytes bigint,
  label text,                                        -- e.g. "Customer drawing", "Client PO"
  version int not null default 1,
  supersedes_id uuid references public.attachments(id) on delete set null,
  status text not null default 'pending' check (status in ('pending', 'ready', 'deleted')),
  uploaded_by uuid default auth.uid(),
  legacy_odoo_id int unique,
  created_at timestamptz not null default now()
);
create index if not exists attachments_entity on public.attachments (entity_type, entity_id, status);

-- Is the record behind an attachment visible to the logged-in user for this action?
-- Each table's own visibility rule is repeated here (the function runs with owner rights, so it must not rely on RLS).
create or replace function public.os_entity_visible(p_entity_type text, p_entity_id uuid, p_action text default 'view')
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  t public.attachment_entity_types;
begin
  select * into t from public.attachment_entity_types where entity_type = p_entity_type;
  if not found or auth.uid() is null or not public.os_has_permission(t.module_code, p_action) then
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

create or replace function public.os_attachment_begin(
  p_entity_type text, p_entity_id uuid, p_filename text, p_mime text default null, p_size bigint default null,
  p_label text default null, p_supersedes uuid default null)
returns public.attachments
language plpgsql
security definer
set search_path = public
as $$
declare
  safe text := regexp_replace(coalesce(nullif(trim(p_filename), ''), 'file'), '[^A-Za-z0-9._-]+', '-', 'g');
  prev public.attachments;
  r public.attachments;
begin
  if auth.uid() is null then
    raise exception 'Please sign in' using errcode = '42501';
  end if;
  if not (public.os_entity_visible(p_entity_type, p_entity_id, 'edit')
          or public.os_entity_visible(p_entity_type, p_entity_id, 'create')) then
    raise exception 'You cannot add files to this record' using errcode = '42501';
  end if;
  if p_size is not null and p_size > 50 * 1024 * 1024 then
    raise exception 'Files can be at most 50 MB' using errcode = '22023';
  end if;
  if p_supersedes is not null then
    select * into prev from public.attachments
    where id = p_supersedes and entity_type = p_entity_type and entity_id = p_entity_id and status = 'ready';
    if not found then
      raise exception 'The file being replaced was not found on this record' using errcode = '22023';
    end if;
  end if;
  insert into public.attachments (entity_type, entity_id, path, filename, mime_type, size_bytes, label,
                                  version, supersedes_id, uploaded_by)
  values (p_entity_type, p_entity_id,
          p_entity_type || '/' || p_entity_id || '/' || gen_random_uuid() || '-' || left(safe, 120),
          p_filename, p_mime, p_size, coalesce(p_label, prev.label),
          coalesce(prev.version, 0) + 1, prev.id, auth.uid())
  returning * into r;
  return r;
end;
$$;

create or replace function public.os_attachment_commit(p_id uuid)
returns public.attachments
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.attachments;
begin
  update public.attachments a set status = 'ready'
  where a.id = p_id and a.uploaded_by = auth.uid() and a.status = 'pending'
    and exists (select 1 from storage.objects o where o.bucket_id = a.bucket and o.name = a.path)
  returning * into r;
  if not found then
    raise exception 'Upload not found or not finished' using errcode = '22023';
  end if;
  return r;
end;
$$;

create or replace function public.os_attachment_remove(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a public.attachments;
begin
  select * into a from public.attachments where id = p_id and status <> 'deleted';
  if not found or not public.os_entity_visible(a.entity_type, a.entity_id, 'delete') then
    raise exception 'You cannot remove this file' using errcode = '42501';
  end if;
  update public.attachments set status = 'deleted' where id = p_id;  -- kept for the audit trail
end;
$$;
revoke all on function public.os_attachment_begin(text, uuid, text, text, bigint, text, uuid) from public, anon;
revoke all on function public.os_attachment_commit(uuid) from public, anon;
revoke all on function public.os_attachment_remove(uuid) from public, anon;
grant execute on function public.os_attachment_begin(text, uuid, text, text, bigint, text, uuid) to authenticated;
grant execute on function public.os_attachment_commit(uuid) to authenticated;
grant execute on function public.os_attachment_remove(uuid) to authenticated;

-- Private buckets. os-files: record attachments. os-catalogue: product photos and finish swatches.
insert into storage.buckets (id, name, public, file_size_limit)
values ('os-files', 'os-files', false, 52428800), ('os-catalogue', 'os-catalogue', false, 10485760)
on conflict (id) do update set public = false;

drop policy if exists "OS files: open when the record is visible" on storage.objects;
create policy "OS files: open when the record is visible" on storage.objects
  for select to authenticated
  using (bucket_id = 'os-files' and exists (
    select 1 from public.attachments a
    where a.bucket = 'os-files' and a.path = storage.objects.name
      and (a.status = 'ready' or (a.status = 'pending' and a.uploaded_by = auth.uid()))));

drop policy if exists "OS files: upload to a reserved path" on storage.objects;
create policy "OS files: upload to a reserved path" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'os-files' and exists (
    select 1 from public.attachments a
    where a.bucket = 'os-files' and a.path = storage.objects.name
      and a.status = 'pending' and a.uploaded_by = auth.uid()));

drop policy if exists "OS catalogue: staff with catalogue access open" on storage.objects;
create policy "OS catalogue: staff with catalogue access open" on storage.objects
  for select to authenticated
  using (bucket_id = 'os-catalogue' and public.os_has_permission('catalogue', 'view'));

drop policy if exists "OS catalogue: editors upload" on storage.objects;
create policy "OS catalogue: editors upload" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'os-catalogue' and public.os_has_permission('catalogue', 'edit'));

drop policy if exists "OS catalogue: editors replace" on storage.objects;
create policy "OS catalogue: editors replace" on storage.objects
  for update to authenticated
  using (bucket_id = 'os-catalogue' and public.os_has_permission('catalogue', 'edit'));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Notifications: events → rules → recipients → in-app now, push/email through the outbox
--    (quiet hours and digests apply to non-urgent push/email; urgent alerts always go at once)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.notification_events (
  key text primary key check (key ~ '^[a-z_]+(\.[a-z_]+)+$'),
  module_code text references public.os_modules(code),
  name text not null,
  description text,
  urgent boolean not null default false,
  default_channels text[] not null default '{in_app,push}',
  sort int not null default 100
);
insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('studio.access_changed', 'studio.users', 'Access changed', 'Someone''s role or permissions were changed', false, 10),
  ('studio.deactivation_requested', 'studio.users', 'Deactivation requested', 'HR asked to deactivate a login', true, 11),
  ('sales.lead_assigned', 'sales.leads', 'Lead assigned', 'A lead was assigned to you', false, 20),
  ('sales.lead_sla_missed', 'sales.leads', 'Lead response SLA missed', 'A new lead was not contacted in time', true, 21),
  ('sales.followup_overdue', 'sales.leads', 'Follow-up overdue', 'A follow-up date passed with no activity', false, 22),
  ('sales.discount_approval', 'sales.quotes', 'Discount needs approval', 'A quote is above the person''s discount limit', true, 30),
  ('sales.quote_expiring', 'sales.quotes', 'Quote about to expire', 'A sent quote expires in 2 days', false, 31),
  ('costing.request_new', 'costing', 'New costing request', 'Sales asked for a custom item to be costed', false, 40),
  ('costing.request_done', 'costing', 'Costing ready', 'Your costing request has a price', false, 41),
  ('costing.request_overdue', 'costing', 'Costing request overdue', 'A costing request passed its 24-hour target', true, 42),
  ('catalogue.finish_change', 'catalogue', 'Finish option add/retire', 'A finish option is waiting for GM approval', false, 50),
  ('system.import_finished', 'studio.settings', 'Import finished', 'A data import finished (with counts)', false, 90)
on conflict (key) do nothing;

create table if not exists public.notification_rules (
  id uuid primary key default gen_random_uuid(),
  event_key text not null references public.notification_events(key) on delete cascade,
  audience_type text not null check (audience_type in
    ('owner', 'owner_manager', 'role', 'department', 'user', 'super_admin')),
  audience_value text,                               -- role code, department code or user id
  channels text[] not null default '{in_app,push}' check (channels <@ array['in_app', 'push', 'email']),
  delay_minutes int not null default 0 check (delay_minutes between 0 and 10080),
  is_active boolean not null default true,
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (audience_type in ('owner', 'owner_manager', 'super_admin') or audience_value is not null)
);
create index if not exists notification_rules_event on public.notification_rules (event_key) where is_active;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('studio.access_changed', 'owner', null, '{in_app}'),
  ('studio.deactivation_requested', 'super_admin', null, '{in_app,push,email}'),
  ('sales.lead_assigned', 'owner', null, '{in_app,push}'),
  ('sales.lead_sla_missed', 'owner_manager', null, '{in_app,push}'),
  ('sales.followup_overdue', 'owner', null, '{in_app,push}'),
  ('sales.discount_approval', 'owner_manager', null, '{in_app,push}'),
  ('sales.quote_expiring', 'owner', null, '{in_app}'),
  ('costing.request_new', 'role', 'cost_accountant', '{in_app,push}'),
  ('costing.request_done', 'owner', null, '{in_app,push}'),
  ('costing.request_overdue', 'role', 'gm', '{in_app,push,email}'),
  ('catalogue.finish_change', 'role', 'gm', '{in_app,push}'),
  ('system.import_finished', 'super_admin', null, '{in_app}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key);

create table if not exists public.notification_prefs (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  delivery text not null default 'instant' check (delivery in ('instant', 'digest')),
  email_enabled boolean not null default true,
  push_enabled boolean not null default true,
  updated_at timestamptz not null default now()
);

create table if not exists public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade default auth.uid(),
  endpoint text not null unique,
  p256dh text not null,
  auth_key text not null,
  device_label text,
  created_at timestamptz not null default now(),
  last_used_at timestamptz
);

create table if not exists public.notification_outbox (
  id bigint generated always as identity primary key,
  event_key text references public.notification_events(key) on delete set null,
  user_id uuid not null references public.profiles(id) on delete cascade,
  channel text not null check (channel in ('in_app', 'push', 'email')),
  title text not null,
  body text,
  link text,
  entity_type text,
  entity_id uuid,
  urgent boolean not null default false,
  digest boolean not null default false,
  scheduled_for timestamptz not null default now(),
  status text not null default 'queued' check (status in ('queued', 'sending', 'sent', 'failed', 'skipped')),
  attempts int not null default 0,
  last_error text,
  created_at timestamptz not null default now(),
  sent_at timestamptz
);
create index if not exists notification_outbox_due on public.notification_outbox (scheduled_for) where status = 'queued';
create index if not exists notification_outbox_user on public.notification_outbox (user_id, created_at desc);

-- When may a non-urgent alert go out? Instant users: now, unless it is quiet hours (then at the end of them).
-- Digest users: the next digest time. All in India time unless the settings say otherwise.
create or replace function public.os_notify_send_time(p_user uuid, p_urgent boolean, p_at timestamptz default now())
returns table (send_at timestamptz, is_digest boolean)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  qh jsonb := coalesce((select value from public.os_settings where key = 'notify.quiet_hours'),
                       '{"start":"20:00","end":"09:00","tz":"Asia/Kolkata"}');
  tz text := coalesce(qh ->> 'tz', 'Asia/Kolkata');
  q_start time := (qh ->> 'start')::time;
  q_end time := (qh ->> 'end')::time;
  local_ts timestamp := p_at at time zone tz;
  t time := local_ts::time;
  d date := local_ts::date;
  digest_times time[];
  mode text := coalesce((select delivery from public.notification_prefs where user_id = p_user), 'instant');
  next_ts timestamp;
  in_quiet boolean;
begin
  if p_urgent then
    return query select p_at, false;
    return;
  end if;
  if mode = 'digest' then
    select coalesce(array_agg(x::time order by x::time), array['13:00'::time, '18:00'::time]) into digest_times
    from jsonb_array_elements_text(coalesce((select value from public.os_settings where key = 'notify.digest_times'),
                                            '["13:00","18:00"]')) x;
    select min(d + dt) into next_ts from unnest(digest_times) dt where d + dt > local_ts;
    if next_ts is null then
      next_ts := d + 1 + digest_times[1];
    end if;
    return query select (next_ts at time zone tz), true;
    return;
  end if;
  in_quiet := case when q_start > q_end then t >= q_start or t < q_end else t >= q_start and t < q_end end;
  if not in_quiet then
    return query select p_at, false;
    return;
  end if;
  next_ts := case when t < q_end then d + q_end else d + 1 + q_end end;
  return query select (next_ts at time zone tz), false;
end;
$$;

-- Who receives an event? Resolves one rule into profile ids.
create or replace function public.os_notify_recipients(p_rule public.notification_rules, p_owner uuid)
returns setof uuid
language sql
stable
security definer
set search_path = public
as $$
  select distinct r.id from (
    select p_owner as id where p_rule.audience_type = 'owner'
    union all
    select ua.reports_to from public.user_access ua
      where p_rule.audience_type = 'owner_manager' and ua.user_id = p_owner and ua.reports_to is not null
    union all
    select ua.user_id from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
      where p_rule.audience_type = 'role' and rt.code = p_rule.audience_value and ua.is_active
    union all
    select ua.user_id from public.user_access ua
      where p_rule.audience_type = 'department' and ua.department_code = p_rule.audience_value and ua.is_active
    union all
    select p.id from public.profiles p
      where p_rule.audience_type = 'user' and p.id::text = p_rule.audience_value
    union all
    select p.id from public.profiles p
      where p_rule.audience_type = 'super_admin' and p.role = 'Super Admin'
  ) r
  join public.profiles p on p.id = r.id
  where r.id is not null;
$$;

-- Raise an event. Called by database triggers and server code (service role); returns how many alerts were queued.
create or replace function public.os_notify(
  p_event text, p_title text, p_body text default null, p_link text default null,
  p_owner uuid default null, p_entity_type text default null, p_entity_id uuid default null,
  p_only_rule uuid default null)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  ev public.notification_events;
  rule public.notification_rules;
  uid uuid;
  ch text;
  st record;
  prefs public.notification_prefs;
  n int := 0;
  seen text[] := '{}';
begin
  select * into ev from public.notification_events where key = p_event;
  if not found then
    raise exception 'Unknown notification event %', p_event using errcode = '22023';
  end if;
  for rule in select * from public.notification_rules
              where event_key = p_event and is_active and (p_only_rule is null or id = p_only_rule)
  loop
    for uid in select * from public.os_notify_recipients(rule, p_owner)
    loop
      select * into prefs from public.notification_prefs where user_id = uid;
      foreach ch in array rule.channels
      loop
        continue when (uid::text || ch) = any (seen);           -- one alert per person per channel
        seen := seen || (uid::text || ch);
        if ch = 'in_app' then
          insert into public.notifications (user_id, title, message, type)
          values (uid, p_title, coalesce(p_body, ''), case when ev.urgent then 'Urgent' else 'Info' end);
          insert into public.notification_outbox (event_key, user_id, channel, title, body, link, entity_type,
                                                  entity_id, urgent, status, sent_at)
          values (p_event, uid, 'in_app', p_title, p_body, p_link, p_entity_type, p_entity_id, ev.urgent, 'sent', now());
        else
          if (ch = 'push' and prefs.push_enabled is false) or (ch = 'email' and prefs.email_enabled is false) then
            continue;
          end if;
          select * into st from public.os_notify_send_time(uid, ev.urgent, now() + make_interval(mins => rule.delay_minutes));
          insert into public.notification_outbox (event_key, user_id, channel, title, body, link, entity_type,
                                                  entity_id, urgent, digest, scheduled_for)
          values (p_event, uid, ch, p_title, p_body, p_link, p_entity_type, p_entity_id, ev.urgent,
                  st.is_digest, st.send_at);
        end if;
        n := n + 1;
      end loop;
    end loop;
  end loop;
  return n;
end;
$$;

-- Admin Studio "Send test": runs one rule with the caller as the record owner.
create or replace function public.os_notify_test(p_rule uuid)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.notification_rules;
begin
  if not public.os_has_permission('studio.settings', 'edit') then
    raise exception 'Only settings editors can send test alerts' using errcode = '42501';
  end if;
  select * into r from public.notification_rules where id = p_rule;
  if not found then
    raise exception 'Rule not found' using errcode = '22023';
  end if;
  return public.os_notify(r.event_key, 'Test: ' || (select name from public.notification_events where key = r.event_key),
                          'This is a test alert from Admin Studio.', '/studio/notifications', auth.uid(),
                          null, null, p_rule);
end;
$$;

-- The dispatcher (server, service role) claims due push/email alerts, then reports each result.
create or replace function public.os_outbox_claim(p_limit int default 100)
returns setof public.notification_outbox
language sql
security definer
set search_path = public
as $$
  update public.notification_outbox o set status = 'sending', attempts = o.attempts + 1
  where o.id in (
    select id from public.notification_outbox
    where status = 'queued' and scheduled_for <= now() and channel in ('push', 'email')
    order by scheduled_for, id
    limit greatest(1, least(p_limit, 500))
    for update skip locked)
  returning o.*;
$$;

create or replace function public.os_outbox_mark(p_ids bigint[], p_ok boolean, p_error text default null)
returns void
language sql
security definer
set search_path = public
as $$
  update public.notification_outbox
  set status = case when p_ok then 'sent' when attempts >= 5 then 'failed' else 'queued' end,
      sent_at = case when p_ok then now() end,
      last_error = case when p_ok then null else left(p_error, 500) end,
      scheduled_for = case when p_ok then scheduled_for else now() + make_interval(mins => 5 * attempts) end
  where id = any (p_ids) and status = 'sending';
$$;

revoke all on function public.os_notify_send_time(uuid, boolean, timestamptz) from public, anon, authenticated;
revoke all on function public.os_notify_recipients(public.notification_rules, uuid) from public, anon, authenticated;
revoke all on function public.os_notify(text, text, text, text, uuid, text, uuid, uuid) from public, anon, authenticated;
revoke all on function public.os_outbox_claim(int) from public, anon, authenticated;
revoke all on function public.os_outbox_mark(bigint[], boolean, text) from public, anon, authenticated;
revoke all on function public.os_notify_test(uuid) from public, anon;
grant execute on function public.os_notify_send_time(uuid, boolean, timestamptz) to service_role;
grant execute on function public.os_notify_recipients(public.notification_rules, uuid) to service_role;
grant execute on function public.os_notify(text, text, text, text, uuid, text, uuid, uuid) to service_role;
grant execute on function public.os_outbox_claim(int) to service_role;
grant execute on function public.os_outbox_mark(bigint[], boolean, text) to service_role;
grant execute on function public.os_notify_test(uuid) to authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Audit, touch triggers, row-level security, grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$
declare
  t record;
begin
  for t in select * from (values
      ('os_settings', 'key', true, true),
      ('finish_options', 'id', true, true),
      ('product_categories', 'id', true, true),
      ('collections', 'id', true, true),
      ('products', 'id', true, true),
      ('contacts', 'id', true, false),
      ('leads', 'id', true, false),
      ('quotes', 'id', true, false),
      ('notification_rules', 'id', true, true),
      ('notification_events', 'key', false, true),
      ('attachments', 'id', false, true)
    ) as x(tbl, key_col, has_updated, audited)
  loop
    if t.audited then
      execute format('drop trigger if exists os_audit on public.%I', t.tbl);
      execute format('create trigger os_audit after insert or update or delete on public.%I
                      for each row execute function public.os_audit_trigger(%L)', t.tbl, t.key_col);
    end if;
    if t.has_updated then
      execute format('drop trigger if exists os_touch on public.%I', t.tbl);
      execute format('create trigger os_touch before update on public.%I
                      for each row execute function public.os_touch_updated()', t.tbl);
    end if;
  end loop;
end $$;

-- notification_prefs has updated_at only (no updated_by)
create or replace function public.os_touch_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;
drop trigger if exists os_touch on public.notification_prefs;
create trigger os_touch before update on public.notification_prefs
  for each row execute function public.os_touch_updated_at();

do $$
declare
  t text;
begin
  foreach t in array array['os_settings', 'finish_families', 'finish_options', 'material_slots', 'product_categories',
                           'collections', 'products', 'contacts', 'leads', 'quotes', 'quote_lines',
                           'quote_line_material_sets', 'quote_material_choices', 'import_runs',
                           'attachment_entity_types', 'attachments', 'notification_events', 'notification_rules',
                           'notification_prefs', 'push_subscriptions', 'notification_outbox']
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
  end loop;

  -- Small reference lists: everyone logged in reads.
  foreach t in array array['os_settings', 'finish_families', 'material_slots', 'attachment_entity_types',
                           'notification_events']
  loop
    execute format('drop policy if exists "Read: logged in" on public.%I', t);
    execute format('create policy "Read: logged in" on public.%I for select to authenticated using (true)', t);
  end loop;
  foreach t in array array['os_settings', 'notification_events', 'notification_rules']
  loop
    execute format('drop policy if exists "Change: settings editors" on public.%I', t);
    execute format('create policy "Change: settings editors" on public.%I for all to authenticated
                    using (public.os_has_permission(''studio.settings'', ''edit''))
                    with check (public.os_has_permission(''studio.settings'', ''edit''))', t);
  end loop;

  -- Catalogue: anyone with catalogue access reads; editors change.
  foreach t in array array['finish_options', 'product_categories', 'collections', 'products']
  loop
    execute format('drop policy if exists "Read: catalogue viewers" on public.%I', t);
    execute format('create policy "Read: catalogue viewers" on public.%I for select to authenticated
                    using (public.os_has_permission(''catalogue'', ''view''))', t);
    execute format('drop policy if exists "Change: catalogue editors" on public.%I', t);
    execute format('create policy "Change: catalogue editors" on public.%I for all to authenticated
                    using (public.os_has_permission(''catalogue'', ''edit''))
                    with check (public.os_has_permission(''catalogue'', ''edit''))', t);
  end loop;
end $$;

drop policy if exists "Read: settings viewers" on public.notification_rules;
create policy "Read: settings viewers" on public.notification_rules
  for select to authenticated using (public.os_has_permission('studio.settings', 'view'));

-- Contacts hold customer details: only people who see all leads, Accounts and Partners managers read them for now.
-- (Phase 1 adds per-lead access with masked phone numbers for everyone else.)
drop policy if exists "Contacts: all-leads viewers, accounts, partners" on public.contacts;
create policy "Contacts: all-leads viewers, accounts, partners" on public.contacts
  for select to authenticated
  using (public.os_permission_scope('sales.leads', 'view') = 'all'
         or public.os_has_permission('accounts', 'view')
         or (kind in ('architect', 'interior_designer', 'partner') and public.os_has_permission('partners', 'view')));
drop policy if exists "Contacts: all-leads editors change" on public.contacts;
create policy "Contacts: all-leads editors change" on public.contacts
  for all to authenticated
  using (public.os_permission_scope('sales.leads', 'edit') = 'all')
  with check (public.os_permission_scope('sales.leads', 'edit') = 'all');

drop policy if exists "Leads: by scope" on public.leads;
create policy "Leads: by scope" on public.leads
  for select to authenticated using (public.os_can_see_owned('sales.leads', owner_id, brand_id));
drop policy if exists "Leads: all-scope editors change" on public.leads;
create policy "Leads: all-scope editors change" on public.leads
  for all to authenticated
  using (public.os_permission_scope('sales.leads', 'edit') = 'all')
  with check (public.os_permission_scope('sales.leads', 'edit') = 'all');

drop policy if exists "Quotes: by scope" on public.quotes;
create policy "Quotes: by scope" on public.quotes
  for select to authenticated using (public.os_can_see_owned('sales.quotes', salesperson_id, brand_id));
drop policy if exists "Quotes: all-scope editors change" on public.quotes;
create policy "Quotes: all-scope editors change" on public.quotes
  for all to authenticated
  using (public.os_permission_scope('sales.quotes', 'edit') = 'all')
  with check (public.os_permission_scope('sales.quotes', 'edit') = 'all');

drop policy if exists "Quote lines: when the quote is visible" on public.quote_lines;
create policy "Quote lines: when the quote is visible" on public.quote_lines
  for select to authenticated using (exists (select 1 from public.quotes q where q.id = quote_id));
drop policy if exists "Quote lines: all-scope editors change" on public.quote_lines;
create policy "Quote lines: all-scope editors change" on public.quote_lines
  for all to authenticated
  using (public.os_permission_scope('sales.quotes', 'edit') = 'all')
  with check (public.os_permission_scope('sales.quotes', 'edit') = 'all');

drop policy if exists "Material sets: when the line is visible" on public.quote_line_material_sets;
create policy "Material sets: when the line is visible" on public.quote_line_material_sets
  for select to authenticated using (exists (select 1 from public.quote_lines l where l.id = line_id));
drop policy if exists "Material sets: all-scope editors change" on public.quote_line_material_sets;
create policy "Material sets: all-scope editors change" on public.quote_line_material_sets
  for all to authenticated
  using (public.os_permission_scope('sales.quotes', 'edit') = 'all')
  with check (public.os_permission_scope('sales.quotes', 'edit') = 'all');

drop policy if exists "Material choices: when the set is visible" on public.quote_material_choices;
create policy "Material choices: when the set is visible" on public.quote_material_choices
  for select to authenticated
  using (exists (select 1 from public.quote_line_material_sets s where s.id = set_id));
drop policy if exists "Material choices: all-scope editors change" on public.quote_material_choices;
create policy "Material choices: all-scope editors change" on public.quote_material_choices
  for all to authenticated
  using (public.os_permission_scope('sales.quotes', 'edit') = 'all')
  with check (public.os_permission_scope('sales.quotes', 'edit') = 'all');

drop policy if exists "Import runs: settings viewers" on public.import_runs;
create policy "Import runs: settings viewers" on public.import_runs
  for select to authenticated using (public.os_has_permission('studio.settings', 'view'));

drop policy if exists "Attachments: when the record is visible" on public.attachments;
create policy "Attachments: when the record is visible" on public.attachments
  for select to authenticated
  using ((status = 'ready' or (status = 'pending' and uploaded_by = auth.uid()))
         and public.os_entity_visible(entity_type, entity_id, 'view'));

drop policy if exists "Alert settings: own" on public.notification_prefs;
create policy "Alert settings: own" on public.notification_prefs
  for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists "Push devices: own" on public.push_subscriptions;
create policy "Push devices: own" on public.push_subscriptions
  for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists "Outbox: own alerts or settings viewers" on public.notification_outbox;
create policy "Outbox: own alerts or settings viewers" on public.notification_outbox
  for select to authenticated
  using (user_id = auth.uid() or public.os_has_permission('studio.settings', 'view'));

-- Attachments and the outbox change only through the functions above; import runs only through the server.
revoke insert, update, delete, truncate on public.attachments, public.notification_outbox, public.import_runs
  from authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20261221110000', 'phase0_catalogue_files_notify');

-- ═════ 20261222100000_phase1a_sales.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261222100000') then raise exception 'Step already run: 20261222100000_phase1a_sales.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Minimal Stroke OS · Phase 1a: sales pipeline, leads, follow-ups, quotes and discount approvals
-- Staging first. Additive only: new tables, new columns on ERP tables from Phase 0, no SalaryBox table changes.
-- Safe to run twice.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 0. Who may act on a record owned by someone (same scopes as os_can_see_owned, for any action)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_can_act_owned(p_module text, p_action text, p_owner uuid, p_brand uuid default null)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  s text := public.os_permission_scope(p_module, p_action);
  mine public.user_access;
begin
  if me is null or s is null then
    return false;
  end if;
  if s = 'all' or p_owner = me then
    return true;
  end if;
  if p_owner is null and s <> 'brand' then
    return false;
  end if;
  select * into mine from public.user_access where user_id = me;
  if s = 'brand' then
    return p_brand is not null and p_brand = any (coalesce(mine.brand_ids, '{}'));
  elsif s = 'branch' then
    return exists (
      select 1 from public.profiles p
      where p.id = p_owner
        and (coalesce(cardinality(mine.branch_names), 0) = 0
             or p.branch = any (mine.branch_names)
             or p.multiple_branches && mine.branch_names));
  elsif s = 'team' then
    return public.os_is_manager_of(me, p_owner);
  end if;
  return false;
end;
$$;

-- Is p_manager above p_user in the reporting chain (any depth up to 8)?
create or replace function public.os_is_manager_of(p_manager uuid, p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  with recursive up(id, depth) as (
    select ua.reports_to, 1 from public.user_access ua where ua.user_id = p_user and ua.reports_to is not null
    union
    select ua.reports_to, u.depth + 1 from public.user_access ua join up u on ua.user_id = u.id
    where ua.reports_to is not null and u.depth < 8
  )
  select p_manager is not null and p_user is not null and exists (select 1 from up where id = p_manager);
$$;

revoke all on function public.os_is_manager_of(uuid, uuid) from public, anon;
revoke all on function public.os_can_act_owned(text, text, uuid, uuid) from public, anon;
grant execute on function public.os_is_manager_of(uuid, uuid) to authenticated, service_role;
grant execute on function public.os_can_act_owned(text, text, uuid, uuid) to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Sales settings (editable in Admin Studio; every staff member can read them)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.lead_stages (
  code text primary key check (code ~ '^[a-z0-9_]+$'),
  name text not null,
  sort int not null default 100,
  probability numeric(5,2) not null default 0,
  is_closed boolean not null default false,
  is_won boolean not null default false,
  is_active boolean not null default true
);
insert into public.lead_stages (code, name, sort, probability, is_closed, is_won) values
  ('new', 'New enquiry', 10, 10, false, false),
  ('qualified', 'Qualified', 20, 20, false, false),
  ('site_visit', 'Site visit', 30, 35, false, false),
  ('quote_sent', 'Quote sent', 40, 50, false, false),
  ('negotiation', 'Negotiation', 50, 70, false, false),
  ('won', 'Won', 90, 100, true, true),
  ('lost', 'Lost', 95, 0, true, false)
on conflict (code) do nothing;

create table if not exists public.sales_segments (
  code text primary key check (code ~ '^[a-z0-9_]+$'),
  name text not null,
  quote_validity_days int not null default 15 check (quote_validity_days between 1 and 365),
  advance_pct numeric(5,2) not null default 50 check (advance_pct between 0 and 100),
  cover_page boolean not null default false,
  sort int not null default 100,
  is_active boolean not null default true
);
insert into public.sales_segments (code, name, quote_validity_days, advance_pct, cover_page, sort) values
  ('showroom', 'Showroom / retail', 15, 50, false, 10),
  ('b2b', 'B2B', 30, 70, true, 20),
  ('hospitality', 'Hospitality', 30, 70, true, 30),
  ('institutional', 'Institutional', 30, 70, true, 40),
  ('pmc', 'PMC', 30, 70, true, 50),
  ('architect_id', 'Architect / ID', 15, 50, false, 60)
on conflict (code) do nothing;

create table if not exists public.lead_sources (
  code text primary key check (code ~ '^[a-z0-9_]+$'),
  name text not null,
  sla_minutes int not null default 480 check (sla_minutes between 5 and 10080),   -- first response target
  sort int not null default 100,
  is_active boolean not null default true
);
insert into public.lead_sources (code, name, sla_minutes, sort) values
  ('walk_in', 'Showroom walk-in', 60, 10),
  ('meta_ads', 'Meta / Instagram ads', 60, 20),
  ('instagram_dm', 'Instagram DM', 60, 30),
  ('whatsapp', 'WhatsApp', 60, 40),
  ('website', 'Website form', 480, 50),
  ('email', 'Email', 480, 60),
  ('phone', 'Phone call', 240, 70),
  ('architect', 'Architect / ID referral', 240, 80),
  ('referral', 'Customer referral', 240, 90),
  ('exhibition', 'Exhibition / event', 480, 100),
  ('field_visit', 'Field visit', 480, 110),
  ('partner', 'Partner / franchise', 1440, 120),
  ('repeat', 'Repeat customer', 240, 130),
  ('other', 'Other', 480, 200)
on conflict (code) do nothing;

create table if not exists public.lost_reasons (
  code text primary key check (code ~ '^[a-z0-9_]+$'),
  name text not null,
  needs_note boolean not null default false,
  sort int not null default 100,
  is_active boolean not null default true
);
insert into public.lost_reasons (code, name, needs_note, sort) values
  ('price', 'Price / budget', false, 10),
  ('lead_time', 'Lead time', false, 20),
  ('competitor', 'Competitor or design', false, 30),
  ('no_response', 'No response / postponed', false, 40),
  ('other', 'Other (specify)', true, 90)
on conflict (code) do nothing;

-- Discount authority ladder (off MRP). Super Admin (the GM) is treated as GM level at least.
create table if not exists public.sales_discount_limits (
  role_code text primary key references public.role_templates(code) on delete cascade,
  max_pct numeric(5,2) not null check (max_pct between 0 and 100),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
insert into public.sales_discount_limits (role_code, max_pct) values
  ('field_sales', 15), ('asst_store_manager', 15), ('store_manager', 22),
  ('bdm', 30), ('sales_head', 40), ('gm', 50), ('md', 100)
on conflict (role_code) do nothing;

do $$
declare t text;
begin
  foreach t in array array['lead_stages', 'sales_segments', 'lead_sources', 'lost_reasons', 'sales_discount_limits'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('grant select on public.%I to authenticated', t);
    execute format('grant insert, update, delete on public.%I to authenticated', t);
    execute format('drop policy if exists "Read: signed-in staff" on public.%I', t);
    execute format('create policy "Read: signed-in staff" on public.%I for select to authenticated using (true)', t);
    execute format('drop policy if exists "Change: settings editors" on public.%I', t);
    execute format('create policy "Change: settings editors" on public.%I for all to authenticated
                    using (public.os_has_permission(''studio.settings'', ''edit''))
                    with check (public.os_has_permission(''studio.settings'', ''edit''))', t);
    execute format('drop trigger if exists os_audit on public.%I', t);
    execute format('create trigger os_audit after insert or update or delete on public.%I
                    for each row execute function public.os_audit_trigger(%L)', t,
                   case when t = 'sales_discount_limits' then 'role_code' else 'code' end);
  end loop;
end $$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Leads: pipeline fields, activity log, phone reveals
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.leads add column if not exists stage_code text references public.lead_stages(code);
alter table public.leads add column if not exists segment_code text references public.sales_segments(code);
alter table public.leads add column if not exists source_code text references public.lead_sources(code);
alter table public.leads add column if not exists lost_reason_code text references public.lost_reasons(code);
alter table public.leads add column if not exists lost_note text;
alter table public.leads add column if not exists temperature text check (temperature in ('hot', 'warm', 'cold'));
alter table public.leads add column if not exists product_interest text;
alter table public.leads add column if not exists architect_contact_id uuid references public.contacts(id) on delete set null;
alter table public.leads add column if not exists next_followup_at timestamptz;
alter table public.leads add column if not exists first_response_at timestamptz;
alter table public.leads add column if not exists last_activity_at timestamptz;
alter table public.leads add column if not exists sla_notified_at timestamptz;
alter table public.leads add column if not exists followup_notified_for timestamptz;
alter table public.leads add column if not exists created_by uuid references public.profiles(id) on delete set null;
alter table public.leads add column if not exists deleted_at timestamptz;

-- Odoo stage names → pipeline stages (the Odoo name stays in leads.stage for history)
update public.leads set stage_code = case
    when stage in ('Closed Lost') then 'lost'
    when stage in ('New Lead', 'Online Campaign Leads', 'B2B Leads & Opportunities') then 'new'
    when stage in ('Opportunities') then 'qualified'
    when stage in ('Field Visit Planned', 'Field Visit Done') then 'site_visit'
    when stage in ('Quotation', 'Selection Stage') then 'quote_sent'
    when stage ilike 'Quotations Has Blockage%' then 'negotiation'
    when stage is null then 'new'
    else 'won'                                -- Closed Won and the order-progress stages Odoo used after winning
  end
where stage_code is null;
update public.leads set lost_reason_code = case
    when lost_reason ilike '%budget%' or lost_reason ilike '%expensive%' then 'price'
    when lost_reason ilike '%another option%' then 'competitor'
    when lost_reason ilike '%plan dropped%' then 'no_response'
    else 'other' end,
  lost_note = coalesce(lost_note, lost_reason)
where lost_reason is not null and lost_reason_code is null;
update public.leads set source_code = 'repeat' where source = 'Lead Recall' and source_code is null;
alter table public.leads alter column stage_code set default 'new';

create index if not exists leads_pipeline on public.leads (stage_code, owner_id) where deleted_at is null and not archived;
create index if not exists leads_followup on public.leads (owner_id, next_followup_at) where deleted_at is null;
create index if not exists contacts_phone_digits on public.contacts (right(regexp_replace(coalesce(phone, ''), '\D', '', 'g'), 10));
create index if not exists contacts_email_lower on public.contacts (lower(email));

create table if not exists public.lead_activities (
  id uuid primary key default gen_random_uuid(),
  lead_id uuid not null references public.leads(id) on delete cascade,
  kind text not null check (kind in ('call', 'whatsapp', 'visit', 'meeting', 'email', 'note', 'stage', 'assign', 'quote')),
  body text,
  meta jsonb not null default '{}',
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists lead_activities_lead on public.lead_activities (lead_id, created_at desc);

create table if not exists public.contact_reveals (
  id bigserial primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  lead_id uuid references public.leads(id) on delete set null,
  contact_id uuid references public.contacts(id) on delete set null,
  revealed_at timestamptz not null default now()
);

alter table public.lead_activities enable row level security;
alter table public.contact_reveals enable row level security;
revoke all on public.lead_activities, public.contact_reveals from anon;
grant select on public.lead_activities, public.contact_reveals to authenticated;
revoke insert, update, delete on public.lead_activities, public.contact_reveals from authenticated;
drop policy if exists "Activities: when the lead is visible" on public.lead_activities;
create policy "Activities: when the lead is visible" on public.lead_activities
  for select to authenticated using (exists (select 1 from public.leads l where l.id = lead_id));
drop policy if exists "Reveals: own, or audit viewers" on public.contact_reveals;
create policy "Reveals: own, or audit viewers" on public.contact_reveals
  for select to authenticated using (user_id = auth.uid() or public.os_has_permission('studio.audit', 'view'));

-- Soft-deleted leads disappear for everyone except all-scope editors (who can restore them)
drop policy if exists "Leads: by scope" on public.leads;
create policy "Leads: by scope" on public.leads
  for select to authenticated
  using (public.os_can_see_owned('sales.leads', owner_id, brand_id)
         and (deleted_at is null or public.os_permission_scope('sales.leads', 'edit') = 'all'));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Phone privacy: full number for the owner, their managers, Accounts and the Super Admin; masked for others
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_phone_visible(p_owner uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and (
    p_owner = auth.uid()
    or public.os_is_manager_of(auth.uid(), p_owner)
    or public.os_has_permission('accounts', 'view')
    or public.is_super_admin(auth.uid()));
$$;

create or replace function public.os_mask_phone(p text)
returns text
language sql
immutable
as $$
  select case
    when p is null or btrim(p) = '' then null
    when length(regexp_replace(p, '\D', '', 'g')) < 4 then '•••'
    else '••••• •••' || right(regexp_replace(p, '\D', '', 'g'), 2)
  end;
$$;

create or replace function public.os_mask_email(p text)
returns text
language sql
immutable
as $$
  select case when p is null or position('@' in p) = 0 then p
              else left(p, 1) || '•••@' || split_part(p, '@', 2) end;
$$;

revoke all on function public.os_phone_visible(uuid) from public, anon;
grant execute on function public.os_phone_visible(uuid) to authenticated, service_role;
grant execute on function public.os_mask_phone(text), public.os_mask_email(text) to authenticated, service_role;

-- The lead list the app reads. Runs with the view owner's rights so it can join the contact, and applies the
-- lead visibility rule itself (same as the leads table policy). Phone and email are masked unless allowed.
create or replace view public.sales_lead_list as
select
  l.id, l.title, l.stage_code, l.segment_code, l.source_code, l.temperature, l.kind, l.product_interest,
  l.brand_id, b.code as brand_code, l.owner_id, coalesce(op.full_name, l.legacy_owner_name) as owner_name,
  l.contact_id, c.name as contact_name, c.is_company as contact_is_company,
  case when public.os_phone_visible(l.owner_id) then c.phone else public.os_mask_phone(c.phone) end as contact_phone,
  case when public.os_phone_visible(l.owner_id) then c.email else public.os_mask_email(c.email) end as contact_email,
  public.os_phone_visible(l.owner_id) as phone_visible,
  coalesce(l.city, c.city) as city, l.expected_value, l.probability, l.lost_reason_code, l.lost_note,
  l.next_followup_at, l.first_response_at, l.last_activity_at, l.deadline, l.closed_at,
  l.archived, l.scope, l.deleted_at, l.legacy_odoo_id, l.created_at, l.updated_at,
  l.architect_contact_id, ac.name as architect_name, l.stage as legacy_stage
from public.leads l
left join public.contacts c on c.id = l.contact_id
left join public.contacts ac on ac.id = l.architect_contact_id
left join public.profiles op on op.id = l.owner_id
left join public.brands b on b.id = l.brand_id
where public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id)
  and (l.deleted_at is null or public.os_permission_scope('sales.leads', 'edit') = 'all');

revoke all on public.sales_lead_list from anon, public;
grant select on public.sales_lead_list to authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Quotes: revisions, display options, approvals; product material slots
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.quotes add column if not exists parent_quote_id uuid references public.quotes(id) on delete set null;
alter table public.quotes add column if not exists revision int not null default 0;
alter table public.quotes add column if not exists segment_code text references public.sales_segments(code);
alter table public.quotes add column if not exists show_gst boolean not null default false;
alter table public.quotes add column if not exists show_total boolean not null default true;
alter table public.quotes add column if not exists show_unit_discounted boolean not null default true;
alter table public.quotes add column if not exists show_discount_total boolean not null default false;
alter table public.quotes add column if not exists cover_page boolean not null default false;
alter table public.quotes add column if not exists advance_pct numeric(5,2);
alter table public.quotes add column if not exists notes text;
alter table public.quotes add column if not exists max_line_discount numeric(6,2) not null default 0;
alter table public.quotes add column if not exists approval_status text not null default 'not_needed'
  check (approval_status in ('not_needed', 'needed', 'pending', 'approved', 'rejected'));
alter table public.quotes add column if not exists approved_discount_pct numeric(6,2);
alter table public.quotes add column if not exists sent_at timestamptz;
alter table public.quotes add column if not exists expiry_notified_at timestamptz;
alter table public.quotes add column if not exists created_by uuid references public.profiles(id) on delete set null;

alter table public.quote_lines add column if not exists brand_id uuid references public.brands(id);
alter table public.quote_lines add column if not exists mrp_overridden boolean not null default false;
alter table public.quote_lines add column if not exists customisation_note text;
alter table public.quote_lines add column if not exists option_group text;      -- Selection quotes: "Option A", "Option B"
alter table public.quote_lines add column if not exists gst_rate numeric(5,2) not null default 18;

create table if not exists public.quote_approvals (
  id uuid primary key default gen_random_uuid(),
  quote_id uuid not null references public.quotes(id) on delete cascade,
  requested_pct numeric(6,2) not null,
  requested_by uuid references public.profiles(id) on delete set null,
  request_note text,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'withdrawn')),
  decided_by uuid references public.profiles(id) on delete set null,
  decided_at timestamptz,
  decision_note text,
  created_at timestamptz not null default now()
);
create index if not exists quote_approvals_pending on public.quote_approvals (status, created_at) where status = 'pending';

create table if not exists public.product_material_slots (
  product_id uuid not null references public.products(id) on delete cascade,
  slot_key text not null references public.material_slots(key),
  primary key (product_id, slot_key)
);
-- Start from the slots each product actually used on imported quotes
insert into public.product_material_slots (product_id, slot_key)
select distinct l.product_id, c.slot_key
from public.quote_material_choices c
join public.quote_line_material_sets s on s.id = c.set_id
join public.quote_lines l on l.id = s.line_id
where l.product_id is not null
on conflict do nothing;

alter table public.quote_approvals enable row level security;
alter table public.product_material_slots enable row level security;
revoke all on public.quote_approvals, public.product_material_slots from anon;
grant select on public.quote_approvals, public.product_material_slots to authenticated;
revoke insert, update, delete on public.quote_approvals from authenticated;
grant insert, update, delete on public.product_material_slots to authenticated;
drop policy if exists "Approvals: when the quote is visible" on public.quote_approvals;
create policy "Approvals: when the quote is visible" on public.quote_approvals
  for select to authenticated using (exists (select 1 from public.quotes q where q.id = quote_id));
drop policy if exists "Read: catalogue viewers" on public.product_material_slots;
create policy "Read: catalogue viewers" on public.product_material_slots
  for select to authenticated using (public.os_has_permission('catalogue', 'view'));
drop policy if exists "Change: catalogue editors" on public.product_material_slots;
create policy "Change: catalogue editors" on public.product_material_slots
  for all to authenticated
  using (public.os_has_permission('catalogue', 'edit'))
  with check (public.os_has_permission('catalogue', 'edit'));

create or replace view public.sales_quote_list as
select
  q.id, q.number, q.legacy_number, q.quote_type, q.state, q.revision, q.parent_quote_id,
  q.lead_id, l.title as lead_title, q.contact_id, c.name as contact_name, coalesce(q.site_city, c.city) as city,
  q.salesperson_id, coalesce(sp.full_name, q.legacy_salesperson_name) as salesperson_name,
  q.brand_id, b.code as brand_code, b.name as brand_name, q.segment_code,
  q.quote_date, q.valid_until, q.total_mrp, q.discount_pct, q.amount_untaxed, q.amount_total,
  q.max_line_discount, q.approval_status, q.approved_discount_pct, q.sent_at, q.archived, q.scope,
  q.created_at, q.updated_at
from public.quotes q
left join public.leads l on l.id = q.lead_id
left join public.contacts c on c.id = q.contact_id
left join public.profiles sp on sp.id = q.salesperson_id
left join public.brands b on b.id = q.brand_id
where public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id);

revoke all on public.sales_quote_list from anon, public;
grant select on public.sales_quote_list to authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Notification events added in this phase
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('sales.discount_decided', 'sales.quotes', 'Discount approved or declined', 'Your discount request was decided', false, 32)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select 'sales.discount_decided', 'owner', null, '{in_app,push}'
where not exists (select 1 from public.notification_rules where event_key = 'sales.discount_decided');

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Server functions (every change to leads and quotes goes through these)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════

-- Discount limit of a person: highest of their role's ladder value; the Super Admin counts as GM at least.
create or replace function public.os_discount_limit(p_user uuid default null)
returns numeric
language sql
stable
security definer
set search_path = public
as $$
  with u as (select coalesce(p_user, auth.uid()) as id)
  select greatest(
    coalesce((select l.max_pct from public.user_access ua
              join public.role_templates rt on rt.id = ua.role_template_id
              join public.sales_discount_limits l on l.role_code = rt.code, u
              where ua.user_id = u.id and ua.is_active), 0),
    case when public.is_super_admin((select id from u))
         then coalesce((select max_pct from public.sales_discount_limits where role_code = 'gm'), 50) else 0 end);
$$;

create or replace function public.os_lead_is_open(p_stage text)
returns boolean
language sql
stable
set search_path = public
as $$
  select not coalesce((select is_closed from public.lead_stages where code = p_stage), false);
$$;

-- Possible duplicates for a phone or email (warn only; the salesperson decides)
create or replace function public.os_contact_duplicates(p_phone text, p_email text, p_exclude uuid default null)
returns table (contact_id uuid, contact_name text, lead_id uuid, lead_title text, owner_name text, stage_code text, match text)
language sql
stable
security definer
set search_path = public
as $$
  with m as (
    select c.id, c.name,
           case when right(regexp_replace(coalesce(p_phone, ''), '\D', '', 'g'), 10) <> ''
                 and length(regexp_replace(coalesce(p_phone, ''), '\D', '', 'g')) >= 10
                 and right(regexp_replace(coalesce(c.phone, ''), '\D', '', 'g'), 10)
                     = right(regexp_replace(p_phone, '\D', '', 'g'), 10) then 'phone'
                when nullif(btrim(p_email), '') is not null and lower(c.email) = lower(btrim(p_email)) then 'email'
           end as match
    from public.contacts c
    where c.id is distinct from p_exclude and c.kind in ('customer', 'architect', 'interior_designer', 'other')
  )
  select m.id, m.name, l.id, l.title, coalesce(p.full_name, l.legacy_owner_name), l.stage_code, m.match
  from m
  left join lateral (select * from public.leads x where x.contact_id = m.id and x.deleted_at is null
                     order by x.created_at desc limit 1) l on true
  left join public.profiles p on p.id = l.owner_id
  where m.match is not null and auth.uid() is not null
    and public.os_has_permission('sales.leads', 'create')
  limit 5;
$$;

-- Create or update a lead (and its contact). Returns the lead id.
create or replace function public.os_lead_save(p_id uuid, p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  l public.leads;
  c jsonb := coalesce(p->'contact', '{}');
  v_contact uuid;
  v_owner uuid;
  v_phone text := nullif(btrim(c->>'phone'), '');
  v_email text := nullif(btrim(c->>'email'), '');
  v_name text := nullif(btrim(c->>'name'), '');
  v_follow timestamptz := nullif(p->>'next_followup_at', '')::timestamptz;
begin
  if me is null then raise exception 'Not signed in' using errcode = '42501'; end if;

  if p_id is null then
    if not public.os_has_permission('sales.leads', 'create') then
      raise exception 'You do not have permission to add leads' using errcode = '42501';
    end if;
    if v_name is null then raise exception 'Enter the customer name'; end if;
    if v_phone is null and v_email is null then raise exception 'Enter a mobile number or email'; end if;
    if nullif(p->>'segment_code', '') is null then raise exception 'Choose the segment'; end if;
    if nullif(p->>'source_code', '') is null then raise exception 'Choose the source'; end if;

    v_owner := coalesce(nullif(p->>'owner_id', '')::uuid, me);
    if v_owner <> me and not (public.os_has_permission('sales.leads', 'approve')
                              and public.os_can_act_owned('sales.leads', 'approve', v_owner)) then
      raise exception 'You can only give leads to people in your team' using errcode = '42501';
    end if;

    v_contact := nullif(c->>'id', '')::uuid;
    if v_contact is null then
      insert into public.contacts (kind, is_company, name, phone, email, city, state, pincode, lead_source, notes)
      values ('customer', coalesce((c->>'is_company')::boolean, false), v_name, v_phone, v_email,
              nullif(btrim(c->>'city'), ''), nullif(btrim(c->>'state'), ''), nullif(btrim(c->>'pincode'), ''),
              p->>'source_code', nullif(btrim(c->>'notes'), ''))
      returning id into v_contact;
    end if;

    insert into public.leads (title, contact_id, owner_id, brand_id, segment_code, source_code, stage_code, kind,
                              city, expected_value, temperature, product_interest, architect_contact_id,
                              next_followup_at, created_by)
    values (coalesce(nullif(btrim(p->>'title'), ''), v_name || coalesce(' · ' || nullif(btrim(p->>'product_interest'), ''), '')),
            v_contact, v_owner, nullif(p->>'brand_id', '')::uuid, p->>'segment_code', p->>'source_code', 'new', 'lead',
            nullif(btrim(c->>'city'), ''), nullif(p->>'expected_value', '')::numeric, nullif(p->>'temperature', ''),
            nullif(btrim(p->>'product_interest'), ''), nullif(p->>'architect_contact_id', '')::uuid,
            coalesce(v_follow, now() + interval '1 day'), me)
    returning * into l;

    if nullif(btrim(p->>'note'), '') is not null then
      insert into public.lead_activities (lead_id, kind, body, created_by) values (l.id, 'note', btrim(p->>'note'), me);
    end if;
    if v_owner <> me then
      insert into public.lead_activities (lead_id, kind, body, meta, created_by)
      values (l.id, 'assign', 'Assigned on creation', jsonb_build_object('to', v_owner), me);
      perform public.os_notify('sales.lead_assigned', 'New lead: ' || l.title, 'Assigned to you',
                               '/sales/leads/' || l.id, v_owner, 'lead', l.id);
    end if;
    return l.id;
  end if;

  select * into l from public.leads where id = p_id for update;
  if not found or l.deleted_at is not null then raise exception 'Lead not found'; end if;
  if not public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id) then
    raise exception 'You do not have permission to change this lead' using errcode = '42501';
  end if;

  update public.leads set
    title = coalesce(nullif(btrim(p->>'title'), ''), title),
    brand_id = case when p ? 'brand_id' then nullif(p->>'brand_id', '')::uuid else brand_id end,
    segment_code = coalesce(nullif(p->>'segment_code', ''), segment_code),
    source_code = coalesce(nullif(p->>'source_code', ''), source_code),
    city = case when p ? 'city' then nullif(btrim(p->>'city'), '') else city end,
    expected_value = case when p ? 'expected_value' then nullif(p->>'expected_value', '')::numeric else expected_value end,
    temperature = case when p ? 'temperature' then nullif(p->>'temperature', '') else temperature end,
    product_interest = case when p ? 'product_interest' then nullif(btrim(p->>'product_interest'), '') else product_interest end,
    architect_contact_id = case when p ? 'architect_contact_id' then nullif(p->>'architect_contact_id', '')::uuid else architect_contact_id end,
    next_followup_at = case when p ? 'next_followup_at' then v_follow else next_followup_at end,
    deadline = case when p ? 'deadline' then nullif(p->>'deadline', '')::date else deadline end
  where id = p_id;

  -- Contact details: name always; phone and email only by someone allowed to see them (a masked value is ignored)
  if l.contact_id is not null and c <> '{}'::jsonb then
    update public.contacts set
      name = coalesce(v_name, name),
      city = case when c ? 'city' then nullif(btrim(c->>'city'), '') else city end,
      phone = case when c ? 'phone' and public.os_phone_visible(l.owner_id) and coalesce(v_phone, '') !~ '•'
                   then v_phone else phone end,
      email = case when c ? 'email' and public.os_phone_visible(l.owner_id) and coalesce(v_email, '') !~ '•'
                   then v_email else email end
    where id = l.contact_id;
  end if;
  return p_id;
end;
$$;

-- Log a call, WhatsApp, visit, meeting, email or note; sets the next follow-up (required while the lead is open)
create or replace function public.os_lead_log(p_lead uuid, p_kind text, p_body text, p_next_followup timestamptz default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  l public.leads;
  v_id uuid;
begin
  select * into l from public.leads where id = p_lead for update;
  if not found or l.deleted_at is not null then raise exception 'Lead not found'; end if;
  if not public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id) then
    raise exception 'You do not have permission to update this lead' using errcode = '42501';
  end if;
  if p_kind not in ('call', 'whatsapp', 'visit', 'meeting', 'email', 'note') then
    raise exception 'Unknown activity type';
  end if;
  if public.os_lead_is_open(l.stage_code) and p_next_followup is null
     and (l.next_followup_at is null or l.next_followup_at < now()) then
    raise exception 'Set the next follow-up date';
  end if;
  if p_next_followup is not null and p_next_followup < now() - interval '5 minutes' then
    raise exception 'The next follow-up must be in the future';
  end if;

  insert into public.lead_activities (lead_id, kind, body, created_by)
  values (p_lead, p_kind, nullif(btrim(p_body), ''), me) returning id into v_id;

  update public.leads set
    last_activity_at = now(),
    first_response_at = coalesce(first_response_at, case when p_kind <> 'note' then now() end),
    next_followup_at = coalesce(p_next_followup, next_followup_at),
    stage_code = case when stage_code = 'new' and p_kind in ('call', 'whatsapp', 'visit', 'meeting', 'email')
                      then 'qualified' else stage_code end
  where id = p_lead;
  return v_id;
end;
$$;

-- Move a lead to another stage. Lost needs a reason; won/lost close the lead; reopening clears it.
create or replace function public.os_lead_set_stage(p_lead uuid, p_stage text, p_lost_reason text default null,
                                                    p_note text default null, p_next_followup timestamptz default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  l public.leads;
  st public.lead_stages;
begin
  select * into l from public.leads where id = p_lead for update;
  if not found or l.deleted_at is not null then raise exception 'Lead not found'; end if;
  if not public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id) then
    raise exception 'You do not have permission to update this lead' using errcode = '42501';
  end if;
  select * into st from public.lead_stages where code = p_stage and is_active;
  if not found then raise exception 'Unknown stage'; end if;
  if p_stage = 'lost' then
    if p_lost_reason is null or not exists (select 1 from public.lost_reasons where code = p_lost_reason and is_active) then
      raise exception 'Choose why the lead was lost';
    end if;
    if (select needs_note from public.lost_reasons where code = p_lost_reason) and nullif(btrim(p_note), '') is null then
      raise exception 'Add a short note for "Other"';
    end if;
  end if;
  if not st.is_closed and p_next_followup is null and (l.next_followup_at is null or l.next_followup_at < now()) then
    raise exception 'Set the next follow-up date';
  end if;

  update public.leads set
    stage_code = p_stage,
    probability = st.probability,
    closed_at = case when st.is_closed then now() else null end,
    lost_reason_code = case when p_stage = 'lost' then p_lost_reason else null end,
    lost_note = case when p_stage = 'lost' then nullif(btrim(p_note), '') else null end,
    next_followup_at = case when st.is_closed then null else coalesce(p_next_followup, next_followup_at) end,
    last_activity_at = now(),
    kind = case when p_stage in ('new') then kind else 'opportunity' end
  where id = p_lead;

  insert into public.lead_activities (lead_id, kind, body, meta, created_by)
  values (p_lead, 'stage', nullif(btrim(p_note), ''),
          jsonb_build_object('from', l.stage_code, 'to', p_stage, 'lost_reason', p_lost_reason), me);
end;
$$;

-- Give a lead to someone else (Sales Head / BDM / Store Manager, within their scope)
create or replace function public.os_lead_assign(p_lead uuid, p_owner uuid, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  l public.leads;
begin
  select * into l from public.leads where id = p_lead for update;
  if not found or l.deleted_at is not null then raise exception 'Lead not found'; end if;
  if not (public.os_can_act_owned('sales.leads', 'approve', coalesce(l.owner_id, me), l.brand_id)
          and public.os_can_act_owned('sales.leads', 'approve', p_owner, l.brand_id)) then
    raise exception 'You can only reassign leads within your team' using errcode = '42501';
  end if;
  if not exists (select 1 from public.profiles where id = p_owner and lower(coalesce(status, 'active')) = 'active') then
    raise exception 'That person is not an active user';
  end if;
  update public.leads set owner_id = p_owner, sla_notified_at = null where id = p_lead;
  insert into public.lead_activities (lead_id, kind, body, meta, created_by)
  values (p_lead, 'assign', nullif(btrim(p_note), ''), jsonb_build_object('from', l.owner_id, 'to', p_owner), me);
  if p_owner <> me then
    perform public.os_notify('sales.lead_assigned', 'Lead assigned: ' || l.title, nullif(btrim(p_note), ''),
                             '/sales/leads/' || l.id, p_owner, 'lead', l.id);
  end if;
end;
$$;

-- Soft delete (audited); only all-scope editors can restore
create or replace function public.os_lead_delete(p_lead uuid, p_restore boolean default false)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare l public.leads;
begin
  select * into l from public.leads where id = p_lead for update;
  if not found then raise exception 'Lead not found'; end if;
  if p_restore then
    if public.os_permission_scope('sales.leads', 'edit') <> 'all' then
      raise exception 'Only an all-leads editor can restore a lead' using errcode = '42501';
    end if;
    update public.leads set deleted_at = null where id = p_lead;
  else
    if not public.os_can_act_owned('sales.leads', 'delete', l.owner_id, l.brand_id) then
      raise exception 'You do not have permission to delete this lead' using errcode = '42501';
    end if;
    update public.leads set deleted_at = now() where id = p_lead;
  end if;
end;
$$;

-- Show the full phone and email to anyone who can see the lead; every reveal is logged
create or replace function public.os_lead_reveal_contact(p_lead uuid)
returns table (phone text, email text)
language plpgsql
security definer
set search_path = public
as $$
declare l public.leads;
begin
  select * into l from public.leads where id = p_lead;
  if not found or not public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id) or l.deleted_at is not null then
    raise exception 'Lead not found';
  end if;
  insert into public.contact_reveals (user_id, lead_id, contact_id) values (auth.uid(), l.id, l.contact_id);
  return query select c.phone, c.email from public.contacts c where c.id = l.contact_id;
end;
$$;

-- ── Quotes ────────────────────────────────────────────────────────────────────────────────────────────────────
create or replace function public.os_quote_create(p_lead uuid, p_type text default 'selection', p_brand uuid default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  l public.leads;
  seg public.sales_segments;
  v_brand uuid;
  v_brand_code text;
  v_id uuid;
begin
  if p_type not in ('selection', 'primary') then raise exception 'Unknown quote type'; end if;
  select * into l from public.leads where id = p_lead;
  if not found or l.deleted_at is not null then raise exception 'Lead not found'; end if;
  if not (public.os_has_permission('sales.quotes', 'create')
          and public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id)) then
    raise exception 'You do not have permission to quote on this lead' using errcode = '42501';
  end if;
  v_brand := coalesce(p_brand, l.brand_id, (select id from public.brands where code = 'MS'));
  select code into v_brand_code from public.brands where id = v_brand;
  select * into seg from public.sales_segments where code = coalesce(l.segment_code, 'showroom');

  insert into public.quotes (number, lead_id, contact_id, salesperson_id, brand_id, segment_code, quote_type, state,
                             quote_date, valid_until, price_includes_gst, advance_pct, cover_page, show_total,
                             site_city, created_by)
  values (public.next_document_number('quote', v_brand_code), p_lead, l.contact_id, coalesce(l.owner_id, me), v_brand,
          seg.code, p_type, 'draft', current_date, current_date + coalesce(seg.quote_validity_days, 15), true,
          coalesce(seg.advance_pct, 50), coalesce(seg.cover_page, false), p_type <> 'selection', l.city, me)
  returning id into v_id;

  insert into public.lead_activities (lead_id, kind, body, meta, created_by)
  values (p_lead, 'quote', 'Quote started', jsonb_build_object('quote_id', v_id, 'type', p_type), me);
  return v_id;
end;
$$;

-- Replace the quote's header options and all lines (draft only). Amounts are worked out here, never trusted
-- from the screen. Returns the approval status.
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
  v_limit numeric;
  v_max numeric := 0;
  v_status text;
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
      v_qty := coalesce(nullif(ln->>'qty', '')::numeric, 1);
      if v_qty <= 0 then raise exception 'Quantity must be more than 0'; end if;
      v_mrp := round(coalesce(nullif(ln->>'unit_mrp', '')::numeric, pr.mrp, 0), 2);
      if v_mrp < 0 then raise exception 'MRP cannot be negative'; end if;
      v_disc := round(coalesce(nullif(ln->>'discount_pct', '')::numeric, 0), 2);
      if v_disc < 0 or v_disc > 100 then raise exception 'Discount must be between 0 and 100%%'; end if;
      if v_mrp > 0 then v_max := greatest(v_max, v_disc); end if;

      insert into public.quote_lines (quote_id, sort, line_kind, product_id, brand_id, description, qty, unit_mrp,
                                      discount_pct, amount, dims, placement, customisation_required,
                                      customisation_note, option_group, mrp_overridden, gst_rate)
      values (p_quote, v_sort, 'product', pr.id, coalesce(pr.brand_id, nullif(ln->>'brand_id', '')::uuid),
              coalesce(nullif(btrim(ln->>'description'), ''), pr.name, 'Item'), v_qty, v_mrp, v_disc,
              round(v_qty * v_mrp * (1 - v_disc / 100), 0), coalesce(ln->'dims', '{}'::jsonb),
              nullif(btrim(ln->>'placement'), ''), nullif(btrim(ln->>'customisation_note'), '') is not null,
              nullif(btrim(ln->>'customisation_note'), ''), nullif(btrim(ln->>'option_group'), ''),
              pr.id is not null and pr.mrp is not null and v_mrp <> pr.mrp, coalesce(pr.gst_rate, 18))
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
  insert into public.quote_approvals (quote_id, requested_pct, requested_by, request_note)
  values (p_quote, q.max_line_discount, me, nullif(btrim(p_note), '')) returning id into v_id;
  update public.quotes set approval_status = 'pending' where id = p_quote;
  perform public.os_notify('sales.discount_approval',
    'Discount ' || q.max_line_discount || '% needs approval · ' || coalesce(q.number, 'quote'),
    nullif(btrim(p_note), ''), '/sales/approvals', q.salesperson_id, 'quote', q.id);
  return v_id;
end;
$$;

create or replace function public.os_quote_withdraw_approval(p_quote uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare q public.quotes;
begin
  select * into q from public.quotes where id = p_quote for update;
  if not found or not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
    raise exception 'Quote not found';
  end if;
  update public.quote_approvals set status = 'withdrawn', decided_at = now(), decided_by = auth.uid()
  where quote_id = p_quote and status = 'pending';
  update public.quotes set approval_status = 'needed' where id = p_quote and approval_status = 'pending';
end;
$$;

-- Approve or decline. The approver needs approve rights over the salesperson and a limit at least the discount.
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
  if p_approve and public.os_discount_limit(me) < a.requested_pct then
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
    approved_discount_pct = case when p_approve then a.requested_pct else approved_discount_pct end
  where id = q.id;
  perform public.os_notify('sales.discount_decided',
    case when p_approve then 'Discount approved · ' else 'Discount declined · ' end || coalesce(q.number, 'quote'),
    nullif(btrim(p_note), ''), '/sales/quotes/' || q.id, q.salesperson_id, 'quote', q.id);
end;
$$;

create or replace function public.os_quote_mark_sent(p_quote uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  q public.quotes;
begin
  select * into q from public.quotes where id = p_quote for update;
  if not found or not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
    raise exception 'Quote not found';
  end if;
  if q.state <> 'draft' then raise exception 'This quote was already sent'; end if;
  if q.approval_status not in ('not_needed', 'approved') then
    raise exception 'The discount needs approval before the quote is sent';
  end if;
  if not exists (select 1 from public.quote_lines where quote_id = p_quote and line_kind = 'product') then
    raise exception 'Add at least one item';
  end if;
  update public.quotes set state = 'sent', sent_at = now(), quote_date = current_date,
    valid_until = greatest(valid_until, current_date + 1)
  where id = p_quote;
  if q.lead_id is not null then
    update public.leads set
      stage_code = case when stage_code in ('new', 'qualified', 'site_visit') then 'quote_sent' else stage_code end,
      expected_value = greatest(coalesce(expected_value, 0), coalesce(q.amount_total, 0)),
      last_activity_at = now(),
      first_response_at = coalesce(first_response_at, now()),
      next_followup_at = case when next_followup_at is null or next_followup_at < now() + interval '1 day'
                              then now() + interval '3 days' else next_followup_at end
    where id = q.lead_id;
    insert into public.lead_activities (lead_id, kind, body, meta, created_by)
    values (q.lead_id, 'quote', 'Quote ' || coalesce(q.number, '') || ' sent',
            jsonb_build_object('quote_id', q.id, 'amount', q.amount_total), me);
  end if;
end;
$$;

-- New quote from an existing one: a revision of a sent quote, or Selection → Primary with the chosen lines
create or replace function public.os_quote_derive(p_quote uuid, p_type text default null, p_line_ids uuid[] default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  q public.quotes;
  v_id uuid;
  ln public.quote_lines;
  v_line uuid;
  st public.quote_line_material_sets;
  v_set uuid;
  v_type text;
  v_code text;
  seg public.sales_segments;
begin
  select * into q from public.quotes where id = p_quote;
  if not found or not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id)
     or not public.os_has_permission('sales.quotes', 'create') then
    raise exception 'Quote not found';
  end if;
  v_type := coalesce(p_type, q.quote_type, 'primary');
  if v_type not in ('selection', 'primary') then raise exception 'Unknown quote type'; end if;
  select code into v_code from public.brands where id = q.brand_id;
  select * into seg from public.sales_segments where code = coalesce(q.segment_code, 'showroom');

  insert into public.quotes (number, lead_id, contact_id, salesperson_id, brand_id, segment_code, quote_type, state,
                             quote_date, valid_until, price_includes_gst, advance_pct, cover_page, show_gst, show_total,
                             show_unit_discounted, show_discount_total, site_city, notes, parent_quote_id, revision,
                             approved_discount_pct, created_by)
  values (public.next_document_number('quote', coalesce(v_code, 'MS')), q.lead_id, q.contact_id, q.salesperson_id,
          q.brand_id, q.segment_code, v_type, 'draft', current_date, current_date + coalesce(seg.quote_validity_days, 15),
          q.price_includes_gst, q.advance_pct, q.cover_page, q.show_gst, case when v_type = 'selection' then false else true end,
          q.show_unit_discounted, q.show_discount_total, q.site_city, q.notes, q.id,
          case when v_type = q.quote_type then q.revision + 1 else 0 end,
          -- an approval carries over only to an unchanged revision of the same type
          case when v_type = q.quote_type and q.approval_status = 'approved' then q.approved_discount_pct end, me)
  returning id into v_id;

  for ln in select * from public.quote_lines where quote_id = p_quote
            and (p_line_ids is null or id = any (p_line_ids) or line_kind <> 'product') order by sort loop
    insert into public.quote_lines (quote_id, sort, line_kind, product_id, brand_id, description, qty, unit_mrp,
                                    discount_pct, amount, dims, placement, customisation_required, customisation_note,
                                    option_group, mrp_overridden, gst_rate)
    values (v_id, ln.sort, ln.line_kind, ln.product_id, ln.brand_id, ln.description, ln.qty, ln.unit_mrp, ln.discount_pct,
            ln.amount, ln.dims, ln.placement, ln.customisation_required, ln.customisation_note,
            case when v_type = 'primary' then null else ln.option_group end, ln.mrp_overridden, ln.gst_rate)
    returning id into v_line;
    for st in select * from public.quote_line_material_sets where line_id = ln.id order by sort loop
      insert into public.quote_line_material_sets (line_id, qty, sort, note) values (v_line, st.qty, st.sort, st.note)
      returning id into v_set;
      insert into public.quote_material_choices (set_id, slot_key, finish_option_id)
      select v_set, slot_key, finish_option_id from public.quote_material_choices where set_id = st.id;
    end loop;
  end loop;

  -- Drop section headings left with nothing under them is not needed; totals and approval are recomputed
  perform public.os_quote_recalc(v_id);
  return v_id;
end;
$$;

-- Recompute totals and approval status from the stored lines (used after derive)
create or replace function public.os_quote_recalc(p_quote uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  q public.quotes;
  v_max numeric;
  v_limit numeric;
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
  update public.quotes set approval_status = case
      when v_max <= v_limit then 'not_needed'
      when approved_discount_pct is not null and v_max <= approved_discount_pct then 'approved'
      else 'needed' end
  where id = p_quote;
end;
$$;

create or replace function public.os_quote_cancel(p_quote uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare q public.quotes;
begin
  select * into q from public.quotes where id = p_quote for update;
  if not found or not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
    raise exception 'Quote not found';
  end if;
  if q.state = 'confirmed' then raise exception 'A confirmed order cannot be cancelled here'; end if;
  update public.quote_approvals set status = 'withdrawn', decided_at = now(), decided_by = auth.uid()
  where quote_id = p_quote and status = 'pending';
  update public.quotes set state = 'cancelled',
    approval_status = case when approval_status = 'pending' then 'needed' else approval_status end
  where id = p_quote;
end;
$$;

-- Approval requests the signed-in person can decide (with what they need to judge them; no costs yet)
create or replace function public.os_my_quote_approvals()
returns table (approval_id uuid, quote_id uuid, quote_number text, quote_type text, brand_code text,
               salesperson_name text, contact_name text, amount_total numeric, total_mrp numeric,
               requested_pct numeric, request_note text, requested_at timestamptz, can_decide boolean)
language sql
stable
security definer
set search_path = public
as $$
  select a.id, q.id, q.number, q.quote_type, b.code, sp.full_name, c.name, q.amount_total, q.total_mrp,
         a.requested_pct, a.request_note, a.created_at,
         public.os_discount_limit(auth.uid()) >= a.requested_pct and a.requested_by is distinct from auth.uid()
  from public.quote_approvals a
  join public.quotes q on q.id = a.quote_id
  left join public.brands b on b.id = q.brand_id
  left join public.profiles sp on sp.id = q.salesperson_id
  left join public.contacts c on c.id = q.contact_id
  where a.status = 'pending'
    and public.os_can_act_owned('sales.quotes', 'approve', q.salesperson_id, q.brand_id)
  order by a.created_at;
$$;

-- ── Sweep (run by the 5-minute cron through the alert sender): SLA missed, follow-up overdue, quote expiring ──
create or replace function public.os_sales_sweep()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
  n_sla int := 0;
  n_follow int := 0;
  n_exp int := 0;
begin
  for r in
    select l.id, l.title, l.owner_id from public.leads l
    join public.lead_sources s on s.code = l.source_code
    where l.deleted_at is null and not l.archived and l.stage_code = 'new' and l.first_response_at is null
      and l.sla_notified_at is null and l.owner_id is not null and l.legacy_odoo_id is null
      and l.created_at + make_interval(mins => s.sla_minutes) < now()
    limit 200
  loop
    perform public.os_notify('sales.lead_sla_missed', 'Not contacted in time: ' || r.title, null,
                             '/sales/leads/' || r.id, r.owner_id, 'lead', r.id);
    update public.leads set sla_notified_at = now() where id = r.id;
    n_sla := n_sla + 1;
  end loop;

  for r in
    select l.id, l.title, l.owner_id, l.next_followup_at from public.leads l
    join public.lead_stages st on st.code = l.stage_code and not st.is_closed
    where l.deleted_at is null and not l.archived and l.owner_id is not null
      and l.next_followup_at < now() - interval '2 hours'
      and coalesce(l.last_activity_at, l.created_at) < l.next_followup_at
      and l.followup_notified_for is distinct from l.next_followup_at
    limit 500
  loop
    perform public.os_notify('sales.followup_overdue', 'Follow-up overdue: ' || r.title, null,
                             '/sales/leads/' || r.id, r.owner_id, 'lead', r.id);
    update public.leads set followup_notified_for = r.next_followup_at where id = r.id;
    n_follow := n_follow + 1;
  end loop;

  for r in
    select q.id, q.number, q.salesperson_id from public.quotes q
    where q.state = 'sent' and q.expiry_notified_at is null and q.legacy_odoo_id is null
      and q.valid_until between current_date and current_date + 2
    limit 200
  loop
    perform public.os_notify('sales.quote_expiring', 'Quote ' || coalesce(r.number, '') || ' expires soon', null,
                             '/sales/quotes/' || r.id, r.salesperson_id, 'quote', r.id);
    update public.quotes set expiry_notified_at = now() where id = r.id;
    n_exp := n_exp + 1;
  end loop;

  return jsonb_build_object('sla_missed', n_sla, 'followups_overdue', n_follow, 'quotes_expiring', n_exp);
end;
$$;

-- Permissions on the functions: signed-in users call them (each checks rights itself); the sweep is server-only
do $$
declare f text;
begin
  foreach f in array array[
    'os_discount_limit(uuid)', 'os_lead_is_open(text)', 'os_contact_duplicates(text, text, uuid)',
    'os_lead_save(uuid, jsonb)', 'os_lead_log(uuid, text, text, timestamptz)',
    'os_lead_set_stage(uuid, text, text, text, timestamptz)', 'os_lead_assign(uuid, uuid, text)',
    'os_lead_delete(uuid, boolean)', 'os_lead_reveal_contact(uuid)',
    'os_quote_create(uuid, text, uuid)', 'os_quote_save(uuid, jsonb)', 'os_quote_request_approval(uuid, text)',
    'os_quote_withdraw_approval(uuid)', 'os_quote_decide(uuid, boolean, text)', 'os_quote_mark_sent(uuid)',
    'os_quote_derive(uuid, text, uuid[])', 'os_quote_cancel(uuid)', 'os_my_quote_approvals()'
  ] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated, service_role', f);
  end loop;
  revoke all on function public.os_quote_recalc(uuid) from public, anon, authenticated;
  grant execute on function public.os_quote_recalc(uuid) to service_role;
  revoke all on function public.os_sales_sweep() from public, anon, authenticated;
  grant execute on function public.os_sales_sweep() to service_role;
end $$;

-- Audit the new tables that hold business decisions
drop trigger if exists os_audit on public.quote_approvals;
create trigger os_audit after insert or update or delete on public.quote_approvals
  for each row execute function public.os_audit_trigger('id');

insert into supabase_migrations.schema_migrations (version, name) values ('20261222100000', 'phase1a_sales');

-- ═════ 20261222110000_phase1a_sales_lists.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261222110000') then raise exception 'Step already run: 20261222110000_phase1a_sales_lists.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Minimal Stroke OS · Phase 1a (2): lists the Sales screens need. Additive only; safe to run twice.

-- People a manager may give leads and quotes to (their team, branch or everyone, per their approve scope)
create or replace function public.os_sales_people(p_module text default 'sales.leads')
returns table (id uuid, full_name text, job_title text)
language sql
stable
security definer
set search_path = public
as $$
  select p.id, p.full_name, p.job_title
  from public.profiles p
  join public.user_access ua on ua.user_id = p.id and ua.is_active
  where lower(coalesce(p.status, 'active')) = 'active'
    and public.os_has_permission(p_module, 'view', p.id)
    and public.os_can_act_owned(p_module, 'approve', p.id)
  order by p.full_name;
$$;
revoke all on function public.os_sales_people(text) from public, anon;
grant execute on function public.os_sales_people(text) to authenticated, service_role;

-- Activity log with the author's name (people may not be able to read each other's SalaryBox profile)
create or replace view public.lead_activity_list as
select a.id, a.lead_id, a.kind, a.body, a.meta, a.created_at, a.created_by, p.full_name as author_name
from public.lead_activities a
join public.leads l on l.id = a.lead_id
left join public.profiles p on p.id = a.created_by
where public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id)
  and (l.deleted_at is null or public.os_permission_scope('sales.leads', 'edit') = 'all');
revoke all on public.lead_activity_list from anon, public;
grant select on public.lead_activity_list to authenticated;

-- Quote list: add what the printed quote needs (salesperson's work contact, customer GSTIN for B2B)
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
  q.price_includes_gst, q.site_city, q.legacy_salesperson_name
from public.quotes q
left join public.leads l on l.id = q.lead_id
left join public.contacts c on c.id = q.contact_id
left join public.profiles sp on sp.id = q.salesperson_id
left join public.brands b on b.id = q.brand_id
where public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id);
revoke all on public.sales_quote_list from anon, public;
grant select on public.sales_quote_list to authenticated;

-- Company details and default quote terms for printed quotes (the Super Admin edits them in Admin Studio).
-- Terms use live fields filled from each quote, so a printed quote cannot contradict itself:
-- {valid_until} {validity_days} {advance_pct} {gst_mode} {brand}
insert into public.os_settings (key, value, description) values
  ('company.profile',
   '{"legal_name": "Minimal Stroke Studio Pvt. Ltd.", "gstin": null, "address": null, "city": "Pune", "phone": null, "email": null}',
   'Company name, GSTIN and address printed on quotes and invoices'),
  ('sales.quote_terms',
   '["This quotation is valid until {valid_until}.",
     "Prices are in Indian Rupees and {gst_mode}.",
     "Booking advance: {advance_pct}% of the order value. The balance is due before dispatch.",
     "Lead time is 6 to 8 weeks from the advance, drawing approval and material approval.",
     "Every piece is made to order. A confirmed order cannot be cancelled.",
     "Report any transit damage within 24 hours of delivery with photos or an unboxing video.",
     "Warranty is as per the {brand} warranty table for each collection and material.",
     "Subject to Pune jurisdiction."]',
   'Default terms printed on quotes (live fields in braces)')
on conflict (key) do nothing;

-- Read-only view of the two settings above for anyone in Sales (the settings table itself stays admin-only)
create or replace function public.os_quote_print_settings()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select case when public.os_has_permission('sales.quotes', 'view') then jsonb_build_object(
    'company', (select value from public.os_settings where key = 'company.profile'),
    'terms', (select value from public.os_settings where key = 'sales.quote_terms')) end;
$$;
revoke all on function public.os_quote_print_settings() from public, anon;
grant execute on function public.os_quote_print_settings() to authenticated, service_role;

insert into supabase_migrations.schema_migrations (version, name) values ('20261222110000', 'phase1a_sales_lists');

-- ═════ 20261223100000_phase1b_orders.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261223100000') then raise exception 'Step already run: 20261223100000_phase1b_orders.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Minimal Stroke OS · Phase 1b: sales orders, advance payments, client PO, material approval and the kickoff gate
-- Staging first. Additive only: new tables, new columns on ERP tables, no SalaryBox table changes.
-- Safe to run twice.
--
-- A sent Primary (or final) quote is booked as an order. The order waits at the kickoff gate until four checks
-- are green, then the Operations Manager releases it to design and production (Phase 2 onwards):
--   1. advance   verified payments cover the advance due
--   2. po        a client PO or the signed quote is uploaded and verified by Admin or Accounts
--   3. materials every product line's material sets cover its quantity, and the customer's approval is recorded
--   4. site      address, contact, ready date, access, installation yes/no, swing hanging for Urban Jula items
-- The GM, MD or Super Admin can release with checks open (override, reason required). Only they can cancel.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 0. Helpers
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- GM, MD or Super Admin (the people who may override the gate or cancel a confirmed order)
create or replace function public.os_is_top_exec(p_user uuid default null)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(p_user, auth.uid()) is not null and (
    public.is_super_admin(coalesce(p_user, auth.uid()))
    or exists (select 1 from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
               where ua.user_id = coalesce(p_user, auth.uid()) and ua.is_active and rt.code in ('gm', 'md')));
$$;
revoke all on function public.os_is_top_exec(uuid) from public, anon;
grant execute on function public.os_is_top_exec(uuid) to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Tables
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  number text unique,                                  -- MS/SO/26-27/0001; null for orders imported from Odoo
  quote_id uuid unique references public.quotes(id) on delete restrict,
  lead_id uuid references public.leads(id) on delete set null,
  contact_id uuid references public.contacts(id) on delete set null,
  salesperson_id uuid references public.profiles(id) on delete set null,
  legacy_salesperson_name text,
  brand_id uuid references public.brands(id),
  segment_code text references public.sales_segments(code),
  order_date date not null default current_date,
  status text not null default 'booked' check (status in
    ('booked', 'released', 'in_design', 'in_production', 'ready', 'dispatched', 'delivered', 'closed', 'cancelled')),
  -- money (copied from the quote when booked; never changed by the screen)
  price_includes_gst boolean not null default true,
  total_mrp numeric(14,2),
  amount_untaxed numeric(14,2),
  amount_total numeric(14,2) not null default 0,
  advance_pct numeric(5,2) not null default 50 check (advance_pct between 0 and 100),
  advance_due numeric(14,2) not null default 0,
  paid_verified numeric(14,2) not null default 0,
  paid_pending numeric(14,2) not null default 0,
  -- site details (gate check 4)
  site_address text,
  site_city text,
  site_pincode text check (site_pincode is null or site_pincode ~ '^[1-9][0-9]{5}$'),
  site_contact_name text,
  site_contact_phone text,
  site_ready_date date,
  site_access text,                                    -- floor, lift, stairs, parking, working hours
  installation_needed boolean,                         -- null = not answered yet
  swing_hanging text check (swing_hanging in ('ceiling', 'stand', 'wall', 'none')),
  site_notes text,
  -- client PO or signed quote (gate check 2)
  po_kind text check (po_kind in ('client_po', 'signed_quote')),
  po_ref text,
  po_attachment_id uuid references public.attachments(id) on delete set null,
  po_status text not null default 'missing' check (po_status in ('missing', 'submitted', 'verified', 'rejected')),
  po_submitted_by uuid references public.profiles(id) on delete set null,
  po_submitted_at timestamptz,
  po_verified_by uuid references public.profiles(id) on delete set null,
  po_verified_at timestamptz,
  po_note text,
  -- customer approval of material sets (gate check 3)
  materials_status text not null default 'open' check (materials_status in ('open', 'approved')),
  materials_method text check (materials_method in ('whatsapp', 'email', 'signed_sheet', 'in_person')),
  materials_proof_id uuid references public.attachments(id) on delete set null,
  materials_approved_by uuid references public.profiles(id) on delete set null,
  materials_approved_at timestamptz,
  -- release, override, cancel
  gate_ready_notified_at timestamptz,
  released_at timestamptz,
  released_by uuid references public.profiles(id) on delete set null,
  release_override boolean not null default false,
  release_reason text,
  release_checks jsonb,                                -- the gate as it stood at release
  cancelled_at timestamptz,
  cancelled_by uuid references public.profiles(id) on delete set null,
  cancel_reason text,
  -- imported from Odoo
  imported boolean not null default false,
  legacy_number text,
  legacy_stage text,
  scope text not null default 'main' check (scope in ('main', 'archive')),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index if not exists orders_status on public.orders (status, order_date desc);
create index if not exists orders_salesperson on public.orders (salesperson_id, status);
create index if not exists orders_lead on public.orders (lead_id);

-- Frozen copy of the quote lines. Material sets stay on the quote lines (editable until the customer approves).
create table if not exists public.order_lines (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  quote_line_id uuid references public.quote_lines(id) on delete set null,
  sort int not null default 0,
  line_kind text not null default 'product' check (line_kind in ('product', 'section', 'note')),
  product_id uuid references public.products(id),
  brand_id uuid references public.brands(id),
  description text,
  qty numeric(12,3) not null default 1,
  unit_mrp numeric(12,2),
  discount_pct numeric(6,2) not null default 0,
  amount numeric(14,2),
  gst_rate numeric(5,2) not null default 18,
  dims jsonb not null default '{}',
  placement text,
  customisation_note text,
  created_at timestamptz not null default now()
);
create index if not exists order_lines_order on public.order_lines (order_id, sort);

create table if not exists public.order_payments (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  kind text not null default 'advance' check (kind in ('advance', 'balance', 'other')),
  mode text not null check (mode in ('cash', 'cheque', 'upi', 'card', 'bank', 'razorpay')),
  amount numeric(14,2) not null check (amount > 0),
  received_on date not null,
  reference text,                                      -- UTR, cheque no., UPI ref, Razorpay payment id
  attachment_id uuid references public.attachments(id) on delete set null,
  note text,
  status text not null default 'pending' check (status in ('pending', 'verified', 'rejected')),
  voucher_number text unique,                          -- GST receipt voucher RV/26-27/0001, given on verification
  recorded_by uuid references public.profiles(id) on delete set null,
  verified_by uuid references public.profiles(id) on delete set null,
  verified_at timestamptz,
  decision_note text,
  created_at timestamptz not null default now()
);
create index if not exists order_payments_order on public.order_payments (order_id, status);
create index if not exists order_payments_pending on public.order_payments (created_at) where status = 'pending';

create table if not exists public.order_events (
  id bigserial primary key,
  order_id uuid not null references public.orders(id) on delete cascade,
  kind text not null check (kind in ('booked', 'payment', 'payment_verified', 'payment_rejected', 'po_submitted',
    'po_verified', 'po_rejected', 'materials_saved', 'materials_approved', 'materials_reopened', 'site_saved',
    'ready', 'released', 'override', 'cancelled', 'note', 'imported')),
  body text,
  meta jsonb not null default '{}',
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists order_events_order on public.order_events (order_id, created_at desc);

-- Orders are found through the record they belong to for files
update public.attachment_entity_types set table_name = 'orders' where entity_type = 'order';

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Access. Orders are read through views and changed only through the functions below.
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_order_visible(p_order uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.orders o where o.id = p_order
                 and public.os_can_see_owned('sales.orders', o.salesperson_id, o.brand_id));
$$;

-- The sales side of an order: whoever may edit the salesperson's quotes, or edit orders for them
create or replace function public.os_order_sales_side(p_owner uuid, p_brand uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.os_can_act_owned('sales.quotes', 'edit', p_owner, p_brand)
      or public.os_can_act_owned('sales.orders', 'edit', p_owner, p_brand);
$$;

-- Admin or Accounts: verifies client POs and signed quotes
create or replace function public.os_is_doc_verifier()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.os_has_permission('accounts', 'create'), false)
      or public.os_permission_scope('sales.orders', 'edit') is not distinct from 'all';
$$;

revoke all on function public.os_order_visible(uuid), public.os_order_sales_side(uuid, uuid),
  public.os_is_doc_verifier() from public, anon;
grant execute on function public.os_order_visible(uuid), public.os_order_sales_side(uuid, uuid),
  public.os_is_doc_verifier() to authenticated, service_role;

alter table public.orders enable row level security;
alter table public.order_lines enable row level security;
alter table public.order_payments enable row level security;
alter table public.order_events enable row level security;
revoke all on public.orders, public.order_lines, public.order_payments, public.order_events from anon, authenticated;
grant select on public.order_lines, public.order_events to authenticated;
drop policy if exists "Order lines: when the order is visible" on public.order_lines;
create policy "Order lines: when the order is visible" on public.order_lines
  for select to authenticated using (public.os_order_visible(order_id));
drop policy if exists "Order events: when the order is visible" on public.order_events;
create policy "Order events: when the order is visible" on public.order_events
  for select to authenticated using (public.os_order_visible(order_id));

-- Files on an order: anyone who can see it may open them; the sales side, Accounts and Admin may add them;
-- Accounts approvers and all-orders editors may remove them.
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
-- 3. The gate
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_order_has_uj(p_order uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.order_lines ol
    join public.orders o on o.id = ol.order_id
    join public.brands b on b.id = coalesce(ol.brand_id, o.brand_id)
    where ol.order_id = p_order and ol.line_kind = 'product' and b.code = 'UJ');
$$;

-- Which site details are still missing (empty array = done)
create or replace function public.os_order_site_missing(p_order uuid)
returns text[]
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  o public.orders;
  m text[] := '{}';
begin
  select * into o from public.orders where id = p_order;
  if not found then return array['order']; end if;
  if nullif(btrim(o.site_address), '') is null then m := m || 'address'::text; end if;
  if nullif(btrim(o.site_city), '') is null then m := m || 'city'::text; end if;
  if o.site_pincode is null then m := m || 'pincode'::text; end if;
  if nullif(btrim(o.site_contact_name), '') is null then m := m || 'contact name'::text; end if;
  if nullif(btrim(o.site_contact_phone), '') is null then m := m || 'contact phone'::text; end if;
  if o.site_ready_date is null then m := m || 'ready date'::text; end if;
  if nullif(btrim(o.site_access), '') is null then m := m || 'access'::text; end if;
  if o.installation_needed is null then m := m || 'installation'::text; end if;
  if o.swing_hanging is null and public.os_order_has_uj(p_order) then m := m || 'swing hanging'::text; end if;
  return m;
end;
$$;

-- Product lines whose material sets are not complete: sets must cover the quantity and each set needs a choice.
-- A line needs materials when its product has material slots or the line already has sets.
create or replace function public.os_order_material_gaps(p_order uuid)
returns table (order_line_id uuid, description text, qty numeric, set_qty numeric, empty_sets int)
language sql
stable
security definer
set search_path = public
as $$
  select ol.id, ol.description, ol.qty,
         coalesce((select sum(s.qty) from public.quote_line_material_sets s where s.line_id = ol.quote_line_id), 0),
         (select count(*)::int from public.quote_line_material_sets s
          where s.line_id = ol.quote_line_id
            and not exists (select 1 from public.quote_material_choices c where c.set_id = s.id))
  from public.order_lines ol
  where ol.order_id = p_order and ol.line_kind = 'product'
    and (exists (select 1 from public.product_material_slots ps where ps.product_id = ol.product_id)
         or exists (select 1 from public.quote_line_material_sets s where s.line_id = ol.quote_line_id))
    and (coalesce((select sum(s.qty) from public.quote_line_material_sets s where s.line_id = ol.quote_line_id), 0) <> ol.qty
         or exists (select 1 from public.quote_line_material_sets s
                    where s.line_id = ol.quote_line_id
                      and not exists (select 1 from public.quote_material_choices c where c.set_id = s.id)))
  order by ol.sort;
$$;

create or replace function public.os_order_gate_calc(p_order uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  o public.orders;
  site_m text[];
  gaps jsonb;
  adv boolean;
  po boolean;
  mat boolean;
  site boolean;
begin
  select * into o from public.orders where id = p_order;
  if not found then return null; end if;
  site_m := public.os_order_site_missing(p_order);
  select coalesce(jsonb_agg(jsonb_build_object('id', g.order_line_id, 'line', g.description, 'qty', g.qty, 'set_qty', g.set_qty,
                                               'empty_sets', g.empty_sets)), '[]'::jsonb)
    into gaps from public.os_order_material_gaps(p_order) g;
  adv := o.paid_verified >= o.advance_due;
  po := o.po_status = 'verified';
  mat := o.materials_status = 'approved' and jsonb_array_length(gaps) = 0;
  site := cardinality(site_m) = 0;
  return jsonb_build_object(
    'advance', jsonb_build_object('ok', adv, 'due', o.advance_due, 'verified', o.paid_verified, 'pending', o.paid_pending),
    'po', jsonb_build_object('ok', po, 'status', o.po_status, 'kind', o.po_kind),
    'materials', jsonb_build_object('ok', mat, 'status', o.materials_status, 'gaps', gaps),
    'site', jsonb_build_object('ok', site, 'missing', to_jsonb(site_m)),
    'all_ok', adv and po and mat and site,
    'open', (case when adv then 0 else 1 end) + (case when po then 0 else 1 end)
            + (case when mat then 0 else 1 end) + (case when site then 0 else 1 end));
end;
$$;

-- For the screens: the gate of an order the caller can see
create or replace function public.os_order_gate(p_order uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not (public.os_order_visible(p_order)
          or exists (select 1 from public.orders o where o.id = p_order
                     and public.os_order_sales_side(o.salesperson_id, o.brand_id))) then
    raise exception 'Order not found' using errcode = '42501';
  end if;
  return public.os_order_gate_calc(p_order);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Lists the app reads
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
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
  public.os_order_has_uj(o.id) as has_uj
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

create or replace view public.sales_order_payment_list as
select
  p.id, p.order_id, o.number as order_number, coalesce(o.number, o.legacy_number) as order_ref,
  c.name as contact_name, o.salesperson_id, coalesce(sp.full_name, o.legacy_salesperson_name) as salesperson_name,
  o.brand_id, p.kind, p.mode, p.amount, p.received_on, p.reference, p.attachment_id, p.note, p.status,
  p.voucher_number, p.recorded_by, rb.full_name as recorded_by_name, p.verified_by, vb.full_name as verified_by_name,
  p.verified_at, p.decision_note, p.created_at, o.amount_total as order_total, o.advance_due
from public.order_payments p
join public.orders o on o.id = p.order_id
left join public.contacts c on c.id = o.contact_id
left join public.profiles sp on sp.id = o.salesperson_id
left join public.profiles rb on rb.id = p.recorded_by
left join public.profiles vb on vb.id = p.verified_by
where public.os_can_see_owned('sales.orders', o.salesperson_id, o.brand_id)
   or public.os_order_sales_side(o.salesperson_id, o.brand_id);
revoke all on public.sales_order_payment_list from anon, public;
grant select on public.sales_order_payment_list to authenticated;

create or replace view public.order_event_list as
select e.id, e.order_id, e.kind, e.body, e.meta, e.created_by, p.full_name as created_by_name, e.created_at
from public.order_events e
left join public.profiles p on p.id = e.created_by
where public.os_order_visible(e.order_id)
   or exists (select 1 from public.orders o where o.id = e.order_id
              and public.os_order_sales_side(o.salesperson_id, o.brand_id));
revoke all on public.order_event_list from anon, public;
grant select on public.order_event_list to authenticated;

-- The quote list gains the order it became (columns added at the end)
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
  o.materials_status as order_materials_status
from public.quotes q
left join public.leads l on l.id = q.lead_id
left join public.contacts c on c.id = q.contact_id
left join public.profiles sp on sp.id = q.salesperson_id
left join public.brands b on b.id = q.brand_id
left join public.orders o on o.quote_id = q.id
where public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id);
revoke all on public.sales_quote_list from anon, public;
grant select on public.sales_quote_list to authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Notifications
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('orders.booked', 'sales.orders', 'Order booked', 'A quote was booked as an order', false, 60),
  ('orders.payment_to_verify', 'accounts', 'Payment to verify', 'Sales recorded a payment that Accounts must check', false, 61),
  ('orders.payment_decided', 'sales.orders', 'Payment verified or declined', 'Accounts checked a payment you recorded', false, 62),
  ('orders.po_to_verify', 'sales.orders', 'Client PO to verify', 'A client PO or signed quote was uploaded', false, 63),
  ('orders.po_decided', 'sales.orders', 'Client PO verified or declined', 'Admin or Accounts checked the client PO', false, 64),
  ('orders.ready_for_kickoff', 'sales.orders', 'Ready for kickoff', 'All four kickoff checks are green', true, 65),
  ('orders.released', 'sales.orders', 'Order released', 'The order was released to design and production', false, 66),
  ('orders.cancelled', 'sales.orders', 'Order cancelled', 'A confirmed order was cancelled by GM exception', true, 67)
on conflict (key) do nothing;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('orders.booked', 'role', 'om', '{in_app,push}'),
  ('orders.booked', 'role', 'accountant', '{in_app}'),
  ('orders.payment_to_verify', 'role', 'accountant', '{in_app,push}'),
  ('orders.payment_decided', 'owner', null, '{in_app,push}'),
  ('orders.po_to_verify', 'role', 'admin_exec', '{in_app,push}'),
  ('orders.po_to_verify', 'role', 'accountant', '{in_app}'),
  ('orders.po_decided', 'owner', null, '{in_app,push}'),
  ('orders.ready_for_kickoff', 'role', 'om', '{in_app,push}'),
  ('orders.ready_for_kickoff', 'owner', null, '{in_app}'),
  ('orders.released', 'owner', null, '{in_app,push}'),
  ('orders.cancelled', 'owner', null, '{in_app,push}'),
  ('orders.cancelled', 'role', 'om', '{in_app}'),
  ('orders.cancelled', 'role', 'accountant', '{in_app}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Server functions (every change to an order goes through these)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_order_event(p_order uuid, p_kind text, p_body text default null, p_meta jsonb default '{}')
returns void
language sql
security definer
set search_path = public
as $$
  insert into public.order_events (order_id, kind, body, meta, created_by)
  values (p_order, p_kind, p_body, coalesce(p_meta, '{}'), auth.uid());
$$;

-- Recount payments; tell the OM once when every check is green
create or replace function public.os_order_refresh(p_order uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.orders;
  g jsonb;
begin
  update public.orders x set
    paid_verified = coalesce((select sum(amount) from public.order_payments p where p.order_id = x.id and p.status = 'verified'), 0),
    paid_pending = coalesce((select sum(amount) from public.order_payments p where p.order_id = x.id and p.status = 'pending'), 0)
  where x.id = p_order
  returning x.* into o;
  g := public.os_order_gate_calc(p_order);
  if o.status = 'booked' and (g->>'all_ok')::boolean and o.gate_ready_notified_at is null then
    update public.orders set gate_ready_notified_at = now() where id = p_order;
    perform public.os_order_event(p_order, 'ready', 'All four kickoff checks are green');
    perform public.os_notify('orders.ready_for_kickoff', 'Ready for kickoff · ' || coalesce(o.number, 'order'),
      null, '/orders/' || o.id, o.salesperson_id, 'order', o.id);
  end if;
  return g;
end;
$$;

-- Check that a file belongs to this order and finished uploading
create or replace function public.os_order_file_ok(p_order uuid, p_attachment uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select p_attachment is not null and exists (
    select 1 from public.attachments a
    where a.id = p_attachment and a.entity_type = 'order' and a.entity_id = p_order and a.status = 'ready');
$$;

revoke all on function public.os_order_event(uuid, text, text, jsonb), public.os_order_refresh(uuid),
  public.os_order_file_ok(uuid, uuid), public.os_order_gate_calc(uuid), public.os_order_has_uj(uuid),
  public.os_order_site_missing(uuid), public.os_order_material_gaps(uuid) from public, anon, authenticated;
grant execute on function public.os_order_has_uj(uuid), public.os_order_site_missing(uuid),
  public.os_order_material_gaps(uuid) to authenticated, service_role;

-- ── Book an order from a sent Primary or final quote ───────────────────────────────────────────────────────────
create or replace function public.os_order_create_from_quote(p_quote uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  q public.quotes;
  c public.contacts;
  seg public.sales_segments;
  v_code text;
  v_adv numeric;
  v_id uuid;
begin
  select * into q from public.quotes where id = p_quote for update;
  if not found then raise exception 'Quote not found'; end if;
  if not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
    raise exception 'You do not have permission to book this quote' using errcode = '42501';
  end if;
  if exists (select 1 from public.orders where quote_id = p_quote) then
    raise exception 'This quote is already booked as an order';
  end if;
  if q.state <> 'sent' then raise exception 'Only a sent quote can be booked'; end if;
  if q.quote_type not in ('primary', 'final_approved') then
    raise exception 'A Selection quote has no total. Make the Primary quote with the chosen options first.';
  end if;
  if q.approval_status not in ('not_needed', 'approved') then
    raise exception 'The discount on this quote is not approved';
  end if;
  if q.valid_until is not null and q.valid_until < current_date then
    raise exception 'This quote expired on %. Make a revision at current prices.', to_char(q.valid_until, 'DD Mon YYYY');
  end if;
  if coalesce(q.amount_total, 0) <= 0 then raise exception 'The quote total is zero'; end if;

  select * into c from public.contacts where id = q.contact_id;
  select * into seg from public.sales_segments where code = q.segment_code;
  select code into v_code from public.brands where id = q.brand_id;
  v_adv := coalesce(q.advance_pct, seg.advance_pct, 50);

  insert into public.orders (number, quote_id, lead_id, contact_id, salesperson_id, legacy_salesperson_name, brand_id,
                             segment_code, order_date, status, price_includes_gst, total_mrp, amount_untaxed,
                             amount_total, advance_pct, advance_due, site_address, site_city, site_pincode,
                             site_contact_name, site_contact_phone, created_by)
  values (public.next_document_number('sales_order', coalesce(v_code, 'MS')), q.id, q.lead_id, q.contact_id,
          q.salesperson_id, q.legacy_salesperson_name, q.brand_id, q.segment_code, current_date, 'booked',
          q.price_includes_gst, q.total_mrp, q.amount_untaxed, q.amount_total, v_adv,
          round(q.amount_total * v_adv / 100, 0), nullif(btrim(c.street), ''),
          coalesce(nullif(btrim(q.site_city), ''), nullif(btrim(c.city), '')),
          case when c.pincode ~ '^[1-9][0-9]{5}$' then c.pincode end,
          c.name, c.phone, me)
  returning id into v_id;

  insert into public.order_lines (order_id, quote_line_id, sort, line_kind, product_id, brand_id, description, qty,
                                  unit_mrp, discount_pct, amount, gst_rate, dims, placement, customisation_note)
  select v_id, l.id, l.sort, l.line_kind, l.product_id, l.brand_id, l.description, l.qty, l.unit_mrp, l.discount_pct,
         l.amount, l.gst_rate, l.dims, l.placement, l.customisation_note
  from public.quote_lines l where l.quote_id = q.id
  order by l.sort;

  update public.quotes set state = 'confirmed' where id = q.id;
  if q.lead_id is not null then
    update public.leads set stage_code = 'won', closed_at = coalesce(closed_at, now()), next_followup_at = null,
                            last_activity_at = now()
    where id = q.lead_id;
    insert into public.lead_activities (lead_id, kind, body, meta, created_by)
    values (q.lead_id, 'stage', 'Won: order booked from ' || coalesce(q.number, 'quote'),
            jsonb_build_object('order_id', v_id, 'quote_id', q.id, 'stage', 'won'), me);
  end if;

  perform public.os_order_event(v_id, 'booked', 'Booked from ' || coalesce(q.number, q.legacy_number, 'quote'),
                                jsonb_build_object('quote_id', q.id, 'amount', q.amount_total));
  perform public.os_notify('orders.booked',
    'Order booked · ' || (select number from public.orders where id = v_id) || ' · ' || coalesce(c.name, ''),
    'Value ₹' || to_char(q.amount_total, 'FM99,99,99,99,990'), '/orders/' || v_id, q.salesperson_id, 'order', v_id);
  perform public.os_order_refresh(v_id);
  return v_id;
end;
$$;

-- ── Payments ──────────────────────────────────────────────────────────────────────────────────────────────────
-- Cash and cheque need a photo of the receipt or cheque; bank, UPI and card need the transaction reference.
-- Payments recorded by Accounts approvers are verified at once.
create or replace function public.os_order_payment_add(
  p_order uuid, p_mode text, p_amount numeric, p_received_on date, p_reference text default null,
  p_attachment uuid default null, p_kind text default 'advance', p_note text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  o public.orders;
  v_accounts boolean := public.os_has_permission('accounts', 'approve');
  v_id uuid;
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if not (public.os_order_sales_side(o.salesperson_id, o.brand_id) or public.os_has_permission('accounts', 'create')) then
    raise exception 'You cannot record payments on this order' using errcode = '42501';
  end if;
  if o.status = 'cancelled' then raise exception 'This order is cancelled'; end if;
  if o.imported then raise exception 'Payments on orders imported from Odoo are entered at cutover'; end if;
  if p_mode not in ('cash', 'cheque', 'upi', 'card', 'bank') then
    raise exception 'Choose cash, cheque, UPI, card or bank transfer';
  end if;
  if p_kind not in ('advance', 'balance', 'other') then raise exception 'Unknown payment type'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'Enter the amount received'; end if;
  if p_amount > o.amount_total * 1.05 then raise exception 'The amount is more than the order value'; end if;
  if p_received_on is null or p_received_on > current_date or p_received_on < current_date - 365 then
    raise exception 'Enter the date the money was received (not in the future)';
  end if;
  if p_mode in ('cash', 'cheque') and not public.os_order_file_ok(p_order, p_attachment) then
    raise exception 'Add a photo of the receipt or cheque';
  end if;
  if p_mode in ('upi', 'card', 'bank') and nullif(btrim(p_reference), '') is null then
    raise exception 'Enter the transaction reference (UTR or UPI ref)';
  end if;
  if p_attachment is not null and not public.os_order_file_ok(p_order, p_attachment) then
    raise exception 'The proof file is not on this order';
  end if;
  if nullif(btrim(p_reference), '') is not null and exists (
      select 1 from public.order_payments x
      where x.mode = p_mode and lower(btrim(x.reference)) = lower(btrim(p_reference)) and x.status <> 'rejected') then
    raise exception 'A payment with this reference is already recorded';
  end if;

  insert into public.order_payments (order_id, kind, mode, amount, received_on, reference, attachment_id, note, status,
                                     voucher_number, recorded_by, verified_by, verified_at)
  values (p_order, p_kind, p_mode, round(p_amount, 2), p_received_on, nullif(btrim(p_reference), ''), p_attachment,
          nullif(btrim(p_note), ''), case when v_accounts then 'verified' else 'pending' end,
          case when v_accounts then public.next_document_number('receipt_voucher', null, p_received_on) end,
          me, case when v_accounts then me end, case when v_accounts then now() end)
  returning id into v_id;

  perform public.os_order_event(p_order, 'payment',
    '₹' || to_char(p_amount, 'FM99,99,99,99,990') || ' by ' || p_mode || case when v_accounts then ' (verified)' else '' end,
    jsonb_build_object('payment_id', v_id, 'amount', p_amount, 'mode', p_mode));
  if not v_accounts then
    perform public.os_notify('orders.payment_to_verify',
      'Payment to verify · ' || coalesce(o.number, 'order') || ' · ₹' || to_char(p_amount, 'FM99,99,99,99,990'),
      p_mode || coalesce(' · ' || nullif(btrim(p_reference), ''), ''), '/orders/payments', o.salesperson_id, 'order', o.id);
  end if;
  perform public.os_order_refresh(p_order);
  return v_id;
end;
$$;

create or replace function public.os_order_payment_verify(p_payment uuid, p_approve boolean, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  p public.order_payments;
  o public.orders;
begin
  select * into p from public.order_payments where id = p_payment for update;
  if not found then raise exception 'Payment not found'; end if;
  if not public.os_has_permission('accounts', 'approve') then
    raise exception 'Only Accounts can verify payments' using errcode = '42501';
  end if;
  if p.status <> 'pending' then raise exception 'This payment was already checked'; end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Add a reason for declining'; end if;
  select * into o from public.orders where id = p.order_id for update;
  update public.order_payments set
    status = case when p_approve then 'verified' else 'rejected' end,
    voucher_number = case when p_approve then public.next_document_number('receipt_voucher', null, p.received_on) end,
    verified_by = me, verified_at = now(), decision_note = nullif(btrim(p_note), '')
  where id = p_payment;
  perform public.os_order_event(p.order_id, case when p_approve then 'payment_verified' else 'payment_rejected' end,
    '₹' || to_char(p.amount, 'FM99,99,99,99,990') || ' by ' || p.mode || coalesce(' · ' || nullif(btrim(p_note), ''), ''),
    jsonb_build_object('payment_id', p.id));
  perform public.os_notify('orders.payment_decided',
    case when p_approve then 'Payment verified · ' else 'Payment declined · ' end || coalesce(o.number, 'order'),
    nullif(btrim(p_note), ''), '/orders/' || o.id, o.salesperson_id, 'order', o.id);
  perform public.os_order_refresh(p.order_id);
end;
$$;

-- ── Client PO or signed quote ─────────────────────────────────────────────────────────────────────────────────
create or replace function public.os_order_submit_po(p_order uuid, p_kind text, p_attachment uuid, p_ref text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.orders;
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if not (public.os_order_sales_side(o.salesperson_id, o.brand_id) or public.os_is_doc_verifier()) then
    raise exception 'You cannot change this order' using errcode = '42501';
  end if;
  if o.status <> 'booked' then raise exception 'The client PO can be changed only before the order is released'; end if;
  if o.po_status = 'verified' then raise exception 'The client PO is already verified'; end if;
  if p_kind not in ('client_po', 'signed_quote') then raise exception 'Choose client PO or signed quote'; end if;
  if not public.os_order_file_ok(p_order, p_attachment) then raise exception 'Upload the PO or signed quote first'; end if;
  if p_kind = 'client_po' and nullif(btrim(p_ref), '') is null then raise exception 'Enter the PO number'; end if;
  update public.orders set po_kind = p_kind, po_ref = nullif(btrim(p_ref), ''), po_attachment_id = p_attachment,
    po_status = 'submitted', po_submitted_by = auth.uid(), po_submitted_at = now(), po_note = null,
    po_verified_by = null, po_verified_at = null
  where id = p_order;
  perform public.os_order_event(p_order, 'po_submitted',
    case p_kind when 'client_po' then 'Client PO ' || btrim(p_ref) else 'Signed quote' end || ' uploaded');
  perform public.os_notify('orders.po_to_verify', 'Client PO to verify · ' || coalesce(o.number, 'order'), null,
    '/orders/documents', o.salesperson_id, 'order', o.id);
end;
$$;

create or replace function public.os_order_verify_po(p_order uuid, p_approve boolean, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.orders;
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if not public.os_is_doc_verifier() then
    raise exception 'Only Admin or Accounts can verify the client PO' using errcode = '42501';
  end if;
  if o.po_status <> 'submitted' then raise exception 'Nothing is waiting to be verified'; end if;
  if o.po_submitted_by = auth.uid() and not public.os_is_top_exec() then
    raise exception 'Someone else must verify a PO you uploaded' using errcode = '42501';
  end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Add a reason for declining'; end if;
  update public.orders set po_status = case when p_approve then 'verified' else 'rejected' end,
    po_verified_by = auth.uid(), po_verified_at = now(), po_note = nullif(btrim(p_note), '')
  where id = p_order;
  perform public.os_order_event(p_order, case when p_approve then 'po_verified' else 'po_rejected' end,
    case when p_approve then 'Client PO / signed quote verified' else 'Client PO / signed quote declined' end
      || coalesce(': ' || nullif(btrim(p_note), ''), ''));
  perform public.os_notify('orders.po_decided',
    case when p_approve then 'Client PO verified · ' else 'Client PO declined · ' end || coalesce(o.number, 'order'),
    nullif(btrim(p_note), ''), '/orders/' || o.id, o.salesperson_id, 'order', o.id);
  perform public.os_order_refresh(p_order);
end;
$$;

-- ── Material sets (kept on the quote lines) ───────────────────────────────────────────────────────────────────
-- p_lines: [{"quote_line_id": "...", "sets": [{"qty": 3, "note": "...", "choices": {"powder_coat": "<option id>"}}]}]
-- Only the lines given are replaced. Allowed while the order is booked and the materials are not yet approved.
create or replace function public.os_order_materials_save(p_order uuid, p_lines jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.orders;
  ln jsonb;
  st jsonb;
  ch record;
  ql public.quote_lines;
  v_set uuid;
  v_sort int;
  v_sum numeric;
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if not public.os_order_sales_side(o.salesperson_id, o.brand_id) then
    raise exception 'You cannot change this order' using errcode = '42501';
  end if;
  if o.status <> 'booked' then raise exception 'Materials can be changed only before the order is released'; end if;
  if o.materials_status <> 'open' then
    raise exception 'The customer already approved the materials. Reopen them to make a change.';
  end if;
  for ln in select * from jsonb_array_elements(coalesce(p_lines, '[]'::jsonb)) loop
    select l.* into ql from public.quote_lines l
    where l.id = nullif(ln->>'quote_line_id', '')::uuid and l.quote_id = o.quote_id and l.line_kind = 'product';
    if not found then raise exception 'A line is not on this order'; end if;
    v_sum := 0;
    for st in select * from jsonb_array_elements(coalesce(ln->'sets', '[]'::jsonb)) loop
      if coalesce(nullif(st->>'qty', '')::numeric, 0) <= 0 then raise exception 'Each material set needs a quantity'; end if;
      v_sum := v_sum + (st->>'qty')::numeric;
    end loop;
    if v_sum > ql.qty then
      raise exception 'Material sets for "%" add up to %, more than the % ordered', ql.description, v_sum, ql.qty;
    end if;
    delete from public.quote_line_material_sets where line_id = ql.id;
    v_sort := 0;
    for st in select * from jsonb_array_elements(coalesce(ln->'sets', '[]'::jsonb)) loop
      v_sort := v_sort + 1;
      insert into public.quote_line_material_sets (line_id, qty, sort, note)
      values (ql.id, (st->>'qty')::numeric, v_sort, nullif(btrim(st->>'note'), ''))
      returning id into v_set;
      for ch in select key, value from jsonb_each_text(coalesce(st->'choices', '{}'::jsonb)) loop
        if nullif(ch.value, '') is not null then
          insert into public.quote_material_choices (set_id, slot_key, finish_option_id) values (v_set, ch.key, ch.value::uuid);
        end if;
      end loop;
    end loop;
  end loop;
  perform public.os_order_event(p_order, 'materials_saved', 'Material sets updated');
  return public.os_order_refresh(p_order);
end;
$$;

-- Record the customer's approval of the material sets, with proof (OTP link comes later)
create or replace function public.os_order_materials_approve(p_order uuid, p_method text, p_proof uuid, p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.orders;
  v_gaps int;
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if not public.os_order_sales_side(o.salesperson_id, o.brand_id) then
    raise exception 'You cannot change this order' using errcode = '42501';
  end if;
  if o.status <> 'booked' then raise exception 'The order is already released'; end if;
  if o.materials_status = 'approved' then raise exception 'The materials are already approved'; end if;
  if p_method not in ('whatsapp', 'email', 'signed_sheet', 'in_person') then raise exception 'Choose how the customer approved'; end if;
  if not public.os_order_file_ok(p_order, p_proof) then
    raise exception 'Upload the proof: the customer''s message, email or signed sheet';
  end if;
  select count(*) into v_gaps from public.os_order_material_gaps(p_order);
  if v_gaps > 0 then
    raise exception '% line(s) still need material sets for every piece', v_gaps;
  end if;
  update public.orders set materials_status = 'approved', materials_method = p_method, materials_proof_id = p_proof,
    materials_approved_by = auth.uid(), materials_approved_at = now()
  where id = p_order;
  update public.quote_line_material_sets s set approved_at = now()
  from public.quote_lines l where l.id = s.line_id and l.quote_id = o.quote_id;
  perform public.os_order_event(p_order, 'materials_approved',
    'Customer approved the materials (' || replace(p_method, '_', ' ') || ')' || coalesce(' · ' || nullif(btrim(p_note), ''), ''));
  return public.os_order_refresh(p_order);
end;
$$;

create or replace function public.os_order_materials_reopen(p_order uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.orders;
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if not public.os_order_sales_side(o.salesperson_id, o.brand_id) then
    raise exception 'You cannot change this order' using errcode = '42501';
  end if;
  if o.status <> 'booked' then raise exception 'After release, material changes go through a change request'; end if;
  if o.materials_status <> 'approved' then raise exception 'The materials are not approved yet'; end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'Add the reason for reopening'; end if;
  update public.orders set materials_status = 'open', materials_approved_by = null, materials_approved_at = null
  where id = p_order;
  update public.quote_line_material_sets s set approved_at = null
  from public.quote_lines l where l.id = s.line_id and l.quote_id = o.quote_id;
  perform public.os_order_event(p_order, 'materials_reopened', btrim(p_reason));
end;
$$;

-- ── Site details ──────────────────────────────────────────────────────────────────────────────────────────────
create or replace function public.os_order_set_site(p_order uuid, p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.orders;
  v_pin text := nullif(regexp_replace(coalesce(p->>'site_pincode', ''), '\s', '', 'g'), '');
  v_hang text := nullif(p->>'swing_hanging', '');
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if o.status = 'booked' then
    if not public.os_order_sales_side(o.salesperson_id, o.brand_id) then
      raise exception 'You cannot change this order' using errcode = '42501';
    end if;
  elsif o.status in ('cancelled', 'closed', 'delivered') then
    raise exception 'This order can no longer be changed';
  elsif not public.os_can_act_owned('sales.orders', 'edit', o.salesperson_id, o.brand_id) then
    raise exception 'After release, only Operations can change the site details' using errcode = '42501';
  end if;
  if v_pin is not null and v_pin !~ '^[1-9][0-9]{5}$' then raise exception 'Pincode must be 6 digits'; end if;
  if v_hang is not null and v_hang not in ('ceiling', 'stand', 'wall', 'none') then raise exception 'Unknown swing hanging'; end if;
  if nullif(p->>'site_ready_date', '') is not null and (p->>'site_ready_date')::date < o.order_date - 30 then
    raise exception 'Check the site ready date';
  end if;
  update public.orders set
    site_address = case when p ? 'site_address' then nullif(btrim(p->>'site_address'), '') else site_address end,
    site_city = case when p ? 'site_city' then nullif(btrim(p->>'site_city'), '') else site_city end,
    site_pincode = case when p ? 'site_pincode' then v_pin else site_pincode end,
    site_contact_name = case when p ? 'site_contact_name' then nullif(btrim(p->>'site_contact_name'), '') else site_contact_name end,
    site_contact_phone = case when p ? 'site_contact_phone' and nullif(btrim(p->>'site_contact_phone'), '') is not null
                                   and position('•' in p->>'site_contact_phone') = 0
                              then btrim(p->>'site_contact_phone') else site_contact_phone end,
    site_ready_date = case when p ? 'site_ready_date' then nullif(p->>'site_ready_date', '')::date else site_ready_date end,
    site_access = case when p ? 'site_access' then nullif(btrim(p->>'site_access'), '') else site_access end,
    installation_needed = case when p ? 'installation_needed' then (nullif(p->>'installation_needed', ''))::boolean
                               else installation_needed end,
    swing_hanging = case when p ? 'swing_hanging' then v_hang else swing_hanging end,
    site_notes = case when p ? 'site_notes' then nullif(btrim(p->>'site_notes'), '') else site_notes end
  where id = p_order;
  perform public.os_order_event(p_order, 'site_saved', 'Site details saved');
  return public.os_order_refresh(p_order);
end;
$$;

-- ── Release to design and production ──────────────────────────────────────────────────────────────────────────
create or replace function public.os_order_release(p_order uuid, p_override_reason text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.orders;
  g jsonb;
  v_override boolean;
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if not public.os_can_act_owned('sales.orders', 'approve', o.salesperson_id, o.brand_id) then
    raise exception 'Only Operations can release orders' using errcode = '42501';
  end if;
  if o.status <> 'booked' then raise exception 'This order is not waiting for kickoff'; end if;
  perform public.os_order_refresh(p_order);
  select * into o from public.orders where id = p_order;
  g := public.os_order_gate_calc(p_order);
  v_override := not (g->>'all_ok')::boolean;
  if v_override then
    if not public.os_is_top_exec() then
      raise exception '% kickoff check(s) are still open. Only the GM or MD can release with checks open.', g->>'open'
        using errcode = '42501';
    end if;
    if nullif(btrim(p_override_reason), '') is null then
      raise exception 'Add the reason for releasing with checks open';
    end if;
  end if;
  update public.orders set status = 'released', released_at = now(), released_by = auth.uid(),
    release_override = v_override, release_reason = case when v_override then btrim(p_override_reason) end,
    release_checks = g
  where id = p_order;
  if v_override then
    perform public.os_order_event(p_order, 'override', btrim(p_override_reason), g);
  end if;
  perform public.os_order_event(p_order, 'released', 'Released to design and production');
  perform public.os_notify('orders.released', 'Order released · ' || coalesce(o.number, 'order'),
    case when v_override then 'Released with checks open: ' || btrim(p_override_reason) end,
    '/orders/' || o.id, o.salesperson_id, 'order', o.id);
end;
$$;

-- ── Cancel (orders are non-cancellable; GM, MD or Super Admin exception only) ────────────────────────────────
create or replace function public.os_order_cancel(p_order uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.orders;
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if not public.os_is_top_exec() or not public.os_order_visible(p_order) then
    raise exception 'A confirmed order can be cancelled only by the GM or MD' using errcode = '42501';
  end if;
  if o.status in ('cancelled', 'dispatched', 'delivered', 'closed') then
    raise exception 'This order cannot be cancelled now';
  end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'Add the reason for cancelling'; end if;
  update public.orders set status = 'cancelled', cancelled_at = now(), cancelled_by = auth.uid(),
    cancel_reason = btrim(p_reason)
  where id = p_order;
  update public.order_payments set status = 'rejected', decision_note = 'Order cancelled', verified_by = auth.uid(),
    verified_at = now()
  where order_id = p_order and status = 'pending';
  perform public.os_order_event(p_order, 'cancelled', btrim(p_reason),
    jsonb_build_object('paid_verified', o.paid_verified));
  perform public.os_notify('orders.cancelled', 'Order cancelled · ' || coalesce(o.number, 'order'), btrim(p_reason),
    '/orders/' || o.id, o.salesperson_id, 'order', o.id);
  perform public.os_order_refresh(p_order);
end;
$$;

create or replace function public.os_order_note(p_order uuid, p_body text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.orders;
begin
  select * into o from public.orders where id = p_order;
  if not found or not (public.os_order_sales_side(o.salesperson_id, o.brand_id)
                       or public.os_can_act_owned('sales.orders', 'edit', o.salesperson_id, o.brand_id)
                       or public.os_is_doc_verifier()) then
    raise exception 'You cannot add notes to this order' using errcode = '42501';
  end if;
  if nullif(btrim(p_body), '') is null then raise exception 'Write the note'; end if;
  perform public.os_order_event(p_order, 'note', left(btrim(p_body), 2000));
end;
$$;

revoke all on function
  public.os_order_create_from_quote(uuid),
  public.os_order_payment_add(uuid, text, numeric, date, text, uuid, text, text),
  public.os_order_payment_verify(uuid, boolean, text),
  public.os_order_submit_po(uuid, text, uuid, text),
  public.os_order_verify_po(uuid, boolean, text),
  public.os_order_materials_save(uuid, jsonb),
  public.os_order_materials_approve(uuid, text, uuid, text),
  public.os_order_materials_reopen(uuid, text),
  public.os_order_set_site(uuid, jsonb),
  public.os_order_release(uuid, text),
  public.os_order_cancel(uuid, text),
  public.os_order_note(uuid, text),
  public.os_order_gate(uuid)
from public, anon;
grant execute on function
  public.os_order_create_from_quote(uuid),
  public.os_order_payment_add(uuid, text, numeric, date, text, uuid, text, text),
  public.os_order_payment_verify(uuid, boolean, text),
  public.os_order_submit_po(uuid, text, uuid, text),
  public.os_order_verify_po(uuid, boolean, text),
  public.os_order_materials_save(uuid, jsonb),
  public.os_order_materials_approve(uuid, text, uuid, text),
  public.os_order_materials_reopen(uuid, text),
  public.os_order_set_site(uuid, jsonb),
  public.os_order_release(uuid, text),
  public.os_order_cancel(uuid, text),
  public.os_order_note(uuid, text),
  public.os_order_gate(uuid)
to authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Backfill: Odoo quotes that were confirmed become imported orders, already released (main company only)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
with ins as (
  insert into public.orders (quote_id, lead_id, contact_id, salesperson_id, legacy_salesperson_name, brand_id,
                             segment_code, order_date, status, price_includes_gst, total_mrp, amount_untaxed,
                             amount_total, advance_pct, advance_due, site_city, po_status, materials_status,
                             released_at, imported, legacy_number, legacy_stage, scope)
  select q.id, q.lead_id, q.contact_id, q.salesperson_id, q.legacy_salesperson_name, q.brand_id, q.segment_code,
         coalesce(q.quote_date, q.created_at::date), 'released', q.price_includes_gst, q.total_mrp, q.amount_untaxed,
         coalesce(q.amount_total, 0), coalesce(q.advance_pct, 50),
         round(coalesce(q.amount_total, 0) * coalesce(q.advance_pct, 50) / 100, 0), q.site_city,
         'missing', 'open', coalesce(q.quote_date, q.created_at::date)::timestamptz, true, q.legacy_number,
         l.stage, q.scope
  from public.quotes q
  left join public.leads l on l.id = q.lead_id
  where q.legacy_odoo_id is not null and q.state = 'confirmed' and q.scope = 'main'
    and not exists (select 1 from public.orders o where o.quote_id = q.id)
  returning id, quote_id
), lines as (
  insert into public.order_lines (order_id, quote_line_id, sort, line_kind, product_id, brand_id, description, qty,
                                  unit_mrp, discount_pct, amount, gst_rate, dims, placement, customisation_note)
  select ins.id, l.id, l.sort, l.line_kind, l.product_id, l.brand_id, l.description, l.qty, l.unit_mrp,
         l.discount_pct, l.amount, l.gst_rate, l.dims, l.placement, l.customisation_note
  from ins join public.quote_lines l on l.quote_id = ins.quote_id
  returning 1
)
insert into public.order_events (order_id, kind, body)
select ins.id, 'imported', 'Imported from Odoo' from ins;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Audit trail and timestamps
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
drop trigger if exists os_audit on public.orders;
create trigger os_audit after insert or update or delete on public.orders
  for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_touch on public.orders;
create trigger os_touch before update on public.orders
  for each row execute function public.os_touch_updated();
drop trigger if exists os_audit on public.order_payments;
create trigger os_audit after insert or update or delete on public.order_payments
  for each row execute function public.os_audit_trigger('id');

insert into supabase_migrations.schema_migrations (version, name) values ('20261223100000', 'phase1b_orders');

commit;
select 'Step 01 of 10 done' as result;
