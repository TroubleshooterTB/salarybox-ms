-- Step 23: repair GST invoices, partner price list, factory tablets offline. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270124210000') then raise exception 'Step already run: 20270124210000_service_invoices.sql is on live. Stop and tell Claude.'; end if; end $guard$;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270124220000') then raise exception 'Step already run: 20270124220000_partner_price_list.sql is on live. Stop and tell Claude.'; end if; end $guard$;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270124230000') then raise exception 'Step already run: 20270124230000_kiosk_offline.sql is on live. Stop and tell Claude.'; end if; end $guard$;

-- ===== 20270124210000_service_invoices =====
-- GST invoice for repair charges (GM request, 24 Dec 2026). When a customer accepts (or pays) a repair charge on an
-- after-sales ticket, Accounts issues a GST tax invoice for it from the same INV/{FY} series as product invoices (one
-- series per GSTIN). Repair invoices sit in their own table so order balances, sales reports and partner ledgers are
-- unchanged; they are added to the Tally export (as Sales vouchers to the "service_sales" ledger) and to the CA pack.

update public.os_settings set value = value || '{"service_sales": "Repair Services @{rate}%"}'
where key = 'tally.ledgers' and not (value ? 'service_sales');

create table if not exists public.service_invoices (
  id uuid primary key default gen_random_uuid(),
  number text unique,
  ticket_id uuid not null references public.service_tickets(id) on delete restrict,
  order_id uuid references public.orders(id) on delete set null,
  status text not null default 'issued' check (status in ('issued', 'cancelled')),
  invoice_date date not null,
  bill_to_name text not null,
  bill_to_address text,
  bill_to_gstin text check (bill_to_gstin is null or bill_to_gstin ~ '^[0-9]{2}[A-Z0-9]{13}$'),
  ship_to_address text,
  pos_state_code text not null check (pos_state_code ~ '^[0-9]{2}$'),
  inter_state boolean not null,
  taxable numeric(14,2) not null default 0,
  cgst numeric(14,2) not null default 0,
  sgst numeric(14,2) not null default 0,
  igst numeric(14,2) not null default 0,
  round_off numeric(6,2) not null default 0,
  total numeric(14,2) not null default 0,
  paid numeric(14,2) not null default 0,
  issued_by uuid references public.profiles(id) on delete set null,
  issued_at timestamptz not null default now(),
  cancelled_by uuid references public.profiles(id) on delete set null,
  cancelled_at timestamptz,
  cancel_reason text
);
create unique index if not exists service_invoices_one_live on public.service_invoices (ticket_id) where status = 'issued';

create table if not exists public.service_invoice_lines (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.service_invoices(id) on delete cascade,
  sort int not null default 0,
  description text not null,
  hsn text not null,
  qty numeric(12,3) not null,
  unit text not null default 'Nos',
  rate numeric(14,2) not null,          -- taxable value per unit
  taxable numeric(14,2) not null,
  gst_rate numeric(5,2) not null,
  cgst numeric(14,2) not null default 0,
  sgst numeric(14,2) not null default 0,
  igst numeric(14,2) not null default 0,
  total numeric(14,2) not null
);
create index if not exists service_invoice_lines_invoice on public.service_invoice_lines (invoice_id, sort);

alter table public.service_invoices enable row level security;
alter table public.service_invoice_lines enable row level security;
revoke all on public.service_invoices, public.service_invoice_lines from anon, authenticated, public;

-- Issue the invoice for a ticket's accepted or paid charge. Prices on the ticket include GST; tax is worked back.
create or replace function public.os_service_invoice_issue(p_ticket uuid)
returns text language plpgsql security definer set search_path = public as $$
declare
  t public.service_tickets;
  o public.orders;
  c public.contacts;
  pinv public.invoices;
  v_id uuid;
  v_no text;
  v_pos text;
  v_home text := coalesce((select value #>> '{}' from public.os_settings where key = 'company.state_code'), '27');
  v_inter boolean;
  r record;
  v_sort int := 0;
  v_tax numeric; v_g numeric; v_line numeric;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can issue invoices' using errcode = '42501'; end if;
  select * into t from public.service_tickets where id = p_ticket for update;
  if t.id is null then raise exception 'Ticket not found'; end if;
  if t.charge_status not in ('accepted', 'paid') then raise exception 'The customer has not accepted a repair charge on this ticket'; end if;
  if exists (select 1 from public.service_invoices where ticket_id = t.id and status = 'issued') then
    raise exception 'This ticket already has an invoice';
  end if;
  if not exists (select 1 from public.service_ticket_lines where ticket_id = t.id and amount > 0) then raise exception 'Nothing to invoice'; end if;
  select * into o from public.orders where id = t.order_id;
  select * into c from public.contacts where id = coalesce(t.contact_id, o.contact_id);
  -- Bill to the same party as the order's invoice when there is one; otherwise to the customer.
  select * into pinv from public.invoices where order_id = o.id and status = 'issued' and kind = 'tax_invoice' limit 1;
  v_pos := coalesce(pinv.pos_state_code, public.os_pin_state(o.site_pincode), public.os_pin_state(c.pincode),
                    case when c.gstin ~ '^[0-9]{2}' then left(c.gstin, 2) end, v_home);
  v_inter := v_pos <> v_home;
  v_no := public.next_document_number('tax_invoice', null, public.os_today());
  insert into public.service_invoices (number, ticket_id, order_id, invoice_date, bill_to_name, bill_to_address, bill_to_gstin, ship_to_address,
    pos_state_code, inter_state, issued_by)
  values (v_no, t.id, o.id, public.os_today(), coalesce(pinv.bill_to_name, c.name, 'Customer'),
          coalesce(pinv.bill_to_address, nullif(concat_ws(', ', nullif(c.street, ''), nullif(c.city, ''), nullif(c.state, ''), nullif(c.pincode, '')), '')),
          coalesce(pinv.bill_to_gstin, case when c.gstin ~ '^[0-9]{2}[A-Z0-9]{13}$' then c.gstin end),
          nullif(concat_ws(', ', nullif(o.site_address, ''), nullif(o.site_city, ''), nullif(o.site_pincode, '')), ''),
          v_pos, v_inter, auth.uid())
  returning id into v_id;
  for r in select l.*, sr.hsn as rate_hsn, sr.unit as rate_unit, p.hsn_code as product_hsn
           from public.service_ticket_lines l
           left join public.service_rates sr on sr.id = l.rate_id
           left join public.products p on p.id = l.product_id
           where l.ticket_id = t.id and l.amount > 0 order by l.sort, l.id loop
    v_sort := v_sort + 1;
    v_tax := round(r.amount / (1 + r.gst_rate / 100), 2);
    v_g := r.amount - v_tax;
    insert into public.service_invoice_lines (invoice_id, sort, description, hsn, qty, unit, rate, taxable, gst_rate, cgst, sgst, igst, total)
    values (v_id, v_sort, r.description || coalesce(' (shade ' || r.shade || ')', ''),
            coalesce(nullif(r.rate_hsn, ''), nullif(r.product_hsn, ''), case when r.kind = 'spare' then '9403' else '9987' end),
            r.qty, coalesce(r.rate_unit, 'Nos'), round(v_tax / r.qty, 2), v_tax, r.gst_rate,
            case when v_inter then 0 else round(v_g / 2, 2) end,
            case when v_inter then 0 else v_g - round(v_g / 2, 2) end,
            case when v_inter then v_g else 0 end, r.amount);
  end loop;
  update public.service_invoices i set
    taxable = x.tx, cgst = x.cg, sgst = x.sg, igst = x.ig,
    round_off = round(x.tot) - x.tot, total = round(x.tot),
    paid = case when t.charge_status = 'paid' then least(t.paid_amount, round(x.tot)) else 0 end
  from (select sum(taxable) tx, sum(cgst) cg, sum(sgst) sg, sum(igst) ig, sum(total) tot from public.service_invoice_lines where invoice_id = v_id) x
  where i.id = v_id;
  perform public.os_service_event(t.id, 'invoice', 'GST invoice ' || v_no || ' issued');
  return v_no;
end;
$$;

create or replace function public.os_service_invoice_cancel(p_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare v public.service_invoices;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can cancel invoices' using errcode = '42501'; end if;
  if nullif(trim(p_reason), '') is null then raise exception 'Say why the invoice is cancelled'; end if;
  update public.service_invoices set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(), cancel_reason = trim(p_reason)
  where id = p_id and status = 'issued' returning * into v;
  if v.id is null then raise exception 'Invoice not found or already cancelled'; end if;
  perform public.os_service_event(v.ticket_id, 'invoice', 'GST invoice ' || v.number || ' cancelled: ' || trim(p_reason));
end;
$$;

revoke all on function public.os_service_invoice_issue(uuid), public.os_service_invoice_cancel(uuid, text) from public, anon;
grant execute on function public.os_service_invoice_issue(uuid), public.os_service_invoice_cancel(uuid, text) to authenticated;

-- Accounts and the people who can see the ticket.
create or replace view public.service_invoice_list as
select i.id, i.number, i.ticket_id, t.number as ticket_number, i.order_id, o.number as order_number, i.status, i.invoice_date,
       i.bill_to_name, i.bill_to_address, i.bill_to_gstin, i.ship_to_address, i.pos_state_code, i.inter_state,
       i.taxable, i.cgst, i.sgst, i.igst, i.round_off, i.total, i.paid, i.cancel_reason, i.issued_at,
       (select coalesce(jsonb_agg(jsonb_build_object('description', l.description, 'hsn', l.hsn, 'qty', l.qty, 'unit', l.unit, 'rate', l.rate,
          'taxable', l.taxable, 'gst_rate', l.gst_rate, 'cgst', l.cgst, 'sgst', l.sgst, 'igst', l.igst, 'total', l.total) order by l.sort), '[]')
        from public.service_invoice_lines l where l.invoice_id = i.id) as lines
from public.service_invoices i
join public.service_tickets t on t.id = i.ticket_id
left join public.orders o on o.id = i.order_id
where public.os_accounts_viewer() or public.os_service_visible(i.ticket_id);
revoke all on public.service_invoice_list from anon, public;
grant select on public.service_invoice_list to authenticated;

-- Redefined from Phase 5c: repair invoices go to Tally and the CA pack with the product invoices.
create or replace function public.os_tally_pending(p_from date, p_to date)
returns table (kind text, ref_id uuid, number text, on_date date, party text, amount numeric)
language sql stable security definer set search_path = public as $$
  select * from (
    select 'sales'::text, i.id, i.number, i.invoice_date, i.bill_to_name, i.total from public.invoices i
      where i.status in ('issued', 'cancelled') and i.number is not null and i.invoice_date between p_from and p_to
        and (i.status = 'issued')
    union all
    select 'sales', si.id, si.number, si.invoice_date, si.bill_to_name, si.total from public.service_invoices si
      where si.status = 'issued' and si.invoice_date between p_from and p_to
    union all
    select 'receipt', p.id, p.voucher_number, p.received_on, c.name, p.amount from public.order_payments p
      join public.orders o on o.id = p.order_id left join public.contacts c on c.id = o.contact_id
      where p.status = 'verified' and p.voucher_number is not null and p.received_on between p_from and p_to
    union all
    select 'credit_note', n.id, n.number, n.note_date, i.bill_to_name, n.total from public.credit_notes n join public.invoices i on i.id = n.invoice_id
      where n.status = 'issued' and n.note_date between p_from and p_to
    union all
    select 'refund', n.id, n.refund_number, n.refund_on, i.bill_to_name, n.refund_amount from public.credit_notes n join public.invoices i on i.id = n.invoice_id
      where n.refund_amount > 0 and n.refund_on between p_from and p_to
    union all
    select 'purchase', b.id, b.number, b.bill_date, c.name, b.total from public.vendor_bills b join public.contacts c on c.id = b.vendor_id
      where b.status in ('approved', 'part_paid', 'paid') and b.bill_date between p_from and p_to
    union all
    select 'payment', v.id, v.number, v.paid_on, c.name, v.amount from public.vendor_payments v join public.contacts c on c.id = v.vendor_id
      where v.status = 'done' and v.paid_on between p_from and p_to
    union all
    select 'debit_note', d.id, d.number, d.note_date, c.name, d.total from public.debit_notes d join public.contacts c on c.id = d.vendor_id
      where d.status = 'issued' and d.note_date between p_from and p_to
  ) v(kind, ref_id, number, on_date, party, amount)
  where public.os_accounts_viewer()
    and not exists (select 1 from public.tally_export_items t where t.kind = v.kind and t.ref_id = v.ref_id and t.live)
  order by 4, 1, 3;
$$;

create or replace function public.os_tally_export_data(p_export uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  ex public.tally_exports;
  v jsonb := '[]';
  r record;
  e jsonb;
begin
  if not public.os_accounts_viewer() then raise exception 'Accounts only' using errcode = '42501'; end if;
  select * into ex from public.tally_exports where id = p_export;
  if ex.id is null then raise exception 'Export not found'; end if;
  for r in select * from public.tally_export_items where export_id = ex.id order by kind loop
    e := null;
    if r.kind = 'sales' then
      select jsonb_build_object('type', 'Sales', 'number', i.number, 'date', i.invoice_date, 'party', i.bill_to_name, 'gstin', i.bill_to_gstin,
        'narration', 'Order ' || o.number, 'lines',
        jsonb_build_array(jsonb_build_object('ledger', i.bill_to_name, 'amount', i.total))
        || coalesce((select jsonb_agg(jsonb_build_object('ledger', public.os_tally_ledger('sales', l.gst_rate), 'amount', -sum_t)) from
             (select gst_rate, sum(taxable) as sum_t from public.invoice_lines l where l.invoice_id = i.id group by gst_rate) l), '[]')
        || case when i.cgst > 0 then jsonb_build_array(jsonb_build_object('ledger', public.os_tally_ledger('output_cgst'), 'amount', -i.cgst),
                                                      jsonb_build_object('ledger', public.os_tally_ledger('output_sgst'), 'amount', -i.sgst)) else '[]' end
        || case when i.igst > 0 then jsonb_build_array(jsonb_build_object('ledger', public.os_tally_ledger('output_igst'), 'amount', -i.igst)) else '[]' end
        || case when i.round_off <> 0 then jsonb_build_array(jsonb_build_object('ledger', public.os_tally_ledger('round_off'), 'amount', -i.round_off)) else '[]' end)
      into e from public.invoices i join public.orders o on o.id = i.order_id where i.id = r.ref_id;
      if e is null then   -- a repair invoice from After-sales
        select jsonb_build_object('type', 'Sales', 'number', i.number, 'date', i.invoice_date, 'party', i.bill_to_name, 'gstin', i.bill_to_gstin,
          'narration', 'Repair ' || coalesce(t.number, '') || ' on order ' || coalesce(o.number, ''), 'lines',
          jsonb_build_array(jsonb_build_object('ledger', i.bill_to_name, 'amount', i.total))
          || coalesce((select jsonb_agg(jsonb_build_object('ledger', public.os_tally_ledger('service_sales', l.gst_rate), 'amount', -sum_t)) from
               (select gst_rate, sum(taxable) as sum_t from public.service_invoice_lines l where l.invoice_id = i.id group by gst_rate) l), '[]')
          || case when i.cgst > 0 then jsonb_build_array(jsonb_build_object('ledger', public.os_tally_ledger('output_cgst'), 'amount', -i.cgst),
                                                        jsonb_build_object('ledger', public.os_tally_ledger('output_sgst'), 'amount', -i.sgst)) else '[]' end
          || case when i.igst > 0 then jsonb_build_array(jsonb_build_object('ledger', public.os_tally_ledger('output_igst'), 'amount', -i.igst)) else '[]' end
          || case when i.round_off <> 0 then jsonb_build_array(jsonb_build_object('ledger', public.os_tally_ledger('round_off'), 'amount', -i.round_off)) else '[]' end)
        into e from public.service_invoices i join public.service_tickets t on t.id = i.ticket_id left join public.orders o on o.id = i.order_id
        where i.id = r.ref_id;
      end if;
    elsif r.kind = 'receipt' then
      select jsonb_build_object('type', 'Receipt', 'number', p.voucher_number, 'date', p.received_on, 'party', coalesce(c.name, o.number),
        'narration', 'Order ' || o.number || coalesce(' · ' || p.reference, ''), 'lines', jsonb_build_array(
          jsonb_build_object('ledger', public.os_tally_mode_ledger(p.mode), 'amount', p.amount),
          jsonb_build_object('ledger', coalesce(c.name, o.number), 'amount', -p.amount)))
      into e from public.order_payments p join public.orders o on o.id = p.order_id left join public.contacts c on c.id = o.contact_id where p.id = r.ref_id;
    elsif r.kind = 'credit_note' then
      select jsonb_build_object('type', 'Credit Note', 'number', n.number, 'date', n.note_date, 'party', i.bill_to_name, 'gstin', i.bill_to_gstin,
        'narration', 'Against ' || i.number || ': ' || n.note, 'lines',
        jsonb_build_array(jsonb_build_object('ledger', public.os_tally_ledger('sales_return'), 'amount', n.taxable))
        || case when n.cgst > 0 then jsonb_build_array(jsonb_build_object('ledger', public.os_tally_ledger('output_cgst'), 'amount', n.cgst),
                                                      jsonb_build_object('ledger', public.os_tally_ledger('output_sgst'), 'amount', n.sgst)) else '[]' end
        || case when n.igst > 0 then jsonb_build_array(jsonb_build_object('ledger', public.os_tally_ledger('output_igst'), 'amount', n.igst)) else '[]' end
        || jsonb_build_array(jsonb_build_object('ledger', i.bill_to_name, 'amount', -n.total)))
      into e from public.credit_notes n join public.invoices i on i.id = n.invoice_id where n.id = r.ref_id;
    elsif r.kind = 'refund' then
      select jsonb_build_object('type', 'Payment', 'number', n.refund_number, 'date', n.refund_on, 'party', i.bill_to_name,
        'narration', 'Refund on ' || n.number || coalesce(' · ' || n.refund_ref, ''), 'lines', jsonb_build_array(
          jsonb_build_object('ledger', i.bill_to_name, 'amount', n.refund_amount),
          jsonb_build_object('ledger', public.os_tally_mode_ledger(n.refund_mode), 'amount', -n.refund_amount)))
      into e from public.credit_notes n join public.invoices i on i.id = n.invoice_id where n.id = r.ref_id;
    elsif r.kind = 'purchase' then
      select jsonb_build_object('type', 'Purchase', 'number', b.number, 'date', b.bill_date, 'party', c.name, 'gstin', c.gstin,
        'vendor_bill_no', b.vendor_bill_no, 'narration', 'Bill ' || coalesce(b.vendor_bill_no, ''), 'lines',
        coalesce((select jsonb_agg(jsonb_build_object('ledger',
             case b.kind when 'purchase' then public.os_tally_ledger('purchase', l.gst_rate) else public.os_tally_ledger(b.kind) end, 'amount', l.sum_t))
           from (select gst_rate, sum(taxable) as sum_t from public.vendor_bill_lines where bill_id = b.id group by gst_rate) l), '[]')
        || case when b.cgst > 0 then jsonb_build_array(jsonb_build_object('ledger', public.os_tally_ledger('input_cgst'), 'amount', b.cgst),
                                                      jsonb_build_object('ledger', public.os_tally_ledger('input_sgst'), 'amount', b.sgst)) else '[]' end
        || case when b.igst > 0 then jsonb_build_array(jsonb_build_object('ledger', public.os_tally_ledger('input_igst'), 'amount', b.igst)) else '[]' end
        || case when b.round_off <> 0 then jsonb_build_array(jsonb_build_object('ledger', public.os_tally_ledger('round_off'), 'amount', b.round_off)) else '[]' end
        || jsonb_build_array(jsonb_build_object('ledger', c.name, 'amount', -b.payable))
        || case when b.tds_amount > 0 then jsonb_build_array(jsonb_build_object('ledger', public.os_tally_ledger('tds', null, b.tds_section), 'amount', -b.tds_amount)) else '[]' end)
      into e from public.vendor_bills b join public.contacts c on c.id = b.vendor_id where b.id = r.ref_id;
    elsif r.kind = 'payment' then
      select jsonb_build_object('type', 'Payment', 'number', v.number, 'date', v.paid_on, 'party', c.name,
        'narration', coalesce(v.reference, '') || ' · bills ' || coalesce((select string_agg(b.number, ', ') from public.vendor_payment_allocations a
          join public.vendor_bills b on b.id = a.bill_id where a.payment_id = v.id), ''), 'lines', jsonb_build_array(
          jsonb_build_object('ledger', c.name, 'amount', v.amount),
          jsonb_build_object('ledger', public.os_tally_mode_ledger(v.mode), 'amount', -v.amount)))
      into e from public.vendor_payments v join public.contacts c on c.id = v.vendor_id where v.id = r.ref_id;
    elsif r.kind = 'debit_note' then
      select jsonb_build_object('type', 'Debit Note', 'number', d.number, 'date', d.note_date, 'party', c.name, 'gstin', c.gstin,
        'narration', d.note, 'lines',
        jsonb_build_array(jsonb_build_object('ledger', c.name, 'amount', d.total),
                          jsonb_build_object('ledger', public.os_tally_ledger('purchase', d.gst_rate), 'amount', -d.taxable))
        || case when d.cgst > 0 then jsonb_build_array(jsonb_build_object('ledger', public.os_tally_ledger('input_cgst'), 'amount', -d.cgst),
                                                      jsonb_build_object('ledger', public.os_tally_ledger('input_sgst'), 'amount', -d.sgst)) else '[]' end
        || case when d.igst > 0 then jsonb_build_array(jsonb_build_object('ledger', public.os_tally_ledger('input_igst'), 'amount', -d.igst)) else '[]' end
        || case when d.total - d.taxable - d.cgst - d.sgst - d.igst <> 0 then jsonb_build_array(jsonb_build_object('ledger', public.os_tally_ledger('round_off'),
             'amount', -(d.total - d.taxable - d.cgst - d.sgst - d.igst))) else '[]' end)
      into e from public.debit_notes d join public.contacts c on c.id = d.vendor_id where d.id = r.ref_id;
    end if;
    if e is not null then v := v || jsonb_build_array(e); end if;
  end loop;
  return jsonb_build_object('company', coalesce((select value->>'legal_name' from public.os_settings where key = 'company.profile'), 'Minimal Stroke Studio Pvt. Ltd.'),
    'from', ex.from_date, 'to', ex.to_date, 'vouchers', v);
end;
$$;

create or replace function public.os_ca_pack(p_month date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  f date := date_trunc('month', p_month)::date;
  t date := (date_trunc('month', p_month) + interval '1 month - 1 day')::date;
begin
  if not public.os_accounts_viewer() then raise exception 'Accounts only' using errcode = '42501'; end if;
  return jsonb_build_object('from', f, 'to', t,
    'sales', (select coalesce(jsonb_agg(jsonb_build_object('Invoice', i.number, 'Date', i.invoice_date, 'Customer', i.bill_to_name,
        'GSTIN', i.bill_to_gstin, 'Place of supply', i.pos_state_code, 'Taxable', i.taxable, 'CGST', i.cgst, 'SGST', i.sgst, 'IGST', i.igst,
        'Round off', i.round_off, 'Total', i.total, 'Status', i.status) order by i.number), '[]')
      from (select number, invoice_date, bill_to_name, bill_to_gstin, pos_state_code, taxable, cgst, sgst, igst, round_off, total, status
              from public.invoices
            union all
            select number, invoice_date, bill_to_name, bill_to_gstin, pos_state_code, taxable, cgst, sgst, igst, round_off, total, status
              from public.service_invoices) i
      where i.number is not null and i.invoice_date between f and t),
    'gst_summary', (select coalesce(jsonb_agg(jsonb_build_object('Type', x.typ, 'GST rate', x.gst_rate, 'Taxable', x.taxable,
        'CGST', x.cgst, 'SGST', x.sgst, 'IGST', x.igst) order by x.typ, x.gst_rate), '[]') from (
        select case when l.bill_to_gstin is null then 'B2C' else 'B2B' end as typ, l.gst_rate, sum(l.taxable) as taxable, sum(l.cgst) as cgst,
               sum(l.sgst) as sgst, sum(l.igst) as igst
        from (select i.bill_to_gstin, l.hsn, l.qty, l.gst_rate, l.taxable, l.cgst, l.sgst, l.igst
                from public.invoices i join public.invoice_lines l on l.invoice_id = i.id
                where i.status = 'issued' and i.invoice_date between f and t
              union all
              select i.bill_to_gstin, l.hsn, l.qty, l.gst_rate, l.taxable, l.cgst, l.sgst, l.igst
                from public.service_invoices i join public.service_invoice_lines l on l.invoice_id = i.id
                where i.status = 'issued' and i.invoice_date between f and t) l
        group by 1, 2) x),
    'hsn', (select coalesce(jsonb_agg(jsonb_build_object('HSN', x.hsn, 'GST rate', x.gst_rate, 'Quantity', x.qty, 'Taxable', x.taxable,
        'CGST', x.cgst, 'SGST', x.sgst, 'IGST', x.igst) order by x.hsn), '[]') from (
        select l.hsn, l.gst_rate, sum(l.qty) as qty, sum(l.taxable) as taxable, sum(l.cgst) as cgst, sum(l.sgst) as sgst, sum(l.igst) as igst
        from (select i.bill_to_gstin, l.hsn, l.qty, l.gst_rate, l.taxable, l.cgst, l.sgst, l.igst
                from public.invoices i join public.invoice_lines l on l.invoice_id = i.id
                where i.status = 'issued' and i.invoice_date between f and t
              union all
              select i.bill_to_gstin, l.hsn, l.qty, l.gst_rate, l.taxable, l.cgst, l.sgst, l.igst
                from public.service_invoices i join public.service_invoice_lines l on l.invoice_id = i.id
                where i.status = 'issued' and i.invoice_date between f and t) l
        group by 1, 2) x),
    'receipts', (select coalesce(jsonb_agg(jsonb_build_object('Voucher', p.voucher_number, 'Date', p.received_on, 'Order', o.number,
        'Customer', c.name, 'Mode', p.mode, 'Reference', p.reference, 'Amount', p.amount) order by p.voucher_number), '[]')
      from public.order_payments p join public.orders o on o.id = p.order_id left join public.contacts c on c.id = o.contact_id
      where p.status = 'verified' and p.received_on between f and t),
    'credit_notes', (select coalesce(jsonb_agg(jsonb_build_object('Credit note', n.number, 'Date', n.note_date, 'Invoice', i.number,
        'Customer', i.bill_to_name, 'GSTIN', i.bill_to_gstin, 'Taxable', n.taxable, 'CGST', n.cgst, 'SGST', n.sgst, 'IGST', n.igst,
        'Total', n.total, 'Refund', n.refund_amount, 'Reason', n.note) order by n.number), '[]')
      from public.credit_notes n join public.invoices i on i.id = n.invoice_id where n.status = 'issued' and n.note_date between f and t),
    'purchases', (select coalesce(jsonb_agg(jsonb_build_object('Our number', b.number, 'Vendor bill', b.vendor_bill_no, 'Date', b.bill_date,
        'Vendor', c.name, 'GSTIN', c.gstin, 'Kind', b.kind, 'Taxable', b.taxable, 'CGST', b.cgst, 'SGST', b.sgst, 'IGST', b.igst,
        'Total', b.total, 'TDS section', b.tds_section, 'TDS', b.tds_amount, 'MSME', b.is_msme, 'Due', b.due_date) order by b.bill_date, b.number), '[]')
      from public.vendor_bills b join public.contacts c on c.id = b.vendor_id
      where b.status in ('approved', 'part_paid', 'paid') and b.bill_date between f and t),
    'debit_notes', (select coalesce(jsonb_agg(jsonb_build_object('Debit note', d.number, 'Date', d.note_date, 'Vendor', c.name, 'GSTIN', c.gstin,
        'Taxable', d.taxable, 'CGST', d.cgst, 'SGST', d.sgst, 'IGST', d.igst, 'Total', d.total, 'Reason', d.note) order by d.number), '[]')
      from public.debit_notes d join public.contacts c on c.id = d.vendor_id where d.status = 'issued' and d.note_date between f and t),
    'payments', (select coalesce(jsonb_agg(jsonb_build_object('Voucher', v.number, 'Date', v.paid_on, 'Vendor', c.name, 'Mode', v.mode,
        'Reference', v.reference, 'Amount', v.amount) order by v.number), '[]')
      from public.vendor_payments v join public.contacts c on c.id = v.vendor_id where v.status = 'done' and v.paid_on between f and t),
    'tds', (select coalesce(jsonb_agg(jsonb_build_object('Section', x.tds_section, 'Vendor', x.name, 'PAN', x.pan, 'Taxable', x.taxable,
        'Rate', x.tds_rate, 'TDS', x.tds) order by x.tds_section, x.name), '[]') from (
        select b.tds_section, c.name, vp.pan, b.tds_rate, sum(b.taxable) as taxable, sum(b.tds_amount) as tds
        from public.vendor_bills b join public.contacts c on c.id = b.vendor_id left join public.vendor_profiles vp on vp.contact_id = b.vendor_id
        where b.status in ('approved', 'part_paid', 'paid') and b.tds_amount > 0 and b.bill_date between f and t group by 1, 2, 3, 4) x),
    'to_receive', (select coalesce(jsonb_agg(jsonb_build_object('Order', x.number, 'Customer', x.name, 'Invoice', x.inv, 'Balance', x.bal)
        order by x.bal desc), '[]') from (
        select o.number, c.name, (public.os_order_due(o.id)->>'invoice_number') as inv, (public.os_order_due(o.id)->>'balance')::numeric as bal
        from public.orders o left join public.contacts c on c.id = o.contact_id
        where not o.imported and o.status in ('ready', 'dispatched', 'delivered')) x where x.bal > 0),
    'to_pay', (select coalesce(jsonb_agg(jsonb_build_object('Bill', b.number, 'Vendor bill', b.vendor_bill_no, 'Vendor', c.name, 'MSME', b.is_msme,
        'Due', b.due_date, 'Left to pay', b.payable - b.paid - b.debited) order by b.due_date), '[]')
      from public.vendor_bills b join public.contacts c on c.id = b.vendor_id where b.status in ('approved', 'part_paid'))
  );
end;
$$;
insert into supabase_migrations.schema_migrations (version, name) values ('20270124210000', 'service_invoices');

-- ===== 20270124220000_partner_price_list =====
-- Printable price list for partners (GM request, 24 Dec 2026): every catalogue product of the partner's brands, no
-- limit, with category and collection for grouping, the MRP, the partner's own net price (owners only, never their
-- staff) and any MRP change already scheduled, with the net price it will have, so the printed list gives notice.

create or replace function public.os_partner_price_list(p_brand uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_p uuid := public.os_my_partner(); v_owner boolean := public.os_partner_owner();
begin
  if v_p is null then raise exception 'Only partner logins see this list' using errcode = '42501'; end if;
  return jsonb_build_object(
    'partner', (select name from public.contacts where id = v_p),
    'owner', v_owner,
    'items', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', p.id, 'code', coalesce(p.code, p.legacy_code), 'name', p.name, 'brand', b.name, 'brand_id', p.brand_id,
        'category', coalesce(pc.full_name, pc.name), 'collection', c.name, 'dims', p.dims, 'image_path', p.image_path,
        'spec', p.spec_text, 'mrp', p.mrp,
        'net', case when v_owner then round(p.mrp * (1 - pb.discount_pct / 100), 2) end,
        'next_mrp', x.new_mrp, 'next_from', x.effective_on,
        'next_net', case when v_owner and x.new_mrp is not null then round(x.new_mrp * (1 - pb.discount_pct / 100), 2) end)
        order by b.name, coalesce(pc.full_name, pc.name) nulls last, p.name), '[]')
      from public.products p
      join public.partner_brands pb on pb.brand_id = p.brand_id and pb.partner_id = v_p and pb.active
      left join public.brands b on b.id = p.brand_id
      left join public.product_categories pc on pc.id = p.category_id
      left join public.collections c on c.id = p.collection_id
      left join lateral (select z.new_mrp, z.effective_on from public.product_price_changes z
                         where z.product_id = p.id and z.status = 'scheduled' order by z.effective_on limit 1) x on true
      where p.is_catalogue and not p.archived and p.mrp > 0 and (p_brand is null or p.brand_id = p_brand)));
end;
$$;
revoke all on function public.os_partner_price_list(uuid) from public, anon;
grant execute on function public.os_partner_price_list(uuid) to authenticated;
insert into supabase_migrations.schema_migrations (version, name) values ('20270124220000', 'partner_price_list');

-- ===== 20270124230000_kiosk_offline =====
-- Factory tablets keep working without network (GM request, 24 Dec 2026). A start, stop or material request made
-- while offline is saved on the tablet with the time it happened and sent when the network is back. This wrapper
-- records the real time (not the time it arrived), within the last 12 hours and never in the future.

create or replace function public.os_kiosk_act_at(p_token text, p_badge text, p_action text, p jsonb, p_at timestamptz)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.production_kiosks;
  v_worker uuid;
  t public.job_time_logs;
  v_at timestamptz;
  v_res jsonb;
  v_prev timestamptz;
begin
  if p_at is null or p_at > now() + interval '2 minutes' or p_at < now() - interval '12 hours' then
    return public.os_kiosk_act(p_token, p_badge, p_action, p);      -- too old or odd: treat as now
  end if;
  v_at := least(p_at, now());
  k := public.os_kiosk_find(p_token);
  if k.id is null then raise exception 'This tablet is not set up. Ask the supervisor.'; end if;
  v_worker := public.os_kiosk_worker(k.id, p_badge);
  if v_worker is null then raise exception 'Badge not recognised'; end if;
  if p_action = 'stop' then
    select * into t from public.job_time_logs where worker_id = v_worker and ended_at is null;
    if not found then raise exception 'You are not working on a card'; end if;
    perform public.os_log_close(t.id, coalesce(nullif(p->>'pieces', '')::numeric, 0), greatest(v_at, t.started_at));
    return jsonb_build_object('ok', true);
  end if;
  v_res := public.os_kiosk_act(p_token, p_badge, p_action, p);
  if p_action = 'start' and v_res ? 'log_id' then
    -- Start at the real time, but never before this worker's previous stop.
    select max(ended_at) into v_prev from public.job_time_logs where worker_id = v_worker and id <> (v_res->>'log_id')::uuid;
    update public.job_time_logs set started_at = greatest(v_at, coalesce(v_prev, v_at))
    where id = (v_res->>'log_id')::uuid and ended_at is null and started_at > v_at;
  end if;
  return v_res;
end;
$$;
revoke all on function public.os_kiosk_act_at(text, text, text, jsonb, timestamptz) from public, anon, authenticated;
grant execute on function public.os_kiosk_act_at(text, text, text, jsonb, timestamptz) to service_role;
insert into supabase_migrations.schema_migrations (version, name) values ('20270124230000', 'kiosk_offline');
commit;
select 'Step 23 done: repair invoices, partner price list and offline tablets are on' as result;
