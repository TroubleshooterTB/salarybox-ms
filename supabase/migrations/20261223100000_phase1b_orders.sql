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
