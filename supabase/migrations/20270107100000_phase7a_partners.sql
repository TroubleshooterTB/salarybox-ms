-- Phase 7a: partners, franchises, architects and own showrooms.
-- The network screen (who our dealers and franchises are, their brands, discounts, credit, deposits, territories, logins
-- and targets), the partner portal (catalogue, ordering, orders, account statement, their leads and customer quotes),
-- automatic credit hold, master-franchise royalty, lead and territory commission, exclusivity review, architect
-- referrals and fees, and the list of own showrooms.
-- Partner orders become ordinary orders, so design, factory, dispatch and invoicing work on them unchanged.
-- Partner staff never see dealer prices, discounts or the account. Additive only.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, numbering, customer types, alerts
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('partner.discounts', '{"dealer": 50, "franchise_master": 60, "franchise_unit": 60, "export_partner": 50}', 'Default discount (%) off MRP by partner type'),
  ('partner.royalty_pct', '5', 'Royalty (%) a master franchise earns on the MRP value of its Urban Jula units'' orders'),
  ('partner.lead_commission_pct', '5', 'Commission (%) a franchise earns on a won order from a lead it passed to us'),
  ('partner.territory_commission_pct', '5', 'Commission (%) a franchise earns when we sell directly to a customer in its territory'),
  ('partner.review_after_misses', '2', 'Months in a row below target before exclusivity is reviewed'),
  ('architect.default_fee_pct', '10', 'Default architect / designer fee (%) of the order value before GST')
on conflict (key) do nothing;

insert into public.number_series (code, name, format, per_brand) values
  ('partner_order', 'Partner order', 'PTO/{FY}/{SEQ}', false),
  ('partner_quote', 'Partner customer quote', 'PQ/{FY}/{SEQ}', false)
on conflict (code) do nothing;

insert into public.sales_segments (code, name, quote_validity_days, advance_pct, cover_page, sort, is_active)
select v.code, v.name, 30, v.adv, false, v.sort, true
from (values ('partner', 'Partner (pays before dispatch)', 50::numeric, 80), ('partner_credit', 'Partner on credit', 0::numeric, 81)) as v(code, name, adv, sort)
where not exists (select 1 from public.sales_segments s where s.code = v.code);

update public.os_settings set value = value || '["partner"]'::jsonb
where key = 'dispatch.pay_first_segments' and not (value ? 'partner');

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('partner.order_new', 'partners', 'Partner order to check', 'A partner placed an order that needs checking (custom item or new partner)', false, 220),
  ('partner.order_hold', 'partners', 'Partner order on hold', 'A partner order is over the credit limit or has overdue bills', false, 221),
  ('partner.order_accepted', 'partners', 'Partner order accepted', 'Your order was accepted and booked', false, 222),
  ('partner.lead_sent', 'partners', 'New lead from Minimal Stroke', 'A lead in your territory was passed to you', false, 223),
  ('partner.exclusivity_review', 'partners', 'Exclusivity review', 'A franchise missed its target for months in a row', false, 224),
  ('partner.agreement_expiring', 'partners', 'Agreement renewal due', 'A partner agreement ends within 30 days', false, 225),
  ('architect.referral_new', 'partners', 'Architect referral', 'An architect or designer referred a new client', false, 226)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('partner.order_new', 'role', 'sales_head', '{in_app,push}'), ('partner.order_new', 'role', 'om', '{in_app}'),
  ('partner.order_hold', 'role', 'gm', '{in_app,push}'), ('partner.order_hold', 'role', 'accountant', '{in_app}'),
  ('partner.order_accepted', 'owner', null, '{in_app,push,email}'),
  ('partner.lead_sent', 'owner', null, '{in_app,push}'),
  ('partner.exclusivity_review', 'role', 'gm', '{in_app,email}'), ('partner.exclusivity_review', 'role', 'md', '{in_app}'),
  ('partner.agreement_expiring', 'role', 'gm', '{in_app}'), ('partner.agreement_expiring', 'role', 'sales_head', '{in_app}'),
  ('architect.referral_new', 'role', 'sales_head', '{in_app,push}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.partner_profiles (
  contact_id uuid primary key references public.contacts(id) on delete cascade,
  partner_type text not null check (partner_type in ('dealer', 'franchise_master', 'franchise_unit', 'export_partner', 'architect')),
  status text not null default 'applied' check (status in ('applied', 'kyc', 'agreement', 'active', 'suspended', 'exited')),
  parent_id uuid references public.partner_profiles(contact_id) on delete set null,   -- master franchise of a unit
  model text check (model in ('fofo', 'foco')),
  address text, city text, pincode text, lat numeric, lng numeric, radius_km numeric,
  gstin text, pan text,
  credit_days int not null default 0 check (credit_days >= 0),
  credit_limit numeric(14,2) not null default 0 check (credit_limit >= 0),
  deposit_amount numeric(14,2) not null default 0,
  fee_amount numeric(14,2) not null default 0,
  agreement_from date, agreement_to date,
  royalty_pct numeric(5,2), lead_commission_pct numeric(5,2), territory_commission_pct numeric(5,2),
  architect_fee_pct numeric(5,2),
  status_note text,
  agreement_alerted_on date,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.partner_brands (
  partner_id uuid not null references public.partner_profiles(contact_id) on delete cascade,
  brand_id uuid not null references public.brands(id) on delete cascade,
  discount_pct numeric(5,2) not null check (discount_pct between 0 and 80),
  monthly_target numeric(14,2),
  active boolean not null default true,
  primary key (partner_id, brand_id)
);

-- Exclusive pincodes per brand: one partner per pincode and brand.
create table if not exists public.partner_territories (
  brand_id uuid not null references public.brands(id) on delete cascade,
  pincode text not null check (pincode ~ '^[1-9][0-9]{5}$'),
  partner_id uuid not null references public.partner_profiles(contact_id) on delete cascade,
  primary key (brand_id, pincode)
);

-- The partner owner's limit for each of their staff (discount they may give customers on partner quotes).
create table if not exists public.partner_staff_limits (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  max_discount_pct numeric(5,2) not null default 0 check (max_discount_pct between 0 and 60)
);

-- Account entries other than invoices, payments and credit notes: fees, deposits, royalty, commission, scheme credit.
-- amount > 0: the partner owes us; amount < 0: we owe the partner.
create table if not exists public.partner_ledger (
  id uuid primary key default gen_random_uuid(),
  partner_id uuid not null references public.partner_profiles(contact_id) on delete cascade,
  kind text not null check (kind in ('fee', 'deposit_in', 'deposit_refund', 'royalty_due', 'royalty_earned', 'lead_commission',
    'territory_commission', 'scheme_credit', 'architect_fee', 'architect_fee_paid', 'adjustment')),
  entry_date date not null default current_date,
  amount numeric(14,2) not null,
  order_id uuid references public.orders(id) on delete set null,
  note text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
-- automatic accruals happen once per order and kind
create unique index if not exists partner_ledger_auto on public.partner_ledger (partner_id, kind, order_id)
  where order_id is not null and kind in ('royalty_due', 'royalty_earned', 'lead_commission', 'territory_commission', 'architect_fee');

create table if not exists public.partner_reviews (
  partner_id uuid not null references public.partner_profiles(contact_id) on delete cascade,
  month date not null,
  missed int not null,
  primary key (partner_id, month)
);

create table if not exists public.showrooms (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  brand_ids uuid[] not null default '{}',
  address text, city text, pincode text,
  branch_name text,                                   -- SalaryBox branch, for attendance
  manager_id uuid references public.profiles(id) on delete set null,
  location_id uuid references public.stock_locations(id) on delete set null,
  monthly_target numeric(14,2),
  opening_hours text,
  google_review_url text,
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.partner_orders (
  id uuid primary key default gen_random_uuid(),
  number text unique,
  partner_id uuid not null references public.partner_profiles(contact_id) on delete restrict,
  status text not null default 'draft' check (status in ('draft', 'to_review', 'on_hold', 'accepted', 'declined', 'cancelled')),
  deliver_to text not null default 'store' check (deliver_to in ('store', 'customer')),
  customer_name text, site_address text, site_city text, site_pincode text, site_phone text,
  partner_quote_id uuid,
  note text,
  hold_reason text,
  decision_note text,
  total_mrp numeric(14,2), total numeric(14,2),
  order_id uuid references public.orders(id) on delete set null,
  submitted_by uuid references public.profiles(id) on delete set null, submitted_at timestamptz,
  decided_by uuid references public.profiles(id) on delete set null, decided_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.partner_order_lines (
  id uuid primary key default gen_random_uuid(),
  partner_order_id uuid not null references public.partner_orders(id) on delete cascade,
  sort int not null default 0,
  product_id uuid references public.products(id) on delete restrict,
  description text not null,
  qty numeric(10,2) not null check (qty > 0),
  finish_note text,
  photo_attachment_id uuid,
  unit_mrp numeric(14,2),            -- custom items: set when MS reviews
  discount_pct numeric(5,2),
  amount numeric(14,2)
);

-- Franchise quotes to their own customers (MRP based; their staff give discounts within the owner's limit).
create table if not exists public.partner_quotes (
  id uuid primary key default gen_random_uuid(),
  number text unique,
  partner_id uuid not null references public.partner_profiles(contact_id) on delete cascade,
  lead_id uuid references public.leads(id) on delete set null,
  customer_name text not null, customer_city text, customer_phone text,
  discount_pct numeric(5,2) not null default 0,
  status text not null default 'draft' check (status in ('draft', 'sent', 'won', 'lost')),
  valid_until date,
  note text,
  total_mrp numeric(14,2), total numeric(14,2),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.partner_quote_lines (
  id uuid primary key default gen_random_uuid(),
  partner_quote_id uuid not null references public.partner_quotes(id) on delete cascade,
  sort int not null default 0,
  product_id uuid references public.products(id) on delete restrict,
  description text not null,
  qty numeric(10,2) not null check (qty > 0),
  finish_note text,
  unit_mrp numeric(14,2) not null,
  amount numeric(14,2) not null
);

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'partner_orders_quote_fk') then
    alter table public.partner_orders add constraint partner_orders_quote_fk
      foreign key (partner_quote_id) references public.partner_quotes(id) on delete set null;
  end if;
end $$;

alter table public.orders add column if not exists partner_id uuid references public.partner_profiles(contact_id) on delete set null;
alter table public.orders add column if not exists architect_contact_id uuid references public.contacts(id) on delete set null;
alter table public.orders add column if not exists architect_fee_pct numeric(5,2);
alter table public.orders add column if not exists architect_fee_amount numeric(14,2);
alter table public.leads add column if not exists partner_id uuid references public.partner_profiles(contact_id) on delete set null;
alter table public.leads add column if not exists origin_partner_id uuid references public.partner_profiles(contact_id) on delete set null;
alter table public.leads add column if not exists partner_note text;

alter table public.partner_profiles enable row level security;
alter table public.partner_brands enable row level security;
alter table public.partner_territories enable row level security;
alter table public.partner_staff_limits enable row level security;
alter table public.partner_ledger enable row level security;
alter table public.partner_reviews enable row level security;
alter table public.showrooms enable row level security;
alter table public.partner_orders enable row level security;
alter table public.partner_order_lines enable row level security;
alter table public.partner_quotes enable row level security;
alter table public.partner_quote_lines enable row level security;
revoke all on public.partner_profiles, public.partner_brands, public.partner_territories, public.partner_staff_limits,
  public.partner_ledger, public.partner_reviews, public.showrooms, public.partner_orders, public.partner_order_lines,
  public.partner_quotes, public.partner_quote_lines from anon, authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Who is who
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- The partner a portal login belongs to (only while that partner is active or suspended: suspended can still look).
create or replace function public.os_my_partner()
returns uuid language sql stable security definer set search_path = public as $$
  select ua.partner_id from public.user_access ua join public.partner_profiles pp on pp.contact_id = ua.partner_id
  where ua.user_id = auth.uid() and ua.is_active and ua.user_type in ('partner_owner', 'partner_staff', 'architect')
    and pp.status in ('active', 'suspended');
$$;
create or replace function public.os_partner_owner()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.user_access where user_id = auth.uid() and is_active and user_type = 'partner_owner')
    and public.os_my_partner() is not null;
$$;
-- Staff who run the network: GM/MD, and anyone with the partners module to edit (Sales Head, BDM by default).
create or replace function public.os_network_staff()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') = 'staff'
    and (public.os_is_top_exec() or coalesce(public.os_has_permission('partners', 'edit'), false)
         or coalesce(public.os_has_permission('partners', 'create'), false));
$$;
create or replace function public.os_network_viewer()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') = 'staff'
    and (public.os_network_staff() or coalesce(public.os_has_permission('partners', 'view'), false) or public.os_accounts_viewer());
$$;
create or replace function public.os_partner_discount(p_partner uuid, p_brand uuid)
returns numeric language sql stable security definer set search_path = public as $$
  select discount_pct from public.partner_brands where partner_id = p_partner and brand_id = p_brand and active;
$$;
revoke all on function public.os_partner_discount(uuid, uuid) from public, anon, authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Network admin
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Create or update a partner (and its contact). p: {contact_id?, name, phone, email, partner_type, parent_id, model,
-- address, city, pincode, lat, lng, radius_km, gstin, pan, agreement_from, agreement_to, fee_amount, deposit_amount, ...}
-- Discount, credit and commission terms go through os_partner_terms (GM / MD only).
create or replace function public.os_partner_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := nullif(p->>'contact_id', '')::uuid;
  v_type text := coalesce(nullif(p->>'partner_type', ''), 'dealer');
  v_gstin text := upper(nullif(trim(p->>'gstin'), ''));
  v_pin text := nullif(trim(p->>'pincode'), '');
  v_parent uuid := nullif(p->>'parent_id', '')::uuid;
begin
  if not public.os_network_staff() then raise exception 'Only the network team can add or change partners' using errcode = '42501'; end if;
  if nullif(trim(p->>'name'), '') is null then raise exception 'Give the partner''s name'; end if;
  if v_gstin is not null and v_gstin !~ '^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][0-9A-Z]Z[0-9A-Z]$' then raise exception 'The GSTIN does not look right'; end if;
  if v_pin is not null and v_pin !~ '^[1-9][0-9]{5}$' then raise exception 'The pincode must be 6 digits'; end if;
  if v_type = 'franchise_unit' and v_parent is not null
     and not exists (select 1 from public.partner_profiles where contact_id = v_parent and partner_type = 'franchise_master') then
    raise exception 'A unit can only sit under a master franchise';
  end if;
  if v_parent is not null and (select count(*) from public.partner_profiles where parent_id = v_parent and contact_id is distinct from v_id) >= 5 then
    raise exception 'A master franchise can hold at most 5 Urban Jula units';
  end if;
  if v_id is null then
    insert into public.contacts (kind, is_company, name, phone, email, street, city, pincode, gstin)
    values (case when v_type = 'architect' then 'architect' else 'partner' end, v_type <> 'architect', trim(p->>'name'),
            nullif(trim(p->>'phone'), ''), nullif(trim(p->>'email'), ''), nullif(trim(p->>'address'), ''),
            nullif(trim(p->>'city'), ''), v_pin, v_gstin)
    returning id into v_id;
  else
    update public.contacts set name = trim(p->>'name'), phone = coalesce(nullif(trim(p->>'phone'), ''), phone),
      email = coalesce(nullif(trim(p->>'email'), ''), email), city = coalesce(nullif(trim(p->>'city'), ''), city),
      pincode = coalesce(v_pin, pincode), gstin = coalesce(v_gstin, gstin), updated_at = now()
    where id = v_id;
  end if;
  insert into public.partner_profiles as pp (contact_id, partner_type, parent_id, model, address, city, pincode, lat, lng, radius_km,
    gstin, pan, agreement_from, agreement_to, fee_amount, deposit_amount, created_by)
  values (v_id, v_type, v_parent, nullif(p->>'model', ''), nullif(trim(p->>'address'), ''), nullif(trim(p->>'city'), ''), v_pin,
    nullif(p->>'lat', '')::numeric, nullif(p->>'lng', '')::numeric, nullif(p->>'radius_km', '')::numeric, v_gstin,
    upper(nullif(trim(p->>'pan'), '')), nullif(p->>'agreement_from', '')::date, nullif(p->>'agreement_to', '')::date,
    coalesce(nullif(p->>'fee_amount', '')::numeric, 0), coalesce(nullif(p->>'deposit_amount', '')::numeric, 0), auth.uid())
  on conflict (contact_id) do update set partner_type = excluded.partner_type, parent_id = excluded.parent_id, model = excluded.model,
    address = excluded.address, city = excluded.city, pincode = excluded.pincode, lat = excluded.lat, lng = excluded.lng,
    radius_km = excluded.radius_km, gstin = excluded.gstin, pan = excluded.pan, agreement_from = excluded.agreement_from,
    agreement_to = excluded.agreement_to, fee_amount = excluded.fee_amount, deposit_amount = excluded.deposit_amount, updated_at = now();
  return v_id;
end;
$$;

-- Discount per brand, credit and commission terms: the GM or MD only. p: {brands: [{brand_id, discount_pct, monthly_target, active}],
-- credit_days, credit_limit, royalty_pct, lead_commission_pct, territory_commission_pct, architect_fee_pct}
create or replace function public.os_partner_terms(p_partner uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare b jsonb;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD change discounts, credit and commission' using errcode = '42501'; end if;
  if not exists (select 1 from public.partner_profiles where contact_id = p_partner) then raise exception 'Partner not found'; end if;
  update public.partner_profiles set
    credit_days = coalesce(nullif(p->>'credit_days', '')::int, credit_days),
    credit_limit = coalesce(nullif(p->>'credit_limit', '')::numeric, credit_limit),
    royalty_pct = case when p ? 'royalty_pct' then nullif(p->>'royalty_pct', '')::numeric else royalty_pct end,
    lead_commission_pct = case when p ? 'lead_commission_pct' then nullif(p->>'lead_commission_pct', '')::numeric else lead_commission_pct end,
    territory_commission_pct = case when p ? 'territory_commission_pct' then nullif(p->>'territory_commission_pct', '')::numeric else territory_commission_pct end,
    architect_fee_pct = case when p ? 'architect_fee_pct' then nullif(p->>'architect_fee_pct', '')::numeric else architect_fee_pct end,
    updated_at = now()
  where contact_id = p_partner;
  for b in select * from jsonb_array_elements(coalesce(p->'brands', '[]')) loop
    if (b->>'discount_pct')::numeric not between 0 and 80 then raise exception 'A discount must be between 0 and 80%%'; end if;
    insert into public.partner_brands (partner_id, brand_id, discount_pct, monthly_target, active)
    values (p_partner, (b->>'brand_id')::uuid, (b->>'discount_pct')::numeric, nullif(b->>'monthly_target', '')::numeric, coalesce((b->>'active')::boolean, true))
    on conflict (partner_id, brand_id) do update set discount_pct = excluded.discount_pct, monthly_target = excluded.monthly_target, active = excluded.active;
  end loop;
end;
$$;

-- Set a partner's pincodes for a brand. Pincodes already held by another partner for that brand are refused.
create or replace function public.os_partner_territory(p_partner uuid, p_brand uuid, p_pincodes text[])
returns int language plpgsql security definer set search_path = public as $$
declare v_clash text; v_pins text[];
begin
  if not public.os_network_staff() then raise exception 'Only the network team can set territories' using errcode = '42501'; end if;
  select array_agg(distinct trim(x)) into v_pins from unnest(coalesce(p_pincodes, '{}')) x where trim(x) <> '';
  if exists (select 1 from unnest(coalesce(v_pins, '{}')) x where x !~ '^[1-9][0-9]{5}$') then raise exception 'Every pincode must be 6 digits'; end if;
  select string_agg(t.pincode || ' (' || c.name || ')', ', ') into v_clash
  from public.partner_territories t join public.contacts c on c.id = t.partner_id
  where t.brand_id = p_brand and t.partner_id <> p_partner and t.pincode = any (coalesce(v_pins, '{}'));
  if v_clash is not null then raise exception 'Already another partner''s territory: %', v_clash; end if;
  delete from public.partner_territories where partner_id = p_partner and brand_id = p_brand;
  insert into public.partner_territories (brand_id, pincode, partner_id) select p_brand, x, p_partner from unnest(coalesce(v_pins, '{}')) x;
  return coalesce(array_length(v_pins, 1), 0);
end;
$$;

-- The partner holding a pincode for a brand (lead routing, territory commission).
create or replace function public.os_partner_for_pincode(p_brand uuid, p_pincode text)
returns uuid language sql stable security definer set search_path = public as $$
  select t.partner_id from public.partner_territories t join public.partner_profiles pp on pp.contact_id = t.partner_id
  where t.brand_id = p_brand and t.pincode = p_pincode and pp.status = 'active';
$$;

-- Move a partner through onboarding: applied → kyc → agreement → active; suspend (orders blocked) or exit.
create or replace function public.os_partner_status(p_partner uuid, p_status text, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare pp public.partner_profiles;
begin
  if not public.os_network_staff() then raise exception 'Only the network team can change a partner''s status' using errcode = '42501'; end if;
  select * into pp from public.partner_profiles where contact_id = p_partner for update;
  if pp.contact_id is null then raise exception 'Partner not found'; end if;
  if p_status not in ('applied', 'kyc', 'agreement', 'active', 'suspended', 'exited') then raise exception 'Unknown status'; end if;
  if p_status in ('suspended', 'exited') and nullif(trim(p_note), '') is null then raise exception 'Say why'; end if;
  if p_status = 'active' and pp.partner_type <> 'architect' then
    if pp.gstin is null and pp.partner_type <> 'export_partner' then raise exception 'Add the GSTIN before activating'; end if;
    if not exists (select 1 from public.partner_brands where partner_id = p_partner and active) then
      raise exception 'Give the partner at least one brand and its discount first (GM or MD)';
    end if;
  end if;
  if p_status = 'exited' and not public.os_is_top_exec() then raise exception 'Only the GM or MD close a partner' using errcode = '42501'; end if;
  update public.partner_profiles set status = p_status, status_note = nullif(trim(p_note), ''), updated_at = now() where contact_id = p_partner;
  if p_status = 'exited' then
    delete from public.partner_territories where partner_id = p_partner;
    update public.user_access set is_active = false where partner_id = p_partner;
  end if;
end;
$$;

-- Link a login to a partner. The network team links owners; an owner adds and limits their own staff.
create or replace function public.os_partner_user(p_user uuid, p_partner uuid, p_type text, p_max_discount numeric, p_active boolean default true)
returns void language plpgsql security definer set search_path = public as $$
declare v_owner_partner uuid := case when public.os_partner_owner() then public.os_my_partner() end;
begin
  if p_type not in ('partner_owner', 'partner_staff', 'architect') then raise exception 'Unknown login type'; end if;
  if not (public.os_network_staff() or (v_owner_partner = p_partner and p_type = 'partner_staff')) then
    raise exception 'You cannot add this login' using errcode = '42501';
  end if;
  if exists (select 1 from public.user_access where user_id = p_user and user_type = 'staff') then
    raise exception 'This person is a staff member, not a partner login';
  end if;
  if p_type = 'partner_staff' and v_owner_partner is not null
     and coalesce(p_max_discount, 0) > coalesce((select max(discount_pct) from public.partner_brands where partner_id = p_partner), 0) then
    raise exception 'A staff discount cannot be more than your own discount';
  end if;
  insert into public.user_access (user_id, user_type, partner_id, is_active)
  values (p_user, p_type, p_partner, coalesce(p_active, true))
  on conflict (user_id) do update set user_type = excluded.user_type, partner_id = excluded.partner_id, is_active = excluded.is_active, updated_at = now();
  insert into public.partner_staff_limits (user_id, max_discount_pct) values (p_user, coalesce(p_max_discount, 0))
  on conflict (user_id) do update set max_discount_pct = excluded.max_discount_pct;
end;
$$;

-- Fees, deposits, scheme credits and manual adjustments (Accounts or the GM).
create or replace function public.os_partner_ledger_add(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_kind text := p->>'kind'; v_amt numeric := round((p->>'amount')::numeric, 2);
begin
  if not (public.os_is_top_exec() or public.os_accounts_staff()) then raise exception 'Only Accounts or the GM record account entries' using errcode = '42501'; end if;
  if v_kind not in ('fee', 'deposit_in', 'deposit_refund', 'scheme_credit', 'architect_fee_paid', 'adjustment') then raise exception 'Unknown entry'; end if;
  if coalesce(v_amt, 0) = 0 then raise exception 'Give the amount'; end if;
  if v_kind = 'scheme_credit' and not public.os_is_top_exec() then raise exception 'Scheme credits need the GM' using errcode = '42501'; end if;
  if nullif(trim(p->>'note'), '') is null then raise exception 'Add a note'; end if;
  -- signs: fees owed by the partner are +, deposits received / scheme credits / fees paid out are -
  insert into public.partner_ledger (partner_id, kind, entry_date, amount, order_id, note, created_by)
  values ((p->>'partner_id')::uuid, v_kind, coalesce(nullif(p->>'entry_date', '')::date, public.os_today()),
    case v_kind when 'fee' then abs(v_amt) when 'deposit_in' then -abs(v_amt) when 'deposit_refund' then abs(v_amt)
      when 'scheme_credit' then -abs(v_amt) when 'architect_fee_paid' then abs(v_amt) else v_amt end,
    nullif(p->>'order_id', '')::uuid, trim(p->>'note'), auth.uid())
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.os_showroom_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_loc uuid;
begin
  if not public.os_network_staff() then raise exception 'Only the network team can change showrooms' using errcode = '42501'; end if;
  if nullif(trim(p->>'name'), '') is null then raise exception 'Give the showroom a name'; end if;
  if v_id is null then
    insert into public.stock_locations (code, name, kind, is_active, address)
    values ('SR-' || upper(substr(regexp_replace(trim(p->>'name'), '[^A-Za-z0-9]', '', 'g'), 1, 10)), trim(p->>'name') || ' showroom', 'showroom', true, nullif(trim(p->>'address'), ''))
    on conflict do nothing returning id into v_loc;
    insert into public.showrooms (name, brand_ids, address, city, pincode, branch_name, manager_id, location_id, monthly_target, opening_hours, google_review_url)
    values (trim(p->>'name'), coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(p->'brand_ids') x), '{}'),
      nullif(trim(p->>'address'), ''), nullif(trim(p->>'city'), ''), nullif(trim(p->>'pincode'), ''), nullif(trim(p->>'branch_name'), ''),
      nullif(p->>'manager_id', '')::uuid, v_loc, nullif(p->>'monthly_target', '')::numeric, nullif(trim(p->>'opening_hours'), ''),
      nullif(trim(p->>'google_review_url'), ''))
    returning id into v_id;
  else
    update public.showrooms set name = trim(p->>'name'),
      brand_ids = coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(p->'brand_ids') x), brand_ids),
      address = nullif(trim(p->>'address'), ''), city = nullif(trim(p->>'city'), ''), pincode = nullif(trim(p->>'pincode'), ''),
      branch_name = nullif(trim(p->>'branch_name'), ''), manager_id = nullif(p->>'manager_id', '')::uuid,
      monthly_target = nullif(p->>'monthly_target', '')::numeric, opening_hours = nullif(trim(p->>'opening_hours'), ''),
      google_review_url = nullif(trim(p->>'google_review_url'), ''), active = coalesce((p->>'active')::boolean, active)
    where id = v_id;
  end if;
  return v_id;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Account, exposure, statement
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_partner_account_rows(p_partner uuid)
returns table (entry_date date, kind text, ref text, description text, amount numeric, order_id uuid, due_date date)
language sql stable security definer set search_path = public as $$
  select i.invoice_date, 'invoice', i.number, 'Invoice for ' || o.number, i.total, o.id,
         i.invoice_date + (select credit_days from public.partner_profiles where contact_id = p_partner)
  from public.invoices i join public.orders o on o.id = i.order_id
  where o.partner_id = p_partner and i.status = 'issued'
  union all
  select pm.received_on, 'payment', coalesce(pm.voucher_number, pm.reference), 'Payment for ' || o.number, -pm.amount, o.id, null
  from public.order_payments pm join public.orders o on o.id = pm.order_id
  where o.partner_id = p_partner and pm.status = 'verified'
  union all
  select cn.note_date, 'credit_note', cn.number, 'Credit note for ' || o.number, -cn.total, o.id, null
  from public.credit_notes cn join public.orders o on o.id = cn.order_id
  where o.partner_id = p_partner and cn.status in ('issued', 'approved')
  union all
  select l.entry_date, l.kind, null, coalesce(l.note, l.kind), l.amount, l.order_id, null
  from public.partner_ledger l where l.partner_id = p_partner;
$$;
revoke all on function public.os_partner_account_rows(uuid) from public, anon, authenticated;

-- Balance, overdue, open orders not yet invoiced, and what is left of the credit limit.
create or replace function public.os_partner_exposure(p_partner uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare pp public.partner_profiles; v_bal numeric; v_open numeric; v_over numeric;
begin
  select * into pp from public.partner_profiles where contact_id = p_partner;
  select coalesce(sum(amount) filter (where kind not in ('deposit_in', 'deposit_refund')), 0) into v_bal from public.os_partner_account_rows(p_partner);
  select coalesce(sum(o.amount_total - o.paid_verified), 0) into v_open from public.orders o
  where o.partner_id = p_partner and o.status not in ('cancelled') and not exists (select 1 from public.invoices i where i.order_id = o.id and i.status = 'issued');
  -- overdue: invoices past their credit days, less everything paid (oldest first)
  select greatest(coalesce(sum(amount) filter (where kind = 'invoice' and due_date < public.os_today()), 0)
                 + coalesce(sum(amount) filter (where kind in ('payment', 'credit_note')), 0), 0) into v_over
  from public.os_partner_account_rows(p_partner);
  return jsonb_build_object('balance', v_bal, 'open_orders', v_open, 'used', v_bal + v_open, 'limit', pp.credit_limit,
    'available', greatest(pp.credit_limit - (v_bal + v_open), 0), 'overdue', v_over, 'credit_days', pp.credit_days,
    'deposit', -(select coalesce(sum(amount), 0) from public.partner_ledger where partner_id = p_partner and kind in ('deposit_in', 'deposit_refund')));
end;
$$;
revoke all on function public.os_partner_exposure(uuid) from public, anon, authenticated;

-- The statement (owner, Accounts, network team). Partner staff never see it.
create or replace function public.os_partner_statement(p_partner uuid default null, p_from date default null, p_to date default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_p uuid := coalesce(p_partner, public.os_my_partner()); v_from date := coalesce(p_from, public.os_today() - 365); v_to date := coalesce(p_to, public.os_today());
begin
  if not ((public.os_partner_owner() and v_p = public.os_my_partner()) or public.os_network_viewer()) then
    raise exception 'Only the partner owner and our team can see the account' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'opening', (select coalesce(sum(amount), 0) from public.os_partner_account_rows(v_p) where entry_date < v_from and kind not in ('deposit_in', 'deposit_refund')),
    'rows', (select coalesce(jsonb_agg(jsonb_build_object('date', entry_date, 'kind', kind, 'ref', ref, 'description', description,
        'amount', amount, 'order_id', order_id, 'due_date', due_date) order by entry_date, kind), '[]')
      from public.os_partner_account_rows(v_p) where entry_date between v_from and v_to),
    'exposure', public.os_partner_exposure(v_p));
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Partner orders
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Save a draft (partner portal, or our staff on the partner's behalf). p: {id?, partner_id (staff only), deliver_to,
-- customer_name, site_address, site_city, site_pincode, site_phone, note, partner_quote_id,
-- lines: [{product_id?, description, qty, finish_note}]}
create or replace function public.os_partner_order_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
  v_partner uuid := coalesce(public.os_my_partner(), nullif(p->>'partner_id', '')::uuid);
  po public.partner_orders;
  l jsonb; i int := 0;
begin
  if public.os_my_partner() is null and not public.os_network_staff() then raise exception 'You cannot place partner orders' using errcode = '42501'; end if;
  if (select user_type from public.user_access where user_id = auth.uid()) = 'architect' then raise exception 'Architects refer clients; they do not order' using errcode = '42501'; end if;
  if v_partner is null or not exists (select 1 from public.partner_profiles where contact_id = v_partner and status = 'active') then
    raise exception 'This partner is not active, so it cannot order';
  end if;
  if v_id is not null then
    select * into po from public.partner_orders where id = v_id for update;
    if po.id is null or po.partner_id <> v_partner then raise exception 'Order not found'; end if;
    if po.status not in ('draft') then raise exception 'This order is already sent'; end if;
  end if;
  if coalesce(p->>'deliver_to', 'store') = 'customer' and nullif(trim(p->>'site_address'), '') is null then
    raise exception 'Give the customer''s address for direct delivery';
  end if;
  if jsonb_array_length(coalesce(p->'lines', '[]')) = 0 then raise exception 'Add at least one item'; end if;
  if v_id is null then
    insert into public.partner_orders (partner_id, created_by) values (v_partner, auth.uid()) returning id into v_id;
  end if;
  update public.partner_orders set deliver_to = coalesce(nullif(p->>'deliver_to', ''), 'store'),
    customer_name = nullif(trim(p->>'customer_name'), ''), site_address = nullif(trim(p->>'site_address'), ''),
    site_city = nullif(trim(p->>'site_city'), ''), site_pincode = nullif(trim(p->>'site_pincode'), ''),
    site_phone = nullif(trim(p->>'site_phone'), ''), note = nullif(trim(p->>'note'), ''),
    partner_quote_id = nullif(p->>'partner_quote_id', '')::uuid, updated_at = now()
  where id = v_id;
  delete from public.partner_order_lines where partner_order_id = v_id;
  for l in select * from jsonb_array_elements(p->'lines') loop
    i := i + 1;
    if nullif(l->>'product_id', '') is not null and not exists (
      select 1 from public.products pr join public.partner_brands pb on pb.brand_id = pr.brand_id and pb.partner_id = v_partner and pb.active
      where pr.id = (l->>'product_id')::uuid and pr.is_catalogue and not pr.archived) then
      raise exception 'Item % is not in your catalogue', i;
    end if;
    if coalesce((l->>'qty')::numeric, 0) <= 0 then raise exception 'Item % needs a quantity', i; end if;
    insert into public.partner_order_lines (partner_order_id, sort, product_id, description, qty, finish_note, photo_attachment_id)
    values (v_id, i, nullif(l->>'product_id', '')::uuid,
      coalesce(nullif(trim(l->>'description'), ''), (select name from public.products where id = nullif(l->>'product_id', '')::uuid), 'Custom item'),
      (l->>'qty')::numeric, nullif(trim(l->>'finish_note'), ''), nullif(l->>'photo_attachment_id', '')::uuid);
  end loop;
  return v_id;
end;
$$;

-- Price the lines of a partner order: catalogue items at MRP less the partner's discount for the item's brand.
create or replace function public.os_partner_order_price(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare po public.partner_orders;
begin
  select * into po from public.partner_orders where id = p_id;
  update public.partner_order_lines l set unit_mrp = pr.mrp,
    discount_pct = coalesce(public.os_partner_discount(po.partner_id, pr.brand_id), 0),
    amount = round(l.qty * pr.mrp * (1 - coalesce(public.os_partner_discount(po.partner_id, pr.brand_id), 0) / 100), 2)
  from public.products pr where pr.id = l.product_id and l.partner_order_id = p_id;
  update public.partner_order_lines set amount = round(qty * unit_mrp * (1 - coalesce(discount_pct, 0) / 100), 2)
  where partner_order_id = p_id and product_id is null and unit_mrp is not null;
  update public.partner_orders set total_mrp = (select sum(qty * unit_mrp) from public.partner_order_lines where partner_order_id = p_id),
    total = (select sum(amount) from public.partner_order_lines where partner_order_id = p_id)
  where id = p_id;
end;
$$;
revoke all on function public.os_partner_order_price(uuid) from public, anon, authenticated;

-- Turn an accepted partner order into a real order (internal).
create or replace function public.os_partner_order_book(p_id uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  po public.partner_orders; pp public.partner_profiles; c public.contacts;
  v_brand uuid; v_code text; v_seg text; v_adv numeric; v_order uuid; v_sales uuid;
begin
  select * into po from public.partner_orders where id = p_id for update;
  select * into pp from public.partner_profiles where contact_id = po.partner_id;
  select * into c from public.contacts where id = po.partner_id;
  select pr.brand_id into v_brand from public.partner_order_lines l join public.products pr on pr.id = l.product_id
  where l.partner_order_id = p_id group by pr.brand_id order by sum(l.amount) desc nulls last limit 1;
  v_brand := coalesce(v_brand, (select brand_id from public.partner_brands where partner_id = po.partner_id and active order by discount_pct desc limit 1));
  select code into v_code from public.brands where id = v_brand;
  v_seg := case when pp.credit_days > 0 then 'partner_credit' else 'partner' end;
  v_adv := case when pp.credit_days > 0 then 0 else coalesce((select advance_pct from public.sales_segments where code = 'partner'), 50) end;
  -- the partner's account manager: the person who linked them, else the Sales Head
  v_sales := coalesce(pp.created_by, (select ua.user_id from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
                                      where rt.code = 'sales_head' and ua.is_active limit 1));
  insert into public.orders (number, contact_id, salesperson_id, brand_id, segment_code, order_date, status, price_includes_gst,
    total_mrp, amount_untaxed, amount_total, advance_pct, advance_due, site_address, site_city, site_pincode, site_contact_name,
    site_contact_phone, installation_needed, partner_id, created_by)
  values (public.next_document_number('sales_order', coalesce(v_code, 'MS')), po.partner_id, v_sales, v_brand, v_seg, public.os_today(), 'booked', true,
    po.total_mrp, round(po.total / 1.18, 2), po.total, v_adv, round(po.total * v_adv / 100, 0),
    case when po.deliver_to = 'customer' then po.site_address else coalesce(pp.address, c.street) end,
    case when po.deliver_to = 'customer' then po.site_city else coalesce(pp.city, c.city) end,
    case when po.deliver_to = 'customer' then po.site_pincode else coalesce(pp.pincode, c.pincode) end,
    case when po.deliver_to = 'customer' then po.customer_name else c.name end,
    case when po.deliver_to = 'customer' then po.site_phone else c.phone end,
    po.deliver_to = 'customer', po.partner_id, coalesce(po.decided_by, po.submitted_by))
  returning id into v_order;
  insert into public.order_lines (order_id, sort, line_kind, product_id, brand_id, description, qty, unit_mrp, discount_pct, amount, gst_rate, customisation_note)
  select v_order, l.sort, 'product', l.product_id, coalesce(pr.brand_id, v_brand), l.description, l.qty, l.unit_mrp, l.discount_pct, l.amount,
         coalesce(pr.gst_rate, 18), l.finish_note
  from public.partner_order_lines l left join public.products pr on pr.id = l.product_id
  where l.partner_order_id = p_id order by l.sort;
  -- materials and the client PO: the partner order itself is the PO
  update public.orders set po_kind = 'client_po', po_ref = po.number, po_status = 'verified', po_verified_at = now() where id = v_order;
  update public.partner_orders set status = 'accepted', order_id = v_order, decided_at = coalesce(decided_at, now()), updated_at = now() where id = p_id;
  perform public.os_order_event(v_order, 'booked', 'Booked from partner order ' || po.number, null);
  perform public.os_notify('partner.order_accepted', 'Order ' || po.number || ' accepted',
    'Booked as ' || (select number from public.orders where id = v_order) || '. We will keep you posted on the dates.',
    '/p/orders/' || p_id, po.submitted_by, 'partner_order', p_id);
  return v_order;
end;
$$;
revoke all on function public.os_partner_order_book(uuid) from public, anon, authenticated;

-- Send the order. Catalogue-only orders within credit book at once; custom items wait for us (same working day);
-- over the limit or with overdue bills it goes on hold until paid or the GM releases it.
create or replace function public.os_partner_order_submit(p_id uuid)
returns text language plpgsql security definer set search_path = public as $$
declare po public.partner_orders; pp public.partner_profiles; v_exp jsonb; v_reason text;
begin
  select * into po from public.partner_orders where id = p_id for update;
  if po.id is null or not (po.partner_id = public.os_my_partner() or public.os_network_staff()) then raise exception 'Order not found'; end if;
  if po.status <> 'draft' then raise exception 'This order is already sent'; end if;
  select * into pp from public.partner_profiles where contact_id = po.partner_id;
  if pp.status <> 'active' then raise exception 'This partner is suspended, so new orders are blocked'; end if;
  perform public.os_partner_order_price(p_id);
  select * into po from public.partner_orders where id = p_id;
  update public.partner_orders set number = coalesce(number, public.next_document_number('partner_order', '')),
    submitted_by = auth.uid(), submitted_at = now(), updated_at = now() where id = p_id;
  select * into po from public.partner_orders where id = p_id;
  if exists (select 1 from public.partner_order_lines where partner_order_id = p_id and product_id is null) then
    update public.partner_orders set status = 'to_review' where id = p_id;
    perform public.os_notify('partner.order_new', 'Partner order ' || po.number || ' to price',
      (select name from public.contacts where id = po.partner_id) || ' ordered a custom item. Price it today.', '/network/orders/' || p_id, null, 'partner_order', p_id);
    return 'to_review';
  end if;
  if pp.credit_days > 0 then
    v_exp := public.os_partner_exposure(po.partner_id);
    if (v_exp->>'overdue')::numeric > 0 then
      v_reason := 'Bills of ₹' || to_char((v_exp->>'overdue')::numeric, 'FM99,99,99,990') || ' are past their due date';
    elsif (v_exp->>'used')::numeric + po.total > pp.credit_limit then
      v_reason := 'This order takes the account over its credit limit of ₹' || to_char(pp.credit_limit, 'FM99,99,99,990');
    end if;
    if v_reason is not null then
      update public.partner_orders set status = 'on_hold', hold_reason = v_reason where id = p_id;
      perform public.os_notify('partner.order_hold', 'Partner order ' || po.number || ' on hold', v_reason, '/network/orders/' || p_id, null, 'partner_order', p_id);
      return 'on_hold';
    end if;
  end if;
  perform public.os_partner_order_book(p_id);
  return 'accepted';
end;
$$;

-- Our review of a custom or held order. p: {accept: bool, note, prices: [{line_id, unit_mrp, discount_pct}], release: bool}
-- Releasing a credit hold needs the GM or MD and a reason.
create or replace function public.os_partner_order_decide(p_id uuid, p jsonb)
returns text language plpgsql security definer set search_path = public as $$
declare po public.partner_orders; x jsonb;
begin
  if not public.os_network_staff() then raise exception 'Only the network team decides partner orders' using errcode = '42501'; end if;
  select * into po from public.partner_orders where id = p_id for update;
  if po.id is null then raise exception 'Order not found'; end if;
  if po.status not in ('to_review', 'on_hold') then raise exception 'This order is not waiting for a decision'; end if;
  update public.partner_orders set decided_by = auth.uid(), decided_at = now(), decision_note = nullif(trim(p->>'note'), '') where id = p_id;
  if not coalesce((p->>'accept')::boolean, false) then
    if nullif(trim(p->>'note'), '') is null then raise exception 'Say why it is declined'; end if;
    update public.partner_orders set status = 'declined' where id = p_id;
    perform public.os_notify('partner.order_accepted', 'Order ' || po.number || ' declined', trim(p->>'note'), '/p/orders/' || p_id, po.submitted_by, 'partner_order', p_id);
    return 'declined';
  end if;
  for x in select * from jsonb_array_elements(coalesce(p->'prices', '[]')) loop
    update public.partner_order_lines set unit_mrp = (x->>'unit_mrp')::numeric,
      discount_pct = coalesce(nullif(x->>'discount_pct', '')::numeric, (select max(discount_pct) from public.partner_brands where partner_id = po.partner_id))
    where id = (x->>'line_id')::uuid and partner_order_id = p_id;
  end loop;
  if exists (select 1 from public.partner_order_lines where partner_order_id = p_id and unit_mrp is null) then
    raise exception 'Give a price (MRP) for every custom item';
  end if;
  perform public.os_partner_order_price(p_id);
  if po.status = 'on_hold' then
    if not public.os_is_top_exec() then raise exception 'Only the GM or MD release a credit hold' using errcode = '42501'; end if;
    if nullif(trim(p->>'note'), '') is null then raise exception 'Say why the hold is released'; end if;
  end if;
  perform public.os_partner_order_book(p_id);
  return 'accepted';
end;
$$;

-- A held order goes ahead by itself once the partner has paid: run on the sweep and on demand.
create or replace function public.os_partner_order_retry(p_id uuid)
returns text language plpgsql security definer set search_path = public as $$
declare po public.partner_orders; v_exp jsonb; pp public.partner_profiles;
begin
  select * into po from public.partner_orders where id = p_id for update;
  if po.status <> 'on_hold' then return po.status; end if;
  if not (po.partner_id = public.os_my_partner() or public.os_network_staff() or auth.uid() is null) then raise exception 'Order not found'; end if;
  select * into pp from public.partner_profiles where contact_id = po.partner_id;
  v_exp := public.os_partner_exposure(po.partner_id);
  if (v_exp->>'overdue')::numeric > 0 or (v_exp->>'used')::numeric + po.total > pp.credit_limit then return 'on_hold'; end if;
  perform public.os_partner_order_book(p_id);
  return 'accepted';
end;
$$;

create or replace function public.os_partner_order_cancel(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare po public.partner_orders;
begin
  select * into po from public.partner_orders where id = p_id for update;
  if po.id is null or not (po.partner_id = public.os_my_partner() or public.os_network_staff()) then raise exception 'Order not found'; end if;
  if po.status not in ('draft', 'to_review', 'on_hold') then raise exception 'A booked order can only be changed through us'; end if;
  update public.partner_orders set status = 'cancelled', updated_at = now() where id = p_id;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Franchise leads and customer quotes
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Pass a lead to the partner holding its territory (or a named partner).
create or replace function public.os_lead_to_partner(p_lead uuid, p_partner uuid default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare l public.leads; v_partner uuid; v_pin text; v_owner uuid;
begin
  select * into l from public.leads where id = p_lead for update;
  if l.id is null then raise exception 'Lead not found'; end if;
  if not (public.os_network_staff() or public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id)) then
    raise exception 'You cannot pass this lead on' using errcode = '42501';
  end if;
  select pincode into v_pin from public.contacts where id = l.contact_id;
  v_partner := coalesce(p_partner, public.os_partner_for_pincode(l.brand_id, v_pin));
  if v_partner is null then raise exception 'No partner holds this pincode for this brand'; end if;
  if not exists (select 1 from public.partner_profiles where contact_id = v_partner and status = 'active') then raise exception 'That partner is not active'; end if;
  update public.leads set partner_id = v_partner, updated_at = now() where id = p_lead;
  select user_id into v_owner from public.user_access where partner_id = v_partner and user_type = 'partner_owner' and is_active limit 1;
  perform public.os_notify('partner.lead_sent', 'New lead: ' || coalesce(l.title, 'enquiry'), 'From Minimal Stroke, in your territory. Call within 24 hours.',
    '/p/leads', v_owner, 'lead', p_lead);
  return v_partner;
end;
$$;

-- Partner updates their lead: p: {lead_id?, name, phone, city, pincode, interest, stage (new/contacted/quoted/won/lost),
-- note, next_followup_at, for_ms: true when the lead is for Minimal Stroke furniture (lead commission)}
create or replace function public.os_partner_lead_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_partner uuid := public.os_my_partner(); v_id uuid := nullif(p->>'lead_id', '')::uuid; v_contact uuid; v_stage text;
begin
  if v_partner is null then raise exception 'Only partner logins use this' using errcode = '42501'; end if;
  v_stage := case p->>'stage' when 'new' then 'new' when 'contacted' then 'qualified' when 'quoted' then 'quote_sent'
                when 'won' then 'won' when 'lost' then 'lost' else null end;
  if v_id is null then
    if nullif(trim(p->>'name'), '') is null then raise exception 'Give the customer''s name'; end if;
    insert into public.contacts (kind, name, phone, city, pincode, lead_source) values ('customer', trim(p->>'name'), nullif(trim(p->>'phone'), ''),
      nullif(trim(p->>'city'), ''), nullif(trim(p->>'pincode'), ''), 'partner') returning id into v_contact;
    insert into public.leads (title, contact_id, brand_id, stage_code, segment_code, source_code, city, product_interest,
      partner_id, origin_partner_id, partner_note, next_followup_at, created_by)
    values (trim(p->>'name') || coalesce(' · ' || nullif(trim(p->>'interest'), ''), ''), v_contact,
      (select brand_id from public.partner_brands where partner_id = v_partner and active order by discount_pct desc limit 1),
      coalesce(v_stage, 'new'), 'showroom', 'partner', nullif(trim(p->>'city'), ''), nullif(trim(p->>'interest'), ''),
      case when coalesce((p->>'for_ms')::boolean, false) then null else v_partner end, v_partner,
      nullif(trim(p->>'note'), ''), nullif(p->>'next_followup_at', '')::timestamptz, auth.uid())
    returning id into v_id;
    if coalesce((p->>'for_ms')::boolean, false) then
      perform public.os_notify('architect.referral_new', 'Lead from ' || (select name from public.contacts where id = v_partner),
        trim(p->>'name') || coalesce(', ' || nullif(trim(p->>'city'), ''), '') || ': ' || coalesce(nullif(trim(p->>'interest'), ''), 'furniture'),
        '/sales/' || v_id, null, 'lead', v_id);
    end if;
  else
    if not exists (select 1 from public.leads where id = v_id and partner_id = v_partner) then raise exception 'Lead not found'; end if;
    update public.leads set stage_code = coalesce(v_stage, stage_code), partner_note = coalesce(nullif(trim(p->>'note'), ''), partner_note),
      next_followup_at = case when p ? 'next_followup_at' then nullif(p->>'next_followup_at', '')::timestamptz else next_followup_at end,
      closed_at = case when v_stage in ('won', 'lost') then now() else closed_at end, last_activity_at = now(), updated_at = now()
    where id = v_id;
  end if;
  return v_id;
end;
$$;

create or replace view public.partner_lead_list as
select l.id, l.title, c.name as customer_name, c.phone, coalesce(l.city, c.city) as city, c.pincode, l.product_interest,
       case l.stage_code when 'new' then 'new' when 'won' then 'won' when 'lost' then 'lost' when 'quote_sent' then 'quoted'
         when 'negotiation' then 'quoted' else 'contacted' end as stage,
       l.partner_note, l.next_followup_at, l.created_at, (l.origin_partner_id is null) as from_ms, b.name as brand_name
from public.leads l left join public.contacts c on c.id = l.contact_id left join public.brands b on b.id = l.brand_id
where l.partner_id = public.os_my_partner() and l.deleted_at is null;

-- Customer quotes by the franchise: MRP prices, discount within the login's limit (owner: their own discount).
-- p: {id?, lead_id, customer_name, customer_city, customer_phone, discount_pct, valid_until, note, status,
-- lines: [{product_id, description, qty, finish_note, unit_mrp (custom only)}]}
create or replace function public.os_partner_quote_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_partner uuid := public.os_my_partner(); v_id uuid := nullif(p->>'id', '')::uuid; l jsonb; i int := 0;
  v_max numeric; v_disc numeric := coalesce(nullif(p->>'discount_pct', '')::numeric, 0); v_mrp numeric;
begin
  if v_partner is null or (select user_type from public.user_access where user_id = auth.uid()) = 'architect' then
    raise exception 'Only partner logins make customer quotes' using errcode = '42501';
  end if;
  v_max := case when public.os_partner_owner() then (select max(discount_pct) from public.partner_brands where partner_id = v_partner)
                else coalesce((select max_discount_pct from public.partner_staff_limits where user_id = auth.uid()), 0) end;
  if v_disc > v_max then raise exception 'You can give a discount of up to % per cent', trim_scale(v_max); end if;
  if nullif(trim(p->>'customer_name'), '') is null then raise exception 'Give the customer''s name'; end if;
  if v_id is null then
    insert into public.partner_quotes (number, partner_id, customer_name, created_by) values (public.next_document_number('partner_quote', ''), v_partner, trim(p->>'customer_name'), auth.uid())
    returning id into v_id;
  elsif not exists (select 1 from public.partner_quotes where id = v_id and partner_id = v_partner) then raise exception 'Quote not found';
  end if;
  update public.partner_quotes set lead_id = nullif(p->>'lead_id', '')::uuid, customer_name = trim(p->>'customer_name'),
    customer_city = nullif(trim(p->>'customer_city'), ''), customer_phone = nullif(trim(p->>'customer_phone'), ''), discount_pct = v_disc,
    valid_until = coalesce(nullif(p->>'valid_until', '')::date, public.os_today() + 15), note = nullif(trim(p->>'note'), ''),
    status = coalesce(nullif(p->>'status', ''), status), updated_at = now()
  where id = v_id;
  if p ? 'lines' then
    delete from public.partner_quote_lines where partner_quote_id = v_id;
    for l in select * from jsonb_array_elements(p->'lines') loop
      i := i + 1;
      select mrp into v_mrp from public.products where id = nullif(l->>'product_id', '')::uuid;
      v_mrp := coalesce(v_mrp, nullif(l->>'unit_mrp', '')::numeric);
      if v_mrp is null then raise exception 'Item % needs a price', i; end if;
      insert into public.partner_quote_lines (partner_quote_id, sort, product_id, description, qty, finish_note, unit_mrp, amount)
      values (v_id, i, nullif(l->>'product_id', '')::uuid,
        coalesce(nullif(trim(l->>'description'), ''), (select name from public.products where id = nullif(l->>'product_id', '')::uuid), 'Item'),
        (l->>'qty')::numeric, nullif(trim(l->>'finish_note'), ''), v_mrp, round((l->>'qty')::numeric * v_mrp * (1 - v_disc / 100), 2));
    end loop;
  else
    update public.partner_quote_lines set amount = round(qty * unit_mrp * (1 - v_disc / 100), 2) where partner_quote_id = v_id;
  end if;
  update public.partner_quotes set total_mrp = (select sum(qty * unit_mrp) from public.partner_quote_lines where partner_quote_id = v_id),
    total = (select sum(amount) from public.partner_quote_lines where partner_quote_id = v_id) where id = v_id;
  return v_id;
end;
$$;

create or replace view public.partner_quote_list as
select q.id, q.number, q.partner_id, q.lead_id, q.customer_name, q.customer_city, q.customer_phone, q.discount_pct, q.status,
       q.valid_until, q.note, q.total_mrp, q.total, q.created_at, q.updated_at, p.full_name as made_by,
       (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'product_id', l.product_id, 'description', l.description, 'qty', l.qty,
          'finish_note', l.finish_note, 'unit_mrp', l.unit_mrp, 'amount', l.amount, 'image_path', pr.image_path) order by l.sort), '[]')
        from public.partner_quote_lines l left join public.products pr on pr.id = l.product_id where l.partner_quote_id = q.id) as lines,
       (select po.id from public.partner_orders po where po.partner_quote_id = q.id and po.status not in ('cancelled', 'declined') limit 1) as partner_order_id
from public.partner_quotes q left join public.profiles p on p.id = q.created_by
where q.partner_id = public.os_my_partner();

-- Order from a won customer quote: catalogue lines carry over; custom ones go as custom items for us to price.
create or replace function public.os_partner_order_from_quote(p_quote uuid, p_deliver_to text default 'store')
returns uuid language plpgsql security definer set search_path = public as $$
declare q public.partner_quotes; v_id uuid;
begin
  select * into q from public.partner_quotes where id = p_quote;
  if q.id is null or q.partner_id <> public.os_my_partner() then raise exception 'Quote not found'; end if;
  if exists (select 1 from public.partner_orders where partner_quote_id = p_quote and status not in ('cancelled', 'declined')) then
    raise exception 'An order already exists for this quote';
  end if;
  v_id := public.os_partner_order_save(jsonb_build_object('deliver_to', p_deliver_to, 'customer_name', q.customer_name,
    'site_city', q.customer_city, 'site_phone', q.customer_phone, 'partner_quote_id', q.id,
    'site_address', case when p_deliver_to = 'customer' then coalesce(q.customer_city, 'To confirm') end,
    'lines', (select jsonb_agg(jsonb_build_object('product_id', product_id, 'description', description, 'qty', qty, 'finish_note', finish_note) order by sort)
              from public.partner_quote_lines where partner_quote_id = p_quote)));
  update public.partner_quotes set status = 'won', updated_at = now() where id = p_quote;
  return v_id;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Architects
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Orders take the architect from their lead.
create or replace function public.os_order_architect_fill()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.architect_contact_id is null and new.lead_id is not null then
    select architect_contact_id into new.architect_contact_id from public.leads where id = new.lead_id;
  end if;
  if new.architect_contact_id is not null and new.architect_fee_pct is null then
    new.architect_fee_pct := coalesce((select architect_fee_pct from public.partner_profiles where contact_id = new.architect_contact_id),
                                      public.os_setting_num('architect.default_fee_pct', 10));
  end if;
  return new;
end;
$$;
drop trigger if exists orders_architect_fill on public.orders;
create trigger orders_architect_fill before insert on public.orders for each row execute function public.os_order_architect_fill();

-- The fee on one order, agreed case by case (sales side of the order, Accounts, GM).
create or replace function public.os_order_architect_fee(p_order uuid, p_architect uuid, p_pct numeric, p_amount numeric)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order for update;
  if o.id is null then raise exception 'Order not found'; end if;
  if not (public.os_order_sales_side(o.salesperson_id, o.brand_id) or public.os_accounts_staff() or public.os_is_top_exec()) then
    raise exception 'You cannot change the architect fee on this order' using errcode = '42501';
  end if;
  if p_pct is not null and (p_pct < 0 or p_pct > 25) then raise exception 'The fee must be 0 to 25%%'; end if;
  if exists (select 1 from public.partner_ledger where order_id = p_order and kind = 'architect_fee') then
    raise exception 'The fee is already due to the architect; change it with an adjustment in Accounts';
  end if;
  update public.orders set architect_contact_id = p_architect, architect_fee_pct = p_pct, architect_fee_amount = p_amount where id = p_order;
end;
$$;

-- Architect portal: their referred clients (quotes and orders at MRP values) and fees.
create or replace function public.os_architect_home()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_a uuid := public.os_my_partner();
begin
  if v_a is null or (select user_type from public.user_access where user_id = auth.uid()) <> 'architect' then
    raise exception 'This page is for architects and designers' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'name', (select name from public.contacts where id = v_a),
    'leads', (select coalesce(jsonb_agg(jsonb_build_object('title', l.title, 'customer', c.name, 'city', coalesce(l.city, c.city),
        'stage', ls.name, 'created_at', l.created_at) order by l.created_at desc), '[]')
      from public.leads l left join public.contacts c on c.id = l.contact_id left join public.lead_stages ls on ls.code = l.stage_code
      where l.architect_contact_id = v_a and l.deleted_at is null),
    'orders', (select coalesce(jsonb_agg(jsonb_build_object('number', o.number, 'customer', c.name, 'value', o.amount_total, 'status', o.status,
        'promised', o.promised_date, 'fee', coalesce(o.architect_fee_amount, round(o.amount_untaxed * coalesce(o.architect_fee_pct, 0) / 100, 0)),
        'fee_due', exists (select 1 from public.partner_ledger x where x.order_id = o.id and x.kind = 'architect_fee')) order by o.order_date desc), '[]')
      from public.orders o left join public.contacts c on c.id = o.contact_id where o.architect_contact_id = v_a and o.status <> 'cancelled'),
    'fees', jsonb_build_object(
      'earned', -(select coalesce(sum(amount), 0) from public.partner_ledger where partner_id = v_a and kind = 'architect_fee'),
      'paid', (select coalesce(sum(amount), 0) from public.partner_ledger where partner_id = v_a and kind = 'architect_fee_paid')));
end;
$$;

-- An architect (or a franchise for Minimal Stroke furniture) refers a client: a lead goes to the Sales Head.
create or replace function public.os_architect_referral(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_a uuid := public.os_my_partner(); v_c uuid; v_l uuid;
begin
  if v_a is null or (select user_type from public.user_access where user_id = auth.uid()) <> 'architect' then
    raise exception 'Only architect logins refer clients here' using errcode = '42501';
  end if;
  if nullif(trim(p->>'name'), '') is null or nullif(trim(p->>'phone'), '') is null then raise exception 'Give the client''s name and phone'; end if;
  insert into public.contacts (kind, name, phone, city, pincode, lead_source) values ('customer', trim(p->>'name'), trim(p->>'phone'),
    nullif(trim(p->>'city'), ''), nullif(trim(p->>'pincode'), ''), 'architect') returning id into v_c;
  insert into public.leads (title, contact_id, brand_id, stage_code, segment_code, source_code, city, product_interest, architect_contact_id, created_by)
  values (trim(p->>'name') || coalesce(' · ' || nullif(trim(p->>'interest'), ''), ''), v_c, nullif(p->>'brand_id', '')::uuid, 'new', 'architect_id',
    'architect', nullif(trim(p->>'city'), ''), nullif(trim(p->>'interest'), ''), v_a, auth.uid())
  returning id into v_l;
  perform public.os_notify('architect.referral_new', 'Referral from ' || (select name from public.contacts where id = v_a),
    trim(p->>'name') || coalesce(', ' || nullif(trim(p->>'city'), ''), ''), '/sales/' || v_l, null, 'lead', v_l);
  return v_l;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Partner portal reads
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Catalogue for the partner's brands. Net price only for the owner.
create or replace function public.os_partner_catalogue(p_search text default null, p_brand uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_p uuid := public.os_my_partner(); v_owner boolean := public.os_partner_owner();
begin
  if v_p is null then raise exception 'Only partner logins see this catalogue' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', pr.id, 'code', pr.code, 'name', pr.name, 'brand', b.name, 'brand_id', pr.brand_id,
      'mrp', pr.mrp, 'dims', pr.dims, 'image_path', pr.image_path,
      'net', case when v_owner then round(pr.mrp * (1 - pb.discount_pct / 100), 2) end) order by b.name, pr.name), '[]')
    from (select p2.* from public.products p2
          join public.partner_brands pb2 on pb2.brand_id = p2.brand_id and pb2.partner_id = v_p and pb2.active
          where p2.is_catalogue and not p2.archived and p2.mrp > 0
          and (p_brand is null or p2.brand_id = p_brand)
          and (p_search is null or p2.name ilike '%' || p_search || '%' or p2.code ilike '%' || p_search || '%')
          order by p2.name limit 300) pr
    join public.partner_brands pb on pb.brand_id = pr.brand_id and pb.partner_id = v_p and pb.active
    left join public.brands b on b.id = pr.brand_id);
end;
$$;

create or replace view public.partner_order_list as
select po.id, po.number, po.partner_id, c.name as partner_name, po.status, po.deliver_to, po.customer_name, po.site_city,
       po.hold_reason, po.decision_note, po.created_at, po.submitted_at,
       case when public.os_partner_owner() or public.os_network_viewer() then po.total end as total,
       po.total_mrp, o.id as order_id, o.number as order_number, o.status as order_status, o.promised_date, o.forecast_date,
       o.dispatched_at, o.delivered_at,
       (select count(*) from public.partner_order_lines l where l.partner_order_id = po.id) as lines,
       (select count(*) from public.partner_order_lines l where l.partner_order_id = po.id and l.product_id is null) as custom_lines
from public.partner_orders po
join public.contacts c on c.id = po.partner_id
left join public.orders o on o.id = po.order_id
where auth.uid() is not null and (po.partner_id = public.os_my_partner() or public.os_network_viewer());

create or replace function public.os_partner_order_view(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare po public.partner_orders; v_money boolean;
begin
  select * into po from public.partner_orders where id = p_id;
  if po.id is null or not (po.partner_id = public.os_my_partner() or public.os_network_viewer()) then raise exception 'Order not found'; end if;
  v_money := public.os_partner_owner() or public.os_network_viewer();
  return jsonb_build_object(
    'order', (select to_jsonb(x) from public.partner_order_list x where x.id = p_id),
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'product_id', l.product_id, 'description', l.description, 'qty', l.qty,
        'finish_note', l.finish_note, 'unit_mrp', l.unit_mrp, 'image_path', pr.image_path,
        'discount_pct', case when v_money then l.discount_pct end, 'amount', case when v_money then l.amount end) order by l.sort), '[]')
      from public.partner_order_lines l left join public.products pr on pr.id = l.product_id where l.partner_order_id = p_id),
    'exposure', case when public.os_network_viewer() or public.os_partner_owner() then public.os_partner_exposure(po.partner_id) end,
    'can', jsonb_build_object('decide', public.os_network_staff() and po.status in ('to_review', 'on_hold'),
      'release', public.os_is_top_exec() and po.status = 'on_hold', 'edit', po.status = 'draft',
      'cancel', po.status in ('draft', 'to_review', 'on_hold')));
end;
$$;

create or replace function public.os_partner_home()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_p uuid := public.os_my_partner(); v_owner boolean := public.os_partner_owner(); pp public.partner_profiles; m date := date_trunc('month', public.os_today())::date;
begin
  if v_p is null then raise exception 'Only partner logins see this page' using errcode = '42501'; end if;
  select * into pp from public.partner_profiles where contact_id = v_p;
  return jsonb_build_object(
    'partner', jsonb_build_object('id', v_p, 'name', (select name from public.contacts where id = v_p), 'type', pp.partner_type, 'status', pp.status,
      'city', pp.city, 'agreement_to', pp.agreement_to),
    'owner', v_owner,
    'user_type', (select user_type from public.user_access where user_id = auth.uid()),
    'brands', (select coalesce(jsonb_agg(jsonb_build_object('brand_id', pb.brand_id, 'brand', b.name,
        'discount_pct', case when v_owner then pb.discount_pct end, 'target', case when v_owner then pb.monthly_target end,
        'achieved', case when v_owner then (select coalesce(sum(o.total_mrp), 0) from public.orders o where o.partner_id = v_p and o.brand_id = pb.brand_id
          and o.order_date >= m and o.status <> 'cancelled') end)), '[]')
      from public.partner_brands pb join public.brands b on b.id = pb.brand_id where pb.partner_id = v_p and pb.active),
    'orders', jsonb_build_object(
      'open', (select count(*) from public.partner_order_list where partner_id = v_p and status in ('to_review', 'on_hold', 'accepted') and coalesce(order_status, '') not in ('delivered', 'installed', 'cancelled')),
      'on_hold', (select count(*) from public.partner_orders where partner_id = v_p and status = 'on_hold'),
      'recent', (select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc), '[]') from (select * from public.partner_order_list where partner_id = v_p order by created_at desc limit 5) x)),
    'account', case when v_owner then public.os_partner_exposure(v_p) end,
    'leads', jsonb_build_object('open', (select count(*) from public.partner_lead_list where stage not in ('won', 'lost')),
      'due', (select count(*) from public.partner_lead_list where stage not in ('won', 'lost') and next_followup_at < now())));
end;
$$;

-- Staff view of partners for the network screen.
create or replace view public.partner_list as
select pp.contact_id as id, c.name, c.phone, c.email, pp.partner_type, pp.status, pp.parent_id, par.name as parent_name, pp.model,
       pp.city, pp.pincode, pp.gstin, pp.pan, pp.address, pp.lat, pp.lng, pp.radius_km,
       pp.credit_days, pp.credit_limit, pp.deposit_amount, pp.fee_amount, pp.agreement_from, pp.agreement_to,
       pp.royalty_pct, pp.lead_commission_pct, pp.territory_commission_pct, pp.architect_fee_pct, pp.status_note,
       (select coalesce(jsonb_agg(jsonb_build_object('brand_id', pb.brand_id, 'brand', b.name, 'discount_pct', pb.discount_pct,
          'monthly_target', pb.monthly_target, 'active', pb.active)), '[]') from public.partner_brands pb join public.brands b on b.id = pb.brand_id
          where pb.partner_id = pp.contact_id) as brands,
       (select coalesce(jsonb_agg(jsonb_build_object('brand_id', t.brand_id, 'pincode', t.pincode) order by t.pincode), '[]')
          from public.partner_territories t where t.partner_id = pp.contact_id) as territory,
       (select coalesce(jsonb_agg(jsonb_build_object('user_id', ua.user_id, 'name', p.full_name, 'phone', p.phone_number, 'type', ua.user_type,
          'active', ua.is_active, 'max_discount_pct', sl.max_discount_pct)), '[]')
          from public.user_access ua join public.profiles p on p.id = ua.user_id left join public.partner_staff_limits sl on sl.user_id = ua.user_id
          where ua.partner_id = pp.contact_id) as logins,
       (select count(*) from public.orders o where o.partner_id = pp.contact_id and o.status <> 'cancelled') as orders,
       (pp.agreement_to is not null and pp.agreement_to < public.os_today() + 30) as renewal_due,
       pp.created_at
from public.partner_profiles pp join public.contacts c on c.id = pp.contact_id left join public.contacts par on par.id = pp.parent_id
where public.os_network_viewer();

create or replace view public.showroom_list as
select s.*, p.full_name as manager_name, l.name as location_name,
       (select count(*) from public.stock_on_hand h where h.location_id = s.location_id and h.qty > 0) as display_items
from public.showrooms s left join public.profiles p on p.id = s.manager_id left join public.stock_locations l on l.id = s.location_id
where auth.uid() is not null and coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') = 'staff';

-- Architect fees due, for Accounts.
create or replace view public.architect_fee_list as
select o.id as order_id, o.number, c.name as customer, a.name as architect, o.architect_contact_id, o.amount_untaxed, o.architect_fee_pct,
       coalesce(o.architect_fee_amount, round(o.amount_untaxed * coalesce(o.architect_fee_pct, 0) / 100, 0)) as fee,
       o.paid_verified >= o.amount_total as customer_paid,
       exists (select 1 from public.partner_ledger x where x.order_id = o.id and x.kind = 'architect_fee') as fee_due
from public.orders o left join public.contacts c on c.id = o.contact_id join public.contacts a on a.id = o.architect_contact_id
where o.status <> 'cancelled' and public.os_network_viewer();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 10. Sweep: royalty, commissions, architect fees, held orders, exclusivity review, renewals
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_partner_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  r record; n_roy int := 0; n_com int := 0; n_fee int := 0; n_rel int := 0; n_rev int := 0; n_ren int := 0;
  v_pct numeric; v_part uuid; v_prev date := (date_trunc('month', public.os_today()) - interval '1 month')::date; v_miss int;
begin
  -- royalty: a unit's delivered orders, at MRP value, owed to its master
  for r in select o.id, o.total_mrp, o.partner_id, pp.parent_id, coalesce(par.royalty_pct, public.os_setting_num('partner.royalty_pct', 5)) as pct
           from public.orders o join public.partner_profiles pp on pp.contact_id = o.partner_id
           join public.partner_profiles par on par.contact_id = pp.parent_id
           where pp.partner_type = 'franchise_unit' and o.delivered_at is not null
             and not exists (select 1 from public.partner_ledger x where x.order_id = o.id and x.kind = 'royalty_earned') loop
    insert into public.partner_ledger (partner_id, kind, amount, order_id, note) values
      (r.partner_id, 'royalty_due', round(r.total_mrp * r.pct / 100, 2), r.id, 'Royalty to the master franchise'),
      (r.parent_id, 'royalty_earned', -round(r.total_mrp * r.pct / 100, 2), r.id, 'Royalty from a unit') on conflict do nothing;
    n_roy := n_roy + 1;
  end loop;
  -- commission on direct orders once the customer has paid in full: lead origin first, else territory
  for r in select o.id, o.amount_untaxed, o.brand_id, o.site_pincode, l.origin_partner_id
           from public.orders o left join public.leads l on l.id = o.lead_id
           where o.partner_id is null and o.status <> 'cancelled' and o.amount_total > 0 and o.paid_verified >= o.amount_total
             and not exists (select 1 from public.partner_ledger x where x.order_id = o.id and x.kind in ('lead_commission', 'territory_commission')) loop
    if r.origin_partner_id is not null then
      select coalesce(lead_commission_pct, public.os_setting_num('partner.lead_commission_pct', 5)) into v_pct from public.partner_profiles where contact_id = r.origin_partner_id;
      insert into public.partner_ledger (partner_id, kind, amount, order_id, note)
      values (r.origin_partner_id, 'lead_commission', -round(r.amount_untaxed * v_pct / 100, 2), r.id, 'Commission on a lead you passed to us') on conflict do nothing;
      n_com := n_com + 1;
    else
      v_part := case when r.site_pincode is not null then public.os_partner_for_pincode(r.brand_id, r.site_pincode) end;
      if v_part is not null and (select partner_type from public.partner_profiles where contact_id = v_part) in ('franchise_master', 'franchise_unit') then
        select coalesce(territory_commission_pct, public.os_setting_num('partner.territory_commission_pct', 5)) into v_pct from public.partner_profiles where contact_id = v_part;
        insert into public.partner_ledger (partner_id, kind, amount, order_id, note)
        values (v_part, 'territory_commission', -round(r.amount_untaxed * v_pct / 100, 2), r.id, 'Commission on a sale in your territory') on conflict do nothing;
        n_com := n_com + 1;
      end if;
    end if;
  end loop;
  -- architect fees fall due once the customer has paid in full
  for r in select o.id, o.architect_contact_id, coalesce(o.architect_fee_amount, round(o.amount_untaxed * coalesce(o.architect_fee_pct, 0) / 100, 0)) as fee
           from public.orders o join public.partner_profiles pp on pp.contact_id = o.architect_contact_id
           where o.architect_contact_id is not null and o.status <> 'cancelled' and o.amount_total > 0 and o.paid_verified >= o.amount_total
             and not exists (select 1 from public.partner_ledger x where x.order_id = o.id and x.kind = 'architect_fee') loop
    if r.fee > 0 then
      insert into public.partner_ledger (partner_id, kind, amount, order_id, note) values (r.architect_contact_id, 'architect_fee', -r.fee, r.id, 'Fee on a referred order') on conflict do nothing;
      n_fee := n_fee + 1;
    end if;
  end loop;
  -- held orders go ahead once paid
  for r in select id from public.partner_orders where status = 'on_hold' loop
    if public.os_partner_order_retry(r.id) = 'accepted' then n_rel := n_rel + 1; end if;
  end loop;
  -- exclusivity review after the agreed number of months below target (checked once a month)
  for r in select pb.partner_id, sum(pb.monthly_target) as target from public.partner_brands pb join public.partner_profiles pp on pp.contact_id = pb.partner_id
           where pp.status = 'active' and pp.partner_type in ('franchise_master', 'franchise_unit') and pb.active and pb.monthly_target > 0
             and not exists (select 1 from public.partner_reviews x where x.partner_id = pb.partner_id and x.month = v_prev)
           group by pb.partner_id loop
    if (select coalesce(sum(total_mrp), 0) from public.orders where partner_id = r.partner_id and status <> 'cancelled'
        and order_date >= v_prev and order_date < v_prev + interval '1 month') < r.target then
      v_miss := coalesce((select missed from public.partner_reviews where partner_id = r.partner_id and month = (v_prev - interval '1 month')::date), 0) + 1;
    else
      v_miss := 0;
    end if;
    insert into public.partner_reviews (partner_id, month, missed) values (r.partner_id, v_prev, v_miss);
    if v_miss = public.os_setting_num('partner.review_after_misses', 2)::int then
      perform public.os_notify('partner.exclusivity_review', 'Review exclusivity: ' || (select name from public.contacts where id = r.partner_id),
        v_miss || ' months in a row below target. Decide whether to keep the territory exclusive.', '/network/' || r.partner_id, null, 'partner', r.partner_id);
      n_rev := n_rev + 1;
    end if;
  end loop;
  -- renewals within 30 days, once
  for r in select contact_id from public.partner_profiles where status = 'active' and agreement_to between public.os_today() and public.os_today() + 30
           and agreement_alerted_on is null loop
    update public.partner_profiles set agreement_alerted_on = public.os_today() where contact_id = r.contact_id;
    perform public.os_notify('partner.agreement_expiring', 'Agreement ends soon: ' || (select name from public.contacts where id = r.contact_id),
      'Renew before ' || to_char((select agreement_to from public.partner_profiles where contact_id = r.contact_id), 'DD Mon YYYY'),
      '/network/' || r.contact_id, null, 'partner', r.contact_id);
    n_ren := n_ren + 1;
  end loop;
  return jsonb_build_object('royalty', n_roy, 'commission', n_com, 'architect_fees', n_fee, 'released', n_rel, 'reviews', n_rev, 'renewals', n_ren);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 11. Grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$
declare f text;
begin
  foreach f in array array['os_my_partner()', 'os_partner_owner()', 'os_network_staff()', 'os_network_viewer()', 'os_partner_save(jsonb)',
    'os_partner_terms(uuid, jsonb)', 'os_partner_territory(uuid, uuid, text[])', 'os_partner_for_pincode(uuid, text)',
    'os_partner_status(uuid, text, text)', 'os_partner_user(uuid, uuid, text, numeric, boolean)', 'os_partner_ledger_add(jsonb)',
    'os_showroom_save(jsonb)', 'os_partner_statement(uuid, date, date)', 'os_partner_order_save(jsonb)', 'os_partner_order_submit(uuid)',
    'os_partner_order_decide(uuid, jsonb)', 'os_partner_order_retry(uuid)', 'os_partner_order_cancel(uuid)', 'os_lead_to_partner(uuid, uuid)',
    'os_partner_lead_save(jsonb)', 'os_partner_quote_save(jsonb)', 'os_partner_order_from_quote(uuid, text)',
    'os_order_architect_fee(uuid, uuid, numeric, numeric)', 'os_architect_home()', 'os_architect_referral(jsonb)',
    'os_partner_catalogue(text, uuid)', 'os_partner_order_view(uuid)', 'os_partner_home()', 'os_partner_sweep()'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
revoke execute on function public.os_partner_sweep() from authenticated;
grant execute on function public.os_partner_sweep() to service_role;
revoke all on public.partner_lead_list, public.partner_quote_list, public.partner_order_list, public.partner_list, public.showroom_list, public.architect_fee_list from public, anon;
grant select on public.partner_lead_list, public.partner_quote_list, public.partner_order_list, public.partner_list, public.showroom_list, public.architect_fee_list to authenticated;
