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
