-- Phase 6b: export orders. An order can be marked as an export: foreign buyer, currency and exchange rate, delivery terms
-- (Incoterm), ports, LUT or IGST paid. From it come a proforma invoice in the buyer's currency (to collect the advance),
-- the commercial (export) invoice in the same GST invoice series, and a packing list with net and gross weights and volume
-- (CBM) from the packed boxes. Shipping bill, bill of lading and container numbers are recorded; Accounts is reminded when
-- an export under LUT has no shipping bill after 60 days and when payment is still pending after 270 days.
-- Additive only: new tables, nullable columns on ERP tables, and redefined ERP functions. SalaryBox tables are not touched.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, alerts, timeline kinds
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('export.profile', '{"iec": "", "lut_arn": "", "lut_valid_till": "", "ad_code": "", "swift": "", "port_of_loading": "Nhava Sheva (JNPT), India"}',
   'Export details printed on export documents: Import Export Code (IEC), LUT reference and validity, AD code, SWIFT code, usual port'),
  ('export.currencies', '["USD", "EUR", "GBP", "AED", "AUD", "SGD"]', 'Currencies an export order can be priced in'),
  ('export.shipping_bill_days', '60', 'Days after an export invoice under LUT before Accounts is reminded about a missing shipping bill'),
  ('export.payment_days', '270', 'Days after an export invoice before Accounts is reminded that the payment is not fully received')
on conflict (key) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('export.proforma', 'sales.orders', 'Export proforma issued', 'A proforma invoice was issued for an export order', false, 200),
  ('export.shipping_bill_missing', 'accounts', 'Shipping bill missing', 'An export invoice has no shipping bill recorded yet', false, 201),
  ('export.payment_due', 'accounts', 'Export payment pending', 'An export invoice is not fully paid long after it was issued', true, 202)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('export.proforma', 'owner', null, '{in_app}'),
  ('export.shipping_bill_missing', 'role', 'accountant', '{in_app,push}'),
  ('export.shipping_bill_missing', 'role', 'logistics_manager', '{in_app}'),
  ('export.payment_due', 'role', 'accountant', '{in_app,push}'),
  ('export.payment_due', 'owner', null, '{in_app}')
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
   'packed', 'invoice', 'storage_waiver', 'dispatch_release', 'shipment', 'dispatched', 'delivered',
   'install', 'installed', 'customer_link', 'customer_report',
   'credit_note', 'refund', 'service', 'export'));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables and columns
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.export_details (
  order_id uuid primary key references public.orders(id) on delete cascade,
  buyer_name text not null,
  buyer_address text,
  buyer_country text not null,
  buyer_tax_id text,                                   -- VAT / EIN / TRN of the buyer, if any
  buyer_ref text,                                      -- buyer's purchase order number
  consignee text,                                      -- if different from the buyer
  notify_party text,
  currency text not null default 'USD' check (currency ~ '^[A-Z]{3}$'),
  fx_rate numeric(12,4) check (fx_rate is null or fx_rate > 0),   -- ₹ for one unit of the currency
  incoterm text not null default 'FOB' check (incoterm in ('EXW', 'FCA', 'FOB', 'CFR', 'CIF', 'CPT', 'CIP', 'DAP', 'DDP')),
  mode text not null default 'sea' check (mode in ('sea', 'air', 'courier', 'road')),
  port_of_loading text,
  port_of_discharge text,
  final_destination text,
  lut boolean not null default true,                   -- true: export under LUT without IGST; false: IGST paid (refund later)
  freight numeric(14,2) not null default 0 check (freight >= 0),     -- in the currency, for CFR/CIF/CPT/CIP/DAP/DDP
  insurance numeric(14,2) not null default 0 check (insurance >= 0),
  payment_terms text,
  marks text,                                          -- marks and numbers printed on boxes and the packing list
  -- documents
  proforma_number text unique,
  proforma_date date,
  proforma_revision int not null default 0,
  proforma_total numeric(14,2),
  -- shipping
  container_no text,
  seal_no text,
  vessel text,
  shipping_bill_no text,
  shipping_bill_date date,
  shipping_bill_port text,
  bl_no text,                                          -- bill of lading or airway bill
  bl_date date,
  shipped_on date,
  sb_alerted_at timestamptz,
  payment_alerted_at timestamptz,
  updated_by uuid references public.profiles(id) on delete set null,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Price of each order line in the buyer's currency (defaults from the order price before GST at the exchange rate).
create table if not exists public.export_lines (
  order_line_id uuid primary key references public.order_lines(id) on delete cascade,
  order_id uuid not null references public.orders(id) on delete cascade,
  description text,                                    -- export description, if different from the order line
  unit_price numeric(14,2) not null check (unit_price >= 0),
  updated_at timestamptz not null default now()
);
create index if not exists export_lines_order on public.export_lines (order_id);

alter table public.invoices drop constraint if exists invoices_kind_check;
alter table public.invoices add constraint invoices_kind_check check (kind in ('tax_invoice', 'export_invoice'));
alter table public.invoices add column if not exists currency text;
alter table public.invoices add column if not exists fx_rate numeric(12,4);
alter table public.invoices add column if not exists foreign_total numeric(14,2);
alter table public.invoices add column if not exists lut boolean;
alter table public.order_boxes add column if not exists net_kg numeric(8,2) check (net_kg is null or net_kg >= 0);

alter table public.export_details enable row level security;
alter table public.export_lines enable row level security;
revoke all on public.export_details, public.export_lines from anon, authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Who may act
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Commercial export details (buyer, currency, prices): the order's sales side, Operations, Accounts, the top executives.
create or replace function public.os_export_editor(p_order uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and exists (select 1 from public.orders o where o.id = p_order and (
    public.os_is_top_exec() or public.os_is_ops_manager() or public.os_accounts_staff()
    or public.os_order_sales_side(o.salesperson_id, o.brand_id)));
$$;
-- Shipping references: also Dispatch.
create or replace function public.os_export_shipper(p_order uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.os_export_editor(p_order) or public.os_dispatch_staff();
$$;

create or replace function public.os_export_locked(p_order uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.invoices where order_id = p_order and kind = 'export_invoice' and status = 'issued');
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Export details, prices, proforma
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- p: {buyer_name, buyer_address, buyer_country, buyer_tax_id, buyer_ref, consignee, notify_party, currency, fx_rate, incoterm,
--     mode, port_of_loading, port_of_discharge, final_destination, lut, freight, insurance, payment_terms, marks}
create or replace function public.os_export_save(p_order uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  v_new boolean;
  v_cur text := upper(coalesce(nullif(trim(p->>'currency'), ''), 'USD'));
  v_inco text := upper(coalesce(nullif(trim(p->>'incoterm'), ''), 'FOB'));
  v_profile jsonb := coalesce((select value from public.os_settings where key = 'export.profile'), '{}');
begin
  if not public.os_export_editor(p_order) then raise exception 'You cannot change this order''s export details' using errcode = '42501'; end if;
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'Order not found'; end if;
  if o.status = 'cancelled' then raise exception 'This order is cancelled'; end if;
  if public.os_export_locked(o.id) then raise exception 'The export invoice is issued: only shipping details can change now'; end if;
  if nullif(trim(p->>'buyer_name'), '') is null then raise exception 'Who is the buyer?'; end if;
  if nullif(trim(p->>'buyer_country'), '') is null then raise exception 'Which country does it go to?'; end if;
  if not (to_jsonb(v_cur) <@ coalesce((select value from public.os_settings where key = 'export.currencies'), '["USD"]')) then
    raise exception 'Pick a currency from the list';
  end if;
  if v_inco not in ('EXW', 'FCA', 'FOB', 'CFR', 'CIF', 'CPT', 'CIP', 'DAP', 'DDP') then raise exception 'Pick the delivery terms'; end if;
  if coalesce((p->>'fx_rate')::numeric, 1) <= 0 then raise exception 'The exchange rate must be more than zero'; end if;
  if v_inco in ('EXW', 'FCA', 'FOB') and (coalesce((p->>'freight')::numeric, 0) > 0 or coalesce((p->>'insurance')::numeric, 0) > 0) then
    raise exception 'Freight and insurance are charged only when we pay for shipping (CFR, CIF, CPT, CIP, DAP, DDP)';
  end if;
  v_new := not exists (select 1 from public.export_details where order_id = o.id);
  insert into public.export_details as d (order_id, buyer_name, buyer_address, buyer_country, buyer_tax_id, buyer_ref, consignee,
    notify_party, currency, fx_rate, incoterm, mode, port_of_loading, port_of_discharge, final_destination, lut, freight, insurance,
    payment_terms, marks, created_by, updated_by)
  values (o.id, trim(p->>'buyer_name'), nullif(trim(p->>'buyer_address'), ''), trim(p->>'buyer_country'),
    nullif(trim(p->>'buyer_tax_id'), ''), nullif(trim(p->>'buyer_ref'), ''), nullif(trim(p->>'consignee'), ''),
    nullif(trim(p->>'notify_party'), ''), v_cur, nullif(p->>'fx_rate', '')::numeric, v_inco,
    coalesce(nullif(p->>'mode', ''), 'sea'),
    coalesce(nullif(trim(p->>'port_of_loading'), ''), nullif(v_profile->>'port_of_loading', '')),
    nullif(trim(p->>'port_of_discharge'), ''), nullif(trim(p->>'final_destination'), ''),
    coalesce((p->>'lut')::boolean, true), coalesce((p->>'freight')::numeric, 0), coalesce((p->>'insurance')::numeric, 0),
    nullif(trim(p->>'payment_terms'), ''), nullif(trim(p->>'marks'), ''), auth.uid(), auth.uid())
  on conflict (order_id) do update set buyer_name = excluded.buyer_name, buyer_address = excluded.buyer_address,
    buyer_country = excluded.buyer_country, buyer_tax_id = excluded.buyer_tax_id, buyer_ref = excluded.buyer_ref,
    consignee = excluded.consignee, notify_party = excluded.notify_party, currency = excluded.currency, fx_rate = excluded.fx_rate,
    incoterm = excluded.incoterm, mode = excluded.mode, port_of_loading = excluded.port_of_loading,
    port_of_discharge = excluded.port_of_discharge, final_destination = excluded.final_destination, lut = excluded.lut,
    freight = excluded.freight, insurance = excluded.insurance, payment_terms = excluded.payment_terms, marks = excluded.marks,
    updated_by = auth.uid(), updated_at = now();
  -- First save (or new lines): price each line from the order at the exchange rate, before GST.
  insert into public.export_lines (order_line_id, order_id, unit_price)
  select l.id, o.id,
         case when coalesce(nullif(p->>'fx_rate', '')::numeric, 0) > 0 then
           round(case when o.price_includes_gst then l.amount / (1 + l.gst_rate / 100) else l.amount end
                 / nullif(l.qty, 0) / (p->>'fx_rate')::numeric, 2) else 0 end
  from public.order_lines l
  where l.order_id = o.id and l.line_kind = 'product' and coalesce(l.amount, 0) <> 0
  on conflict (order_line_id) do nothing;
  if v_new then
    update public.orders set segment_code = 'export', updated_at = now()
    where id = o.id and exists (select 1 from public.sales_segments where code = 'export');
    perform public.os_order_event(o.id, 'export', 'Marked as an export order to ' || trim(p->>'buyer_country') || ' (' || v_cur || ')');
  end if;
  -- A draft export invoice follows the new figures.
  perform public.os_invoice_recalc(i.id) from public.invoices i where i.order_id = o.id and i.status = 'draft';
end;
$$;

-- p: [{order_line_id, unit_price, description}]
create or replace function public.os_export_prices(p_order uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare e jsonb;
begin
  if not public.os_export_editor(p_order) then raise exception 'You cannot change this order''s export prices' using errcode = '42501'; end if;
  if not exists (select 1 from public.export_details where order_id = p_order) then raise exception 'Save the export details first'; end if;
  if public.os_export_locked(p_order) then raise exception 'The export invoice is issued: prices cannot change'; end if;
  for e in select * from jsonb_array_elements(coalesce(p, '[]')) loop
    if coalesce((e->>'unit_price')::numeric, -1) < 0 then raise exception 'Prices cannot be negative'; end if;
    update public.export_lines set unit_price = round((e->>'unit_price')::numeric, 2),
      description = nullif(trim(e->>'description'), ''), updated_at = now()
    where order_line_id = (e->>'order_line_id')::uuid and order_id = p_order;
  end loop;
  perform public.os_invoice_recalc(i.id) from public.invoices i where i.order_id = p_order and i.status = 'draft';
end;
$$;

-- Issue (or re-issue after changes) the proforma invoice. The number stays the same on revisions.
create or replace function public.os_export_proforma(p_order uuid)
returns text language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  d public.export_details;
  v_total numeric;
  v_no text;
begin
  if not public.os_export_editor(p_order) then raise exception 'You cannot issue this proforma' using errcode = '42501'; end if;
  select * into o from public.orders where id = p_order;
  select * into d from public.export_details where order_id = p_order for update;
  if d.order_id is null then raise exception 'Save the export details first'; end if;
  if public.os_export_locked(o.id) then raise exception 'The export invoice is already issued'; end if;
  if exists (select 1 from public.export_lines where order_id = o.id and unit_price <= 0) then
    raise exception 'Every item needs a price in %', d.currency;
  end if;
  select coalesce(sum(round(l.qty * e.unit_price, 2)), 0) + d.freight + d.insurance into v_total
  from public.export_lines e join public.order_lines l on l.id = e.order_line_id where e.order_id = o.id;
  if v_total <= 0 then raise exception 'Nothing to put on the proforma'; end if;
  v_no := d.proforma_number;
  if v_no is null then
    v_no := public.next_document_number('proforma', (select code from public.brands where id = o.brand_id), public.os_today());
  end if;
  update public.export_details set proforma_number = v_no, proforma_date = public.os_today(),
    proforma_revision = case when d.proforma_number is null then 0 else d.proforma_revision + 1 end,
    proforma_total = v_total, updated_at = now(), updated_by = auth.uid()
  where order_id = o.id;
  perform public.os_order_event(o.id, 'export', 'Proforma ' || v_no || case when d.proforma_number is null then ' issued' else ' revised' end
    || ', ' || d.currency || ' ' || to_char(v_total, 'FM999,999,990.00'));
  if o.salesperson_id is distinct from auth.uid() then
    perform public.os_notify('export.proforma', 'Proforma ' || v_no || ' for ' || coalesce(o.number, 'an export order'),
      d.buyer_name || ', ' || d.currency || ' ' || to_char(v_total, 'FM999,999,990.00'), '/orders/' || o.id || '/export',
      o.salesperson_id, 'order', o.id);
  end if;
  return v_no;
end;
$$;

-- p: {container_no, seal_no, vessel, shipping_bill_no, shipping_bill_date, shipping_bill_port, bl_no, bl_date, shipped_on}
create or replace function public.os_export_shipping(p_order uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare d public.export_details;
begin
  if not public.os_export_shipper(p_order) then raise exception 'You cannot change the shipping details' using errcode = '42501'; end if;
  select * into d from public.export_details where order_id = p_order for update;
  if d.order_id is null then raise exception 'This is not an export order'; end if;
  if nullif(trim(p->>'shipping_bill_no'), '') is not null and nullif(p->>'shipping_bill_date', '') is null then
    raise exception 'Add the shipping bill date';
  end if;
  update public.export_details set container_no = nullif(trim(p->>'container_no'), ''), seal_no = nullif(trim(p->>'seal_no'), ''),
    vessel = nullif(trim(p->>'vessel'), ''), shipping_bill_no = nullif(trim(p->>'shipping_bill_no'), ''),
    shipping_bill_date = nullif(p->>'shipping_bill_date', '')::date, shipping_bill_port = nullif(trim(p->>'shipping_bill_port'), ''),
    bl_no = nullif(trim(p->>'bl_no'), ''), bl_date = nullif(p->>'bl_date', '')::date, shipped_on = nullif(p->>'shipped_on', '')::date,
    updated_at = now(), updated_by = auth.uid()
  where order_id = p_order;
  if d.shipping_bill_no is null and nullif(trim(p->>'shipping_bill_no'), '') is not null then
    perform public.os_order_event(p_order, 'export', 'Shipping bill ' || trim(p->>'shipping_bill_no') || ' recorded');
  end if;
  if d.bl_no is null and nullif(trim(p->>'bl_no'), '') is not null then
    perform public.os_order_event(p_order, 'export', 'Bill of lading ' || trim(p->>'bl_no') || ' recorded');
  end if;
end;
$$;

-- Net weight per box for the packing list. p: [{id, net_kg}]
create or replace function public.os_export_box_weights(p_order uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare e jsonb;
begin
  if not public.os_export_shipper(p_order) then raise exception 'You cannot change box weights' using errcode = '42501'; end if;
  for e in select * from jsonb_array_elements(coalesce(p, '[]')) loop
    if (e->>'net_kg')::numeric < 0 then raise exception 'Weights cannot be negative'; end if;
    update public.order_boxes set net_kg = nullif(e->>'net_kg', '')::numeric
    where id = (e->>'id')::uuid and order_id = p_order;
    if found and (select kg from public.order_boxes where id = (e->>'id')::uuid) < nullif(e->>'net_kg', '')::numeric then
      raise exception 'Net weight cannot be more than the gross weight of the box';
    end if;
  end loop;
end;
$$;

-- Export company settings (Accounts or the top executives).
create or replace function public.os_export_profile_save(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can change export settings' using errcode = '42501'; end if;
  if nullif(trim(p->>'iec'), '') is not null and upper(trim(p->>'iec')) !~ '^[A-Z0-9]{10}$' then
    raise exception 'The Import Export Code (IEC) has 10 letters and digits';
  end if;
  update public.os_settings set value = value || jsonb_strip_nulls(jsonb_build_object(
      'iec', upper(trim(p->>'iec')), 'lut_arn', trim(p->>'lut_arn'), 'lut_valid_till', trim(p->>'lut_valid_till'),
      'ad_code', trim(p->>'ad_code'), 'swift', upper(trim(p->>'swift')), 'port_of_loading', trim(p->>'port_of_loading'))),
    updated_at = now()
  where key = 'export.profile';
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Export invoice: the same invoice list and number series as GST invoices, priced in the buyer's currency
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_export_invoice_recalc(p_invoice uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  inv public.invoices;
  o public.orders;
  d public.export_details;
  v_rate numeric;
  v_def_hsn text := coalesce((select value #>> '{}' from public.os_settings where key = 'invoice.default_hsn'), '9403');
  v_sum numeric;
  v_foreign numeric;
begin
  select * into inv from public.invoices where id = p_invoice for update;
  if inv.status <> 'draft' then return; end if;
  select * into o from public.orders where id = inv.order_id;
  select * into d from public.export_details where order_id = o.id;
  v_rate := coalesce(d.fx_rate, 0);
  delete from public.invoice_lines where invoice_id = inv.id;
  insert into public.invoice_lines (invoice_id, sort, order_line_id, description, hsn, qty, rate, taxable, gst_rate, total)
  select inv.id, l.sort, l.id, coalesce(e.description, nullif(trim(l.description), ''), p.name, 'Item'),
         coalesce(nullif(pc.hsn_code, ''), v_def_hsn), l.qty, round(e.unit_price * v_rate, 2),
         round(l.qty * e.unit_price * v_rate, 2), case when d.lut then 0 else l.gst_rate end, 0
  from public.export_lines e
  join public.order_lines l on l.id = e.order_line_id
  left join public.products p on p.id = l.product_id
  left join public.product_categories pc on pc.id = p.category_id
  where e.order_id = o.id;
  if d.freight > 0 then
    insert into public.invoice_lines (invoice_id, sort, description, hsn, qty, unit, rate, taxable, gst_rate, total)
    values (inv.id, 100001, 'Freight to ' || coalesce(d.port_of_discharge, d.buyer_country), '996521', 1, 'Nos',
            round(d.freight * v_rate, 2), round(d.freight * v_rate, 2), case when d.lut then 0 else 18 end, 0);
  end if;
  if d.insurance > 0 then
    insert into public.invoice_lines (invoice_id, sort, description, hsn, qty, unit, rate, taxable, gst_rate, total)
    values (inv.id, 100002, 'Insurance', '997136', 1, 'Nos',
            round(d.insurance * v_rate, 2), round(d.insurance * v_rate, 2), case when d.lut then 0 else 18 end, 0);
  end if;
  update public.invoice_lines set cgst = 0, sgst = 0, igst = round(taxable * gst_rate / 100, 2) where invoice_id = inv.id;
  update public.invoice_lines set total = taxable + igst where invoice_id = inv.id;
  select coalesce(sum(total), 0) into v_sum from public.invoice_lines where invoice_id = inv.id;
  select coalesce(sum(round(l.qty * e.unit_price, 2)), 0) + d.freight + d.insurance into v_foreign
  from public.export_lines e join public.order_lines l on l.id = e.order_line_id where e.order_id = o.id;
  update public.invoices i set inter_state = true, pos_state_code = '96',
    bill_to_name = d.buyer_name,
    bill_to_address = concat_ws(', ', d.buyer_address, d.buyer_country), bill_to_gstin = null,
    ship_to_address = coalesce(d.final_destination, d.port_of_discharge, d.buyer_country),
    taxable = s.taxable, cgst = 0, sgst = 0, igst = s.igst,
    round_off = round(v_sum) - v_sum, total = round(v_sum),
    advance_adjusted = least(o.paid_verified, round(v_sum)),
    balance_payable = round(v_sum) - least(o.paid_verified, round(v_sum)),
    storage_days = 0, currency = d.currency, fx_rate = d.fx_rate, foreign_total = v_foreign, lut = d.lut, updated_at = now()
  from (select coalesce(sum(taxable), 0) taxable, coalesce(sum(igst), 0) igst from public.invoice_lines where invoice_id = inv.id) s
  where i.id = inv.id;
end;
$$;

-- Redefined from Phase 5a: an export invoice is worked out from the export prices.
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
  if inv.kind = 'export_invoice' then perform public.os_export_invoice_recalc(inv.id); return; end if;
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

-- Redefined from Phase 5a: an export order gets an export invoice.
create or replace function public.os_invoice_draft(p_order uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  c public.contacts;
  d public.export_details;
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
  select * into d from public.export_details where order_id = o.id;
  select id into v_id from public.invoices where order_id = o.id and status = 'draft';
  -- The kind follows the order: a draft made before the order was marked as an export is redone.
  if v_id is not null and (select kind from public.invoices where id = v_id) <> (case when d.order_id is null then 'tax_invoice' else 'export_invoice' end) then
    delete from public.invoices where id = v_id;
    v_id := null;
  end if;
  if v_id is null then
    if d.order_id is not null then
      if coalesce(d.fx_rate, 0) <= 0 then raise exception 'Add the exchange rate on the export details first'; end if;
      insert into public.invoices (order_id, kind, bill_to_name, pos_state_code, inter_state, created_by)
      values (o.id, 'export_invoice', d.buyer_name, '96', true, auth.uid())
      returning id into v_id;
    else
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
  end if;
  perform public.os_invoice_recalc(v_id);
  return v_id;
end;
$$;

-- Redefined from Phase 5a: an export invoice needs the IEC (and the LUT reference when exported under LUT).
create or replace function public.os_invoice_issue(p_invoice uuid)
returns text language plpgsql security definer set search_path = public as $$
declare
  inv public.invoices;
  o public.orders;
  v_no text;
  v_prof jsonb := coalesce((select value from public.os_settings where key = 'export.profile'), '{}');
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can issue invoices' using errcode = '42501'; end if;
  select * into inv from public.invoices where id = p_invoice for update;
  if inv.id is null then raise exception 'Invoice not found'; end if;
  if inv.status <> 'draft' then raise exception 'This invoice is not a draft'; end if;
  perform public.os_invoice_recalc(inv.id);              -- storage and payments as of today
  select * into inv from public.invoices where id = p_invoice;
  if inv.total <= 0 then raise exception 'Nothing to invoice'; end if;
  if inv.kind = 'export_invoice' then
    if nullif(v_prof->>'iec', '') is null then
      raise exception 'Add the company''s Import Export Code (IEC) in Accounts → Exports → Export settings first';
    end if;
    if inv.lut and nullif(v_prof->>'lut_arn', '') is null then
      raise exception 'Add the LUT reference number in Accounts → Exports → Export settings first';
    end if;
  end if;
  v_no := public.next_document_number('tax_invoice', null, public.os_today());
  update public.invoices set status = 'issued', number = v_no, invoice_date = public.os_today(), issued_by = auth.uid(),
    issued_at = now(), updated_at = now() where id = inv.id;
  select * into o from public.orders where id = inv.order_id;
  perform public.os_order_event(o.id, 'invoice',
    case when inv.kind = 'export_invoice' then 'Export invoice ' || v_no || ' issued, ' || inv.currency || ' '
           || to_char(inv.foreign_total, 'FM999,999,990.00') || ' (₹' || to_char(inv.total, 'FM99,99,99,990') || ')'
         else 'Tax invoice ' || v_no || ' issued, ₹' || to_char(inv.total, 'FM99,99,99,990') end);
  if (public.os_dispatch_gate(o.id)->>'ok')::boolean then
    perform public.os_notify('dispatch.ready_to_ship', coalesce(o.number, 'Order') || ' can leave',
      'Invoice issued and cleared. Book the vehicle.', '/dispatch/' || o.id, null, 'order', o.id);
  end if;
  return v_no;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Reading: one export order, the export list, the packing list
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_export_view(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  o public.orders;
  d public.export_details;
  inv public.invoices;
  v_money boolean;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then return null; end if;
  v_money := public.os_order_money_viewer(o.id);
  if not (v_money or public.os_export_shipper(o.id) or public.os_dispatch_viewer()) then
    raise exception 'You cannot see this order' using errcode = '42501';
  end if;
  select * into d from public.export_details where order_id = o.id;
  select * into inv from public.invoices where order_id = o.id and kind = 'export_invoice' and status <> 'cancelled'
    order by created_at desc limit 1;
  return jsonb_build_object(
    'order', jsonb_build_object('id', o.id, 'number', o.number, 'status', o.status, 'segment', o.segment_code,
      'brand_code', (select code from public.brands where id = o.brand_id), 'contact_name', (select name from public.contacts where id = o.contact_id),
      'salesperson_name', (select full_name from public.profiles where id = o.salesperson_id),
      'amount_total', case when v_money then o.amount_total end, 'paid', case when v_money then o.paid_verified end,
      'balance', case when v_money then (public.os_order_due(o.id)->>'balance')::numeric end),
    'details', case when d.order_id is null then null else to_jsonb(d) - 'sb_alerted_at' - 'payment_alerted_at' end,
    'lines', case when v_money then (select coalesce(jsonb_agg(jsonb_build_object('order_line_id', l.id, 'sort', l.sort,
        'name', coalesce(nullif(trim(l.description), ''), p.name, 'Item'), 'description', e.description,
        'hsn', coalesce(nullif(pc.hsn_code, ''), '9403'), 'qty', l.qty, 'unit_price', e.unit_price,
        'amount', round(l.qty * coalesce(e.unit_price, 0), 2),
        'inr_before_gst', round(case when o.price_includes_gst then l.amount / (1 + l.gst_rate / 100) else l.amount end, 2))
        order by l.sort), '[]')
      from public.order_lines l
      left join public.export_lines e on e.order_line_id = l.id
      left join public.products p on p.id = l.product_id
      left join public.product_categories pc on pc.id = p.category_id
      where l.order_id = o.id and l.line_kind = 'product' and coalesce(l.amount, 0) <> 0) else '[]' end,
    'invoice', case when inv.id is null then null else jsonb_build_object('id', inv.id, 'number', inv.number, 'status', inv.status,
      'invoice_date', inv.invoice_date, 'currency', inv.currency, 'fx_rate', inv.fx_rate,
      'foreign_total', case when v_money then inv.foreign_total end, 'total', case when v_money then inv.total end, 'lut', inv.lut) end,
    'boxes', (select count(*) from public.order_boxes where order_id = o.id),
    'profile', (select value from public.os_settings where key = 'export.profile'),
    'currencies', (select value from public.os_settings where key = 'export.currencies'),
    'can', jsonb_build_object('edit', public.os_export_editor(o.id) and not public.os_export_locked(o.id) and o.status <> 'cancelled',
      'ship', public.os_export_shipper(o.id), 'accounts', public.os_accounts_staff(), 'money', v_money,
      'locked', public.os_export_locked(o.id)));
end;
$$;

create or replace function public.os_export_packing(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then return null; end if;
  if not (public.os_order_money_viewer(o.id) or public.os_export_shipper(o.id) or public.os_dispatch_viewer()) then
    raise exception 'You cannot see this order' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'boxes', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'seq', b.seq, 'code', b.code, 'label', b.label,
        'l_cm', b.l_cm, 'w_cm', b.w_cm, 'h_cm', b.h_cm, 'kg', b.kg, 'net_kg', b.net_kg,
        'cbm', round(coalesce(b.l_cm * b.w_cm * b.h_cm, 0) / 1000000.0, 3)) order by b.seq), '[]')
      from public.order_boxes b where b.order_id = o.id),
    'totals', (select jsonb_build_object('boxes', count(*), 'gross_kg', coalesce(sum(kg), 0), 'net_kg', coalesce(sum(net_kg), 0),
        'net_missing', count(*) filter (where net_kg is null), 'size_missing', count(*) filter (where l_cm is null or w_cm is null or h_cm is null),
        'cbm', round(coalesce(sum(l_cm * w_cm * h_cm), 0) / 1000000.0, 3))
      from public.order_boxes where order_id = o.id));
end;
$$;

-- Redefined from Phase 5a: the invoice list also carries the currency of an export invoice (new columns at the end).
create or replace view public.invoice_list as
select i.id, i.number, i.kind, i.status, i.order_id, o.number as order_number, o.salesperson_id, sp.full_name as salesperson_name,
       i.invoice_date, i.bill_to_name, i.bill_to_address, i.bill_to_gstin, i.ship_to_address, i.pos_state_code, i.inter_state,
       i.taxable, i.cgst, i.sgst, i.igst, i.round_off, i.total, i.advance_adjusted, i.balance_payable, i.storage_days,
       i.eway_bill, i.irn, i.note, i.issued_at, ib.full_name as issued_by_name, i.cancelled_at, i.cancel_reason, i.created_at,
       (select coalesce(jsonb_agg(jsonb_build_object('voucher', p.voucher_number, 'amount', p.amount, 'on', p.received_on, 'mode', p.mode)
               order by p.received_on), '[]') from public.order_payments p where p.order_id = o.id and p.status = 'verified') as payments,
       b.code as brand_code,
       public.os_accounts_staff() as can_edit,
       i.currency, i.fx_rate, i.foreign_total, i.lut
from public.invoices i
join public.orders o on o.id = i.order_id
left join public.brands b on b.id = o.brand_id
left join public.profiles sp on sp.id = o.salesperson_id
left join public.profiles ib on ib.id = i.issued_by
where public.os_is_top_exec() or coalesce(public.os_has_permission('accounts', 'view'), false)
   or public.os_order_sales_side(o.salesperson_id, o.brand_id) or public.os_can_see_owned('sales.orders', o.salesperson_id, o.brand_id);

-- Export orders with what is still to do.
create or replace view public.export_list as
select o.id as order_id, o.number as order_number, o.status as order_status, o.brand_id, b.code as brand_code,
       o.salesperson_id, sp.full_name as salesperson_name,
       d.buyer_name, d.buyer_country, d.currency, d.incoterm, d.mode, d.lut, d.port_of_discharge,
       d.proforma_number, d.proforma_date,
       case when public.os_order_money_viewer(o.id) then d.proforma_total end as proforma_total,
       i.id as invoice_id, i.number as invoice_number, i.invoice_date, i.status as invoice_status,
       case when public.os_order_money_viewer(o.id) then i.foreign_total end as invoice_foreign_total,
       case when public.os_order_money_viewer(o.id) then i.total end as invoice_total,
       d.shipping_bill_no, d.shipping_bill_date, d.bl_no, d.bl_date, d.container_no, d.shipped_on,
       case when public.os_order_money_viewer(o.id) then (public.os_order_due(o.id)->>'balance')::numeric end as balance,
       case
         when o.status = 'cancelled' then 'Cancelled'
         when d.proforma_number is null then 'Send the proforma'
         when i.status is distinct from 'issued' and o.status not in ('ready', 'dispatched', 'delivered') then 'Being made'
         when i.status is distinct from 'issued' then 'Raise the export invoice'
         when d.shipping_bill_no is null then 'Record the shipping bill'
         when d.bl_no is null then 'Record the bill of lading'
         when (public.os_order_due(o.id)->>'balance')::numeric > 1 then 'Waiting for payment'
         else 'Done' end as next_step,
       (i.status = 'issued' and d.shipping_bill_no is null
         and i.invoice_date < public.os_today() - public.os_setting_num('export.shipping_bill_days', 60)::int) as sb_late,
       d.updated_at
from public.export_details d
join public.orders o on o.id = d.order_id
left join public.brands b on b.id = o.brand_id
left join public.profiles sp on sp.id = o.salesperson_id
left join lateral (select * from public.invoices x where x.order_id = o.id and x.kind = 'export_invoice' and x.status <> 'cancelled'
                   order by x.created_at desc limit 1) i on true
where auth.uid() is not null and (public.os_order_money_viewer(o.id) or public.os_export_shipper(o.id) or public.os_dispatch_viewer());

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Sweep: shipping bill missing, payment pending
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_export_sweep()
returns int language plpgsql security definer set search_path = public as $$
declare
  r record;
  n int := 0;
begin
  for r in select d.order_id, o.number, o.salesperson_id, i.number as inv_no, d.buyer_name
           from public.export_details d join public.orders o on o.id = d.order_id
           join public.invoices i on i.order_id = o.id and i.kind = 'export_invoice' and i.status = 'issued'
           where d.lut and d.shipping_bill_no is null and d.sb_alerted_at is null
             and i.invoice_date <= public.os_today() - public.os_setting_num('export.shipping_bill_days', 60)::int loop
    perform public.os_notify('export.shipping_bill_missing', 'Shipping bill missing for ' || r.inv_no,
      r.buyer_name || ' · ' || coalesce(r.number, '') || '. Goods exported under LUT must leave within 3 months of the invoice.',
      '/orders/' || r.order_id || '/export', r.salesperson_id, 'order', r.order_id);
    update public.export_details set sb_alerted_at = now() where order_id = r.order_id;
    n := n + 1;
  end loop;
  for r in select d.order_id, o.number, o.salesperson_id, i.number as inv_no, d.buyer_name
           from public.export_details d join public.orders o on o.id = d.order_id
           join public.invoices i on i.order_id = o.id and i.kind = 'export_invoice' and i.status = 'issued'
           where d.payment_alerted_at is null
             and i.invoice_date <= public.os_today() - public.os_setting_num('export.payment_days', 270)::int
             and (public.os_order_due(o.id)->>'balance')::numeric > 1 loop
    perform public.os_notify('export.payment_due', 'Export payment pending on ' || r.inv_no,
      r.buyer_name || ' · ' || coalesce(r.number, '') || '. Export proceeds must be received within the time allowed by the bank.',
      '/orders/' || r.order_id || '/export', r.salesperson_id, 'order', r.order_id);
    update public.export_details set payment_alerted_at = now() where order_id = r.order_id;
    n := n + 1;
  end loop;
  return n;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$
declare f text;
begin
  foreach f in array array[
    'os_export_editor(uuid)', 'os_export_shipper(uuid)', 'os_export_locked(uuid)', 'os_export_save(uuid, jsonb)',
    'os_export_prices(uuid, jsonb)', 'os_export_proforma(uuid)', 'os_export_shipping(uuid, jsonb)',
    'os_export_box_weights(uuid, jsonb)', 'os_export_profile_save(jsonb)', 'os_export_invoice_recalc(uuid)',
    'os_invoice_recalc(uuid)', 'os_invoice_draft(uuid)', 'os_invoice_issue(uuid)', 'os_export_view(uuid)',
    'os_export_packing(uuid)', 'os_export_sweep()'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
  end loop;
end $$;

grant execute on function public.os_export_editor(uuid), public.os_export_shipper(uuid), public.os_export_locked(uuid),
  public.os_export_save(uuid, jsonb), public.os_export_prices(uuid, jsonb), public.os_export_proforma(uuid),
  public.os_export_shipping(uuid, jsonb), public.os_export_box_weights(uuid, jsonb), public.os_export_profile_save(jsonb),
  public.os_invoice_draft(uuid), public.os_invoice_issue(uuid), public.os_export_view(uuid), public.os_export_packing(uuid)
  to authenticated;
grant execute on function public.os_export_sweep() to service_role;

revoke all on public.export_list from public, anon;
grant select on public.export_list to authenticated;
