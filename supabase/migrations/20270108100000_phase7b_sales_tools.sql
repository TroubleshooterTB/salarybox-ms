-- Phase 7b: sales tools.
-- Offers that change what a salesperson may give without approval (campaign discounts, quantity discounts, the
-- partner's own discount on quotes made for a partner), sets of products, commission on collections against target,
-- the sales kit (designed catalogues, tracked share links, visiting cards), customer approval links for materials and
-- drawings, bank statement matching, visit bookings and festive "order by" dates. Additive only.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, alerts
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('commission.count_cash', 'true', 'Cash payments count towards a salesperson''s collections for commission'),
  ('festive.lead_days', '{"MS": 49, "UJ": 42, "LU": 42}', 'Days from order to delivery used for festive "order by" dates, by brand code'),
  ('visits.length_minutes', '90', 'Default length of a site or home visit'),
  ('approval.otp_required', 'false', 'Ask the customer for an OTP on approval links (needs an SMS service)')
on conflict (key) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('sales.catalogue_viewed', 'sales.leads', 'Customer opened a catalogue', 'A customer opened the catalogue or product you shared', false, 140),
  ('sales.campaign_to_approve', 'sales.quotes', 'Campaign to approve', 'A discount campaign waits for the GM', false, 141),
  ('sales.commission_ready', 'sales.targets', 'Commission worked out', 'Last month''s commission is ready to check and approve', false, 142),
  ('sales.customer_approved', 'sales.orders', 'Customer answered an approval link', 'The customer approved or asked for changes on the link', false, 143),
  ('sales.visit_booked', 'sales.leads', 'Visit booked for you', 'A site or home visit was booked in your name', false, 144),
  ('accounts.bank_unmatched', 'accounts', 'Bank receipts to match', 'Bank statement lines could not be matched to a payment', false, 145)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('sales.catalogue_viewed', 'owner', null, '{in_app,push}'),
  ('sales.campaign_to_approve', 'role', 'gm', '{in_app,push}'),
  ('sales.commission_ready', 'role', 'gm', '{in_app}'), ('sales.commission_ready', 'role', 'sales_head', '{in_app}'),
  ('sales.customer_approved', 'owner', null, '{in_app,push}'),
  ('sales.visit_booked', 'owner', null, '{in_app,push}'),
  ('accounts.bank_unmatched', 'role', 'accountant', '{in_app}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

-- Two new kinds of order timeline entry: approval link sent, customer asked for changes.
do $$
declare v_kinds text[];
begin
  select array_agg(distinct k) into v_kinds from (
    select (regexp_matches(pg_get_constraintdef(oid), '''([a-z_]+)''', 'g'))[1] as k
    from pg_constraint where conname = 'order_events_kind_check'
    union select unnest(array['approval_link', 'materials_changes'])) x;
  alter table public.order_events drop constraint if exists order_events_kind_check;
  execute format('alter table public.order_events add constraint order_events_kind_check check (kind = any (%L::text[]))', v_kinds);
end $$;

-- Customer answers on a link are a new way of approving.
alter table public.orders drop constraint if exists orders_materials_method_check;
alter table public.orders add constraint orders_materials_method_check
  check (materials_method in ('whatsapp', 'email', 'signed_sheet', 'in_person', 'link'));
alter table public.design_outputs drop constraint if exists design_outputs_decision_method_check;
alter table public.design_outputs add constraint design_outputs_decision_method_check
  check (decision_method in ('whatsapp', 'email', 'signed_sheet', 'in_person', 'internal', 'link'));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Offers: campaigns, quantity discounts, sets, partner quotes
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.sales_campaigns (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  brand_ids uuid[] not null default '{}',          -- empty = every brand
  category_ids uuid[] not null default '{}',       -- empty = every category
  product_ids uuid[] not null default '{}',        -- empty = every product (within the brands and categories)
  discount_pct numeric(5,2) not null check (discount_pct > 0 and discount_pct <= 60),
  starts_on date not null,
  ends_on date not null,
  status text not null default 'to_approve' check (status in ('to_approve', 'approved', 'declined', 'stopped')),
  note text,
  created_by uuid references public.profiles(id) on delete set null,
  approved_by uuid references public.profiles(id) on delete set null, approved_at timestamptz,
  created_at timestamptz not null default now(),
  check (ends_on >= starts_on)
);

create table if not exists public.volume_breaks (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid references public.brands(id) on delete cascade,
  category_id uuid references public.product_categories(id) on delete cascade,
  product_id uuid references public.products(id) on delete cascade,
  min_qty numeric(10,2) not null check (min_qty > 1),
  discount_pct numeric(5,2) not null check (discount_pct > 0 and discount_pct <= 50),
  active boolean not null default true,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);

create table if not exists public.bundles (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  brand_id uuid references public.brands(id) on delete set null,
  description text,
  bundle_price numeric(14,2),                       -- optional set price (incl. GST); still checked against the ladder
  image_path text,
  active boolean not null default true,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.bundle_items (
  bundle_id uuid not null references public.bundles(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete restrict,
  qty numeric(10,2) not null default 1 check (qty > 0),
  sort int not null default 0,
  primary key (bundle_id, product_id)
);

-- A quote made by our staff for a partner (their first stock order, or a customer of theirs): the partner's discount applies.
alter table public.quotes add column if not exists partner_id uuid references public.partner_profiles(contact_id) on delete set null;
alter table public.quotes add column if not exists bundle_note text;

alter table public.sales_campaigns enable row level security;
alter table public.volume_breaks enable row level security;
alter table public.bundles enable row level security;
alter table public.bundle_items enable row level security;
revoke all on public.sales_campaigns, public.volume_breaks, public.bundles, public.bundle_items from anon, authenticated;

create or replace function public.os_offer_editor()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or public.os_my_role_code() in ('sales_head', 'digital_marketer'));
$$;

-- The discount a line may carry without approval: the person's limit, an approved campaign running on the quote date,
-- a quantity discount for the line's quantity, or the partner's own discount on a quote made for a partner.
create or replace function public.os_line_free_discount(p_person uuid, p_product uuid, p_brand uuid, p_qty numeric,
                                                        p_on date, p_partner uuid default null)
returns numeric language sql stable security definer set search_path = public as $$
  with pr as (select category_id, coalesce(p_brand, brand_id) as brand_id from public.products where id = p_product)
  select greatest(
    public.os_discount_limit(p_person),
    coalesce((select max(c.discount_pct) from public.sales_campaigns c left join pr on true
              where c.status = 'approved' and p_on between c.starts_on and c.ends_on
                and (cardinality(c.brand_ids) = 0 or coalesce(pr.brand_id, p_brand) = any (c.brand_ids))
                and (cardinality(c.category_ids) = 0 or pr.category_id = any (c.category_ids))
                and (cardinality(c.product_ids) = 0 or p_product = any (c.product_ids))), 0),
    coalesce((select max(v.discount_pct) from public.volume_breaks v left join pr on true
              where v.active and coalesce(p_qty, 0) >= v.min_qty
                and (v.product_id is null or v.product_id = p_product)
                and (v.category_id is null or v.category_id = pr.category_id)
                and (v.brand_id is null or v.brand_id = coalesce(pr.brand_id, p_brand))
                and (v.product_id is not null or v.category_id is not null or v.brand_id is not null)), 0),
    coalesce((select pb.discount_pct from public.partner_brands pb join public.partner_profiles pp on pp.contact_id = pb.partner_id
              where p_partner is not null and pb.partner_id = p_partner and pb.active and pp.status = 'active'
                and pb.brand_id = coalesce((select brand_id from pr), p_brand)), 0));
$$;
revoke all on function public.os_line_free_discount(uuid, uuid, uuid, numeric, date, uuid) from public, anon;
grant execute on function public.os_line_free_discount(uuid, uuid, uuid, numeric, date, uuid) to authenticated;

-- Totals and approval of a quote (replaces the 2b version): a line within its free discount needs no approval.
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
  v_over numeric;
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
  -- the largest discount on a line beyond what that line may carry freely (0 = all within)
  select coalesce(max(l.discount_pct) filter (where l.discount_pct > greatest(
           public.os_line_free_discount(q.salesperson_id, l.product_id, l.brand_id, l.qty, q.quote_date, q.partner_id),
           public.os_line_free_discount(auth.uid(), l.product_id, l.brand_id, l.qty, q.quote_date, q.partner_id))), 0)
    into v_over
  from public.quote_lines l where l.quote_id = p_quote and l.line_kind = 'product' and l.unit_mrp > 0;

  v_below := public.os_quote_pricing_refresh(p_quote);
  select * into qp from public.quote_pricing where quote_id = p_quote;
  v_d := case when v_over = 0 then 'none'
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

-- Add catalogue products (or a set) to a draft quote. p: {lines: [{product_id, qty, discount_pct}], bundle_id}
create or replace function public.os_quote_add_lines(p_quote uuid, p jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare q public.quotes; v_sort int; l jsonb; n int := 0; v_b public.bundles; v_mrp numeric; v_disc numeric := null; pr public.products;
begin
  select * into q from public.quotes where id = p_quote for update;
  if q.id is null then raise exception 'Quote not found'; end if;
  if not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then raise exception 'You cannot change this quote' using errcode = '42501'; end if;
  if q.state <> 'draft' then raise exception 'Only a draft quote can be changed'; end if;
  select coalesce(max(sort), 0) into v_sort from public.quote_lines where quote_id = p_quote;
  if nullif(p->>'bundle_id', '') is not null then
    select * into v_b from public.bundles where id = (p->>'bundle_id')::uuid and active;
    if v_b.id is null then raise exception 'Set not found'; end if;
    select sum(bi.qty * pr2.mrp) into v_mrp from public.bundle_items bi join public.products pr2 on pr2.id = bi.product_id where bi.bundle_id = v_b.id;
    if v_b.bundle_price is not null and v_mrp > 0 then v_disc := round((1 - v_b.bundle_price / v_mrp) * 100, 2); end if;
    p := jsonb_build_object('lines', (select jsonb_agg(jsonb_build_object('product_id', bi.product_id, 'qty', bi.qty, 'discount_pct', coalesce(v_disc, 0)) order by bi.sort)
                                      from public.bundle_items bi where bi.bundle_id = v_b.id));
    update public.quotes set bundle_note = concat_ws('; ', bundle_note, v_b.name) where id = p_quote;
  end if;
  for l in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
    select * into pr from public.products where id = (l->>'product_id')::uuid and not archived;
    if pr.id is null then continue; end if;
    v_sort := v_sort + 1;
    insert into public.quote_lines (quote_id, sort, line_kind, product_id, brand_id, description, qty, unit_mrp, discount_pct, amount, gst_rate, dims)
    values (p_quote, v_sort, 'product', pr.id, pr.brand_id, pr.name, coalesce((l->>'qty')::numeric, 1), pr.mrp,
      greatest(coalesce((l->>'discount_pct')::numeric, 0), 0),
      round(coalesce((l->>'qty')::numeric, 1) * pr.mrp * (1 - greatest(coalesce((l->>'discount_pct')::numeric, 0), 0) / 100), 2),
      coalesce(pr.gst_rate, 18), pr.dims);
    n := n + 1;
  end loop;
  perform public.os_quote_recalc(p_quote);
  return n;
end;
$$;

-- Mark a draft quote as made for a partner (their discount applies without approval), or clear it.
create or replace function public.os_quote_set_partner(p_quote uuid, p_partner uuid)
returns void language plpgsql security definer set search_path = public as $$
declare q public.quotes;
begin
  select * into q from public.quotes where id = p_quote for update;
  if q.id is null then raise exception 'Quote not found'; end if;
  if not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then raise exception 'You cannot change this quote' using errcode = '42501'; end if;
  if q.state <> 'draft' then raise exception 'Only a draft quote can be changed'; end if;
  if p_partner is not null and not exists (select 1 from public.partner_profiles where contact_id = p_partner and status = 'active') then
    raise exception 'Choose an active partner';
  end if;
  update public.quotes set partner_id = p_partner where id = p_quote;
  perform public.os_quote_recalc(p_quote);
end;
$$;

-- Sales Head / digital marketer create a campaign; the GM approves (or stops) it.
create or replace function public.os_campaign_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_offer_editor() then raise exception 'Only the Sales Head, digital marketer or GM set up campaigns' using errcode = '42501'; end if;
  if nullif(trim(p->>'name'), '') is null then raise exception 'Name the campaign'; end if;
  if v_id is null then
    insert into public.sales_campaigns (name, brand_ids, category_ids, product_ids, discount_pct, starts_on, ends_on, note, created_by, status, approved_by, approved_at)
    values (trim(p->>'name'),
      coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(p->'brand_ids') x), '{}'),
      coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(p->'category_ids') x), '{}'),
      coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(p->'product_ids') x), '{}'),
      (p->>'discount_pct')::numeric, (p->>'starts_on')::date, (p->>'ends_on')::date, nullif(trim(p->>'note'), ''), auth.uid(),
      case when public.os_is_top_exec() then 'approved' else 'to_approve' end,
      case when public.os_is_top_exec() then auth.uid() end, case when public.os_is_top_exec() then now() end)
    returning id into v_id;
    if not public.os_is_top_exec() then
      perform public.os_notify('sales.campaign_to_approve', 'Campaign to approve: ' || trim(p->>'name'),
        (p->>'discount_pct') || '% off, ' || to_char((p->>'starts_on')::date, 'DD Mon') || ' to ' || to_char((p->>'ends_on')::date, 'DD Mon'),
        '/sales/offers', null, 'campaign', v_id);
    end if;
  else
    if exists (select 1 from public.sales_campaigns where id = v_id and status = 'approved') and not public.os_is_top_exec() then
      raise exception 'An approved campaign is changed by the GM';
    end if;
    update public.sales_campaigns set name = trim(p->>'name'), discount_pct = (p->>'discount_pct')::numeric,
      starts_on = (p->>'starts_on')::date, ends_on = (p->>'ends_on')::date, note = nullif(trim(p->>'note'), ''),
      brand_ids = coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(p->'brand_ids') x), '{}'),
      category_ids = coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(p->'category_ids') x), '{}'),
      product_ids = coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(p->'product_ids') x), '{}')
    where id = v_id;
  end if;
  return v_id;
end;
$$;
create or replace function public.os_campaign_decide(p_id uuid, p_status text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD approve campaigns' using errcode = '42501'; end if;
  if p_status not in ('approved', 'declined', 'stopped') then raise exception 'Unknown decision'; end if;
  update public.sales_campaigns set status = p_status, approved_by = auth.uid(), approved_at = now() where id = p_id;
end;
$$;

create or replace function public.os_volume_break_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_offer_editor() then raise exception 'Only the Sales Head or GM set quantity discounts' using errcode = '42501'; end if;
  if coalesce(nullif(p->>'brand_id', ''), nullif(p->>'category_id', ''), nullif(p->>'product_id', '')) is null then
    raise exception 'Choose the brand, category or product it applies to';
  end if;
  if v_id is null then
    insert into public.volume_breaks (brand_id, category_id, product_id, min_qty, discount_pct, created_by)
    values (nullif(p->>'brand_id', '')::uuid, nullif(p->>'category_id', '')::uuid, nullif(p->>'product_id', '')::uuid,
      (p->>'min_qty')::numeric, (p->>'discount_pct')::numeric, auth.uid()) returning id into v_id;
  else
    update public.volume_breaks set min_qty = (p->>'min_qty')::numeric, discount_pct = (p->>'discount_pct')::numeric,
      active = coalesce((p->>'active')::boolean, active) where id = v_id;
  end if;
  return v_id;
end;
$$;

create or replace function public.os_bundle_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; x jsonb; i int := 0;
begin
  if not (public.os_offer_editor() or public.os_has_permission('catalogue', 'edit')) then raise exception 'Only Marketing or the Sales Head make sets' using errcode = '42501'; end if;
  if nullif(trim(p->>'name'), '') is null then raise exception 'Name the set'; end if;
  if jsonb_array_length(coalesce(p->'items', '[]')) < 2 then raise exception 'A set needs at least two products'; end if;
  if v_id is null then
    insert into public.bundles (name, brand_id, description, bundle_price, created_by) values (trim(p->>'name'), nullif(p->>'brand_id', '')::uuid,
      nullif(trim(p->>'description'), ''), nullif(p->>'bundle_price', '')::numeric, auth.uid()) returning id into v_id;
  else
    update public.bundles set name = trim(p->>'name'), brand_id = nullif(p->>'brand_id', '')::uuid, description = nullif(trim(p->>'description'), ''),
      bundle_price = nullif(p->>'bundle_price', '')::numeric, active = coalesce((p->>'active')::boolean, active) where id = v_id;
    delete from public.bundle_items where bundle_id = v_id;
  end if;
  for x in select * from jsonb_array_elements(p->'items') loop
    i := i + 1;
    insert into public.bundle_items (bundle_id, product_id, qty, sort) values (v_id, (x->>'product_id')::uuid, coalesce((x->>'qty')::numeric, 1), i)
    on conflict (bundle_id, product_id) do update set qty = excluded.qty;
  end loop;
  return v_id;
end;
$$;

create or replace view public.campaign_list as
select c.*, p.full_name as created_by_name, a.full_name as approved_by_name,
       (select string_agg(b.name, ', ') from public.brands b where b.id = any (c.brand_ids)) as brand_names,
       (c.status = 'approved' and public.os_today() between c.starts_on and c.ends_on) as running
from public.sales_campaigns c left join public.profiles p on p.id = c.created_by left join public.profiles a on a.id = c.approved_by
where auth.uid() is not null and coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') = 'staff';

create or replace view public.volume_break_list as
select v.*, b.name as brand_name, c.name as category_name, pr.name as product_name
from public.volume_breaks v left join public.brands b on b.id = v.brand_id left join public.product_categories c on c.id = v.category_id
left join public.products pr on pr.id = v.product_id
where auth.uid() is not null and coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') = 'staff';

create or replace view public.bundle_list as
select bd.id, bd.name, bd.brand_id, b.name as brand_name, bd.description, bd.bundle_price, bd.image_path, bd.active, bd.created_at,
       (select coalesce(jsonb_agg(jsonb_build_object('product_id', bi.product_id, 'name', pr.name, 'qty', bi.qty, 'mrp', pr.mrp) order by bi.sort), '[]')
          from public.bundle_items bi join public.products pr on pr.id = bi.product_id where bi.bundle_id = bd.id) as items,
       (select sum(bi.qty * pr.mrp) from public.bundle_items bi join public.products pr on pr.id = bi.product_id where bi.bundle_id = bd.id) as total_mrp
from public.bundles bd left join public.brands b on b.id = bd.brand_id
where auth.uid() is not null and coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') = 'staff';

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Commission: a slab on target achievement, paid on what was collected
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.commission_slabs (
  id uuid primary key default gen_random_uuid(),
  role_code text,                                   -- blank = every role
  brand_id uuid references public.brands(id) on delete cascade,
  from_pct numeric(6,2) not null default 0,         -- achievement of target, %
  to_pct numeric(6,2),                              -- blank = no upper end
  rate_pct numeric(5,2) not null check (rate_pct >= 0 and rate_pct <= 20),  -- commission on collections, %
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create table if not exists public.commission_statements (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  month date not null,
  target numeric(14,2) not null,
  collected numeric(14,2) not null,
  achievement_pct numeric(7,2) not null,
  rate_pct numeric(5,2) not null,
  amount numeric(14,2) not null,
  detail jsonb not null default '[]',
  status text not null default 'to_approve' check (status in ('to_approve', 'approved', 'paid')),
  approved_by uuid references public.profiles(id) on delete set null, approved_at timestamptz,
  created_at timestamptz not null default now(),
  unique (user_id, month)
);
alter table public.commission_slabs enable row level security;
alter table public.commission_statements enable row level security;
revoke all on public.commission_slabs, public.commission_statements from anon, authenticated;

create or replace function public.os_commission_slab_save(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare x jsonb;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD set commission slabs' using errcode = '42501'; end if;
  delete from public.commission_slabs;
  for x in select * from jsonb_array_elements(coalesce(p->'slabs', '[]')) loop
    insert into public.commission_slabs (role_code, brand_id, from_pct, to_pct, rate_pct)
    values (nullif(x->>'role_code', ''), nullif(x->>'brand_id', '')::uuid, coalesce(nullif(x->>'from_pct', '')::numeric, 0),
            nullif(x->>'to_pct', '')::numeric, (x->>'rate_pct')::numeric);
  end loop;
end;
$$;

-- Work out one month's commission for everyone with a personal target (approved ones are kept).
create or replace function public.os_commission_run(p_month date)
returns int language plpgsql security definer set search_path = public as $$
declare m date := date_trunc('month', p_month)::date; r record; v_coll numeric; v_ach numeric; v_rate numeric; n int := 0; v_detail jsonb; v_role text;
begin
  if auth.uid() is not null and not public.os_is_top_exec() and public.os_my_role_code() not in ('hr_manager', 'accountant') then
    raise exception 'Only the GM, MD, HR or Accounts work out commission' using errcode = '42501';
  end if;
  for r in select user_id, sum(amount) as target from public.sales_targets where month = m and user_id is not null group by user_id loop
    if exists (select 1 from public.commission_statements where user_id = r.user_id and month = m and status <> 'to_approve') then continue; end if;
    select coalesce(sum(pm.amount), 0), coalesce(jsonb_agg(jsonb_build_object('order', o.number, 'received_on', pm.received_on, 'mode', pm.mode, 'amount', pm.amount) order by pm.received_on), '[]')
      into v_coll, v_detail
    from public.order_payments pm join public.orders o on o.id = pm.order_id
    where o.salesperson_id = r.user_id and pm.status = 'verified' and pm.received_on >= m and pm.received_on < m + interval '1 month'
      and (pm.mode <> 'cash' or coalesce((select value from public.os_settings where key = 'commission.count_cash'), 'true'::jsonb) <> 'false'::jsonb);
    v_ach := case when r.target > 0 then round(v_coll / r.target * 100, 2) else 0 end;
    v_role := public.os_my_role_code(r.user_id);
    select rate_pct into v_rate from public.commission_slabs s
    where s.active and (s.role_code is null or s.role_code = v_role) and v_ach >= s.from_pct and (s.to_pct is null or v_ach < s.to_pct)
    order by (s.role_code is not null) desc, s.from_pct desc limit 1;
    insert into public.commission_statements (user_id, month, target, collected, achievement_pct, rate_pct, amount, detail)
    values (r.user_id, m, r.target, v_coll, v_ach, coalesce(v_rate, 0), round(v_coll * coalesce(v_rate, 0) / 100, 0), v_detail)
    on conflict (user_id, month) do update set target = excluded.target, collected = excluded.collected, achievement_pct = excluded.achievement_pct,
      rate_pct = excluded.rate_pct, amount = excluded.amount, detail = excluded.detail;
    n := n + 1;
  end loop;
  if n > 0 then
    perform public.os_notify('sales.commission_ready', 'Commission for ' || to_char(m, 'Mon YYYY') || ' is ready', n || ' people. Check and approve.', '/sales/commission', null, 'commission', null);
  end if;
  return n;
end;
$$;

create or replace function public.os_commission_approve(p_ids uuid[])
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD approve commission' using errcode = '42501'; end if;
  update public.commission_statements set status = 'approved', approved_by = auth.uid(), approved_at = now()
  where id = any (p_ids) and status = 'to_approve';
  get diagnostics n = row_count;
  return n;
end;
$$;

create or replace view public.commission_list as
select s.id, s.user_id, p.full_name, s.month, s.target, s.collected, s.achievement_pct, s.rate_pct, s.amount, s.status, s.approved_at, s.detail
from public.commission_statements s join public.profiles p on p.id = s.user_id
where s.user_id = auth.uid() or public.os_is_top_exec() or public.os_my_role_code() in ('hr_manager', 'accountant')
   or (public.os_my_role_code() = 'sales_head' and public.os_mis_sees_person(s.user_id));

create or replace view public.commission_slab_list as
select s.*, b.name as brand_name from public.commission_slabs s left join public.brands b on b.id = s.brand_id
where auth.uid() is not null and coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') = 'staff';

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Sales kit: designed catalogues, tracked share links, visiting cards; customer approval links
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.catalogue_books (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid references public.brands(id) on delete set null,
  title text not null,
  edition text,
  pdf_path text,                                     -- os-catalogue bucket
  cover_path text,
  active boolean not null default true,
  sort int not null default 0,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.catalogue_pages (
  book_id uuid not null references public.catalogue_books(id) on delete cascade,
  page_no int not null check (page_no > 0),
  image_path text,
  product_ids uuid[] not null default '{}',
  primary key (book_id, page_no)
);
-- One token table for links sent to customers: a catalogue, a product, a visiting card, an approval page.
create table if not exists public.share_links (
  id uuid primary key default gen_random_uuid(),
  token_hash text not null unique,
  kind text not null check (kind in ('book', 'product', 'card', 'approval')),
  ref_id uuid not null,
  lead_id uuid references public.leads(id) on delete set null,
  order_id uuid references public.orders(id) on delete cascade,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  closed_at timestamptz,
  views int not null default 0,
  first_seen_at timestamptz, last_seen_at timestamptz
);
create table if not exists public.share_views (
  id bigserial primary key,
  link_id uuid not null references public.share_links(id) on delete cascade,
  page_no int,
  seconds int not null default 0,
  at timestamptz not null default now()
);
create index if not exists share_views_link on public.share_views (link_id, at);
alter table public.catalogue_books enable row level security;
alter table public.catalogue_pages enable row level security;
alter table public.share_links enable row level security;
alter table public.share_views enable row level security;
revoke all on public.catalogue_books, public.catalogue_pages, public.share_links, public.share_views from anon, authenticated;

create or replace function public.os_book_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; x jsonb;
begin
  if not (public.os_has_permission('catalogue', 'edit') or public.os_offer_editor()) then raise exception 'Only Marketing manage catalogues' using errcode = '42501'; end if;
  if v_id is null then
    insert into public.catalogue_books (brand_id, title, edition, pdf_path, cover_path, sort, created_by)
    values (nullif(p->>'brand_id', '')::uuid, trim(p->>'title'), nullif(trim(p->>'edition'), ''), nullif(p->>'pdf_path', ''), nullif(p->>'cover_path', ''),
            coalesce(nullif(p->>'sort', '')::int, 0), auth.uid()) returning id into v_id;
  else
    update public.catalogue_books set brand_id = nullif(p->>'brand_id', '')::uuid, title = trim(p->>'title'), edition = nullif(trim(p->>'edition'), ''),
      pdf_path = coalesce(nullif(p->>'pdf_path', ''), pdf_path), cover_path = coalesce(nullif(p->>'cover_path', ''), cover_path),
      active = coalesce((p->>'active')::boolean, active) where id = v_id;
  end if;
  if p ? 'pages' then
    delete from public.catalogue_pages where book_id = v_id;
    for x in select * from jsonb_array_elements(p->'pages') loop
      insert into public.catalogue_pages (book_id, page_no, image_path, product_ids)
      values (v_id, (x->>'page_no')::int, nullif(x->>'image_path', ''),
              coalesce((select array_agg(y::uuid) from jsonb_array_elements_text(x->'product_ids') y), '{}'));
    end loop;
  end if;
  return v_id;
end;
$$;

create or replace view public.catalogue_book_list as
select bk.*, b.name as brand_name,
       (select count(*) from public.catalogue_pages pg where pg.book_id = bk.id) as pages,
       (select coalesce(jsonb_agg(jsonb_build_object('page_no', pg.page_no, 'image_path', pg.image_path, 'product_ids', pg.product_ids) order by pg.page_no), '[]')
          from public.catalogue_pages pg where pg.book_id = bk.id) as page_list
from public.catalogue_books bk left join public.brands b on b.id = bk.brand_id
where auth.uid() is not null and (coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') = 'staff'
      or (public.os_my_partner() is not null and bk.brand_id in (select brand_id from public.partner_brands where partner_id = public.os_my_partner() and active)));

-- Make a link to send to a customer. kind book / product / card (ref = the person) / approval (ref = the order).
create or replace function public.os_share_make(p_kind text, p_ref uuid, p_lead uuid default null)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_token text; v_order uuid; o public.orders;
begin
  if auth.uid() is null or coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') <> 'staff' then
    raise exception 'Only our staff share links' using errcode = '42501';
  end if;
  if p_kind = 'book' and not exists (select 1 from public.catalogue_books where id = p_ref and active) then raise exception 'Catalogue not found'; end if;
  if p_kind = 'product' and not exists (select 1 from public.products where id = p_ref and not archived) then raise exception 'Product not found'; end if;
  if p_kind = 'card' and p_ref <> auth.uid() then raise exception 'You share your own visiting card'; end if;
  if p_kind = 'approval' then
    select * into o from public.orders where id = p_ref;
    if o.id is null or o.status = 'cancelled' then raise exception 'Order not found'; end if;
    if not public.os_order_sales_side(o.salesperson_id, o.brand_id) and not exists (
        select 1 from public.design_jobs j where j.order_id = o.id and public.os_design_can_edit(j.id)) then
      raise exception 'You cannot share this order' using errcode = '42501';
    end if;
    v_order := o.id;
    update public.share_links set closed_at = now() where kind = 'approval' and ref_id = p_ref and closed_at is null;
  elsif p_kind not in ('book', 'product', 'card') then raise exception 'Unknown link';
  end if;
  if p_lead is not null and not exists (select 1 from public.leads where id = p_lead) then raise exception 'Lead not found'; end if;
  v_token := encode(gen_random_bytes(16), 'hex');
  insert into public.share_links (token_hash, kind, ref_id, lead_id, order_id, created_by)
  values (encode(digest(v_token, 'sha256'), 'hex'), p_kind, p_ref, p_lead, v_order, auth.uid());
  if p_lead is not null then
    insert into public.lead_activities (lead_id, kind, body, meta, created_by)
    values (p_lead, 'whatsapp', 'Shared ' || case p_kind when 'book' then 'a catalogue' when 'product' then 'a product' when 'card' then 'my visiting card' else 'an approval link' end,
            jsonb_build_object('share_kind', p_kind, 'ref', p_ref), auth.uid());
  end if;
  if p_kind = 'approval' then perform public.os_order_event(v_order, 'approval_link', 'Approval link sent to the customer'); end if;
  return v_token;
end;
$$;

-- Service only: an open link.
create or replace function public.os_share_find(p_token text)
returns public.share_links language plpgsql security definer set search_path = public, extensions as $$
declare k public.share_links;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{32}$' then return null; end if;
  select * into k from public.share_links where token_hash = encode(digest(p_token, 'sha256'), 'hex');
  if k.id is null or k.closed_at is not null then return null; end if;
  return k;
end;
$$;

-- What the customer sees (service only, from the public page). Never costs or partner prices.
create or replace function public.os_share_view(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare k public.share_links; v_by jsonb; v jsonb;
begin
  k := public.os_share_find(p_token);
  if k.id is null then return null; end if;
  select jsonb_build_object('name', p.full_name, 'phone', p.phone_number, 'title', p.job_title)
    into v_by from public.profiles p where p.id = k.created_by;
  if k.kind = 'book' then
    v := (select jsonb_build_object('title', bk.title, 'edition', bk.edition, 'brand', b.name, 'pdf_path', bk.pdf_path,
            'pages', (select coalesce(jsonb_agg(jsonb_build_object('page_no', pg.page_no, 'image_path', pg.image_path,
                        'products', (select coalesce(jsonb_agg(jsonb_build_object('name', pr.name, 'mrp', pr.mrp)), '[]') from public.products pr where pr.id = any (pg.product_ids)))
                        order by pg.page_no), '[]') from public.catalogue_pages pg where pg.book_id = bk.id))
          from public.catalogue_books bk left join public.brands b on b.id = bk.brand_id where bk.id = k.ref_id);
  elsif k.kind = 'product' then
    v := (select jsonb_build_object('name', pr.name, 'code', pr.code, 'mrp', pr.mrp, 'dims', pr.dims, 'image_path', pr.image_path, 'brand', b.name)
          from public.products pr left join public.brands b on b.id = pr.brand_id where pr.id = k.ref_id);
  elsif k.kind = 'card' then
    v := (select jsonb_build_object('company', coalesce((select value->>'name' from public.os_settings where key = 'company.profile'), 'Minimal Stroke'),
            'website', (select value->>'website' from public.os_settings where key = 'company.profile'),
            'address', (select value->>'address' from public.os_settings where key = 'company.profile')));
  elsif k.kind = 'approval' then
    v := public.os_approval_view(k.order_id);
  end if;
  return jsonb_build_object('kind', k.kind, 'by', v_by, 'data', v);
end;
$$;

-- Record a view (service only). The first view and every third one tell the salesperson.
create or replace function public.os_share_track(p_token text, p_page int default null, p_seconds int default 0)
returns void language plpgsql security definer set search_path = public as $$
declare k public.share_links; v_new boolean; l public.leads;
begin
  k := public.os_share_find(p_token);
  if k.id is null or k.kind in ('card', 'approval') and p_page is not null then return; end if;
  v_new := p_page is null;
  if v_new then
    update public.share_links set views = views + 1, first_seen_at = coalesce(first_seen_at, now()), last_seen_at = now() where id = k.id;
  end if;
  insert into public.share_views (link_id, page_no, seconds) values (k.id, p_page, least(greatest(coalesce(p_seconds, 0), 0), 3600));
  if v_new and k.lead_id is not null and k.kind in ('book', 'product') and (k.views = 0 or (k.views + 1) % 3 = 0) then
    select * into l from public.leads where id = k.lead_id;
    insert into public.lead_activities (lead_id, kind, body, meta, created_by)
    values (k.lead_id, 'note', 'Customer opened the ' || case k.kind when 'book' then 'catalogue' else 'product' end || ' you shared' ||
            case when k.views > 0 then ' (' || (k.views + 1) || ' times now)' else '' end, jsonb_build_object('share_id', k.id), k.created_by);
    update public.leads set last_activity_at = now(),
      temperature = case when k.views + 1 >= 3 and temperature <> 'hot' then 'hot' when temperature = 'cold' then 'warm' else temperature end
    where id = k.lead_id;
    perform public.os_notify('sales.catalogue_viewed', coalesce(l.title, 'Your customer') || ' opened what you shared',
      case when k.views > 0 then 'Opened ' || (k.views + 1) || ' times. A good moment to call.' else 'Just now. A good moment to call.' end,
      '/sales/leads/' || k.lead_id, coalesce(l.owner_id, k.created_by), 'lead', k.lead_id);
  end if;
end;
$$;

-- The approval page for one order: material sets to approve and customer drawings waiting for an answer.
create or replace function public.os_approval_view(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order;
  return jsonb_build_object(
    'order', jsonb_build_object('number', o.number, 'customer', (select name from public.contacts where id = o.contact_id),
      'brand', (select name from public.brands where id = o.brand_id), 'materials_status', o.materials_status, 'materials_approved_at', o.materials_approved_at),
    'otp', coalesce((select value from public.os_settings where key = 'approval.otp_required'), 'false'::jsonb) = 'true'::jsonb,
    'materials', (select coalesce(jsonb_agg(jsonb_build_object('line', l.description, 'qty', l.qty,
        'sets', (select coalesce(jsonb_agg(jsonb_build_object('qty', s.qty,
            'choices', (select coalesce(jsonb_agg(jsonb_build_object('slot', c.slot_key, 'name', f.name, 'code', f.code, 'image_path', f.image_path) order by c.slot_key), '[]')
                        from public.quote_material_choices c left join public.finish_options f on f.id = c.finish_option_id where c.set_id = s.id))), '[]')
          from public.quote_line_material_sets s where s.line_id = l.id)) order by l.sort), '[]')
      from public.quote_lines l where l.quote_id = o.quote_id and l.line_kind = 'product'),
    'drawings', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'kind', d.kind, 'version', d.version, 'status', d.status,
        'file_path', a.path, 'file_name', a.filename) order by d.created_at), '[]')
      from public.design_outputs d join public.design_jobs j on j.id = d.job_id left join public.attachments a on a.id = d.attachment_id
      where j.order_id = o.id and d.kind in ('customer_drawing', 'render') and d.status in ('sent', 'approved', 'declined')));
end;
$$;
revoke all on function public.os_approval_view(uuid) from public, anon, authenticated;

-- The customer's answer on the approval link (service only). p: {what: 'materials' | 'drawing', id, approve, name, note}
create or replace function public.os_approval_answer(p_token text, p jsonb)
returns text language plpgsql security definer set search_path = public as $$
declare k public.share_links; o public.orders; d public.design_outputs; j public.design_jobs; v_ok boolean := coalesce((p->>'approve')::boolean, false);
  v_name text := nullif(trim(p->>'name'), ''); v_note text := nullif(trim(p->>'note'), '');
begin
  k := public.os_share_find(p_token);
  if k.id is null or k.kind <> 'approval' then raise exception 'This link has expired. Please ask us for a new one.'; end if;
  if v_name is null then raise exception 'Please type your name'; end if;
  if not v_ok and v_note is null then raise exception 'Please tell us what to change'; end if;
  select * into o from public.orders where id = k.order_id for update;
  if p->>'what' = 'materials' then
    if o.materials_status = 'approved' then return 'already'; end if;
    if v_ok then
      if exists (select 1 from public.os_order_material_gaps(o.id)) then raise exception 'Some items are not complete yet. We will send the link again.'; end if;
      update public.orders set materials_status = 'approved', materials_method = 'link', materials_approved_at = now() where id = o.id;
      update public.quote_line_material_sets s set approved_at = now() from public.quote_lines l where l.id = s.line_id and l.quote_id = o.quote_id;
      perform public.os_order_event(o.id, 'materials_approved', 'Customer approved the materials on the link (typed name: ' || v_name || ')' || coalesce(' · ' || v_note, ''));
      perform public.os_order_refresh(o.id);
    else
      perform public.os_order_event(o.id, 'materials_changes', 'Customer asked for changes to the materials (' || v_name || '): ' || v_note);
    end if;
  elsif p->>'what' = 'drawing' then
    select * into d from public.design_outputs where id = (p->>'id')::uuid for update;
    select * into j from public.design_jobs where id = d.job_id;
    if d.id is null or j.order_id <> o.id then raise exception 'Drawing not found'; end if;
    if d.status <> 'sent' then return 'already'; end if;
    update public.design_outputs set status = case when v_ok then 'approved' else 'declined' end, decided_at = now(),
      decision_method = 'link', decision_note = concat_ws(' · ', 'Customer: ' || v_name, v_note) where id = d.id;
    if not exists (select 1 from public.design_outputs x where x.job_id = j.id and x.status = 'sent') or not v_ok then
      update public.design_jobs set status = 'in_progress' where id = j.id and status = 'customer_review';
    end if;
    perform public.os_order_event(o.id, case when v_ok then 'design_approved' else 'design_declined' end,
      'Customer ' || case when v_ok then 'approved' else 'asked for changes to' end || ' ' || replace(d.kind, '_', ' ') || ' v' || d.version || ' on the link' || coalesce(': ' || v_note, ''));
    perform public.os_notify('design.output_decided', case when v_ok then 'Approved by the customer · ' else 'Changes asked · ' end || coalesce(o.number, 'order'),
      coalesce(v_note, replace(d.kind, '_', ' ') || ' v' || d.version), '/design/jobs/' || j.id, j.designer_id, 'design_job', j.id);
  else
    raise exception 'Unknown answer';
  end if;
  perform public.os_notify('sales.customer_approved', 'Customer ' || case when v_ok then 'approved' else 'asked for changes' end || ' · ' || coalesce(o.number, 'order'),
    coalesce(v_note, case when p->>'what' = 'materials' then 'Materials' else 'Drawing' end), '/orders/' || o.id, o.salesperson_id, 'order', o.id);
  return case when v_ok then 'approved' else 'changes' end;
end;
$$;

create or replace view public.share_link_list as
select s.id, s.kind, s.ref_id, s.lead_id, s.order_id, s.created_at, s.views, s.first_seen_at, s.last_seen_at, s.closed_at,
       coalesce(bk.title, pr.name, case s.kind when 'card' then 'Visiting card' when 'approval' then 'Approval page' end) as what,
       l.title as lead_title,
       (select coalesce(sum(v.seconds), 0) from public.share_views v where v.link_id = s.id) as seconds,
       (select coalesce(jsonb_agg(jsonb_build_object('page', x.page_no, 'seconds', x.secs) order by x.secs desc), '[]')
          from (select page_no, sum(seconds) as secs from public.share_views v where v.link_id = s.id and page_no is not null group by page_no order by 2 desc limit 5) x) as top_pages
from public.share_links s left join public.catalogue_books bk on s.kind = 'book' and bk.id = s.ref_id
left join public.products pr on s.kind = 'product' and pr.id = s.ref_id left join public.leads l on l.id = s.lead_id
where s.created_by = auth.uid() or public.os_is_top_exec() or (s.lead_id is not null and exists (select 1 from public.sales_lead_list x where x.id = s.lead_id));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Bank statement matching
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.bank_batches (
  id uuid primary key default gen_random_uuid(),
  account_name text not null,
  file_name text,
  rows int not null default 0,
  uploaded_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.bank_lines (
  id uuid primary key default gen_random_uuid(),
  batch_id uuid not null references public.bank_batches(id) on delete cascade,
  txn_date date not null,
  narration text not null,
  ref text,
  amount numeric(14,2) not null check (amount > 0),
  status text not null default 'unmatched' check (status in ('unmatched', 'suggested', 'matched', 'ignored')),
  suggest_payment_id uuid references public.order_payments(id) on delete set null,
  suggest_order_id uuid references public.orders(id) on delete set null,
  payment_id uuid references public.order_payments(id) on delete set null,
  note text,
  matched_by uuid references public.profiles(id) on delete set null, matched_at timestamptz
);
create unique index if not exists bank_lines_once on public.bank_lines (txn_date, amount, coalesce(ref, narration));
alter table public.bank_batches enable row level security;
alter table public.bank_lines enable row level security;
revoke all on public.bank_batches, public.bank_lines from anon, authenticated;

-- Suggest a match for an open line: a payment waiting for verification with the same amount (and its reference in the
-- narration, or within 3 days), else an order whose balance equals the amount and whose number or customer is named.
create or replace function public.os_bank_suggest(p_line uuid)
returns void language plpgsql security definer set search_path = public as $$
declare b public.bank_lines; v_pay uuid; v_ord uuid;
begin
  select * into b from public.bank_lines where id = p_line;
  if b.status not in ('unmatched', 'suggested') then return; end if;
  select pm.id into v_pay from public.order_payments pm
  where pm.status = 'pending' and pm.amount = b.amount and pm.mode in ('bank', 'upi', 'card', 'cheque')
    and ((pm.reference is not null and length(pm.reference) >= 4 and (b.narration ilike '%' || pm.reference || '%' or b.ref ilike '%' || pm.reference || '%'))
         or abs(pm.received_on - b.txn_date) <= 3)
  order by (pm.reference is not null and b.narration ilike '%' || pm.reference || '%') desc, abs(pm.received_on - b.txn_date) limit 1;
  if v_pay is null then
    select o.id into v_ord from public.orders o left join public.contacts c on c.id = o.contact_id
    where o.status not in ('cancelled') and not o.imported and (public.os_order_due(o.id)->>'balance')::numeric = b.amount
      and ((o.number is not null and b.narration ilike '%' || o.number || '%')
           or (c.name is not null and length(c.name) >= 5 and b.narration ilike '%' || split_part(c.name, ' ', 1) || '%' and b.narration ilike '%' || split_part(c.name, ' ', 2) || '%'))
    limit 1;
  end if;
  update public.bank_lines set suggest_payment_id = v_pay, suggest_order_id = v_ord,
    status = case when v_pay is not null or v_ord is not null then 'suggested' else 'unmatched' end where id = p_line;
end;
$$;
revoke all on function public.os_bank_suggest(uuid) from public, anon, authenticated;

-- Accounts loads a statement (credits only). rows: [{date, narration, ref, amount}]
create or replace function public.os_bank_import(p_account text, p_file text, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_b uuid; x jsonb; n int := 0; d int := 0; v_l uuid;
begin
  if not public.os_has_permission('accounts', 'approve') then raise exception 'Only Accounts load bank statements' using errcode = '42501'; end if;
  insert into public.bank_batches (account_name, file_name, uploaded_by) values (coalesce(nullif(trim(p_account), ''), 'Bank'), p_file, auth.uid()) returning id into v_b;
  for x in select * from jsonb_array_elements(coalesce(p_rows, '[]')) loop
    if coalesce(nullif(x->>'amount', '')::numeric, 0) <= 0 or nullif(x->>'date', '') is null then continue; end if;
    insert into public.bank_lines (batch_id, txn_date, narration, ref, amount)
    values (v_b, (x->>'date')::date, coalesce(nullif(trim(x->>'narration'), ''), '—'), nullif(trim(x->>'ref'), ''), round((x->>'amount')::numeric, 2))
    on conflict do nothing returning id into v_l;
    if v_l is null then d := d + 1; else n := n + 1; perform public.os_bank_suggest(v_l); end if;
    v_l := null;
  end loop;
  update public.bank_batches set rows = n where id = v_b;
  return jsonb_build_object('added', n, 'already_loaded', d,
    'suggested', (select count(*) from public.bank_lines where batch_id = v_b and status = 'suggested'),
    'unmatched', (select count(*) from public.bank_lines where batch_id = v_b and status = 'unmatched'));
end;
$$;

-- Confirm a match: verify the waiting payment, or record a new bank payment on the order (verified, Accounts' own entry).
create or replace function public.os_bank_match(p_line uuid, p_payment uuid default null, p_order uuid default null, p_kind text default 'balance')
returns uuid language plpgsql security definer set search_path = public as $$
declare b public.bank_lines; v_pay uuid;
begin
  if not public.os_has_permission('accounts', 'approve') then raise exception 'Only Accounts match bank lines' using errcode = '42501'; end if;
  select * into b from public.bank_lines where id = p_line for update;
  if b.id is null or b.status in ('matched', 'ignored') then raise exception 'This line is already done'; end if;
  if p_payment is not null then
    if (select amount from public.order_payments where id = p_payment) <> b.amount then raise exception 'The amounts differ'; end if;
    perform public.os_order_payment_verify(p_payment, true, 'Matched to the bank statement of ' || to_char(b.txn_date, 'DD Mon'));
    v_pay := p_payment;
  elsif p_order is not null then
    v_pay := public.os_order_payment_add(p_order, 'bank', b.amount, b.txn_date, coalesce(b.ref, left(b.narration, 60)), null, p_kind, 'From the bank statement');
  else
    raise exception 'Choose the payment or the order';
  end if;
  update public.bank_lines set status = 'matched', payment_id = v_pay, matched_by = auth.uid(), matched_at = now() where id = p_line;
  return v_pay;
end;
$$;

create or replace function public.os_bank_ignore(p_line uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_has_permission('accounts', 'approve') then raise exception 'Only Accounts match bank lines' using errcode = '42501'; end if;
  if nullif(trim(p_note), '') is null then raise exception 'Say what it is (e.g. interest, refund, not a customer)'; end if;
  update public.bank_lines set status = 'ignored', note = trim(p_note), matched_by = auth.uid(), matched_at = now() where id = p_line and status in ('unmatched', 'suggested');
end;
$$;

create or replace view public.bank_line_list as
select b.*, bt.account_name, sp.amount as suggest_amount, sp.mode as suggest_mode, sp.reference as suggest_ref,
       so.number as suggest_order_number, coalesce(spo.number, so.number) as order_number,
       coalesce(spc.name, soc.name) as customer
from public.bank_lines b join public.bank_batches bt on bt.id = b.batch_id
left join public.order_payments sp on sp.id = b.suggest_payment_id left join public.orders spo on spo.id = sp.order_id left join public.contacts spc on spc.id = spo.contact_id
left join public.orders so on so.id = b.suggest_order_id left join public.contacts soc on soc.id = so.contact_id
where public.os_has_permission('accounts', 'view');

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Visit bookings
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.visit_bookings (
  id uuid primary key default gen_random_uuid(),
  lead_id uuid references public.leads(id) on delete cascade,
  person_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null default 'site_visit' check (kind in ('site_visit', 'home_consult', 'showroom', 'measurement')),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  address text,
  status text not null default 'booked' check (status in ('booked', 'done', 'cancelled', 'no_show')),
  outcome text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  check (ends_at > starts_at)
);
create index if not exists visit_bookings_person on public.visit_bookings (person_id, starts_at);
alter table public.visit_bookings enable row level security;
revoke all on public.visit_bookings from anon, authenticated;

-- Book a visit. Refused when the person is on approved leave that day or already has a visit at that time.
create or replace function public.os_visit_book(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_person uuid := coalesce(nullif(p->>'person_id', '')::uuid, auth.uid());
  v_start timestamptz := (p->>'starts_at')::timestamptz; v_end timestamptz; l public.leads; v_clash text;
begin
  if auth.uid() is null or coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') <> 'staff' then raise exception 'Staff only' using errcode = '42501'; end if;
  v_end := coalesce(nullif(p->>'ends_at', '')::timestamptz, v_start + (public.os_setting_num('visits.length_minutes', 90) || ' minutes')::interval);
  if nullif(p->>'lead_id', '') is not null then
    select * into l from public.leads where id = (p->>'lead_id')::uuid;
    if l.id is null then raise exception 'Lead not found'; end if;
    if not (public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id) or l.owner_id = auth.uid()) then raise exception 'You cannot book on this lead' using errcode = '42501'; end if;
  end if;
  if v_person <> auth.uid() and not public.os_can_see_owned('sales.leads', v_person, null) then
    raise exception 'You can book visits only for yourself or your team' using errcode = '42501';
  end if;
  if exists (select 1 from public.leave_requests lr where lr.user_id = v_person and lower(lr.status) = 'approved'
             and (v_start at time zone 'Asia/Kolkata')::date between lr.start_date and lr.end_date) then
    raise exception 'That person is on leave that day';
  end if;
  select to_char(starts_at at time zone 'Asia/Kolkata', 'HH24:MI') into v_clash from public.visit_bookings
  where person_id = v_person and status = 'booked' and id is distinct from v_id and tstzrange(starts_at, ends_at) && tstzrange(v_start, v_end) limit 1;
  if v_clash is not null then raise exception 'They already have a visit at % that day', v_clash; end if;
  if v_id is null then
    insert into public.visit_bookings (lead_id, person_id, kind, starts_at, ends_at, address, created_by)
    values (l.id, v_person, coalesce(nullif(p->>'kind', ''), 'site_visit'), v_start, v_end, nullif(trim(p->>'address'), ''), auth.uid()) returning id into v_id;
    if l.id is not null then
      insert into public.lead_activities (lead_id, kind, body, meta, created_by)
      values (l.id, 'visit', 'Visit booked for ' || to_char(v_start at time zone 'Asia/Kolkata', 'Dy DD Mon, HH12:MI am'), jsonb_build_object('visit_id', v_id), auth.uid());
      update public.leads set next_followup_at = v_start, last_activity_at = now() where id = l.id;
    end if;
    if v_person <> auth.uid() then
      perform public.os_notify('sales.visit_booked', 'Visit booked: ' || to_char(v_start at time zone 'Asia/Kolkata', 'Dy DD Mon, HH12:MI am'),
        coalesce(l.title, '') || coalesce(' · ' || nullif(trim(p->>'address'), ''), ''), '/sales/visits', v_person, 'visit', v_id);
    end if;
  else
    update public.visit_bookings set starts_at = v_start, ends_at = v_end, person_id = v_person, address = nullif(trim(p->>'address'), ''),
      kind = coalesce(nullif(p->>'kind', ''), kind) where id = v_id and status = 'booked';
  end if;
  return v_id;
end;
$$;

create or replace function public.os_visit_close(p_id uuid, p_status text, p_outcome text)
returns void language plpgsql security definer set search_path = public as $$
declare v public.visit_bookings;
begin
  select * into v from public.visit_bookings where id = p_id for update;
  if v.id is null or not (v.person_id = auth.uid() or v.created_by = auth.uid() or public.os_can_see_owned('sales.leads', v.person_id, null)) then raise exception 'Visit not found'; end if;
  if p_status not in ('done', 'cancelled', 'no_show') then raise exception 'Unknown status'; end if;
  if p_status = 'done' and nullif(trim(p_outcome), '') is null then raise exception 'Note what happened at the visit'; end if;
  update public.visit_bookings set status = p_status, outcome = nullif(trim(p_outcome), '') where id = p_id;
  if v.lead_id is not null then
    insert into public.lead_activities (lead_id, kind, body, created_by)
    values (v.lead_id, 'visit', case p_status when 'done' then 'Visit done: ' when 'no_show' then 'Customer not available: ' else 'Visit cancelled: ' end || coalesce(trim(p_outcome), ''), auth.uid());
    update public.leads set last_activity_at = now() where id = v.lead_id;
  end if;
end;
$$;

create or replace view public.visit_list as
select v.*, p.full_name as person_name, l.title as lead_title, c.name as customer_name, coalesce(l.city, c.city) as city
from public.visit_bookings v join public.profiles p on p.id = v.person_id left join public.leads l on l.id = v.lead_id left join public.contacts c on c.id = l.contact_id
where v.person_id = auth.uid() or v.created_by = auth.uid() or public.os_can_see_owned('sales.leads', v.person_id, null);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Festive "order by" dates
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.festive_dates (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  deliver_by date not null,
  brand_ids uuid[] not null default '{}',
  active boolean not null default true,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.festive_dates enable row level security;
revoke all on public.festive_dates from anon, authenticated;

create or replace function public.os_festive_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_offer_editor() then raise exception 'Only the GM, Sales Head or digital marketer set festive dates' using errcode = '42501'; end if;
  if v_id is null then
    insert into public.festive_dates (name, deliver_by, brand_ids, created_by) values (trim(p->>'name'), (p->>'deliver_by')::date,
      coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(p->'brand_ids') x), '{}'), auth.uid()) returning id into v_id;
  else
    update public.festive_dates set name = trim(p->>'name'), deliver_by = (p->>'deliver_by')::date, active = coalesce((p->>'active')::boolean, active),
      brand_ids = coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(p->'brand_ids') x), '{}') where id = v_id;
  end if;
  return v_id;
end;
$$;

-- Order by = deliver by − the brand's usual days from order to delivery − the factory's current backlog beyond normal.
create or replace view public.festive_cutoff_list as
select f.id, f.name, f.deliver_by, b.id as brand_id, b.name as brand_name,
       coalesce((select (value->>b.code)::int from public.os_settings where key = 'festive.lead_days'), 42) as lead_days,
       f.deliver_by - coalesce((select (value->>b.code)::int from public.os_settings where key = 'festive.lead_days'), 42) as order_by,
       (f.deliver_by - coalesce((select (value->>b.code)::int from public.os_settings where key = 'festive.lead_days'), 42)) - public.os_today() as days_left
from public.festive_dates f join public.brands b on (cardinality(f.brand_ids) = 0 or b.id = any (f.brand_ids)) and b.is_active
where f.active and f.deliver_by >= public.os_today() and auth.uid() is not null;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Sweep and grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_sales_tools_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare n_comm int := 0; n_bank int := 0; v_prev date := (date_trunc('month', public.os_today()) - interval '1 month')::date;
begin
  if extract(day from public.os_today()) = 2 and not exists (select 1 from public.commission_statements where month = v_prev) then
    n_comm := public.os_commission_run(v_prev);
  end if;
  update public.sales_campaigns set status = 'stopped' where status = 'approved' and ends_on < public.os_today() - 30;
  select count(*) into n_bank from public.bank_lines where status in ('unmatched', 'suggested') and txn_date < public.os_today() - 3;
  if n_bank > 0 and extract(isodow from public.os_today()) = 1 then
    perform public.os_notify('accounts.bank_unmatched', n_bank || ' bank receipts not matched yet', 'Older than 3 days. Match or mark them.', '/accounts/bank', null, 'bank', null);
  end if;
  return jsonb_build_object('commission', n_comm, 'bank_open', n_bank);
end;
$$;

do $$
declare f text;
begin
  foreach f in array array['os_offer_editor()', 'os_quote_add_lines(uuid, jsonb)', 'os_quote_set_partner(uuid, uuid)', 'os_campaign_save(jsonb)', 'os_campaign_decide(uuid, text)',
    'os_volume_break_save(jsonb)', 'os_bundle_save(jsonb)', 'os_commission_slab_save(jsonb)', 'os_commission_run(date)',
    'os_commission_approve(uuid[])', 'os_book_save(jsonb)', 'os_share_make(text, uuid, uuid)', 'os_bank_import(text, text, jsonb)',
    'os_bank_match(uuid, uuid, uuid, text)', 'os_bank_ignore(uuid, text)', 'os_visit_book(jsonb)', 'os_visit_close(uuid, text, text)',
    'os_festive_save(jsonb)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
  foreach f in array array['os_share_find(text)', 'os_share_view(text)', 'os_share_track(text, integer, integer)', 'os_approval_answer(text, jsonb)',
    'os_sales_tools_sweep()'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;
revoke all on public.campaign_list, public.volume_break_list, public.bundle_list, public.commission_list, public.commission_slab_list,
  public.catalogue_book_list, public.share_link_list, public.bank_line_list, public.visit_list, public.festive_cutoff_list from public, anon;
grant select on public.campaign_list, public.volume_break_list, public.bundle_list, public.commission_list, public.commission_slab_list,
  public.catalogue_book_list, public.share_link_list, public.bank_line_list, public.visit_list, public.festive_cutoff_list to authenticated;
