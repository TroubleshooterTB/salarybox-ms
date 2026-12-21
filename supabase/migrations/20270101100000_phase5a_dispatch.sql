-- Phase 5a: packing, GST tax invoice, balance and storage charges, dispatch gate, shipments, loading scan, delivery proof.
-- Additive only. Reads orders, order lines, payments and job cards; SalaryBox tables are not touched.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, alerts, event kinds, file types
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('company.state_code', '"27"', 'GST state code of the company (27 = Maharashtra)'),
  ('invoice.default_hsn', '"9403"', 'HSN code used on invoice lines when the product''s category has none'),
  ('storage.free_days', '15', 'Days after an order is ready before storage charges start'),
  ('storage.pct_per_day', '1', 'Storage charge per day, as a percent of the order value before GST'),
  ('storage.flag_days', '60', 'Days after ready when an unpaid order is flagged to the GM'),
  ('dispatch.pay_first_segments', '["showroom", "architect_id"]', 'Customer types that must pay the full balance before dispatch'),
  ('dispatch.box_cm_margin', '10', 'Centimetres added to each side of the product size for a box made without a packing spec')
on conflict (key) do nothing;

insert into public.attachment_entity_types (entity_type, module_code, table_name) values ('shipment', 'dispatch', null)
on conflict (entity_type) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('order.ready', 'sales.orders', 'Order ready', 'Every job card of an order is done: the balance is requested', false, 150),
  ('order.balance_due', 'sales.orders', 'Balance to collect', 'An order is ready and has a balance to collect before dispatch', false, 151),
  ('invoice.to_raise', 'accounts', 'Invoice to raise', 'An order is ready: raise its GST tax invoice', false, 152),
  ('dispatch.ready_to_ship', 'dispatch', 'Ready to ship', 'An order has its invoice and is cleared to leave', false, 153),
  ('order.dispatched', 'sales.orders', 'Order dispatched', 'An order left the factory', false, 154),
  ('order.delivered', 'sales.orders', 'Order delivered', 'An order was delivered at site', false, 155),
  ('order.storage_flag', 'sales.orders', 'Ready order not collected', 'An order has waited at the factory past the storage limit', false, 156)
on conflict (key) do nothing;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('order.ready', 'owner', null, '{in_app,push}'),
  ('order.ready', 'role', 'logistics_manager', '{in_app}'),
  ('order.ready', 'role', 'dispatch_exec', '{in_app}'),
  ('order.balance_due', 'owner', null, '{in_app,push}'),
  ('order.balance_due', 'role', 'accountant', '{in_app}'),
  ('invoice.to_raise', 'role', 'accountant', '{in_app,push}'),
  ('dispatch.ready_to_ship', 'role', 'logistics_manager', '{in_app,push}'),
  ('order.dispatched', 'owner', null, '{in_app,push}'),
  ('order.delivered', 'owner', null, '{in_app,push}'),
  ('order.storage_flag', 'role', 'gm', '{in_app,push}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

alter table public.order_events drop constraint if exists order_events_kind_check;
alter table public.order_events add constraint order_events_kind_check check (kind in
  ('booked', 'payment', 'payment_verified', 'payment_rejected', 'po_submitted', 'po_verified', 'po_rejected', 'materials_saved',
   'materials_approved', 'materials_reopened', 'site_saved', 'ready', 'released', 'override', 'cancelled', 'note', 'imported',
   'tasks_created', 'task_done', 'task_skipped', 'design_assigned', 'design_output', 'design_approved', 'design_declined',
   'design_frozen', 'design_reopened', 'change_requested', 'change_decided', 'bom_drafted', 'bom_checked', 'bom_locked',
   'bom_reopened', 'materials_reserved', 'materials_ready', 'materials_issued', 'jobwork_sent', 'jobwork_back', 'rework', 'scrap',
   'promise', 'delay', 'priority',
   'packed', 'invoice', 'storage_waiver', 'dispatch_release', 'shipment', 'dispatched', 'delivered'));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.orders add column if not exists ready_at timestamptz;
alter table public.orders add column if not exists balance_requested_at timestamptz;
alter table public.orders add column if not exists storage_waiver_pct numeric(5,2) not null default 0
  check (storage_waiver_pct between 0 and 100);
alter table public.orders add column if not exists storage_waiver_note text;
alter table public.orders add column if not exists storage_waiver_by uuid references public.profiles(id) on delete set null;
alter table public.orders add column if not exists storage_flagged_at timestamptz;
alter table public.orders add column if not exists dispatch_release_by uuid references public.profiles(id) on delete set null;
alter table public.orders add column if not exists dispatch_release_at timestamptz;
alter table public.orders add column if not exists dispatch_release_note text;
alter table public.orders add column if not exists dispatched_at timestamptz;
alter table public.orders add column if not exists delivered_at timestamptz;

-- Boxes per product, set by the Production Engineer or dispatch. Without one, each piece is one box from its size.
create table if not exists public.packing_specs (
  product_id uuid primary key references public.products(id) on delete cascade,
  boxes jsonb not null default '[]' check (jsonb_typeof(boxes) = 'array'),   -- [{"label","l","w","h" (cm),"kg"}] per piece
  note text,
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);

create table if not exists public.order_boxes (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  order_line_id uuid references public.order_lines(id) on delete set null,
  seq int not null,                                   -- box 2 of N
  code text not null unique,                          -- short code printed as a QR on the label
  label text not null,                                -- e.g. "Madrid - Three seater · frame"
  l_cm numeric(7,1), w_cm numeric(7,1), h_cm numeric(7,1),
  kg numeric(8,2),
  status text not null default 'packed' check (status in ('packed', 'loaded', 'delivered')),
  shipment_id uuid,
  packed_by uuid references public.profiles(id) on delete set null,
  packed_at timestamptz not null default now(),
  loaded_by uuid references public.profiles(id) on delete set null,
  loaded_at timestamptz,
  delivered_at timestamptz,
  unique (order_id, seq)
);
create index if not exists order_boxes_shipment on public.order_boxes (shipment_id);

create table if not exists public.invoices (
  id uuid primary key default gen_random_uuid(),
  number text unique,                                 -- INV/26-27/0001, given when issued
  kind text not null default 'tax_invoice' check (kind in ('tax_invoice')),
  order_id uuid not null references public.orders(id) on delete restrict,
  status text not null default 'draft' check (status in ('draft', 'issued', 'cancelled')),
  invoice_date date,
  bill_to_name text not null,
  bill_to_address text,
  bill_to_gstin text check (bill_to_gstin is null or bill_to_gstin ~ '^[0-9]{2}[A-Z0-9]{13}$'),
  ship_to_address text,
  pos_state_code text not null check (pos_state_code ~ '^[0-9]{2}$'),   -- place of supply
  inter_state boolean not null,
  taxable numeric(14,2) not null default 0,
  cgst numeric(14,2) not null default 0,
  sgst numeric(14,2) not null default 0,
  igst numeric(14,2) not null default 0,
  round_off numeric(6,2) not null default 0,
  total numeric(14,2) not null default 0,
  advance_adjusted numeric(14,2) not null default 0,
  balance_payable numeric(14,2) not null default 0,
  storage_days int not null default 0,
  eway_bill text,
  irn text,
  note text,
  issued_by uuid references public.profiles(id) on delete set null,
  issued_at timestamptz,
  cancelled_by uuid references public.profiles(id) on delete set null,
  cancelled_at timestamptz,
  cancel_reason text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists invoices_order on public.invoices (order_id, status);
create unique index if not exists invoices_one_live on public.invoices (order_id) where status <> 'cancelled';

create table if not exists public.invoice_lines (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.invoices(id) on delete cascade,
  sort int not null default 0,
  order_line_id uuid references public.order_lines(id) on delete set null,
  description text not null,
  hsn text not null,
  qty numeric(12,3) not null,
  unit text not null default 'Nos',
  rate numeric(14,2) not null,                        -- taxable value per unit
  taxable numeric(14,2) not null,
  gst_rate numeric(5,2) not null,
  cgst numeric(14,2) not null default 0,
  sgst numeric(14,2) not null default 0,
  igst numeric(14,2) not null default 0,
  total numeric(14,2) not null
);
create index if not exists invoice_lines_invoice on public.invoice_lines (invoice_id, sort);

create table if not exists public.shipments (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete restrict,
  mode text not null check (mode in ('porter', 'shiprocket', 'transporter', 'own_pickup', 'customer_pickup')),
  carrier text,                                       -- transporter name
  ref text,                                           -- LR / AWB / Porter booking id
  vehicle text,
  driver_name text,
  driver_phone text,
  freight numeric(12,2),
  insured boolean not null default false,
  status text not null default 'booked' check (status in ('booked', 'loaded', 'delivered', 'cancelled')),
  booked_by uuid references public.profiles(id) on delete set null,
  booked_at timestamptz not null default now(),
  loaded_at timestamptz,
  delivered_at timestamptz,
  received_by_name text,
  delivery_note text,
  delivered_recorded_by uuid references public.profiles(id) on delete set null
);
create index if not exists shipments_order on public.shipments (order_id, status);
alter table public.order_boxes drop constraint if exists order_boxes_shipment_fk;
alter table public.order_boxes add constraint order_boxes_shipment_fk foreign key (shipment_id) references public.shipments(id) on delete set null;

alter table public.packing_specs enable row level security;
alter table public.order_boxes enable row level security;
alter table public.invoices enable row level security;
alter table public.invoice_lines enable row level security;
alter table public.shipments enable row level security;
revoke all on public.packing_specs, public.order_boxes, public.invoices, public.invoice_lines, public.shipments from anon, authenticated;
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Helpers: who may act, place of supply, storage, money, the dispatch gate
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_dispatch_staff()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or coalesce(public.os_has_permission('dispatch', 'edit'), false));
$$;
create or replace function public.os_dispatch_viewer()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or coalesce(public.os_has_permission('dispatch', 'view'), false)
    or coalesce(public.os_has_permission('accounts', 'view'), false));
$$;
create or replace function public.os_accounts_staff()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or coalesce(public.os_has_permission('accounts', 'edit'), false));
$$;
-- Money on an order: its sales side, Accounts, the top executives, or whoever may see the order as an owner.
create or replace function public.os_order_money_viewer(p_order uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and exists (select 1 from public.orders o where o.id = p_order and (
    public.os_is_top_exec() or coalesce(public.os_has_permission('accounts', 'view'), false)
    or public.os_order_sales_side(o.salesperson_id, o.brand_id) or public.os_can_see_owned('sales.orders', o.salesperson_id, o.brand_id)));
$$;

-- GST state code from a pincode (first digits); the invoice lets Accounts correct it.
create or replace function public.os_pin_state(p_pin text)
returns text language sql immutable as $$
  select case
    when p_pin is null or p_pin !~ '^[1-9][0-9]{5}$' then null
    when left(p_pin, 3) = '403' then '30'
    when left(p_pin, 3) = '160' then '04'
    when left(p_pin, 3) = '194' then '38'
    when left(p_pin, 3) = '396' then '26'
    when left(p_pin, 3) = '605' then '34'
    when left(p_pin, 3) = '737' then '11'
    when left(p_pin, 3) = '744' then '35'
    when left(p_pin, 3) = '791' then '12'
    when left(p_pin, 3) = '793' then '17'
    when left(p_pin, 3) = '795' then '14'
    when left(p_pin, 3) = '796' then '15'
    when left(p_pin, 3) in ('797', '798') then '13'
    when left(p_pin, 3) = '799' then '16'
    when left(p_pin, 3) between '814' and '816' or left(p_pin, 3) between '825' and '835' then '20'
    when left(p_pin, 3) in ('246', '247', '248', '249', '262', '263') then '05'
    when left(p_pin, 2) = '11' then '07'
    when left(p_pin, 2) in ('12', '13') then '06'
    when left(p_pin, 2) in ('14', '15', '16') then '03'
    when left(p_pin, 2) = '17' then '02'
    when left(p_pin, 2) in ('18', '19') then '01'
    when left(p_pin, 2) between '20' and '28' then '09'
    when left(p_pin, 2) between '30' and '34' then '08'
    when left(p_pin, 2) between '36' and '39' then '24'
    when left(p_pin, 2) between '40' and '44' then '27'
    when left(p_pin, 2) between '45' and '48' then '23'
    when left(p_pin, 2) = '49' then '22'
    when left(p_pin, 2) = '50' then '36'
    when left(p_pin, 2) between '51' and '53' then '37'
    when left(p_pin, 2) between '56' and '59' then '29'
    when left(p_pin, 2) between '60' and '64' then '33'
    when left(p_pin, 2) between '67' and '69' then '32'
    when left(p_pin, 2) between '70' and '74' then '19'
    when left(p_pin, 2) between '75' and '77' then '21'
    when left(p_pin, 2) = '78' then '18'
    when left(p_pin, 2) between '80' and '85' then '10'
  end;
$$;

-- Order value before GST (the storage base).
create or replace function public.os_order_pretax(p_order uuid)
returns numeric language sql stable security definer set search_path = public as $$
  select round(coalesce(sum(case when o.price_includes_gst then l.amount / (1 + l.gst_rate / 100) else l.amount end), 0), 2)
  from public.orders o join public.order_lines l on l.order_id = o.id and l.line_kind = 'product' and l.amount is not null
  where o.id = p_order;
$$;

-- Storage charges: free days after ready, then a percent of the pre-tax value per day, less the waiver; GST on top.
-- The clock stops when the tax invoice is issued (storage up to that day is billed on it) or when the order leaves.
create or replace function public.os_order_storage(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  o public.orders;
  v_until date;
  v_days int;
  v_base numeric;
  v_amt numeric;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null or o.ready_at is null then
    return jsonb_build_object('days', 0, 'amount', 0, 'gst', 0, 'total', 0, 'waiver_pct', coalesce(o.storage_waiver_pct, 0), 'starts_on', null);
  end if;
  select coalesce(min(i.invoice_date), (o.dispatched_at at time zone 'Asia/Kolkata')::date, public.os_today()) into v_until
  from public.invoices i where i.order_id = o.id and i.status = 'issued';
  v_days := greatest(0, (v_until - (o.ready_at at time zone 'Asia/Kolkata')::date) - public.os_setting_num('storage.free_days', 15)::int);
  v_base := public.os_order_pretax(o.id);
  v_amt := round(v_base * public.os_setting_num('storage.pct_per_day', 1) / 100 * v_days * (1 - o.storage_waiver_pct / 100), 2);
  return jsonb_build_object('days', v_days, 'amount', v_amt, 'gst', round(v_amt * 0.18, 2), 'total', round(v_amt * 1.18, 2),
    'waiver_pct', o.storage_waiver_pct, 'per_day', round(v_base * public.os_setting_num('storage.pct_per_day', 1) / 100, 2),
    'starts_on', ((o.ready_at at time zone 'Asia/Kolkata')::date + public.os_setting_num('storage.free_days', 15)::int + 1));
end;
$$;

-- What the customer owes now: the issued invoice total, or the order value plus storage so far; less verified payments.
create or replace function public.os_order_due(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  o public.orders;
  inv public.invoices;
  v_st jsonb;
  v_total numeric;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then return null; end if;
  select * into inv from public.invoices where order_id = o.id and status = 'issued' limit 1;
  v_st := public.os_order_storage(o.id);
  v_total := coalesce(inv.total, o.amount_total + (v_st->>'total')::numeric);
  return jsonb_build_object('order_total', o.amount_total, 'storage', v_st, 'invoice_total', inv.total, 'invoice_number', inv.number,
    'total', v_total, 'paid', o.paid_verified, 'pending', o.paid_pending, 'balance', greatest(round(v_total - o.paid_verified, 2), 0));
end;
$$;

-- The dispatch gate. Every order needs its tax invoice issued and its boxes packed; pay-first customers (showroom,
-- architect referrals by default) must have paid in full; projects follow their terms. The GM can release with a reason.
create or replace function public.os_dispatch_gate(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  o public.orders;
  v_due jsonb;
  v_pay_first boolean;
  v_boxes int;
  v_inv boolean;
  v_paid boolean;
  v_reasons text[] := '{}';
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then return null; end if;
  v_due := public.os_order_due(o.id);
  v_pay_first := coalesce(o.segment_code, 'showroom') in (select jsonb_array_elements_text(coalesce(
    (select value from public.os_settings where key = 'dispatch.pay_first_segments'), '["showroom"]')));
  select count(*) into v_boxes from public.order_boxes where order_id = o.id;
  v_inv := exists (select 1 from public.invoices where order_id = o.id and status = 'issued');
  v_paid := (v_due->>'balance')::numeric <= 1;
  if o.status not in ('ready', 'dispatched', 'delivered') then v_reasons := array_append(v_reasons, 'Not ready yet'); end if;
  if v_boxes = 0 then v_reasons := array_append(v_reasons, 'Not packed'); end if;
  if not v_inv then v_reasons := array_append(v_reasons, 'Tax invoice not issued'); end if;
  if v_pay_first and not v_paid and o.dispatch_release_at is null then v_reasons := array_append(v_reasons, 'Balance not paid'); end if;
  return jsonb_build_object('ok', cardinality(v_reasons) = 0, 'reasons', to_jsonb(v_reasons), 'pay_first', v_pay_first,
    'paid', v_paid, 'invoice', v_inv, 'boxes', v_boxes, 'released', o.dispatch_release_at is not null,
    'release_note', o.dispatch_release_note);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Ready: all job cards done (or marked by hand) → balance requested, invoice to raise
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_order_set_ready(p_order uuid, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  v_due jsonb;
begin
  update public.orders set status = 'ready', ready_at = now(), balance_requested_at = now(), updated_at = now()
  where id = p_order and status = 'in_production' returning * into o;
  if o.id is null then return; end if;
  perform public.os_order_event(o.id, 'ready', coalesce(p_note, 'All making steps done: ready to pack and dispatch'));
  v_due := public.os_order_due(o.id);
  perform public.os_notify('order.ready', coalesce(o.number, 'Order') || ' is ready',
    'Made and checked. Pack it and raise the invoice.', '/orders/' || o.id, o.salesperson_id, 'order', o.id);
  if (v_due->>'balance')::numeric > 1 then
    perform public.os_notify('order.balance_due', 'Collect the balance for ' || coalesce(o.number, 'the order'),
      'Balance ₹' || to_char((v_due->>'balance')::numeric, 'FM99,99,99,990') || ' is due before dispatch.',
      '/orders/' || o.id, o.salesperson_id, 'order', o.id);
  end if;
  perform public.os_notify('invoice.to_raise', 'Raise the invoice for ' || coalesce(o.number, 'an order'),
    'The order is ready. Draft and issue its GST tax invoice.', '/accounts/invoices?order=' || o.id, null, 'order', o.id);
end;
$$;

create or replace function public.os_job_cards_ready_check()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.order_id is not null and new.status = 'done' and old.status is distinct from 'done'
     and not exists (select 1 from public.job_cards c where c.order_id = new.order_id and c.status not in ('done', 'cancelled')) then
    perform public.os_order_set_ready(new.order_id);
  end if;
  return new;
end;
$$;
drop trigger if exists os_job_cards_ready on public.job_cards;
create trigger os_job_cards_ready after update of status on public.job_cards
for each row execute function public.os_job_cards_ready_check();

-- By hand, for orders with no job cards (traded items) or when the floor is done outside the system.
create or replace function public.os_order_mark_ready(p_order uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  if not (public.os_promise_approver() or public.os_floor_runner()) then
    raise exception 'Only Operations or production can mark an order ready' using errcode = '42501';
  end if;
  select * into o from public.orders where id = p_order for update;
  if o.id is null then raise exception 'Order not found'; end if;
  if o.status <> 'in_production' then raise exception 'Only an order in production can be marked ready'; end if;
  if exists (select 1 from public.job_cards c where c.order_id = o.id and c.status not in ('done', 'cancelled'))
     and nullif(trim(p_note), '') is null then
    raise exception 'Some job cards are still open: say why it is ready';
  end if;
  perform public.os_order_set_ready(o.id, coalesce(nullif(trim(p_note), ''), 'Marked ready'));
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Packing: boxes and labels
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_box_code()
returns text language sql volatile as $$
  select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1), '') from generate_series(1, 8);
$$;

create or replace function public.os_packing_spec_save(p_product uuid, p_boxes jsonb, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.os_dispatch_staff() or public.os_floor_runner()) then
    raise exception 'Only dispatch or production can set how a product is packed' using errcode = '42501';
  end if;
  if jsonb_typeof(p_boxes) <> 'array' or exists (select 1 from jsonb_array_elements(p_boxes) b where nullif(trim(b->>'label'), '') is null) then
    raise exception 'Every box needs a name';
  end if;
  if jsonb_array_length(p_boxes) = 0 then delete from public.packing_specs where product_id = p_product; return; end if;
  insert into public.packing_specs (product_id, boxes, note, updated_by, updated_at) values (p_product, p_boxes, p_note, auth.uid(), now())
  on conflict (product_id) do update set boxes = excluded.boxes, note = excluded.note, updated_by = auth.uid(), updated_at = now();
end;
$$;

-- Draft the boxes for an order from the packing specs (or one box per piece from the product size).
create or replace function public.os_order_pack(p_order uuid)
returns int language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  l record;
  b jsonb;
  i int;
  n int := 0;
  m numeric := public.os_setting_num('dispatch.box_cm_margin', 10);
begin
  if not public.os_dispatch_staff() then raise exception 'Only dispatch can pack orders' using errcode = '42501'; end if;
  select * into o from public.orders where id = p_order for update;
  if o.id is null then raise exception 'Order not found'; end if;
  if o.status not in ('in_production', 'ready') then raise exception 'This order cannot be packed now'; end if;
  if exists (select 1 from public.order_boxes where order_id = o.id and status <> 'packed') then
    raise exception 'Some boxes are already loaded: change boxes one by one';
  end if;
  delete from public.order_boxes where order_id = o.id;
  for l in select ol.id, ol.qty, coalesce(ol.description, p.name, 'Item') as name, p.dims, ps.boxes as spec
           from public.order_lines ol left join public.products p on p.id = ol.product_id
           left join public.packing_specs ps on ps.product_id = ol.product_id
           where ol.order_id = o.id and ol.line_kind = 'product' and ol.qty > 0
             and (ol.product_id is null or coalesce(p.name, '') !~* '(delivery|installation|freight|transport)')
           order by ol.sort loop
    for i in 1 .. ceil(l.qty)::int loop
      if l.spec is not null and jsonb_array_length(l.spec) > 0 then
        for b in select * from jsonb_array_elements(l.spec) loop
          n := n + 1;
          insert into public.order_boxes (order_id, order_line_id, seq, code, label, l_cm, w_cm, h_cm, kg, packed_by)
          values (o.id, l.id, n, public.os_box_code(), l.name || ' · ' || (b->>'label'),
                  nullif(b->>'l', '')::numeric, nullif(b->>'w', '')::numeric, nullif(b->>'h', '')::numeric, nullif(b->>'kg', '')::numeric, auth.uid());
        end loop;
      else
        n := n + 1;
        insert into public.order_boxes (order_id, order_line_id, seq, code, label, l_cm, w_cm, h_cm, packed_by)
        values (o.id, l.id, n, public.os_box_code(), l.name,
                case when l.dims ? 'l' then round((l.dims->>'l')::numeric / 10 + m) end,
                case when l.dims ? 'w' then round((l.dims->>'w')::numeric / 10 + m) end,
                case when l.dims ? 'h' then round((l.dims->>'h')::numeric / 10 + m) end, auth.uid());
      end if;
    end loop;
  end loop;
  if n > 0 then perform public.os_order_event(o.id, 'packed', n || ' box(es) packed'); end if;
  return n;
end;
$$;

-- Add, change or remove one box while it is still in the factory.
create or replace function public.os_box_save(p_order uuid, p_box uuid, p_label text, p_l numeric, p_w numeric, p_h numeric,
  p_kg numeric, p_remove boolean default false)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  bx public.order_boxes;
  v_id uuid;
begin
  if not public.os_dispatch_staff() then raise exception 'Only dispatch can change boxes' using errcode = '42501'; end if;
  if p_box is not null then
    select * into bx from public.order_boxes where id = p_box and order_id = p_order for update;
    if bx.id is null then raise exception 'Box not found'; end if;
    if bx.status <> 'packed' or bx.shipment_id is not null then raise exception 'This box is already booked on a shipment'; end if;
    if p_remove then
      delete from public.order_boxes where id = bx.id;
      update public.order_boxes x set seq = r.rn from (select id, row_number() over (order by seq) + 100000 as rn from public.order_boxes where order_id = p_order) r where x.id = r.id;
      update public.order_boxes set seq = seq - 100000 where order_id = p_order;
      return null;
    end if;
    update public.order_boxes set label = coalesce(nullif(trim(p_label), ''), label), l_cm = p_l, w_cm = p_w, h_cm = p_h, kg = p_kg where id = bx.id;
    return bx.id;
  end if;
  if nullif(trim(p_label), '') is null then raise exception 'Name the box'; end if;
  if not exists (select 1 from public.orders where id = p_order and status in ('in_production', 'ready')) then
    raise exception 'This order cannot be packed now';
  end if;
  insert into public.order_boxes (order_id, seq, code, label, l_cm, w_cm, h_cm, kg, packed_by)
  values (p_order, coalesce((select max(seq) from public.order_boxes where order_id = p_order), 0) + 1, public.os_box_code(), trim(p_label), p_l, p_w, p_h, p_kg, auth.uid())
  returning id into v_id;
  return v_id;
end;
$$;
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. GST tax invoice
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Rebuild a draft invoice's lines and totals from its order (prices including GST are worked back to taxable value).
create or replace function public.os_invoice_recalc(p_invoice uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  inv public.invoices;
  o public.orders;
  v_inter boolean;
  v_st jsonb;
  v_sum numeric;
  v_def_hsn text := coalesce((select value #>> '{}' from public.os_settings where key = 'invoice.default_hsn'), '9403');
begin
  select * into inv from public.invoices where id = p_invoice for update;
  if inv.status <> 'draft' then return; end if;
  select * into o from public.orders where id = inv.order_id;
  v_inter := inv.pos_state_code <> coalesce((select value #>> '{}' from public.os_settings where key = 'company.state_code'), '27');
  delete from public.invoice_lines where invoice_id = inv.id;
  insert into public.invoice_lines (invoice_id, sort, order_line_id, description, hsn, qty, rate, taxable, gst_rate, total)
  select inv.id, l.sort, l.id, coalesce(nullif(trim(l.description), ''), p.name, 'Item'),
         coalesce(nullif(pc.hsn_code, ''), v_def_hsn), l.qty,
         round(t.taxable / nullif(l.qty, 0), 2), t.taxable, l.gst_rate, 0
  from public.order_lines l
  left join public.products p on p.id = l.product_id
  left join public.product_categories pc on pc.id = p.category_id
  cross join lateral (select round(case when o.price_includes_gst then l.amount / (1 + l.gst_rate / 100) else l.amount end, 2) as taxable) t
  where l.order_id = o.id and l.line_kind = 'product' and coalesce(l.amount, 0) <> 0;
  v_st := public.os_order_storage(o.id);
  if (v_st->>'amount')::numeric > 0 then
    insert into public.invoice_lines (invoice_id, sort, description, hsn, qty, unit, rate, taxable, gst_rate, total)
    values (inv.id, 100000, 'Storage charges, ' || (v_st->>'days') || ' day(s) after the free period'
              || case when (v_st->>'waiver_pct')::numeric > 0 then ' (' || (v_st->>'waiver_pct') || '% waived)' else '' end,
            '996729', 1, 'Nos', (v_st->>'amount')::numeric, (v_st->>'amount')::numeric, 18, 0);
  end if;
  update public.invoice_lines set
    cgst = case when v_inter then 0 else round(taxable * gst_rate / 200, 2) end,
    sgst = case when v_inter then 0 else round(taxable * gst_rate / 200, 2) end,
    igst = case when v_inter then round(taxable * gst_rate / 100, 2) else 0 end
  where invoice_id = inv.id;
  update public.invoice_lines set total = taxable + cgst + sgst + igst where invoice_id = inv.id;
  select coalesce(sum(total), 0) into v_sum from public.invoice_lines where invoice_id = inv.id;
  update public.invoices i set inter_state = v_inter,
    taxable = s.taxable, cgst = s.cgst, sgst = s.sgst, igst = s.igst,
    round_off = round(v_sum) - v_sum, total = round(v_sum),
    advance_adjusted = least(o.paid_verified, round(v_sum)),
    balance_payable = round(v_sum) - least(o.paid_verified, round(v_sum)),
    storage_days = (v_st->>'days')::int, updated_at = now()
  from (select coalesce(sum(taxable), 0) taxable, coalesce(sum(cgst), 0) cgst, coalesce(sum(sgst), 0) sgst, coalesce(sum(igst), 0) igst
        from public.invoice_lines where invoice_id = inv.id) s
  where i.id = inv.id;
end;
$$;

-- Draft (or refresh) the tax invoice for an order.
create or replace function public.os_invoice_draft(p_order uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  c public.contacts;
  v_id uuid;
  v_pos text;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can raise invoices' using errcode = '42501'; end if;
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'Order not found'; end if;
  if o.status not in ('ready', 'dispatched', 'delivered') then raise exception 'Raise the invoice when the order is ready'; end if;
  if exists (select 1 from public.invoices where order_id = o.id and status = 'issued') then
    raise exception 'This order already has an issued invoice';
  end if;
  select id into v_id from public.invoices where order_id = o.id and status = 'draft';
  if v_id is null then
    select * into c from public.contacts where id = o.contact_id;
    v_pos := coalesce(public.os_pin_state(o.site_pincode), public.os_pin_state(c.pincode),
                      case when c.gstin ~ '^[0-9]{2}' then left(c.gstin, 2) end,
                      (select value #>> '{}' from public.os_settings where key = 'company.state_code'), '27');
    insert into public.invoices (order_id, bill_to_name, bill_to_address, bill_to_gstin, ship_to_address, pos_state_code, inter_state, created_by)
    values (o.id, coalesce(c.name, 'Customer'),
            nullif(concat_ws(', ', nullif(c.street, ''), nullif(c.city, ''), nullif(c.state, ''), nullif(c.pincode, '')), ''),
            case when c.gstin ~ '^[0-9]{2}[A-Z0-9]{13}$' then c.gstin end,
            nullif(concat_ws(', ', nullif(o.site_address, ''), nullif(o.site_city, ''), nullif(o.site_pincode, '')), ''),
            v_pos, false, auth.uid())
    returning id into v_id;
  end if;
  perform public.os_invoice_recalc(v_id);
  return v_id;
end;
$$;

create or replace function public.os_invoice_save(p_invoice uuid, p_bill_to_name text, p_bill_to_address text, p_bill_to_gstin text,
  p_ship_to text, p_pos_state text, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare inv public.invoices;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can change invoices' using errcode = '42501'; end if;
  select * into inv from public.invoices where id = p_invoice for update;
  if inv.id is null then raise exception 'Invoice not found'; end if;
  if inv.status <> 'draft' then raise exception 'An issued invoice cannot be changed: cancel it and raise a new one'; end if;
  if nullif(trim(p_bill_to_name), '') is null then raise exception 'Bill to whom?'; end if;
  if nullif(upper(trim(p_bill_to_gstin)), '') is not null and upper(trim(p_bill_to_gstin)) !~ '^[0-9]{2}[A-Z0-9]{13}$' then
    raise exception 'This does not look like a GSTIN';
  end if;
  if p_pos_state !~ '^[0-9]{2}$' then raise exception 'Pick the place of supply'; end if;
  update public.invoices set bill_to_name = trim(p_bill_to_name), bill_to_address = nullif(trim(p_bill_to_address), ''),
    bill_to_gstin = nullif(upper(trim(p_bill_to_gstin)), ''), ship_to_address = nullif(trim(p_ship_to), ''),
    pos_state_code = p_pos_state, note = nullif(trim(p_note), ''), updated_at = now()
  where id = inv.id;
  perform public.os_invoice_recalc(inv.id);
end;
$$;

create or replace function public.os_invoice_issue(p_invoice uuid)
returns text language plpgsql security definer set search_path = public as $$
declare
  inv public.invoices;
  o public.orders;
  v_no text;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can issue invoices' using errcode = '42501'; end if;
  select * into inv from public.invoices where id = p_invoice for update;
  if inv.id is null then raise exception 'Invoice not found'; end if;
  if inv.status <> 'draft' then raise exception 'This invoice is not a draft'; end if;
  perform public.os_invoice_recalc(inv.id);              -- storage and payments as of today
  select * into inv from public.invoices where id = p_invoice;
  if inv.total <= 0 then raise exception 'Nothing to invoice'; end if;
  v_no := public.next_document_number('tax_invoice', null, public.os_today());
  update public.invoices set status = 'issued', number = v_no, invoice_date = public.os_today(), issued_by = auth.uid(),
    issued_at = now(), updated_at = now() where id = inv.id;
  select * into o from public.orders where id = inv.order_id;
  perform public.os_order_event(o.id, 'invoice', 'Tax invoice ' || v_no || ' issued, ₹' || to_char(inv.total, 'FM99,99,99,990'));
  if (public.os_dispatch_gate(o.id)->>'ok')::boolean then
    perform public.os_notify('dispatch.ready_to_ship', coalesce(o.number, 'Order') || ' can leave',
      'Invoice issued and cleared. Book the vehicle.', '/dispatch/' || o.id, null, 'order', o.id);
  end if;
  return v_no;
end;
$$;

create or replace function public.os_invoice_refs(p_invoice uuid, p_eway text, p_irn text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can change invoices' using errcode = '42501'; end if;
  update public.invoices set eway_bill = nullif(trim(p_eway), ''), irn = nullif(trim(p_irn), ''), updated_at = now()
  where id = p_invoice and status = 'issued';
  if not found then raise exception 'Only an issued invoice takes an e-way bill or IRN'; end if;
end;
$$;

create or replace function public.os_invoice_cancel(p_invoice uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare inv public.invoices;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can cancel invoices' using errcode = '42501'; end if;
  if nullif(trim(p_reason), '') is null then raise exception 'Say why the invoice is cancelled'; end if;
  select * into inv from public.invoices where id = p_invoice for update;
  if inv.id is null then raise exception 'Invoice not found'; end if;
  if inv.status = 'cancelled' then return; end if;
  if exists (select 1 from public.orders where id = inv.order_id and status in ('dispatched', 'delivered')) then
    raise exception 'The goods have left: fix it with a credit note instead';
  end if;
  if inv.status = 'draft' then delete from public.invoices where id = inv.id; return; end if;
  update public.invoices set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(), cancel_reason = trim(p_reason),
    updated_at = now() where id = inv.id;
  perform public.os_order_event(inv.order_id, 'invoice', 'Tax invoice ' || inv.number || ' cancelled: ' || trim(p_reason));
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Storage waiver and the GM's release
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_storage_waive(p_order uuid, p_pct numeric, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  v_head boolean := coalesce(public.os_my_role_code() in ('sales_head'), false);
begin
  if not (public.os_is_top_exec() or v_head) then
    raise exception 'Only the Sales Head or the GM can waive storage charges' using errcode = '42501';
  end if;
  if p_pct is null or p_pct < 0 or p_pct > 100 then raise exception 'Waiver must be 0 to 100 percent'; end if;
  if p_pct > 50 and not public.os_is_top_exec() then raise exception 'Over 50 percent needs the GM'; end if;
  if nullif(trim(p_note), '') is null then raise exception 'Say why'; end if;
  select * into o from public.orders where id = p_order for update;
  if o.id is null then raise exception 'Order not found'; end if;
  if exists (select 1 from public.invoices where order_id = o.id and status = 'issued') then
    raise exception 'The invoice is already issued';
  end if;
  update public.orders set storage_waiver_pct = p_pct, storage_waiver_note = trim(p_note), storage_waiver_by = auth.uid(), updated_at = now()
  where id = o.id;
  perform public.os_order_event(o.id, 'storage_waiver', p_pct || '% of storage charges waived: ' || trim(p_note));
  perform public.os_invoice_recalc(i.id) from public.invoices i where i.order_id = o.id and i.status = 'draft';
end;
$$;

create or replace function public.os_dispatch_release(p_order uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD can let an unpaid order leave' using errcode = '42501'; end if;
  if nullif(trim(p_note), '') is null then raise exception 'Say why it may leave before payment'; end if;
  update public.orders set dispatch_release_by = auth.uid(), dispatch_release_at = now(), dispatch_release_note = trim(p_note), updated_at = now()
  where id = p_order and status in ('ready', 'dispatched');
  if not found then raise exception 'Only a ready order can be released'; end if;
  perform public.os_order_event(p_order, 'dispatch_release', 'Allowed to leave before full payment: ' || trim(p_note));
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Shipments, loading scan, delivery
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_shipment_book(p_order uuid, p_mode text, p_carrier text, p_ref text, p_vehicle text,
  p_driver text, p_driver_phone text, p_freight numeric, p_insured boolean)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  v_gate jsonb;
  v_id uuid;
begin
  if not public.os_dispatch_staff() then raise exception 'Only dispatch can book vehicles' using errcode = '42501'; end if;
  select * into o from public.orders where id = p_order for update;
  if o.id is null then raise exception 'Order not found'; end if;
  v_gate := public.os_dispatch_gate(o.id);
  if not (v_gate->>'ok')::boolean then
    raise exception 'Cannot leave yet: %', (select string_agg(x, ', ') from jsonb_array_elements_text(v_gate->'reasons') x);
  end if;
  if not exists (select 1 from public.order_boxes where order_id = o.id and shipment_id is null and status = 'packed') then
    raise exception 'Every box is already on a shipment';
  end if;
  if p_mode not in ('porter', 'shiprocket', 'transporter', 'own_pickup', 'customer_pickup') then raise exception 'Pick how it goes'; end if;
  if p_mode = 'transporter' and nullif(trim(p_carrier), '') is null then raise exception 'Name the transporter'; end if;
  insert into public.shipments (order_id, mode, carrier, ref, vehicle, driver_name, driver_phone, freight, insured, booked_by)
  values (o.id, p_mode, nullif(trim(p_carrier), ''), nullif(trim(p_ref), ''), nullif(upper(trim(p_vehicle)), ''),
          nullif(trim(p_driver), ''), nullif(trim(p_driver_phone), ''), p_freight, coalesce(p_insured, false), auth.uid())
  returning id into v_id;
  update public.order_boxes set shipment_id = v_id where order_id = o.id and shipment_id is null and status = 'packed';
  perform public.os_order_event(o.id, 'shipment', 'Vehicle booked: ' || replace(p_mode, '_', ' ')
    || coalesce(' · ' || nullif(trim(p_carrier), ''), '') || coalesce(' · ' || nullif(upper(trim(p_vehicle)), ''), ''));
  return v_id;
end;
$$;

-- Scan a box code onto the vehicle. Returns how many of the shipment's boxes are loaded.
create or replace function public.os_box_scan(p_shipment uuid, p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  s public.shipments;
  bx public.order_boxes;
begin
  if not public.os_dispatch_staff() then raise exception 'Only dispatch can load' using errcode = '42501'; end if;
  select * into s from public.shipments where id = p_shipment for update;
  if s.id is null then raise exception 'Shipment not found'; end if;
  if s.status <> 'booked' then raise exception 'This vehicle has already left'; end if;
  select * into bx from public.order_boxes where code = upper(trim(p_code));
  if bx.id is null then raise exception 'No box with code %', upper(trim(p_code)); end if;
  if bx.shipment_id is distinct from s.id then raise exception 'Box % is not for this vehicle', bx.code; end if;
  if bx.status = 'packed' then
    update public.order_boxes set status = 'loaded', loaded_by = auth.uid(), loaded_at = now() where id = bx.id;
  end if;
  return (select jsonb_build_object('box', bx.seq, 'label', bx.label, 'loaded', count(*) filter (where status <> 'packed'), 'total', count(*))
          from public.order_boxes where shipment_id = s.id);
end;
$$;

create or replace function public.os_shipment_loaded(p_shipment uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  s public.shipments;
  o public.orders;
  v_left int;
begin
  if not public.os_dispatch_staff() then raise exception 'Only dispatch can load' using errcode = '42501'; end if;
  select * into s from public.shipments where id = p_shipment for update;
  if s.id is null or s.status <> 'booked' then raise exception 'This vehicle is not waiting to load'; end if;
  select count(*) into v_left from public.order_boxes where shipment_id = s.id and status = 'packed';
  if v_left > 0 then raise exception '% box(es) not scanned yet', v_left; end if;
  update public.shipments set status = 'loaded', loaded_at = now() where id = s.id;
  select * into o from public.orders where id = s.order_id for update;
  if not exists (select 1 from public.order_boxes where order_id = o.id and status = 'packed') and o.status = 'ready' then
    update public.orders set status = 'dispatched', dispatched_at = now(), updated_at = now() where id = o.id;
    perform public.os_order_event(o.id, 'dispatched', 'Left the factory' || coalesce(' on ' || s.vehicle, ''));
    perform public.os_notify('order.dispatched', coalesce(o.number, 'Order') || ' has left the factory',
      coalesce(replace(s.mode, '_', ' '), '') || coalesce(' · ' || s.vehicle, '') || coalesce(' · driver ' || s.driver_name, ''),
      '/orders/' || o.id, o.salesperson_id, 'order', o.id);
  else
    perform public.os_order_event(o.id, 'shipment', 'Part of the order loaded' || coalesce(' on ' || s.vehicle, ''));
  end if;
end;
$$;

-- Delivery proof: who received it, a note; photos and the signature are files on the shipment.
create or replace function public.os_shipment_delivered(p_shipment uuid, p_received_by text, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare
  s public.shipments;
  o public.orders;
begin
  if not public.os_dispatch_staff() then raise exception 'Only dispatch can record delivery' using errcode = '42501'; end if;
  if nullif(trim(p_received_by), '') is null then raise exception 'Who received it?'; end if;
  select * into s from public.shipments where id = p_shipment for update;
  if s.id is null or s.status <> 'loaded' then raise exception 'This vehicle has not left yet'; end if;
  update public.shipments set status = 'delivered', delivered_at = now(), received_by_name = trim(p_received_by),
    delivery_note = nullif(trim(p_note), ''), delivered_recorded_by = auth.uid() where id = s.id;
  update public.order_boxes set status = 'delivered', delivered_at = now() where shipment_id = s.id;
  select * into o from public.orders where id = s.order_id for update;
  if o.status = 'dispatched' and not exists (select 1 from public.order_boxes where order_id = o.id and status <> 'delivered') then
    update public.orders set status = 'delivered', delivered_at = now(), updated_at = now() where id = o.id;
    perform public.os_order_event(o.id, 'delivered', 'Delivered, received by ' || trim(p_received_by));
    perform public.os_notify('order.delivered', coalesce(o.number, 'Order') || ' delivered',
      'Received by ' || trim(p_received_by) || '.', '/orders/' || o.id, o.salesperson_id, 'order', o.id);
  else
    perform public.os_order_event(o.id, 'shipment', 'Part delivered, received by ' || trim(p_received_by));
  end if;
end;
$$;

create or replace function public.os_shipment_cancel(p_shipment uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_dispatch_staff() then raise exception 'Only dispatch can cancel bookings' using errcode = '42501'; end if;
  update public.order_boxes set shipment_id = null, status = 'packed', loaded_at = null, loaded_by = null
  where shipment_id = p_shipment and exists (select 1 from public.shipments s where s.id = p_shipment and s.status = 'booked');
  update public.shipments set status = 'cancelled' where id = p_shipment and status = 'booked';
  if not found then raise exception 'Only a booking that has not left can be cancelled'; end if;
end;
$$;

-- Daily: flag ready orders that have waited past the storage limit (once).
create or replace function public.os_dispatch_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  o record;
  n int := 0;
begin
  for o in select * from public.orders where status = 'ready' and storage_flagged_at is null
             and ready_at < now() - make_interval(days => public.os_setting_num('storage.flag_days', 60)::int) loop
    update public.orders set storage_flagged_at = now() where id = o.id;
    perform public.os_notify('order.storage_flag', coalesce(o.number, 'Order') || ' still at the factory',
      'Ready ' || public.os_setting_num('storage.flag_days', 60)::int || '+ days ago and not collected. Decide: wait, resell or cancel.',
      '/orders/' || o.id, null, 'order', o.id);
    n := n + 1;
  end loop;
  return jsonb_build_object('storage_flagged', n);
end;
$$;
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Lists the app reads
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace view public.dispatch_order_list as
select o.id as order_id, o.number, o.status, o.segment_code, o.salesperson_id, sp.full_name as salesperson_name,
       c.name as contact_name, o.site_address, o.site_city, o.site_pincode, o.site_contact_name,
       case when public.os_phone_visible(o.salesperson_id) or public.os_dispatch_staff() then o.site_contact_phone
            else public.os_mask_phone(o.site_contact_phone) end as site_contact_phone,
       o.installation_needed, o.promised_date, o.forecast_date, o.ready_at, o.balance_requested_at, o.dispatched_at, o.delivered_at,
       o.dispatch_release_at, o.dispatch_release_note, o.storage_waiver_pct, o.storage_waiver_note,
       (select count(*) from public.order_boxes b where b.order_id = o.id) as boxes,
       (select count(*) from public.order_boxes b where b.order_id = o.id and b.status <> 'packed') as boxes_out,
       (select count(*) from public.job_cards j where j.order_id = o.id and j.status not in ('done', 'cancelled')) as open_cards,
       (select i.number from public.invoices i where i.order_id = o.id and i.status = 'issued' limit 1) as invoice_number,
       (select i.id from public.invoices i where i.order_id = o.id and i.status <> 'cancelled' limit 1) as invoice_id,
       (select i.status from public.invoices i where i.order_id = o.id and i.status <> 'cancelled' limit 1) as invoice_status,
       public.os_dispatch_gate(o.id) as gate,
       case when public.os_order_money_viewer(o.id) then public.os_order_due(o.id) end as due,
       public.os_dispatch_staff() as can_dispatch,
       public.os_accounts_staff() as can_invoice,
       public.os_is_top_exec() as can_release,
       (public.os_is_top_exec() or coalesce(public.os_my_role_code() = 'sales_head', false)) as can_waive
from public.orders o
left join public.contacts c on c.id = o.contact_id
left join public.profiles sp on sp.id = o.salesperson_id
where o.status in ('in_production', 'ready', 'dispatched', 'delivered')
  and (public.os_dispatch_viewer() or public.os_order_money_viewer(o.id));

create or replace view public.order_box_list as
select b.id, b.order_id, o.number as order_number, c.name as contact_name, o.site_city, b.order_line_id, b.seq,
       (select count(*) from public.order_boxes x where x.order_id = b.order_id) as of_total,
       b.code, b.label, b.l_cm, b.w_cm, b.h_cm, b.kg, b.status, b.shipment_id, b.packed_at, pb.full_name as packed_by_name,
       b.loaded_at, b.delivered_at
from public.order_boxes b
join public.orders o on o.id = b.order_id
left join public.contacts c on c.id = o.contact_id
left join public.profiles pb on pb.id = b.packed_by
where public.os_dispatch_viewer() or public.os_order_money_viewer(o.id);

create or replace view public.packing_spec_list as
select p.id as product_id, p.name as product_name, p.dims, ps.boxes, ps.note, ps.updated_at, ub.full_name as updated_by_name
from public.packing_specs ps
join public.products p on p.id = ps.product_id
left join public.profiles ub on ub.id = ps.updated_by
where public.os_dispatch_viewer() or public.os_floor_runner();

create or replace view public.invoice_list as
select i.id, i.number, i.kind, i.status, i.order_id, o.number as order_number, o.salesperson_id, sp.full_name as salesperson_name,
       i.invoice_date, i.bill_to_name, i.bill_to_address, i.bill_to_gstin, i.ship_to_address, i.pos_state_code, i.inter_state,
       i.taxable, i.cgst, i.sgst, i.igst, i.round_off, i.total, i.advance_adjusted, i.balance_payable, i.storage_days,
       i.eway_bill, i.irn, i.note, i.issued_at, ib.full_name as issued_by_name, i.cancelled_at, i.cancel_reason, i.created_at,
       (select coalesce(jsonb_agg(jsonb_build_object('voucher', p.voucher_number, 'amount', p.amount, 'on', p.received_on, 'mode', p.mode)
               order by p.received_on), '[]') from public.order_payments p where p.order_id = o.id and p.status = 'verified') as payments,
       b.code as brand_code,
       public.os_accounts_staff() as can_edit
from public.invoices i
join public.orders o on o.id = i.order_id
left join public.brands b on b.id = o.brand_id
left join public.profiles sp on sp.id = o.salesperson_id
left join public.profiles ib on ib.id = i.issued_by
where public.os_is_top_exec() or coalesce(public.os_has_permission('accounts', 'view'), false)
   or public.os_order_sales_side(o.salesperson_id, o.brand_id) or public.os_can_see_owned('sales.orders', o.salesperson_id, o.brand_id);

create or replace view public.invoice_line_list as
select l.id, l.invoice_id, l.sort, l.description, l.hsn, l.qty, l.unit, l.rate, l.taxable, l.gst_rate, l.cgst, l.sgst, l.igst, l.total
from public.invoice_lines l
where exists (select 1 from public.invoice_list v where v.id = l.invoice_id);

create or replace view public.shipment_list as
select s.id, s.order_id, o.number as order_number, c.name as contact_name, o.site_city, o.site_address, s.mode, s.carrier, s.ref,
       s.vehicle, s.driver_name, s.driver_phone,
       case when public.os_order_money_viewer(o.id) or public.os_dispatch_staff() then s.freight end as freight,
       s.insured, s.status, s.booked_at, bb.full_name as booked_by_name, s.loaded_at, s.delivered_at, s.received_by_name, s.delivery_note,
       (select count(*) from public.order_boxes b where b.shipment_id = s.id) as boxes,
       (select count(*) from public.order_boxes b where b.shipment_id = s.id and b.status <> 'packed') as boxes_loaded
from public.shipments s
join public.orders o on o.id = s.order_id
left join public.contacts c on c.id = o.contact_id
left join public.profiles bb on bb.id = s.booked_by
where public.os_dispatch_viewer() or public.os_order_money_viewer(o.id);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 10. Grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
revoke all on function
  public.os_order_set_ready(uuid, text), public.os_job_cards_ready_check(), public.os_invoice_recalc(uuid), public.os_dispatch_sweep(),
  public.os_box_code()
from public, anon, authenticated;
grant execute on function public.os_dispatch_sweep() to service_role;

revoke all on function
  public.os_dispatch_staff(), public.os_dispatch_viewer(), public.os_accounts_staff(), public.os_order_money_viewer(uuid),
  public.os_order_pretax(uuid), public.os_order_storage(uuid), public.os_order_due(uuid), public.os_dispatch_gate(uuid),
  public.os_order_mark_ready(uuid, text), public.os_packing_spec_save(uuid, jsonb, text), public.os_order_pack(uuid),
  public.os_box_save(uuid, uuid, text, numeric, numeric, numeric, numeric, boolean),
  public.os_invoice_draft(uuid), public.os_invoice_save(uuid, text, text, text, text, text, text), public.os_invoice_issue(uuid),
  public.os_invoice_refs(uuid, text, text), public.os_invoice_cancel(uuid, text), public.os_storage_waive(uuid, numeric, text),
  public.os_dispatch_release(uuid, text),
  public.os_shipment_book(uuid, text, text, text, text, text, text, numeric, boolean), public.os_box_scan(uuid, text),
  public.os_shipment_loaded(uuid), public.os_shipment_delivered(uuid, text, text), public.os_shipment_cancel(uuid)
from public, anon;
grant execute on function
  public.os_dispatch_staff(), public.os_dispatch_viewer(), public.os_accounts_staff(), public.os_order_money_viewer(uuid),
  public.os_order_pretax(uuid), public.os_order_storage(uuid), public.os_order_due(uuid), public.os_dispatch_gate(uuid),
  public.os_pin_state(text),
  public.os_order_mark_ready(uuid, text), public.os_packing_spec_save(uuid, jsonb, text), public.os_order_pack(uuid),
  public.os_box_save(uuid, uuid, text, numeric, numeric, numeric, numeric, boolean),
  public.os_invoice_draft(uuid), public.os_invoice_save(uuid, text, text, text, text, text, text), public.os_invoice_issue(uuid),
  public.os_invoice_refs(uuid, text, text), public.os_invoice_cancel(uuid, text), public.os_storage_waive(uuid, numeric, text),
  public.os_dispatch_release(uuid, text),
  public.os_shipment_book(uuid, text, text, text, text, text, text, numeric, boolean), public.os_box_scan(uuid, text),
  public.os_shipment_loaded(uuid), public.os_shipment_delivered(uuid, text, text), public.os_shipment_cancel(uuid)
to authenticated;

revoke all on public.dispatch_order_list, public.order_box_list, public.packing_spec_list, public.invoice_list, public.invoice_line_list,
  public.shipment_list from public, anon;
grant select on public.dispatch_order_list, public.order_box_list, public.packing_spec_list, public.invoice_list, public.invoice_line_list,
  public.shipment_list to authenticated;
