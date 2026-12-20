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
