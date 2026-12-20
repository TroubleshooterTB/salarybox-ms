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
