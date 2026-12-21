-- Phase 5c: accounts. Vendor, outside-work and contractor bills matched to what was received, vendor payments with TDS
-- and the MSME 45-day rule, debit notes to vendors, credit notes and refunds to customers, daily cash closing per
-- cash point, Tally XML export batches (each voucher sent once) and the monthly pack for the CA.
-- Additive only. SalaryBox tables are not touched. Tally stays the books of account.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, number series, alerts, file types
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('bill.msme_max_days', '45', 'Most days allowed to pay a bill of an MSME vendor (Income Tax 43B(h))'),
  ('bill.due_alert_days', '7', 'Days before a bill is due when Accounts is reminded'),
  ('bill.job_work_gst', '18', 'GST rate used on outside-work bill lines unless changed'),
  ('bill.contractor_gst', '18', 'GST rate on contractor bills when the contractor has a GSTIN (0 without one)'),
  ('credit_note.self_limit', '5000', 'Credit notes up to this total (₹) are issued by Accounts; above it the GM approves'),
  ('tally.ledgers', '{"sales": "Sales GST {rate}%", "sales_return": "Sales Returns", "output_cgst": "Output CGST", "output_sgst": "Output SGST", "output_igst": "Output IGST", "input_cgst": "Input CGST", "input_sgst": "Input SGST", "input_igst": "Input IGST", "purchase": "Purchase GST {rate}%", "job_work": "Job Work Charges", "contractor": "Installation Charges", "other": "Other Expenses", "tds": "TDS Payable {section}", "round_off": "Round Off", "bank": "Bank Account", "cash": "Cash", "razorpay": "Razorpay Clearing"}',
   'Tally ledger names used in the export; {rate} and {section} are filled in'),
  ('accounts.ca_email', '""', 'Email of the CA for the monthly pack (sent once an email provider is set up)')
on conflict (key) do nothing;

insert into public.number_series (code, name, format, per_brand) values
  ('vendor_bill', 'Vendor bill (our entry number)', 'BILL/{FY}/{SEQ}', false),
  ('vendor_payment', 'Payment to vendor', 'PV/{FY}/{SEQ}', false)
on conflict (code) do nothing;

insert into public.attachment_entity_types (entity_type, module_code, table_name) values
  ('vendor_bill', 'accounts', null),
  ('cash_closing', 'accounts', null),
  ('credit_note', 'accounts', null),
  ('debit_note', 'accounts', null),
  ('vendor_payment', 'accounts', null)
on conflict (entity_type) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('bill.to_approve', 'accounts', 'Bill to approve', 'A vendor bill bills more than was received or above the agreed rate', false, 180),
  ('bill.due_soon', 'accounts', 'Bills to pay soon', 'Vendor bills fall due this week (MSME bills first)', false, 181),
  ('cash.difference', 'accounts', 'Cash difference', 'A cash closing did not match the cash expected', true, 182),
  ('cash.not_closed', 'accounts', 'Cash not closed', 'A cash point took cash yesterday and has not closed the day', false, 183),
  ('credit_note.to_approve', 'accounts', 'Credit note to approve', 'A credit note above the Accounts limit waits for approval', false, 184),
  ('accounts.ca_pack_ready', 'accounts', 'CA pack ready', 'Last month''s pack for the CA can be downloaded', false, 185)
on conflict (key) do nothing;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('bill.to_approve', 'owner', null, '{in_app,push}'),
  ('bill.to_approve', 'role', 'gm', '{in_app}'),
  ('bill.due_soon', 'role', 'accountant', '{in_app,push}'),
  ('cash.difference', 'role', 'accountant', '{in_app,push}'),
  ('cash.difference', 'role', 'gm', '{in_app,push}'),
  ('cash.not_closed', 'owner', null, '{in_app,push}'),
  ('cash.not_closed', 'role', 'accountant', '{in_app}'),
  ('credit_note.to_approve', 'role', 'gm', '{in_app,push}'),
  ('accounts.ca_pack_ready', 'role', 'accountant', '{in_app,push}')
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
   'credit_note', 'refund'));

-- Vendor TDS and contractor rates
alter table public.vendor_profiles add column if not exists tds_section text;
alter table public.vendor_profiles add column if not exists tds_rate numeric(5,2) check (tds_rate is null or (tds_rate >= 0 and tds_rate <= 30));
alter table public.install_teams add column if not exists rate_per_job numeric(12,2) check (rate_per_job is null or rate_per_job >= 0);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.vendor_bills (
  id uuid primary key default gen_random_uuid(),
  number text unique,                                 -- BILL/26-27/0001, our entry number
  vendor_id uuid not null references public.contacts(id) on delete restrict,
  kind text not null check (kind in ('purchase', 'job_work', 'contractor', 'other')),
  status text not null default 'draft' check (status in ('draft', 'to_approve', 'approved', 'part_paid', 'paid', 'cancelled')),
  vendor_bill_no text,
  bill_date date,
  due_date date,
  inter_state boolean not null default false,
  taxable numeric(14,2) not null default 0,
  cgst numeric(14,2) not null default 0,
  sgst numeric(14,2) not null default 0,
  igst numeric(14,2) not null default 0,
  round_off numeric(6,2) not null default 0,
  total numeric(14,2) not null default 0,
  tds_section text,
  tds_rate numeric(5,2) not null default 0,
  tds_amount numeric(14,2) not null default 0,
  payable numeric(14,2) not null default 0,           -- total less TDS
  paid numeric(14,2) not null default 0,
  debited numeric(14,2) not null default 0,           -- issued debit notes against this bill
  is_msme boolean not null default false,
  flags text[] not null default '{}',
  note text,
  submitted_by uuid references public.profiles(id) on delete set null, submitted_at timestamptz,
  approved_by uuid references public.profiles(id) on delete set null, approved_at timestamptz, approval_note text,
  cancelled_by uuid references public.profiles(id) on delete set null, cancelled_at timestamptz, cancel_reason text,
  due_notified_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists vendor_bills_vendor on public.vendor_bills (vendor_id, status);
create index if not exists vendor_bills_due on public.vendor_bills (due_date) where status in ('approved', 'part_paid');

create table if not exists public.vendor_bill_lines (
  id uuid primary key default gen_random_uuid(),
  bill_id uuid not null references public.vendor_bills(id) on delete cascade,
  sort int not null default 0,
  po_line_id uuid references public.purchase_order_lines(id) on delete restrict,
  jw_line_id uuid references public.job_work_challan_lines(id) on delete restrict,
  installation_id uuid references public.installations(id) on delete restrict,
  order_id uuid references public.orders(id) on delete set null,
  description text not null,
  hsn text,
  qty numeric(14,3) not null check (qty > 0),
  unit text not null default 'Nos',
  rate numeric(14,2) not null check (rate >= 0),       -- before GST
  ref_rate numeric(14,2),                              -- PO / agreed / team rate it is checked against
  taxable numeric(14,2) not null default 0,
  gst_rate numeric(5,2) not null default 18 check (gst_rate in (0, 0.25, 3, 5, 12, 18, 28)),
  cgst numeric(14,2) not null default 0,
  sgst numeric(14,2) not null default 0,
  igst numeric(14,2) not null default 0,
  total numeric(14,2) not null default 0
);
create index if not exists vendor_bill_lines_bill on public.vendor_bill_lines (bill_id, sort);
create index if not exists vendor_bill_lines_po on public.vendor_bill_lines (po_line_id) where po_line_id is not null;
create index if not exists vendor_bill_lines_jw on public.vendor_bill_lines (jw_line_id) where jw_line_id is not null;
create index if not exists vendor_bill_lines_inst on public.vendor_bill_lines (installation_id) where installation_id is not null;

create table if not exists public.vendor_payments (
  id uuid primary key default gen_random_uuid(),
  number text unique,                                 -- PV/26-27/0001
  vendor_id uuid not null references public.contacts(id) on delete restrict,
  paid_on date not null,
  mode text not null check (mode in ('bank', 'upi', 'cheque', 'cash')),
  reference text,
  amount numeric(14,2) not null check (amount > 0),
  note text,
  status text not null default 'done' check (status in ('done', 'cancelled')),
  cancelled_by uuid references public.profiles(id) on delete set null, cancelled_at timestamptz, cancel_reason text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists vendor_payments_vendor on public.vendor_payments (vendor_id, paid_on);

create table if not exists public.vendor_payment_allocations (
  payment_id uuid not null references public.vendor_payments(id) on delete cascade,
  bill_id uuid not null references public.vendor_bills(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  primary key (payment_id, bill_id)
);

create table if not exists public.debit_notes (
  id uuid primary key default gen_random_uuid(),
  number text unique,                                 -- DN/26-27/0001
  vendor_id uuid not null references public.contacts(id) on delete restrict,
  bill_id uuid references public.vendor_bills(id) on delete restrict,
  reason text not null check (reason in ('rejected', 'rate_difference', 'shortage', 'other')),
  status text not null default 'draft' check (status in ('draft', 'issued', 'cancelled')),
  note_date date,
  inter_state boolean not null default false,
  taxable numeric(14,2) not null check (taxable > 0),
  gst_rate numeric(5,2) not null default 18,
  cgst numeric(14,2) not null default 0,
  sgst numeric(14,2) not null default 0,
  igst numeric(14,2) not null default 0,
  total numeric(14,2) not null default 0,
  note text,
  issued_by uuid references public.profiles(id) on delete set null, issued_at timestamptz,
  cancelled_by uuid references public.profiles(id) on delete set null, cancelled_at timestamptz, cancel_reason text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);

create table if not exists public.credit_notes (
  id uuid primary key default gen_random_uuid(),
  number text unique,                                 -- CN/26-27/0001
  invoice_id uuid not null references public.invoices(id) on delete restrict,
  order_id uuid not null references public.orders(id) on delete restrict,
  reason text not null check (reason in ('price_correction', 'return', 'discount', 'other')),
  status text not null default 'draft' check (status in ('draft', 'to_approve', 'issued', 'cancelled')),
  note_date date,
  inter_state boolean not null,
  taxable numeric(14,2) not null check (taxable > 0),
  gst_rate numeric(5,2) not null,
  cgst numeric(14,2) not null default 0,
  sgst numeric(14,2) not null default 0,
  igst numeric(14,2) not null default 0,
  round_off numeric(6,2) not null default 0,
  total numeric(14,2) not null default 0,
  note text not null,
  refund_amount numeric(14,2) not null default 0,
  refund_number text unique,                          -- RF/26-27/0001 refund voucher
  refund_on date, refund_mode text check (refund_mode in ('bank', 'upi', 'cheque', 'cash', 'razorpay')), refund_ref text,
  submitted_by uuid references public.profiles(id) on delete set null, submitted_at timestamptz,
  approved_by uuid references public.profiles(id) on delete set null, approved_at timestamptz, approval_note text,
  cancelled_by uuid references public.profiles(id) on delete set null, cancelled_at timestamptz, cancel_reason text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists credit_notes_order on public.credit_notes (order_id, status);

create table if not exists public.cash_points (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  place text,
  keeper_ids uuid[] not null default '{}',
  is_active boolean not null default true,
  missing_alert_on date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

alter table public.order_payments add column if not exists cash_point_id uuid references public.cash_points(id) on delete set null;

create table if not exists public.cash_closings (
  id uuid primary key default gen_random_uuid(),
  cash_point_id uuid not null references public.cash_points(id) on delete restrict,
  day date not null,
  opening numeric(14,2) not null default 0,           -- cash in hand at the end of the last closed day
  receipts numeric(14,2) not null default 0,          -- cash received from customers that day (from the payments)
  paid_out numeric(14,2) not null default 0 check (paid_out >= 0),
  paid_out_note text,
  deposited numeric(14,2) not null default 0 check (deposited >= 0),
  deposit_ref text,
  expected numeric(14,2) not null default 0,
  counted numeric(14,2) not null check (counted >= 0),
  difference numeric(14,2) not null default 0,
  reason text,
  status text not null default 'submitted' check (status in ('submitted', 'verified')),
  closed_by uuid references public.profiles(id) on delete set null,
  closed_at timestamptz not null default now(),
  verified_by uuid references public.profiles(id) on delete set null, verified_at timestamptz, verify_note text,
  unique (cash_point_id, day)
);

create table if not exists public.tally_exports (
  id uuid primary key default gen_random_uuid(),
  from_date date not null,
  to_date date not null,
  kinds text[] not null,
  vouchers int not null default 0,
  status text not null default 'done' check (status in ('done', 'undone')),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  undone_by uuid references public.profiles(id) on delete set null, undone_at timestamptz, undo_reason text
);

create table if not exists public.tally_export_items (
  export_id uuid not null references public.tally_exports(id) on delete cascade,
  kind text not null check (kind in ('sales', 'receipt', 'credit_note', 'refund', 'purchase', 'payment', 'debit_note')),
  ref_id uuid not null,
  live boolean not null default true,
  primary key (export_id, kind, ref_id)
);
create unique index if not exists tally_export_items_once on public.tally_export_items (kind, ref_id) where live;

do $$
declare t text;
begin
  foreach t in array array['vendor_bills', 'vendor_bill_lines', 'vendor_payments', 'vendor_payment_allocations', 'debit_notes',
                           'credit_notes', 'cash_points', 'cash_closings', 'tally_exports', 'tally_export_items'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Helpers
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Accounts readers: Accounts, the top executives, the CA's read-only login. (Partner owners have "accounts view own"
-- for their own ledger in the portal; they are not let in here.)
create or replace function public.os_accounts_viewer()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_accounts_staff() or coalesce(public.os_my_role_code() = 'ca_readonly', false));
$$;

-- Who may approve a flagged bill of a kind.
create or replace function public.os_bill_approver(p_kind text)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec()
    or (p_kind in ('purchase', 'job_work') and coalesce(public.os_has_permission('purchase', 'approve'), false))
    or (p_kind = 'contractor' and coalesce(public.os_has_permission('installation', 'approve'), false)));
$$;

-- GST state of a vendor: from the GSTIN, else the pincode, else our own state.
create or replace function public.os_contact_state(p_contact uuid)
returns text language sql stable security definer set search_path = public as $$
  select coalesce(case when c.gstin ~ '^[0-9]{2}' then left(c.gstin, 2) end, public.os_pin_state(c.pincode),
                  (select value #>> '{}' from public.os_settings where key = 'company.state_code'), '27')
  from public.contacts c where c.id = p_contact;
$$;

create or replace function public.os_company_state()
returns text language sql stable security definer set search_path = public as $$
  select coalesce((select value #>> '{}' from public.os_settings where key = 'company.state_code'), '27');
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Vendor bills
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Recompute a bill: line taxes, totals, TDS, due date and the match flags.
create or replace function public.os_bill_recalc(p_bill uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  b public.vendor_bills;
  vp public.vendor_profiles;
  v_flags text[] := '{}';
  r record;
  v_raw numeric;
  v_days int;
begin
  select * into b from public.vendor_bills where id = p_bill;
  select * into vp from public.vendor_profiles where contact_id = b.vendor_id;
  update public.vendor_bills set inter_state = public.os_contact_state(b.vendor_id) <> public.os_company_state() where id = b.id;
  select * into b from public.vendor_bills where id = p_bill;

  update public.vendor_bill_lines l set
    taxable = round(l.qty * l.rate, 2),
    cgst = case when b.inter_state then 0 else round(round(l.qty * l.rate, 2) * l.gst_rate / 200, 2) end,
    sgst = case when b.inter_state then 0 else round(round(l.qty * l.rate, 2) * l.gst_rate / 200, 2) end,
    igst = case when b.inter_state then round(round(l.qty * l.rate, 2) * l.gst_rate / 100, 2) else 0 end
  where l.bill_id = b.id;
  update public.vendor_bill_lines set total = taxable + cgst + sgst + igst where bill_id = b.id;

  -- match flags
  for r in
    select l.*, pl.accepted_qty, pl.rate as po_rate, pl.agreed_rate,
           jl.qty_back - jl.qty_rejected as jw_ok, i.status as inst_status,
           (select coalesce(sum(x.qty), 0) from public.vendor_bill_lines x join public.vendor_bills xb on xb.id = x.bill_id
             where xb.id <> b.id and xb.status <> 'cancelled' and (x.po_line_id = l.po_line_id or x.jw_line_id = l.jw_line_id)) as billed_before,
           exists (select 1 from public.vendor_bill_lines x join public.vendor_bills xb on xb.id = x.bill_id
             where xb.id <> b.id and xb.status <> 'cancelled' and x.installation_id = l.installation_id) as inst_billed
    from public.vendor_bill_lines l
    left join public.purchase_order_lines pl on pl.id = l.po_line_id
    left join public.job_work_challan_lines jl on jl.id = l.jw_line_id
    left join public.installations i on i.id = l.installation_id
    where l.bill_id = b.id
  loop
    if r.po_line_id is not null and r.qty + r.billed_before > r.accepted_qty then
      v_flags := v_flags || format('Billed more than passed in checks: %s (%s passed, %s billed in all)', r.description,
        trim(to_char(r.accepted_qty, 'FM999999990.###')), trim(to_char(r.qty + r.billed_before, 'FM999999990.###')));
    end if;
    if r.jw_line_id is not null and r.qty + r.billed_before > r.jw_ok then
      v_flags := v_flags || format('Billed more than came back good: %s (%s good, %s billed in all)', r.description,
        trim(to_char(r.jw_ok, 'FM999999990.###')), trim(to_char(r.qty + r.billed_before, 'FM999999990.###')));
    end if;
    if r.installation_id is not null and (r.inst_billed or r.inst_status is distinct from 'done') then
      v_flags := v_flags || format('Installation not finished or already billed: %s', r.description);
    end if;
    if r.ref_rate is not null and r.rate > r.ref_rate then
      v_flags := v_flags || format('Rate above the agreed rate: %s (₹%s, agreed ₹%s)', r.description, r.rate, r.ref_rate);
    end if;
    if r.ref_rate is null and (r.po_line_id is not null or r.jw_line_id is not null or r.installation_id is not null) then
      v_flags := v_flags || format('No agreed rate to check against: %s', r.description);
    end if;
  end loop;
  if b.vendor_bill_no is not null and exists (select 1 from public.vendor_bills x where x.id <> b.id and x.vendor_id = b.vendor_id
      and x.status <> 'cancelled' and lower(trim(x.vendor_bill_no)) = lower(trim(b.vendor_bill_no))) then
    v_flags := v_flags || ('Bill number ' || b.vendor_bill_no || ' from this vendor was entered before');
  end if;

  select coalesce(sum(taxable), 0), coalesce(sum(cgst), 0), coalesce(sum(sgst), 0), coalesce(sum(igst), 0)
  into b.taxable, b.cgst, b.sgst, b.igst from public.vendor_bill_lines where bill_id = b.id;
  v_raw := b.taxable + b.cgst + b.sgst + b.igst;
  b.tds_rate := coalesce(vp.tds_rate, 0);
  b.tds_amount := round(b.taxable * b.tds_rate / 100, 0);
  v_days := coalesce(vp.payment_days, 30);
  if coalesce(vp.is_msme, false) then v_days := least(v_days, public.os_setting_num('bill.msme_max_days', 45)::int); end if;

  update public.vendor_bills set taxable = b.taxable, cgst = b.cgst, sgst = b.sgst, igst = b.igst,
    round_off = round(v_raw) - v_raw, total = round(v_raw),
    tds_section = case when b.tds_rate > 0 then vp.tds_section end, tds_rate = b.tds_rate, tds_amount = b.tds_amount,
    payable = round(v_raw) - b.tds_amount, is_msme = coalesce(vp.is_msme, false),
    due_date = case when b.bill_date is not null then b.bill_date + v_days end,
    flags = v_flags, updated_at = now()
  where id = b.id;
end;
$$;

-- What a vendor has delivered and not been billed for, by kind: passed goods on POs, good pieces back from outside work,
-- finished installations of the contractor's teams.
create or replace view public.bill_to_enter as
select 'purchase'::text as kind, po.vendor_id, c.name as vendor_name, pl.id as ref_line_id, po.id as doc_id, po.number as doc_number,
       coalesce(cm.name, pl.description) || coalesce(' · ' || fo.name, '') as description,
       pl.accepted_qty - coalesce(b.billed, 0) as qty, coalesce(pl.unit, 'Nos') as unit, pl.rate, pl.gst_pct as gst_rate,
       cm.hsn, pl.order_id,
       (select max(g.received_at) from public.goods_receipt_lines gl join public.goods_receipts g on g.id = gl.grn_id where gl.po_line_id = pl.id) as done_at
from public.purchase_order_lines pl
join public.purchase_orders po on po.id = pl.po_id and po.status <> 'cancelled'
join public.contacts c on c.id = po.vendor_id
left join public.cost_materials cm on cm.id = pl.item_id
left join public.finish_options fo on fo.id = pl.finish_option_id
left join lateral (select sum(x.qty) as billed from public.vendor_bill_lines x join public.vendor_bills xb on xb.id = x.bill_id
                   where x.po_line_id = pl.id and xb.status <> 'cancelled') b on true
where public.os_accounts_viewer() and pl.accepted_qty - coalesce(b.billed, 0) > 0
union all
select 'job_work', ch.vendor_id, c.name, jl.id, ch.id, ch.number, jl.description || coalesce(' · ' || wc.name, ''),
       jl.qty_back - jl.qty_rejected - coalesce(b.billed, 0), jl.unit, coalesce(jl.agreed_rate, jl.rate),
       public.os_setting_num('bill.job_work_gst', 18), jl.hsn, jl.order_id,
       (select max(r.received_at) from public.job_work_returns r where r.line_id = jl.id)
from public.job_work_challan_lines jl
join public.job_work_challans ch on ch.id = jl.challan_id and ch.status <> 'cancelled'
join public.contacts c on c.id = ch.vendor_id
left join public.work_centres wc on wc.id = ch.work_centre_id
left join lateral (select sum(x.qty) as billed from public.vendor_bill_lines x join public.vendor_bills xb on xb.id = x.bill_id
                   where x.jw_line_id = jl.id and xb.status <> 'cancelled') b on true
where public.os_accounts_viewer() and jl.kind = 'pieces' and jl.qty_back - jl.qty_rejected - coalesce(b.billed, 0) > 0
union all
select 'contractor', t.contractor_id, c.name, i.id, i.order_id, o.number, 'Installation ' || coalesce(o.number, '') || coalesce(' · ' || oc.name, '') || coalesce(' · ' || o.site_city, ''),
       1, 'Job', t.rate_per_job, case when c.gstin is not null then public.os_setting_num('bill.contractor_gst', 18) else 0 end,
       '9954', i.order_id, i.done_at
from public.installations i
join public.install_teams t on t.id = i.team_id and t.contractor_id is not null
join public.contacts c on c.id = t.contractor_id
join public.orders o on o.id = i.order_id
left join public.contacts oc on oc.id = o.contact_id
where public.os_accounts_viewer() and i.status = 'done'
  and not exists (select 1 from public.vendor_bill_lines x join public.vendor_bills xb on xb.id = x.bill_id
                  where x.installation_id = i.id and xb.status <> 'cancelled');

-- Start a bill for a vendor. p: {kind, vendor_bill_no, bill_date, note, ref_line_ids: [..]} (ref lines from bill_to_enter;
-- none = every open line of that vendor and kind). Returns the bill id.
create or replace function public.os_bill_create(p_vendor uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_kind text := coalesce(nullif(p->>'kind', ''), 'other');
  v_id uuid;
  v_refs uuid[] := (select array_agg(x::uuid) from jsonb_array_elements_text(coalesce(p->'ref_line_ids', '[]')) x);
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can enter bills' using errcode = '42501'; end if;
  if not exists (select 1 from public.contacts where id = p_vendor) then raise exception 'Vendor not found'; end if;
  if v_kind not in ('purchase', 'job_work', 'contractor', 'other') then raise exception 'Unknown kind of bill'; end if;
  insert into public.vendor_bills (vendor_id, kind, vendor_bill_no, bill_date, note, created_by)
  values (p_vendor, v_kind, nullif(trim(p->>'vendor_bill_no'), ''), nullif(p->>'bill_date', '')::date, nullif(trim(p->>'note'), ''), auth.uid())
  returning id into v_id;
  if v_kind <> 'other' then
    insert into public.vendor_bill_lines (bill_id, sort, po_line_id, jw_line_id, installation_id, order_id, description, hsn, qty, unit,
                                          rate, ref_rate, gst_rate)
    select v_id, row_number() over (order by e.done_at, e.doc_number) * 10,
           case when e.kind = 'purchase' then e.ref_line_id end, case when e.kind = 'job_work' then e.ref_line_id end,
           case when e.kind = 'contractor' then e.ref_line_id end, e.order_id,
           coalesce(e.doc_number || ' · ', '') || e.description, e.hsn, e.qty, coalesce(e.unit, 'Nos'),
           coalesce(e.rate, 0), e.rate,
           case when e.gst_rate in (0, 0.25, 3, 5, 12, 18, 28) then e.gst_rate else 18 end
    from public.bill_to_enter e
    where e.vendor_id = p_vendor and e.kind = v_kind and (v_refs is null or e.ref_line_id = any (v_refs));
  end if;
  perform public.os_bill_recalc(v_id);
  return v_id;
end;
$$;

-- Save a draft bill: header and lines. Lines keep their link (by id); new lines are free lines (freight etc.).
-- p: {vendor_bill_no, bill_date, note, lines: [{id?, description, hsn, qty, unit, rate, gst_rate}]}
create or replace function public.os_bill_save(p_bill uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  b public.vendor_bills;
  e jsonb;
  v_keep uuid[] := '{}';
  v_id uuid;
  n int := 0;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can change bills' using errcode = '42501'; end if;
  select * into b from public.vendor_bills where id = p_bill for update;
  if b.id is null then raise exception 'Bill not found'; end if;
  if b.status <> 'draft' then raise exception 'Only a draft bill can be changed'; end if;
  update public.vendor_bills set vendor_bill_no = nullif(trim(p->>'vendor_bill_no'), ''), bill_date = nullif(p->>'bill_date', '')::date,
    note = nullif(trim(p->>'note'), '') where id = b.id;
  if p ? 'lines' then
    for e in select * from jsonb_array_elements(p->'lines') loop
      n := n + 1;
      if coalesce((e->>'qty')::numeric, 0) <= 0 then raise exception 'Line %: quantity must be more than 0', n; end if;
      if coalesce((e->>'rate')::numeric, -1) < 0 then raise exception 'Line %: give a rate', n; end if;
      if nullif(trim(e->>'description'), '') is null then raise exception 'Line %: describe it', n; end if;
      v_id := nullif(e->>'id', '')::uuid;
      if v_id is not null and exists (select 1 from public.vendor_bill_lines where id = v_id and bill_id = b.id) then
        update public.vendor_bill_lines set sort = n * 10, description = trim(e->>'description'), hsn = nullif(trim(e->>'hsn'), ''),
          qty = (e->>'qty')::numeric, unit = coalesce(nullif(trim(e->>'unit'), ''), unit), rate = (e->>'rate')::numeric,
          gst_rate = coalesce((e->>'gst_rate')::numeric, gst_rate)
        where id = v_id;
      else
        insert into public.vendor_bill_lines (bill_id, sort, description, hsn, qty, unit, rate, gst_rate)
        values (b.id, n * 10, trim(e->>'description'), nullif(trim(e->>'hsn'), ''), (e->>'qty')::numeric,
                coalesce(nullif(trim(e->>'unit'), ''), 'Nos'), (e->>'rate')::numeric, coalesce((e->>'gst_rate')::numeric, 18))
        returning id into v_id;
      end if;
      v_keep := v_keep || v_id;
    end loop;
    delete from public.vendor_bill_lines where bill_id = b.id and not (id = any (v_keep));
  end if;
  perform public.os_bill_recalc(b.id);
end;
$$;

-- Submit: a clean bill is approved at once; a flagged one waits for its approver.
create or replace function public.os_bill_submit(p_bill uuid)
returns text language plpgsql security definer set search_path = public as $$
declare
  b public.vendor_bills;
  v_owner uuid;
  v_role text;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can submit bills' using errcode = '42501'; end if;
  perform public.os_bill_recalc(p_bill);
  select * into b from public.vendor_bills where id = p_bill for update;
  if b.status <> 'draft' then raise exception 'This bill is not a draft'; end if;
  if b.vendor_bill_no is null or b.bill_date is null then raise exception 'Enter the vendor''s bill number and date'; end if;
  if b.bill_date > public.os_today() then raise exception 'The bill date cannot be in the future'; end if;
  if not exists (select 1 from public.vendor_bill_lines where bill_id = b.id) then raise exception 'The bill has no lines'; end if;
  if b.number is null then
    update public.vendor_bills set number = public.next_document_number('vendor_bill', null, public.os_today()) where id = b.id;
  end if;
  if cardinality(b.flags) = 0 then
    update public.vendor_bills set status = 'approved', submitted_by = auth.uid(), submitted_at = now(),
      approved_by = auth.uid(), approved_at = now() where id = b.id;
    return 'approved';
  end if;
  update public.vendor_bills set status = 'to_approve', submitted_by = auth.uid(), submitted_at = now() where id = b.id;
  v_role := case b.kind when 'contractor' then 'logistics_manager' else 'purchase_manager' end;
  for v_owner in select ua.user_id from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
                 where rt.code = v_role and ua.is_active loop
    perform public.os_notify('bill.to_approve', 'Bill to approve: ' || (select name from public.contacts where id = b.vendor_id),
      array_to_string(b.flags, '; '), '/accounts/bills/' || b.id, v_owner, 'vendor_bill', b.id);
  end loop;
  return 'to_approve';
end;
$$;

create or replace function public.os_bill_decide(p_bill uuid, p_approve boolean, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare b public.vendor_bills;
begin
  select * into b from public.vendor_bills where id = p_bill for update;
  if b.id is null then raise exception 'Bill not found'; end if;
  if not public.os_bill_approver(b.kind) then raise exception 'You cannot approve this bill' using errcode = '42501'; end if;
  if b.status <> 'to_approve' then raise exception 'This bill is not waiting for approval'; end if;
  if not p_approve and nullif(trim(p_note), '') is null then raise exception 'Say why it is sent back'; end if;
  update public.vendor_bills set status = case when p_approve then 'approved' else 'draft' end,
    approved_by = case when p_approve then auth.uid() end, approved_at = case when p_approve then now() end,
    approval_note = nullif(trim(p_note), '') where id = b.id;
end;
$$;

create or replace function public.os_bill_cancel(p_bill uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare b public.vendor_bills;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can cancel bills' using errcode = '42501'; end if;
  select * into b from public.vendor_bills where id = p_bill for update;
  if b.id is null then raise exception 'Bill not found'; end if;
  if b.status = 'cancelled' then return; end if;
  if b.paid > 0 or exists (select 1 from public.debit_notes where bill_id = b.id and status = 'issued') then
    raise exception 'Payments or debit notes are on this bill; cancel those first';
  end if;
  if exists (select 1 from public.tally_export_items where kind = 'purchase' and ref_id = b.id and live) then
    raise exception 'This bill was sent to Tally; undo that export first or enter a debit note';
  end if;
  if nullif(trim(p_reason), '') is null then raise exception 'Give a reason'; end if;
  update public.vendor_bills set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(), cancel_reason = trim(p_reason)
  where id = b.id;
end;
$$;

-- Bill paid status from its payments and debit notes.
create or replace function public.os_bill_settle(p_bill uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_paid numeric;
  v_deb numeric;
begin
  select coalesce(sum(a.amount), 0) into v_paid from public.vendor_payment_allocations a
  join public.vendor_payments p on p.id = a.payment_id and p.status = 'done' where a.bill_id = p_bill;
  select coalesce(sum(total), 0) into v_deb from public.debit_notes where bill_id = p_bill and status = 'issued';
  update public.vendor_bills set paid = v_paid, debited = v_deb,
    status = case when status in ('approved', 'part_paid', 'paid') then
      case when v_paid + v_deb >= payable then 'paid' when v_paid + v_deb > 0 then 'part_paid' else 'approved' end else status end
  where id = p_bill;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Vendor payments and debit notes
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- p: {paid_on, mode, reference, note, allocations: [{bill_id, amount}]}; the payment amount is the sum of allocations.
create or replace function public.os_vendor_pay(p_vendor uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  e jsonb;
  b public.vendor_bills;
  v_total numeric := 0;
  v_id uuid;
  v_amt numeric;
  v_mode text := p->>'mode';
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can record payments to vendors' using errcode = '42501'; end if;
  if v_mode is null or v_mode not in ('bank', 'upi', 'cheque', 'cash') then raise exception 'Pick how it was paid'; end if;
  if nullif(p->>'paid_on', '') is null then raise exception 'Give the payment date'; end if;
  if (p->>'paid_on')::date > public.os_today() then raise exception 'The payment date cannot be in the future'; end if;
  if v_mode <> 'cash' and nullif(trim(p->>'reference'), '') is null then raise exception 'Give the UTR, UPI or cheque reference'; end if;
  if jsonb_array_length(coalesce(p->'allocations', '[]')) = 0 then raise exception 'Pick the bills this pays'; end if;
  insert into public.vendor_payments (vendor_id, paid_on, mode, reference, amount, note, created_by, number)
  values (p_vendor, (p->>'paid_on')::date, v_mode, nullif(trim(p->>'reference'), ''), 1, nullif(trim(p->>'note'), ''), auth.uid(),
          public.next_document_number('vendor_payment', null, (p->>'paid_on')::date))
  returning id into v_id;
  for e in select * from jsonb_array_elements(p->'allocations') loop
    v_amt := round(coalesce((e->>'amount')::numeric, 0), 2);
    if v_amt <= 0 then continue; end if;
    select * into b from public.vendor_bills where id = (e->>'bill_id')::uuid for update;
    if b.id is null or b.vendor_id <> p_vendor then raise exception 'A bill is not from this vendor'; end if;
    if b.status not in ('approved', 'part_paid') then raise exception 'Bill % is not approved or is already paid', coalesce(b.number, ''); end if;
    if v_amt > b.payable - b.paid - b.debited + 0.005 then
      raise exception 'Bill %: only ₹% is left to pay', b.number, b.payable - b.paid - b.debited;
    end if;
    insert into public.vendor_payment_allocations (payment_id, bill_id, amount) values (v_id, b.id, v_amt);
    v_total := v_total + v_amt;
  end loop;
  if v_total <= 0 then raise exception 'Enter an amount for at least one bill'; end if;
  update public.vendor_payments set amount = v_total where id = v_id;
  perform public.os_bill_settle(a.bill_id) from public.vendor_payment_allocations a where a.payment_id = v_id;
  return v_id;
end;
$$;

create or replace function public.os_vendor_payment_cancel(p_payment uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare v public.vendor_payments;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can cancel payments' using errcode = '42501'; end if;
  select * into v from public.vendor_payments where id = p_payment for update;
  if v.id is null or v.status = 'cancelled' then raise exception 'Payment not found'; end if;
  if exists (select 1 from public.tally_export_items where kind = 'payment' and ref_id = v.id and live) then
    raise exception 'This payment was sent to Tally; undo that export first';
  end if;
  if nullif(trim(p_reason), '') is null then raise exception 'Give a reason'; end if;
  update public.vendor_payments set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(), cancel_reason = trim(p_reason)
  where id = v.id;
  perform public.os_bill_settle(a.bill_id) from public.vendor_payment_allocations a where a.payment_id = v.id;
end;
$$;

-- Debit note to a vendor (goods rejected, rate difference, shortage). p: {bill_id?, reason, taxable, gst_rate, note}
create or replace function public.os_debit_note_create(p_vendor uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_inter boolean;
  v_tax numeric := round(coalesce((p->>'taxable')::numeric, 0), 2);
  v_rate numeric := coalesce((p->>'gst_rate')::numeric, 18);
  b public.vendor_bills;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can make debit notes' using errcode = '42501'; end if;
  if v_tax <= 0 then raise exception 'Give the amount before GST'; end if;
  if nullif(trim(p->>'note'), '') is null then raise exception 'Say what the debit note is for'; end if;
  if nullif(p->>'bill_id', '') is not null then
    select * into b from public.vendor_bills where id = (p->>'bill_id')::uuid;
    if b.id is null or b.vendor_id <> p_vendor then raise exception 'That bill is not from this vendor'; end if;
    if b.status not in ('approved', 'part_paid', 'paid') then raise exception 'The bill is not approved'; end if;
  end if;
  v_inter := public.os_contact_state(p_vendor) <> public.os_company_state();
  insert into public.debit_notes (vendor_id, bill_id, reason, inter_state, taxable, gst_rate, cgst, sgst, igst, total, note, created_by)
  values (p_vendor, b.id, coalesce(nullif(p->>'reason', ''), 'other'), v_inter, v_tax, v_rate,
    case when v_inter then 0 else round(v_tax * v_rate / 200, 2) end, case when v_inter then 0 else round(v_tax * v_rate / 200, 2) end,
    case when v_inter then round(v_tax * v_rate / 100, 2) else 0 end,
    round(v_tax * (1 + v_rate / 100)), trim(p->>'note'), auth.uid())
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.os_debit_note_issue(p_note uuid)
returns void language plpgsql security definer set search_path = public as $$
declare d public.debit_notes;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can issue debit notes' using errcode = '42501'; end if;
  select * into d from public.debit_notes where id = p_note for update;
  if d.id is null or d.status <> 'draft' then raise exception 'Only a draft debit note can be issued'; end if;
  if d.bill_id is not null and d.total > (select payable - paid - debited from public.vendor_bills where id = d.bill_id) + 0.005 then
    raise exception 'The debit note is more than is left to pay on the bill';
  end if;
  update public.debit_notes set status = 'issued', note_date = public.os_today(), issued_by = auth.uid(), issued_at = now(),
    number = public.next_document_number('debit_note', null, public.os_today()) where id = d.id;
  if d.bill_id is not null then perform public.os_bill_settle(d.bill_id); end if;
end;
$$;

create or replace function public.os_debit_note_cancel(p_note uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare d public.debit_notes;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can cancel debit notes' using errcode = '42501'; end if;
  select * into d from public.debit_notes where id = p_note for update;
  if d.id is null or d.status = 'cancelled' then raise exception 'Debit note not found'; end if;
  if exists (select 1 from public.tally_export_items where kind = 'debit_note' and ref_id = d.id and live) then
    raise exception 'This debit note was sent to Tally; undo that export first';
  end if;
  if nullif(trim(p_reason), '') is null then raise exception 'Give a reason'; end if;
  update public.debit_notes set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(), cancel_reason = trim(p_reason) where id = d.id;
  if d.bill_id is not null then perform public.os_bill_settle(d.bill_id); end if;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Credit notes and refunds to customers
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- p: {reason, total (₹ including GST, as the customer sees it), gst_rate?, note}. GST is worked back like the invoice.
create or replace function public.os_credit_note_create(p_invoice uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  inv public.invoices;
  v_rate numeric;
  v_total numeric := round(coalesce((p->>'total')::numeric, 0), 2);
  v_tax numeric;
  v_gst numeric;
  v_id uuid;
  v_done numeric;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can make credit notes' using errcode = '42501'; end if;
  select * into inv from public.invoices where id = p_invoice;
  if inv.id is null or inv.status <> 'issued' then raise exception 'A credit note needs an issued invoice'; end if;
  if v_total <= 0 then raise exception 'Give the amount including GST'; end if;
  if nullif(trim(p->>'note'), '') is null then raise exception 'Say what the credit note is for'; end if;
  select coalesce(sum(total), 0) into v_done from public.credit_notes where invoice_id = inv.id and status in ('to_approve', 'issued');
  if v_total + v_done > inv.total + 0.005 then raise exception 'Credit notes cannot add up to more than the invoice (₹% left)', inv.total - v_done; end if;
  v_rate := coalesce((p->>'gst_rate')::numeric,
    (select gst_rate from public.invoice_lines where invoice_id = inv.id group by gst_rate order by sum(taxable) desc limit 1), 18);
  v_tax := round(v_total / (1 + v_rate / 100), 2);
  v_gst := v_total - v_tax;
  insert into public.credit_notes (invoice_id, order_id, reason, inter_state, taxable, gst_rate, cgst, sgst, igst, total, note, created_by)
  values (inv.id, inv.order_id, coalesce(nullif(p->>'reason', ''), 'other'), inv.inter_state, v_tax, v_rate,
    case when inv.inter_state then 0 else round(v_gst / 2, 2) end, case when inv.inter_state then 0 else v_gst - round(v_gst / 2, 2) end,
    case when inv.inter_state then v_gst else 0 end, v_total, trim(p->>'note'), auth.uid())
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.os_credit_note_do_issue(p_note uuid)
returns void language plpgsql security definer set search_path = public as $$
declare c public.credit_notes;
begin
  select * into c from public.credit_notes where id = p_note;
  update public.credit_notes set status = 'issued', note_date = public.os_today(),
    number = public.next_document_number('credit_note', null, public.os_today()) where id = c.id;
  insert into public.order_events (order_id, kind, body, created_by)
  values (c.order_id, 'credit_note', 'Credit note of ₹' || c.total || ': ' || c.note, auth.uid());
end;
$$;

-- Submit: within the Accounts limit it is issued at once; above it the GM approves.
create or replace function public.os_credit_note_submit(p_note uuid)
returns text language plpgsql security definer set search_path = public as $$
declare c public.credit_notes;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can issue credit notes' using errcode = '42501'; end if;
  select * into c from public.credit_notes where id = p_note for update;
  if c.id is null or c.status <> 'draft' then raise exception 'Only a draft credit note can be issued'; end if;
  update public.credit_notes set submitted_by = auth.uid(), submitted_at = now() where id = c.id;
  if c.total <= public.os_setting_num('credit_note.self_limit', 5000) or public.os_is_top_exec() then
    update public.credit_notes set approved_by = auth.uid(), approved_at = now() where id = c.id;
    perform public.os_credit_note_do_issue(c.id);
    return 'issued';
  end if;
  update public.credit_notes set status = 'to_approve' where id = c.id;
  perform public.os_notify('credit_note.to_approve', 'Credit note of ₹' || c.total || ' to approve',
    (select number from public.orders where id = c.order_id) || ': ' || c.note, '/accounts/credit-notes', null, 'credit_note', c.id);
  return 'to_approve';
end;
$$;

create or replace function public.os_credit_note_decide(p_note uuid, p_approve boolean, p_note_text text)
returns void language plpgsql security definer set search_path = public as $$
declare c public.credit_notes;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD can approve this credit note' using errcode = '42501'; end if;
  select * into c from public.credit_notes where id = p_note for update;
  if c.id is null or c.status <> 'to_approve' then raise exception 'This credit note is not waiting for approval'; end if;
  if p_approve then
    update public.credit_notes set approved_by = auth.uid(), approved_at = now(), approval_note = nullif(trim(p_note_text), '') where id = c.id;
    perform public.os_credit_note_do_issue(c.id);
  else
    if nullif(trim(p_note_text), '') is null then raise exception 'Say why it is declined'; end if;
    update public.credit_notes set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(), cancel_reason = trim(p_note_text)
    where id = c.id;
  end if;
end;
$$;

create or replace function public.os_credit_note_cancel(p_note uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare c public.credit_notes;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can cancel credit notes' using errcode = '42501'; end if;
  select * into c from public.credit_notes where id = p_note for update;
  if c.id is null or c.status = 'cancelled' then raise exception 'Credit note not found'; end if;
  if c.refund_amount > 0 then raise exception 'A refund was paid on this credit note'; end if;
  if exists (select 1 from public.tally_export_items where kind = 'credit_note' and ref_id = c.id and live) then
    raise exception 'This credit note was sent to Tally; undo that export first';
  end if;
  if nullif(trim(p_reason), '') is null then raise exception 'Give a reason'; end if;
  update public.credit_notes set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(), cancel_reason = trim(p_reason) where id = c.id;
end;
$$;

-- What the customer owes now, after credit notes and refunds (redefines 5a: adds credit, refunded, refund_due).
create or replace function public.os_order_due(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  o public.orders;
  inv public.invoices;
  v_st jsonb;
  v_total numeric;
  v_credit numeric;
  v_refunded numeric;
  v_owed numeric;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then return null; end if;
  select * into inv from public.invoices where order_id = o.id and status = 'issued' limit 1;
  v_st := public.os_order_storage(o.id);
  v_total := coalesce(inv.total, o.amount_total + (v_st->>'total')::numeric);
  select coalesce(sum(total) filter (where status = 'issued'), 0), coalesce(sum(refund_amount), 0)
  into v_credit, v_refunded from public.credit_notes where order_id = o.id;
  v_owed := round(v_total - v_credit - o.paid_verified + v_refunded, 2);
  return jsonb_build_object('order_total', o.amount_total, 'storage', v_st, 'invoice_total', inv.total, 'invoice_number', inv.number,
    'total', v_total - v_credit, 'credit', v_credit, 'refunded', v_refunded, 'paid', o.paid_verified, 'pending', o.paid_pending,
    'balance', greatest(v_owed, 0), 'refund_due', greatest(-v_owed, 0));
end;
$$;

-- Record a refund paid back to the customer against an issued credit note (refund voucher).
create or replace function public.os_credit_note_refund(p_note uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  c public.credit_notes;
  v_amt numeric := round(coalesce((p->>'amount')::numeric, 0), 2);
  v_due numeric;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can record refunds' using errcode = '42501'; end if;
  select * into c from public.credit_notes where id = p_note for update;
  if c.id is null or c.status <> 'issued' then raise exception 'Only an issued credit note can be refunded'; end if;
  if c.refund_amount > 0 then raise exception 'A refund is already recorded on this credit note'; end if;
  v_due := (public.os_order_due(c.order_id)->>'refund_due')::numeric;
  if v_amt <= 0 then raise exception 'Give the refund amount'; end if;
  if v_amt > least(v_due, c.total) + 0.005 then raise exception 'Only ₹% can be refunded on this order', least(v_due, c.total); end if;
  if coalesce(p->>'mode', '') not in ('bank', 'upi', 'cheque', 'cash', 'razorpay') then raise exception 'Pick how it was paid back'; end if;
  if p->>'mode' <> 'cash' and nullif(trim(p->>'reference'), '') is null then raise exception 'Give the payment reference'; end if;
  update public.credit_notes set refund_amount = v_amt, refund_on = coalesce(nullif(p->>'on', '')::date, public.os_today()),
    refund_mode = p->>'mode', refund_ref = nullif(trim(p->>'reference'), ''),
    refund_number = public.next_document_number('refund_voucher', null, public.os_today()) where id = c.id;
  insert into public.order_events (order_id, kind, body, created_by) values (c.order_id, 'refund', 'Refund of ₹' || v_amt || ' paid', auth.uid());
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Cash points and the daily cash closing
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_cash_point_save(p_id uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := p_id;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can set up cash points' using errcode = '42501'; end if;
  if nullif(trim(p->>'name'), '') is null then raise exception 'Give the cash point a name'; end if;
  if v_id is null then
    insert into public.cash_points (name, place, keeper_ids, is_active, updated_by)
    values (trim(p->>'name'), nullif(trim(p->>'place'), ''),
      coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(coalesce(p->'keeper_ids', '[]')) x), '{}'),
      coalesce((p->>'is_active')::boolean, true), auth.uid())
    returning id into v_id;
  else
    update public.cash_points set name = trim(p->>'name'), place = nullif(trim(p->>'place'), ''),
      keeper_ids = coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(coalesce(p->'keeper_ids', '[]')) x), '{}'),
      is_active = coalesce((p->>'is_active')::boolean, true), updated_at = now(), updated_by = auth.uid()
    where id = v_id;
    if not found then raise exception 'Cash point not found'; end if;
  end if;
  return v_id;
end;
$$;

-- A cash payment belongs to the cash point of the person who took it.
create or replace function public.os_payment_cash_point()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.mode = 'cash' and new.cash_point_id is null then
    select id into new.cash_point_id from public.cash_points
    where is_active and coalesce(new.recorded_by, auth.uid()) = any (keeper_ids) order by name limit 1;
  end if;
  return new;
end;
$$;
drop trigger if exists order_payments_cash_point on public.order_payments;
create trigger order_payments_cash_point before insert on public.order_payments
  for each row execute function public.os_payment_cash_point();

create or replace function public.os_cash_keeper(p_point uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_accounts_staff()
    or exists (select 1 from public.cash_points where id = p_point and auth.uid() = any (keeper_ids)));
$$;

-- The numbers of a day at a cash point before it is closed.
create or replace function public.os_cash_day(p_point uuid, p_day date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_open numeric;
  v_rec numeric;
  v_last date;
begin
  if not public.os_cash_keeper(p_point) and not public.os_accounts_viewer() then raise exception 'Not your cash point' using errcode = '42501'; end if;
  select counted, day into v_open, v_last from public.cash_closings where cash_point_id = p_point and day < p_day order by day desc limit 1;
  select coalesce(sum(amount), 0) into v_rec from public.order_payments
  where cash_point_id = p_point and mode = 'cash' and status <> 'rejected' and received_on = p_day;
  return jsonb_build_object('opening', coalesce(v_open, 0), 'last_closed', v_last, 'receipts', v_rec,
    'payments', (select coalesce(jsonb_agg(jsonb_build_object('order', o.number, 'customer', c.name, 'amount', p.amount, 'status', p.status)
                 order by p.created_at), '[]')
                 from public.order_payments p join public.orders o on o.id = p.order_id left join public.contacts c on c.id = o.contact_id
                 where p.cash_point_id = p_point and p.mode = 'cash' and p.status <> 'rejected' and p.received_on = p_day));
end;
$$;

-- Close a day. p: {paid_out, paid_out_note, deposited, deposit_ref, counted, reason}
create or replace function public.os_cash_close(p_point uuid, p_day date, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  d jsonb;
  v_id uuid;
  v_out numeric := round(coalesce((p->>'paid_out')::numeric, 0), 2);
  v_dep numeric := round(coalesce((p->>'deposited')::numeric, 0), 2);
  v_cnt numeric := round((p->>'counted')::numeric, 2);
  v_exp numeric;
  v_diff numeric;
  cp public.cash_points;
begin
  if not public.os_cash_keeper(p_point) then raise exception 'Only the keepers of this cash point or Accounts can close it' using errcode = '42501'; end if;
  select * into cp from public.cash_points where id = p_point;
  if p_day > public.os_today() then raise exception 'You cannot close a day in the future'; end if;
  if v_cnt is null or v_cnt < 0 then raise exception 'Count the cash in hand and enter it'; end if;
  if v_out < 0 or v_dep < 0 then raise exception 'Amounts cannot be negative'; end if;
  if v_out > 0 and nullif(trim(p->>'paid_out_note'), '') is null then raise exception 'Say what the cash was paid out for'; end if;
  if v_dep > 0 and nullif(trim(p->>'deposit_ref'), '') is null then raise exception 'Give the bank slip number for the deposit'; end if;
  if exists (select 1 from public.cash_closings where cash_point_id = p_point and day = p_day and status = 'verified') then
    raise exception 'This day is already checked by Accounts';
  end if;
  if exists (select 1 from public.cash_closings where cash_point_id = p_point and day > p_day) then
    raise exception 'A later day is already closed';
  end if;
  d := public.os_cash_day(p_point, p_day);
  v_exp := (d->>'opening')::numeric + (d->>'receipts')::numeric - v_out - v_dep;
  v_diff := v_cnt - v_exp;
  if v_diff <> 0 and nullif(trim(p->>'reason'), '') is null then
    raise exception 'The cash counted is ₹% %: give the reason', abs(v_diff), case when v_diff > 0 then 'more than expected' else 'less than expected' end;
  end if;
  insert into public.cash_closings (cash_point_id, day, opening, receipts, paid_out, paid_out_note, deposited, deposit_ref, expected, counted,
                                    difference, reason, closed_by)
  values (p_point, p_day, (d->>'opening')::numeric, (d->>'receipts')::numeric, v_out, nullif(trim(p->>'paid_out_note'), ''), v_dep,
          nullif(trim(p->>'deposit_ref'), ''), v_exp, v_cnt, v_diff, nullif(trim(p->>'reason'), ''), auth.uid())
  on conflict (cash_point_id, day) do update set opening = excluded.opening, receipts = excluded.receipts, paid_out = excluded.paid_out,
    paid_out_note = excluded.paid_out_note, deposited = excluded.deposited, deposit_ref = excluded.deposit_ref, expected = excluded.expected,
    counted = excluded.counted, difference = excluded.difference, reason = excluded.reason, closed_by = excluded.closed_by, closed_at = now()
  returning id into v_id;
  if v_diff <> 0 then
    perform public.os_notify('cash.difference', cp.name || ': cash ' || case when v_diff > 0 then 'over' else 'short' end || ' by ₹' || abs(v_diff),
      to_char(p_day, 'DD Mon') || ' · ' || coalesce(nullif(trim(p->>'reason'), ''), ''), '/accounts/cash', null, 'cash_closing', v_id);
  end if;
  return v_id;
end;
$$;

create or replace function public.os_cash_verify(p_closing uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can check cash closings' using errcode = '42501'; end if;
  update public.cash_closings set status = 'verified', verified_by = auth.uid(), verified_at = now(), verify_note = nullif(trim(p_note), '')
  where id = p_closing and status = 'submitted';
  if not found then raise exception 'Closing not found or already checked'; end if;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Tally export
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_tally_ledgers_save(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare k text;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can change Tally ledger names' using errcode = '42501'; end if;
  if jsonb_typeof(p) <> 'object' then raise exception 'Ledger names must be a list of names'; end if;
  for k in select jsonb_object_keys(p) loop
    if nullif(trim(p->>k), '') is null then raise exception 'Ledger name for % is empty', k; end if;
  end loop;
  update public.os_settings set value = (select value from public.os_settings where key = 'tally.ledgers') || p, updated_at = now()
  where key = 'tally.ledgers';
end;
$$;

-- Vouchers in a date range not yet in a live export.
create or replace function public.os_tally_pending(p_from date, p_to date)
returns table (kind text, ref_id uuid, number text, on_date date, party text, amount numeric)
language sql stable security definer set search_path = public as $$
  select * from (
    select 'sales'::text, i.id, i.number, i.invoice_date, i.bill_to_name, i.total from public.invoices i
      where i.status in ('issued', 'cancelled') and i.number is not null and i.invoice_date between p_from and p_to
        and (i.status = 'issued')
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

create or replace function public.os_tally_export_create(p_from date, p_to date, p_kinds text[])
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_n int;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can export to Tally' using errcode = '42501'; end if;
  if p_from is null or p_to is null or p_from > p_to then raise exception 'Pick a valid date range'; end if;
  if coalesce(cardinality(p_kinds), 0) = 0 then raise exception 'Pick what to export'; end if;
  insert into public.tally_exports (from_date, to_date, kinds, created_by) values (p_from, p_to, p_kinds, auth.uid()) returning id into v_id;
  insert into public.tally_export_items (export_id, kind, ref_id)
  select v_id, x.kind, x.ref_id from public.os_tally_pending(p_from, p_to) x where x.kind = any (p_kinds);
  get diagnostics v_n = row_count;
  if v_n = 0 then raise exception 'Nothing new to export in these dates'; end if;
  update public.tally_exports set vouchers = v_n where id = v_id;
  return v_id;
end;
$$;

create or replace function public.os_tally_export_undo(p_export uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can undo an export' using errcode = '42501'; end if;
  if nullif(trim(p_reason), '') is null then raise exception 'Say why (e.g. Tally import failed)'; end if;
  update public.tally_exports set status = 'undone', undone_by = auth.uid(), undone_at = now(), undo_reason = trim(p_reason)
  where id = p_export and status = 'done';
  if not found then raise exception 'Export not found or already undone'; end if;
  update public.tally_export_items set live = false where export_id = p_export;
end;
$$;

create or replace function public.os_tally_ledger(p_key text, p_rate numeric default null, p_section text default null)
returns text language sql stable security definer set search_path = public as $$
  select replace(replace(coalesce((select value->>p_key from public.os_settings where key = 'tally.ledgers'), p_key),
    '{rate}', coalesce(trim(to_char(p_rate, 'FM990.##')), '')), '{section}', coalesce(p_section, ''));
$$;

create or replace function public.os_tally_mode_ledger(p_mode text)
returns text language sql stable security definer set search_path = public as $$
  select public.os_tally_ledger(case p_mode when 'cash' then 'cash' when 'razorpay' then 'razorpay' else 'bank' end);
$$;

-- The vouchers of an export with their ledger lines: amount > 0 is a debit, < 0 a credit. Each voucher balances to 0.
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

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. The CA pack for a month
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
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
      from public.invoices i where i.number is not null and i.invoice_date between f and t),
    'gst_summary', (select coalesce(jsonb_agg(jsonb_build_object('Type', x.typ, 'GST rate', x.gst_rate, 'Taxable', x.taxable,
        'CGST', x.cgst, 'SGST', x.sgst, 'IGST', x.igst) order by x.typ, x.gst_rate), '[]') from (
        select case when i.bill_to_gstin is null then 'B2C' else 'B2B' end as typ, l.gst_rate, sum(l.taxable) as taxable, sum(l.cgst) as cgst,
               sum(l.sgst) as sgst, sum(l.igst) as igst
        from public.invoices i join public.invoice_lines l on l.invoice_id = i.id
        where i.status = 'issued' and i.invoice_date between f and t group by 1, 2) x),
    'hsn', (select coalesce(jsonb_agg(jsonb_build_object('HSN', x.hsn, 'GST rate', x.gst_rate, 'Quantity', x.qty, 'Taxable', x.taxable,
        'CGST', x.cgst, 'SGST', x.sgst, 'IGST', x.igst) order by x.hsn), '[]') from (
        select l.hsn, l.gst_rate, sum(l.qty) as qty, sum(l.taxable) as taxable, sum(l.cgst) as cgst, sum(l.sgst) as sgst, sum(l.igst) as igst
        from public.invoices i join public.invoice_lines l on l.invoice_id = i.id
        where i.status = 'issued' and i.invoice_date between f and t group by 1, 2) x),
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

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 10. Daily sweep: bills due soon, cash days not closed, CA pack on the 3rd
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_accounts_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_due int := 0;
  v_cash int := 0;
  v_ca boolean := false;
  r record;
  v_today date := public.os_today();
  v_month text;
begin
  select count(*), coalesce(sum(payable - paid - debited), 0) as amt, count(*) filter (where is_msme) as msme into r
  from public.vendor_bills where status in ('approved', 'part_paid') and due_date <= v_today + public.os_setting_num('bill.due_alert_days', 7)::int
    and due_notified_at is null;
  if r.count > 0 then
    perform public.os_notify('bill.due_soon', r.count || ' bill' || case when r.count = 1 then '' else 's' end || ' to pay this week: ₹' || r.amt,
      case when r.msme > 0 then r.msme || ' from MSME vendors (45-day rule)' end, '/accounts/payables');
    update public.vendor_bills set due_notified_at = now()
    where status in ('approved', 'part_paid') and due_date <= v_today + public.os_setting_num('bill.due_alert_days', 7)::int and due_notified_at is null;
    v_due := r.count;
  end if;

  for r in select cp.* from public.cash_points cp
           where cp.is_active and cp.missing_alert_on is distinct from v_today
             and exists (select 1 from public.order_payments p where p.cash_point_id = cp.id and p.mode = 'cash' and p.status <> 'rejected'
                         and p.received_on = v_today - 1)
             and not exists (select 1 from public.cash_closings x where x.cash_point_id = cp.id and x.day = v_today - 1) loop
    perform public.os_notify('cash.not_closed', r.name || ': close yesterday''s cash', 'Cash was taken on ' || to_char(v_today - 1, 'DD Mon') ||
      ' and the day is not closed.', '/accounts/cash', u, 'cash_point', r.id) from unnest(r.keeper_ids) u;
    perform public.os_notify('cash.not_closed', r.name || ': cash day not closed', to_char(v_today - 1, 'DD Mon'), '/accounts/cash', null, 'cash_point', r.id);
    update public.cash_points set missing_alert_on = v_today where id = r.id;
    v_cash := v_cash + 1;
  end loop;

  v_month := to_char(v_today - interval '1 month', 'YYYY-MM');
  if extract(day from v_today) >= 3 and coalesce((select value #>> '{}' from public.os_settings where key = 'accounts.ca_pack_notified'), '') <> v_month then
    perform public.os_notify('accounts.ca_pack_ready', 'CA pack for ' || to_char(v_today - interval '1 month', 'Mon YYYY') || ' is ready',
      'Download it from Accounts and send it to the CA.', '/accounts/ca-pack');
    insert into public.os_settings (key, value, description) values ('accounts.ca_pack_notified', to_jsonb(v_month), 'Last month the CA pack alert went out')
    on conflict (key) do update set value = excluded.value, updated_at = now();
    v_ca := true;
  end if;
  return jsonb_build_object('bills_due', v_due, 'cash_not_closed', v_cash, 'ca_pack', v_ca);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 11. Views
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace view public.vendor_bill_list as
select b.id, b.number, b.vendor_id, c.name as vendor_name, c.gstin as vendor_gstin, b.kind, b.status, b.vendor_bill_no, b.bill_date, b.due_date,
       b.inter_state, b.taxable, b.cgst, b.sgst, b.igst, b.round_off, b.total, b.tds_section, b.tds_rate, b.tds_amount, b.payable, b.paid,
       b.debited, b.payable - b.paid - b.debited as left_to_pay, b.is_msme, b.flags, b.note,
       sb.full_name as submitted_by_name, b.submitted_at, ab.full_name as approved_by_name, b.approved_at, b.approval_note,
       b.cancel_reason, b.created_at,
       (b.status in ('approved', 'part_paid') and b.due_date < public.os_today()) as overdue,
       exists (select 1 from public.tally_export_items t where t.kind = 'purchase' and t.ref_id = b.id and t.live) as in_tally,
       public.os_accounts_staff() as can_edit, public.os_bill_approver(b.kind) as can_approve
from public.vendor_bills b
join public.contacts c on c.id = b.vendor_id
left join public.profiles sb on sb.id = b.submitted_by
left join public.profiles ab on ab.id = b.approved_by
where public.os_accounts_viewer() or (b.status = 'to_approve' and public.os_bill_approver(b.kind));

create or replace view public.vendor_bill_line_list as
select l.*, o.number as order_number
from public.vendor_bill_lines l
join public.vendor_bills b on b.id = l.bill_id
left join public.orders o on o.id = l.order_id
where public.os_accounts_viewer() or (b.status = 'to_approve' and public.os_bill_approver(b.kind));

-- Money we owe, per vendor.
create or replace view public.payables_list as
select c.id as vendor_id, c.name as vendor_name, coalesce(vp.is_msme, false) as is_msme, vp.payment_days,
       count(*) as bills, sum(b.payable - b.paid - b.debited) as left_to_pay,
       sum(b.payable - b.paid - b.debited) filter (where b.due_date < public.os_today()) as overdue,
       sum(b.payable - b.paid - b.debited) filter (where b.due_date between public.os_today() and public.os_today() + 7) as due_7,
       min(b.due_date) as next_due
from public.vendor_bills b
join public.contacts c on c.id = b.vendor_id
left join public.vendor_profiles vp on vp.contact_id = c.id
where public.os_accounts_viewer() and b.status in ('approved', 'part_paid')
group by c.id, c.name, vp.is_msme, vp.payment_days;

create or replace view public.vendor_payment_list as
select v.id, v.number, v.vendor_id, c.name as vendor_name, v.paid_on, v.mode, v.reference, v.amount, v.note, v.status, v.cancel_reason,
       cb.full_name as created_by_name, v.created_at,
       (select coalesce(jsonb_agg(jsonb_build_object('bill_id', b.id, 'number', b.number, 'vendor_bill_no', b.vendor_bill_no, 'amount', a.amount)), '[]')
        from public.vendor_payment_allocations a join public.vendor_bills b on b.id = a.bill_id where a.payment_id = v.id) as bills
from public.vendor_payments v
join public.contacts c on c.id = v.vendor_id
left join public.profiles cb on cb.id = v.created_by
where public.os_accounts_viewer();

-- A vendor's statement: bills (we owe), payments and debit notes (reduce it).
create or replace view public.vendor_ledger_list as
select b.vendor_id, b.bill_date as on_date, 'Bill'::text as kind, b.number, b.vendor_bill_no as ref, 0::numeric as debit, b.payable as credit, b.id as ref_id
from public.vendor_bills b where public.os_accounts_viewer() and b.status in ('approved', 'part_paid', 'paid')
union all
select v.vendor_id, v.paid_on, 'Payment', v.number, v.reference, v.amount, 0, v.id
from public.vendor_payments v where public.os_accounts_viewer() and v.status = 'done'
union all
select d.vendor_id, d.note_date, 'Debit note', d.number, d.note, d.total, 0, d.id
from public.debit_notes d where public.os_accounts_viewer() and d.status = 'issued';

create or replace view public.debit_note_list as
select d.*, c.name as vendor_name, b.number as bill_number, b.vendor_bill_no, ib.full_name as issued_by_name
from public.debit_notes d
join public.contacts c on c.id = d.vendor_id
left join public.vendor_bills b on b.id = d.bill_id
left join public.profiles ib on ib.id = d.issued_by
where public.os_accounts_viewer();

create or replace view public.credit_note_list as
select n.id, n.number, n.invoice_id, i.number as invoice_number, n.order_id, o.number as order_number, i.bill_to_name as customer_name,
       n.reason, n.status, n.note_date, n.inter_state, n.taxable, n.gst_rate, n.cgst, n.sgst, n.igst, n.total, n.note,
       n.refund_amount, n.refund_number, n.refund_on, n.refund_mode, n.refund_ref,
       cb.full_name as created_by_name, n.created_at, ab.full_name as approved_by_name, n.approved_at, n.cancel_reason,
       (public.os_order_due(n.order_id)->>'refund_due')::numeric as order_refund_due,
       public.os_is_top_exec() as can_decide
from public.credit_notes n
join public.invoices i on i.id = n.invoice_id
join public.orders o on o.id = n.order_id
left join public.profiles cb on cb.id = n.created_by
left join public.profiles ab on ab.id = n.approved_by
where public.os_accounts_viewer() or public.os_order_money_viewer(n.order_id);

create or replace view public.cash_point_list as
select cp.id, cp.name, cp.place, cp.keeper_ids, cp.is_active,
       (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name) order by p.full_name), '[]')
        from public.profiles p where p.id = any (cp.keeper_ids)) as keepers,
       (select max(day) from public.cash_closings x where x.cash_point_id = cp.id) as last_closed,
       (select counted from public.cash_closings x where x.cash_point_id = cp.id order by day desc limit 1) as cash_in_hand,
       auth.uid() = any (cp.keeper_ids) as is_mine, public.os_accounts_staff() as can_edit
from public.cash_points cp
where public.os_accounts_viewer() or auth.uid() = any (cp.keeper_ids);

create or replace view public.cash_closing_list as
select x.*, cp.name as cash_point_name, cb.full_name as closed_by_name, vb.full_name as verified_by_name
from public.cash_closings x
join public.cash_points cp on cp.id = x.cash_point_id
left join public.profiles cb on cb.id = x.closed_by
left join public.profiles vb on vb.id = x.verified_by
where public.os_accounts_viewer() or auth.uid() = any (cp.keeper_ids);

create or replace view public.tally_export_list as
select e.*, cb.full_name as created_by_name,
       (select jsonb_object_agg(k, n) from (select kind as k, count(*) as n from public.tally_export_items i where i.export_id = e.id group by kind) s) as counts
from public.tally_exports e
left join public.profiles cb on cb.id = e.created_by
where public.os_accounts_viewer();

-- People who can be keepers of a cash point (store managers, showroom staff, accounts, admin).
create or replace view public.cash_keeper_people as
select p.id, p.full_name, rt.name as role_name
from public.profiles p
join public.user_access ua on ua.user_id = p.id and ua.is_active and ua.user_type = 'staff'
left join public.role_templates rt on rt.id = ua.role_template_id
where public.os_accounts_staff() and lower(coalesce(p.status, 'active')) = 'active';

-- Vendors for the bill screens (no bank details).
create or replace view public.accounts_vendor_list as
select c.id, c.name, c.gstin, c.city, vp.pan, coalesce(vp.payment_days, 30) as payment_days, coalesce(vp.is_msme, false) as is_msme,
       vp.tds_section, vp.tds_rate,
       exists (select 1 from public.install_teams t where t.contractor_id = c.id) as is_contractor
from public.contacts c
left join public.vendor_profiles vp on vp.contact_id = c.id
where public.os_accounts_viewer() and (c.kind = 'vendor' or exists (select 1 from public.install_teams t where t.contractor_id = c.id));

-- TDS on a vendor (Accounts).
create or replace function public.os_vendor_tds_save(p_vendor uuid, p_section text, p_rate numeric)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can set TDS' using errcode = '42501'; end if;
  if p_rate is not null and (p_rate < 0 or p_rate > 30) then raise exception 'TDS rate looks wrong'; end if;
  if coalesce(p_rate, 0) > 0 and nullif(trim(p_section), '') is null then raise exception 'Give the TDS section (e.g. 194C)'; end if;
  insert into public.vendor_profiles (contact_id, tds_section, tds_rate, updated_by)
  values (p_vendor, nullif(upper(trim(p_section)), ''), nullif(p_rate, 0), auth.uid())
  on conflict (contact_id) do update set tds_section = excluded.tds_section, tds_rate = excluded.tds_rate, updated_at = now(), updated_by = auth.uid();
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 12. Grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$
declare f text;
begin
  foreach f in array array[
    'os_accounts_viewer()', 'os_bill_approver(text)', 'os_contact_state(uuid)', 'os_company_state()', 'os_bill_recalc(uuid)',
    'os_bill_create(uuid, jsonb)', 'os_bill_save(uuid, jsonb)', 'os_bill_submit(uuid)', 'os_bill_decide(uuid, boolean, text)',
    'os_bill_cancel(uuid, text)', 'os_bill_settle(uuid)', 'os_vendor_pay(uuid, jsonb)', 'os_vendor_payment_cancel(uuid, text)',
    'os_debit_note_create(uuid, jsonb)', 'os_debit_note_issue(uuid)', 'os_debit_note_cancel(uuid, text)',
    'os_credit_note_create(uuid, jsonb)', 'os_credit_note_do_issue(uuid)', 'os_credit_note_submit(uuid)',
    'os_credit_note_decide(uuid, boolean, text)', 'os_credit_note_cancel(uuid, text)', 'os_credit_note_refund(uuid, jsonb)',
    'os_cash_point_save(uuid, jsonb)', 'os_payment_cash_point()', 'os_cash_keeper(uuid)', 'os_cash_day(uuid, date)',
    'os_cash_close(uuid, date, jsonb)', 'os_cash_verify(uuid, text)', 'os_tally_ledgers_save(jsonb)', 'os_tally_pending(date, date)',
    'os_tally_export_create(date, date, text[])', 'os_tally_export_undo(uuid, text)', 'os_tally_ledger(text, numeric, text)',
    'os_tally_mode_ledger(text)', 'os_tally_export_data(uuid)', 'os_ca_pack(date)', 'os_accounts_sweep()',
    'os_vendor_tds_save(uuid, text, numeric)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
  end loop;
end $$;

grant execute on function public.os_accounts_viewer(), public.os_bill_approver(text), public.os_contact_state(uuid), public.os_company_state(),
  public.os_bill_create(uuid, jsonb), public.os_bill_save(uuid, jsonb), public.os_bill_submit(uuid), public.os_bill_decide(uuid, boolean, text),
  public.os_bill_cancel(uuid, text), public.os_vendor_pay(uuid, jsonb), public.os_vendor_payment_cancel(uuid, text),
  public.os_debit_note_create(uuid, jsonb), public.os_debit_note_issue(uuid), public.os_debit_note_cancel(uuid, text),
  public.os_credit_note_create(uuid, jsonb), public.os_credit_note_submit(uuid), public.os_credit_note_decide(uuid, boolean, text),
  public.os_credit_note_cancel(uuid, text), public.os_credit_note_refund(uuid, jsonb), public.os_cash_point_save(uuid, jsonb),
  public.os_cash_keeper(uuid), public.os_cash_day(uuid, date), public.os_cash_close(uuid, date, jsonb), public.os_cash_verify(uuid, text),
  public.os_tally_ledgers_save(jsonb), public.os_tally_pending(date, date), public.os_tally_export_create(date, date, text[]),
  public.os_tally_export_undo(uuid, text), public.os_tally_export_data(uuid), public.os_ca_pack(date), public.os_vendor_tds_save(uuid, text, numeric)
  to authenticated;
grant execute on function public.os_accounts_sweep() to service_role;
grant execute on function public.os_order_due(uuid) to authenticated;

revoke all on public.bill_to_enter, public.vendor_bill_list, public.vendor_bill_line_list, public.payables_list, public.vendor_payment_list,
  public.vendor_ledger_list, public.debit_note_list, public.credit_note_list, public.cash_point_list, public.cash_closing_list,
  public.tally_export_list, public.cash_keeper_people, public.accounts_vendor_list from public, anon;
grant select on public.bill_to_enter, public.vendor_bill_list, public.vendor_bill_line_list, public.payables_list, public.vendor_payment_list,
  public.vendor_ledger_list, public.debit_note_list, public.credit_note_list, public.cash_point_list, public.cash_closing_list,
  public.tally_export_list, public.cash_keeper_people, public.accounts_vendor_list to authenticated;
