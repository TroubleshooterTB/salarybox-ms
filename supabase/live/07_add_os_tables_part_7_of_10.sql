-- STEP 07 of 10 · adds Minimal Stroke OS tables (new tables only; SalaryBox tables are not changed).
-- Paste ALL of this file into a NEW query in the LIVE SQL Editor and press Run. It is all-or-nothing: if anything fails,
-- nothing from this step stays. Then run the next step. Files: 20270103100000_phase5c_accounts.sql, 20270103110000_phase5c_alert_links.sql, 20270104100000_phase6a_after_sales.sql, 20270105100000_phase6b_exports.sql

begin;

create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text);

-- ═════ 20270103100000_phase5c_accounts.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270103100000') then raise exception 'Step already run: 20270103100000_phase5c_accounts.sql is on live. Stop and tell Claude.'; end if; end $guard$;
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

insert into supabase_migrations.schema_migrations (version, name) values ('20270103100000', 'phase5c_accounts');

-- ═════ 20270103110000_phase5c_alert_links.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270103110000') then raise exception 'Step already run: 20270103110000_phase5c_alert_links.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 5c follow-up: alert links open the page each person can reach.
-- Bills waiting for approval open in Purchase (goods, outside work, other) or Dispatch (installation contractors);
-- the keeper's "close yesterday's cash" alert opens the keeper's cash page in Sales.
-- Function bodies are otherwise unchanged from 20270103100000_phase5c_accounts.sql.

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
      array_to_string(b.flags, '; '), case when b.kind = 'contractor' then '/dispatch/bills/' else '/purchase/bills/' end || b.id, v_owner, 'vendor_bill', b.id);
  end loop;
  return 'to_approve';
end;
$$;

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
      ' and the day is not closed.', '/sales/cash', u, 'cash_point', r.id) from unnest(r.keeper_ids) u;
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

insert into supabase_migrations.schema_migrations (version, name) values ('20270103110000', 'phase5c_alert_links');

-- ═════ 20270104100000_phase6a_after_sales.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270104100000') then raise exception 'Step already run: 20270104100000_phase6a_after_sales.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 6a: after-sales. Service tickets for delivered orders, opened by staff, by the customer from their order link,
-- and automatically from transit damage reports, installation problems and low ratings. The salesperson who sold the
-- order owns the ticket; the system checks the warranty of the piece; the QC Supervisor confirms cover from photos and
-- Operations settles disputes. Work not covered gets a repair charge from the service rate list that the customer
-- accepts on their link. Visits, spare parts, deadlines with escalation, and yearly care reminders.
-- Additive only. SalaryBox tables are not touched.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, permissions, alerts, file types
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('service.respond_hours', '24', 'Hours within which the owner must call the customer about a new service ticket'),
  ('service.resolve_days', '{"normal": 7, "urgent": 3}', 'Days to resolve a service ticket, by priority'),
  ('service.escalate_hours', '24', 'Hours between escalation steps of a late ticket (owner, then Operations, then the GM)'),
  ('service.care_reminder', 'true', 'Remind the salesperson to call for yearly care on each delivery anniversary'),
  ('service.reopen_days', '30', 'Days after resolving during which a ticket can be reopened')
on conflict (key) do nothing;

insert into public.role_template_permissions (role_template_id, module_code, action, scope)
select rt.id, g.module_code, a.action, g.scope
from (values
  ('sales_head', 'service', array['view', 'create', 'edit'], 'team'),
  ('bdm', 'service', array['view', 'create', 'edit'], 'team'),
  ('store_manager', 'service', array['view', 'create', 'edit'], 'branch'),
  ('asst_store_manager', 'service', array['view', 'create', 'edit'], 'own'),
  ('field_sales', 'service', array['view', 'create', 'edit'], 'own'),
  ('qc_supervisor', 'service', array['view', 'edit'], 'all'),
  ('logistics_manager', 'service', array['view', 'create', 'edit'], 'all'),
  ('accountant', 'service', array['view'], 'all'),
  ('purchase_manager', 'service', array['view'], 'all'),
  ('stores_keeper', 'service', array['view'], 'all')
) as g(code, module_code, actions, scope)
join public.role_templates rt on rt.code = g.code
cross join unnest(g.actions) as a(action)
on conflict do nothing;

insert into public.attachment_entity_types (entity_type, module_code, table_name) values
  ('service_ticket', 'service', null)
on conflict (entity_type) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('service.new', 'service', 'New service ticket', 'A customer of yours needs help with a delivered order', false, 190),
  ('service.check_cover', 'service', 'Check warranty cover', 'A service ticket waits for the warranty check from its photos', false, 191),
  ('service.disputed', 'service', 'Warranty decision disputed', 'A salesperson disagrees with a warranty decision', false, 192),
  ('service.charge_accepted', 'service', 'Repair charge accepted', 'A customer accepted a repair charge; collect the payment', false, 193),
  ('service.late', 'service', 'Service ticket late', 'A service ticket missed its call-back or fix deadline', true, 194),
  ('service.care_due', 'service', 'Yearly care call', 'A customer''s order turns a year older: call about care and re-cushioning', false, 195),
  ('service.visit', 'service', 'Service visit planned', 'A service visit is planned for your team', false, 196)
on conflict (key) do nothing;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('service.new', 'owner', null, '{in_app,push}'),
  ('service.check_cover', 'role', 'qc_supervisor', '{in_app,push}'),
  ('service.disputed', 'role', 'om', '{in_app,push}'),
  ('service.charge_accepted', 'owner', null, '{in_app,push}'),
  ('service.charge_accepted', 'role', 'accountant', '{in_app}'),
  ('service.late', 'owner', null, '{in_app,push}'),
  ('service.care_due', 'owner', null, '{in_app}'),
  ('service.visit', 'owner', null, '{in_app,push}')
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
   'credit_note', 'refund', 'service'));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- What we charge for work not covered by warranty. Prices include GST.
create table if not exists public.service_rates (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null,
  unit text not null default 'job',
  rate numeric(12,2) not null check (rate >= 0),
  gst_rate numeric(5,2) not null default 18 check (gst_rate in (0, 5, 12, 18, 28)),
  hsn text,
  active boolean not null default true,
  sort int not null default 100,
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);

insert into public.service_rates (code, name, unit, rate, gst_rate, hsn, sort) values
  ('VISIT_CITY', 'Service visit within the city', 'visit', 1000, 18, '9987', 10),
  ('VISIT_OUT', 'Service visit outside the city (per km both ways)', 'km', 15, 18, '9987', 20),
  ('LABOUR_HR', 'Repair work', 'hour', 500, 18, '9987', 30),
  ('RECUSHION', 'Re-cushioning, per seat (fabric charged separately)', 'seat', 2500, 18, '9401', 40),
  ('REWEAVE', 'Re-weaving wicker or rope', 'sq ft', 450, 18, '9401', 50),
  ('RECOAT', 'Powder coating touch-up', 'piece', 1200, 18, '9987', 60)
on conflict (code) do nothing;

create table if not exists public.service_tickets (
  id uuid primary key default gen_random_uuid(),
  number text unique,
  order_id uuid not null references public.orders(id) on delete restrict,
  order_line_id uuid references public.order_lines(id) on delete set null,
  contact_id uuid references public.contacts(id) on delete set null,
  brand_id uuid references public.brands(id) on delete set null,
  kind text not null check (kind in ('transit_damage', 'defect', 'installation', 'wear', 'care', 'low_rating', 'other')),
  source text not null check (source in ('staff', 'customer_link', 'damage_report', 'install_issue', 'rating', 'partner')),
  report_id uuid references public.customer_reports(id) on delete set null,
  title text not null,
  body text,
  priority text not null default 'normal' check (priority in ('normal', 'urgent')),
  owner_id uuid references public.profiles(id) on delete set null,
  status text not null default 'open'
    check (status in ('open', 'cover_check', 'waiting_customer', 'to_fix', 'resolved', 'cancelled')),
  -- warranty
  warranty jsonb,                       -- what the system found: pieces, parts, until dates, in_warranty
  in_warranty boolean,                  -- the system's suggestion
  cover text check (cover in ('covered', 'not_covered', 'goodwill')),
  cover_by uuid references public.profiles(id) on delete set null,
  cover_at timestamptz,
  cover_note text,
  disputed_at timestamptz,
  dispute_note text,
  -- charge for work not covered
  charge_status text not null default 'none'
    check (charge_status in ('none', 'quoted', 'accepted', 'declined', 'paid', 'waived')),
  charge_total numeric(12,2) not null default 0,
  charge_sent_at timestamptz,
  charge_reply_at timestamptz,
  charge_reply_by text,                 -- 'customer link' or the staff member who recorded it
  paid_amount numeric(12,2) not null default 0,
  paid_on date,
  paid_mode text check (paid_mode in ('upi', 'bank', 'cash', 'card', 'cheque', 'razorpay')),
  paid_ref text,
  waived_by uuid references public.profiles(id) on delete set null,
  waive_reason text,
  -- visit
  visit_on date,
  visit_slot text check (visit_slot in ('morning', 'afternoon', 'full_day')),
  visit_team_id uuid references public.install_teams(id) on delete set null,
  visit_note text,
  -- deadlines
  respond_by timestamptz not null,
  due_at timestamptz not null,
  first_response_at timestamptz,
  escalation_level int not null default 0,
  escalated_at timestamptz,
  -- end
  resolved_at timestamptz,
  resolved_by uuid references public.profiles(id) on delete set null,
  resolution text,
  cancelled_reason text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists service_tickets_order on public.service_tickets (order_id);
create index if not exists service_tickets_owner on public.service_tickets (owner_id, status);
create index if not exists service_tickets_open on public.service_tickets (status, due_at) where status not in ('resolved', 'cancelled');
create unique index if not exists service_tickets_report on public.service_tickets (report_id) where report_id is not null;

-- Charge lines (repair, visit, spare) and spare parts to arrange.
create table if not exists public.service_ticket_lines (
  id uuid primary key default gen_random_uuid(),
  ticket_id uuid not null references public.service_tickets(id) on delete cascade,
  sort int not null default 0,
  kind text not null check (kind in ('work', 'spare')),
  rate_id uuid references public.service_rates(id) on delete set null,
  product_id uuid references public.products(id) on delete set null,
  description text not null,
  shade text,                           -- fabric or rope shade code to match the original piece
  qty numeric(10,2) not null default 1 check (qty > 0),
  rate numeric(12,2) not null default 0 check (rate >= 0),   -- including GST; 0 when covered
  gst_rate numeric(5,2) not null default 18,
  amount numeric(12,2) not null default 0,
  spare_status text check (spare_status in ('to_arrange', 'ordered', 'ready', 'fitted')),
  updated_at timestamptz not null default now()
);
create index if not exists service_ticket_lines_ticket on public.service_ticket_lines (ticket_id, sort);

create table if not exists public.service_ticket_events (
  id uuid primary key default gen_random_uuid(),
  ticket_id uuid not null references public.service_tickets(id) on delete cascade,
  kind text not null,
  body text,
  by_user uuid references public.profiles(id) on delete set null,
  by_name text,
  created_at timestamptz not null default now()
);
create index if not exists service_ticket_events_ticket on public.service_ticket_events (ticket_id, created_at);

-- One yearly care reminder per order and year.
create table if not exists public.service_care_reminders (
  order_id uuid not null references public.orders(id) on delete cascade,
  year_no int not null,
  sent_at timestamptz not null default now(),
  called_at timestamptz,
  called_by uuid references public.profiles(id) on delete set null,
  note text,
  primary key (order_id, year_no)
);

do $$
declare t text;
begin
  foreach t in array array['service_rates', 'service_tickets', 'service_ticket_lines', 'service_ticket_events',
                           'service_care_reminders'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Helpers
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Operations, the GM and the MD manage every ticket.
create or replace function public.os_service_manager()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or public.os_is_ops_manager()
    or coalesce(public.os_has_permission('service', 'approve'), false));
$$;

-- Who decides warranty cover: the QC Supervisor, or a manager.
create or replace function public.os_service_cover_checker()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_service_manager() or coalesce(public.os_my_role_code() in ('qc_supervisor', 'factory_manager'), false));
$$;

create or replace function public.os_service_visible(p_ticket uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and exists (select 1 from public.service_tickets t where t.id = p_ticket and (
    t.owner_id = auth.uid() or public.os_service_manager()
    or coalesce(public.os_permission_scope('service', 'view') = 'all', false)
    or (coalesce(public.os_has_permission('service', 'view'), false) and public.os_order_money_viewer(t.order_id))
    or (t.visit_team_id is not null and public.os_install_member(t.visit_team_id))));
$$;

-- Owner or a manager may work the ticket; sales managers over the owner too.
create or replace function public.os_service_worker(p_ticket uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and exists (select 1 from public.service_tickets t join public.orders o on o.id = t.order_id
    where t.id = p_ticket and (t.owner_id = auth.uid() or public.os_service_manager()
      or coalesce(public.os_my_role_code() = 'logistics_manager', false)
      or (coalesce(public.os_has_permission('service', 'edit'), false)
          and public.os_can_see_owned('sales.orders', t.owner_id, o.brand_id))));
$$;

create or replace function public.os_service_event(p_ticket uuid, p_kind text, p_body text, p_name text default null)
returns void language sql security definer set search_path = public as $$
  insert into public.service_ticket_events (ticket_id, kind, body, by_user, by_name)
  values (p_ticket, p_kind, p_body, auth.uid(), coalesce(p_name, (select full_name from public.profiles where id = auth.uid())));
  update public.service_tickets set updated_at = now() where id = p_ticket;
$$;

-- Warranty of one ticket: the pieces of the order (or the one piece) with their parts and end dates.
create or replace function public.os_service_warranty(p_order uuid, p_line uuid, p_on date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  w jsonb := public.os_order_warranty(p_order);
  v_pieces jsonb;
begin
  if w is null then return null; end if;
  select coalesce(jsonb_agg(p), '[]') into v_pieces from jsonb_array_elements(w->'pieces') p
  where p_line is null or (p->>'line_id')::uuid = p_line;
  return jsonb_build_object('starts_on', w->'starts_on', 'pieces', v_pieces,
    'in_warranty', case when w->>'starts_on' is null then null else exists (
      select 1 from jsonb_array_elements(v_pieces) p, jsonb_array_elements(p->'parts') x
      where (x->>'until')::date >= p_on) end);
end;
$$;

-- Ticket totals from its lines.
create or replace function public.os_service_recalc(p_ticket uuid)
returns void language sql security definer set search_path = public as $$
  update public.service_ticket_lines set amount = round(qty * rate, 2) where ticket_id = p_ticket;
  update public.service_tickets t set charge_total = coalesce((select sum(amount) from public.service_ticket_lines where ticket_id = t.id), 0),
    updated_at = now() where t.id = p_ticket;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Opening tickets
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Shared by staff, the customer link and the automatic sources. No permission check here.
create or replace function public.os_service_open(p_order uuid, p_line uuid, p_kind text, p_source text, p_title text, p_body text,
                                                  p_priority text, p_report uuid, p_by_name text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  v_id uuid;
  v_pri text := coalesce(p_priority, case when p_kind = 'transit_damage' then 'urgent' else 'normal' end);
  v_days int;
  v_w jsonb;
  v_num text;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'Order not found'; end if;
  if p_line is not null and not exists (select 1 from public.order_lines where id = p_line and order_id = o.id) then
    raise exception 'That piece is not on this order';
  end if;
  v_days := coalesce((select (value->>v_pri)::int from public.os_settings where key = 'service.resolve_days'),
                     case v_pri when 'urgent' then 3 else 7 end);
  v_w := public.os_service_warranty(o.id, p_line, public.os_today());
  v_num := public.next_document_number('service_ticket', (select code from public.brands where id = o.brand_id), public.os_today());
  insert into public.service_tickets (number, order_id, order_line_id, contact_id, brand_id, kind, source, report_id, title, body,
    priority, owner_id, warranty, in_warranty, respond_by, due_at, created_by)
  values (v_num, o.id, p_line, o.contact_id, o.brand_id, p_kind, p_source, p_report, left(trim(p_title), 200),
    nullif(left(trim(coalesce(p_body, '')), 2000), ''), v_pri, o.salesperson_id, v_w, (v_w->>'in_warranty')::boolean,
    now() + make_interval(hours => public.os_setting_num('service.respond_hours', 24)::int),
    now() + make_interval(days => v_days), auth.uid())
  returning id into v_id;
  insert into public.service_ticket_events (ticket_id, kind, body, by_user, by_name)
  values (v_id, 'opened', left(trim(p_title), 200), auth.uid(),
          coalesce(p_by_name, (select full_name from public.profiles where id = auth.uid()), 'System'));
  perform public.os_order_event(o.id, 'service', 'Service ticket ' || v_num || ': ' || left(trim(p_title), 150));
  perform public.os_notify('service.new', 'Service ticket ' || v_num || ' · ' || coalesce(o.number, 'order'),
    left(trim(p_title), 200) || case when v_pri = 'urgent' then ' · urgent' else '' end, '/service/' || v_id,
    o.salesperson_id, 'service_ticket', v_id);
  return v_id;
end;
$$;

create or replace function public.os_service_create(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_order uuid := nullif(p->>'order_id', '')::uuid;
  v_kind text := coalesce(nullif(p->>'kind', ''), 'other');
begin
  if auth.uid() is null then raise exception 'Sign in first' using errcode = '42501'; end if;
  if not (public.os_service_manager() or coalesce(public.os_has_permission('service', 'create'), false)
          or public.os_order_money_viewer(v_order)) then
    raise exception 'You cannot open service tickets' using errcode = '42501';
  end if;
  if v_order is null or not exists (select 1 from public.orders where id = v_order and status <> 'cancelled') then
    raise exception 'Pick the order';
  end if;
  if not (public.os_service_manager() or public.os_order_money_viewer(v_order)
          or coalesce(public.os_permission_scope('service', 'create') = 'all', false)) then
    raise exception 'You cannot open a ticket on this order' using errcode = '42501';
  end if;
  if v_kind not in ('transit_damage', 'defect', 'installation', 'wear', 'care', 'other') then raise exception 'Pick what kind of problem'; end if;
  if nullif(trim(p->>'title'), '') is null then raise exception 'Write the problem in one line'; end if;
  return public.os_service_open(v_order, nullif(p->>'line_id', '')::uuid, v_kind, 'staff', p->>'title', p->>'body',
    case when p->>'priority' = 'urgent' then 'urgent' end, null, null);
end;
$$;

-- Customer reports from 5b (transit damage, installation problems, ratings of 3 or less) open a ticket by themselves.
create or replace function public.os_customer_report_ticket()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.kind = 'damage' then
    perform public.os_service_open(new.order_id, null, 'transit_damage', 'damage_report', 'Damage reported on delivery', new.body,
      'urgent', new.id, coalesce(new.reporter_name, 'Customer'));
  elsif new.kind = 'install_issue' then
    perform public.os_service_open(new.order_id, null, 'installation', 'install_issue', 'Problem found at installation', new.body,
      null, new.id, coalesce(new.reporter_name, 'Installer'));
  elsif new.kind = 'feedback' and new.rating is not null and new.rating <= 3 then
    perform public.os_service_open(new.order_id, null, 'low_rating', 'rating', 'Customer rated us ' || new.rating || ' of 5', new.body,
      null, new.id, coalesce(new.reporter_name, 'Customer'));
  end if;
  return new;
end;
$$;

drop trigger if exists customer_reports_ticket on public.customer_reports;
create trigger customer_reports_ticket after insert on public.customer_reports
for each row execute function public.os_customer_report_ticket();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Working a ticket
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_service_act(p_id uuid, p_action text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  t public.service_tickets;
  o public.orders;
  v_note text := nullif(trim(coalesce(p->>'note', '')), '');
  v_l jsonb;
  v_rate public.service_rates;
  v_sort int := 0;
  v_cover text;
  v_amt numeric;
begin
  p := coalesce(p, '{}');
  select * into t from public.service_tickets where id = p_id for update;
  if t.id is null or not public.os_service_visible(t.id) then raise exception 'Ticket not found'; end if;
  select * into o from public.orders where id = t.order_id;
  if t.status = 'cancelled' then raise exception 'This ticket is cancelled'; end if;
  if t.status = 'resolved' and p_action not in ('reopen', 'note', 'paid') then raise exception 'This ticket is resolved; reopen it first'; end if;

  if p_action = 'note' then
    if v_note is null then raise exception 'Write the note'; end if;
    perform public.os_service_event(t.id, 'note', v_note);

  elsif p_action = 'called' then
    if not public.os_service_worker(t.id) then raise exception 'Only the owner or Operations can do this' using errcode = '42501'; end if;
    if v_note is null then raise exception 'Write what the customer said'; end if;
    update public.service_tickets set first_response_at = coalesce(first_response_at, now()) where id = t.id;
    perform public.os_service_event(t.id, 'called', v_note);

  elsif p_action = 'to_check' then
    if not public.os_service_worker(t.id) then raise exception 'Only the owner or Operations can do this' using errcode = '42501'; end if;
    if t.cover is not null then raise exception 'Cover is already decided'; end if;
    update public.service_tickets set status = 'cover_check', first_response_at = coalesce(first_response_at, now()) where id = t.id;
    perform public.os_service_event(t.id, 'to_check', v_note);
    perform public.os_notify('service.check_cover', 'Check warranty cover · ' || t.number, left(t.title, 200),
      '/service/' || t.id, null, 'service_ticket', t.id);

  elsif p_action = 'cover' then
    -- The QC Supervisor (or a manager) decides from the photos. A disputed ticket is settled by a manager only.
    v_cover := p->>'cover';
    if v_cover not in ('covered', 'not_covered', 'goodwill') then raise exception 'Pick covered, not covered or free as goodwill'; end if;
    if t.disputed_at is not null and t.cover is not null then
      if not public.os_service_manager() then raise exception 'Operations settles a disputed decision' using errcode = '42501'; end if;
    elsif not public.os_service_cover_checker() then
      raise exception 'Only the QC Supervisor or Operations decides cover' using errcode = '42501';
    end if;
    if v_cover = 'goodwill' and not public.os_service_manager() then raise exception 'Free repair as goodwill needs Operations or the GM'; end if;
    if v_note is null then raise exception 'Write why'; end if;
    if t.charge_status in ('accepted', 'paid') then raise exception 'The customer has already accepted a charge'; end if;
    update public.service_tickets set cover = v_cover, cover_by = auth.uid(), cover_at = now(), cover_note = v_note,
      status = case when v_cover = 'not_covered' then 'waiting_customer' else 'to_fix' end,
      disputed_at = case when t.disputed_at is not null then null else disputed_at end,
      charge_status = case when v_cover <> 'not_covered' then 'none' else charge_status end
    where id = t.id;
    if v_cover <> 'not_covered' then
      update public.service_ticket_lines set rate = 0 where ticket_id = t.id;
      perform public.os_service_recalc(t.id);
    end if;
    perform public.os_service_event(t.id, 'cover',
      case v_cover when 'covered' then 'Covered by warranty' when 'goodwill' then 'Free repair as goodwill' else 'Not covered' end
      || case when t.disputed_at is not null then ' (dispute settled)' else '' end || ': ' || v_note);

  elsif p_action = 'dispute' then
    if not public.os_service_worker(t.id) then raise exception 'Only the owner can dispute' using errcode = '42501'; end if;
    if t.cover is null then raise exception 'Cover is not decided yet'; end if;
    if t.disputed_at is not null then raise exception 'Already waiting for Operations'; end if;
    if v_note is null then raise exception 'Write why you disagree'; end if;
    update public.service_tickets set disputed_at = now(), dispute_note = v_note, status = 'cover_check' where id = t.id;
    perform public.os_service_event(t.id, 'dispute', v_note);
    perform public.os_notify('service.disputed', 'Warranty decision disputed · ' || t.number, v_note, '/service/' || t.id,
      null, 'service_ticket', t.id);

  elsif p_action = 'lines' then
    -- Replace the charge and spare lines (owner or manager). Covered tickets keep every rate at 0.
    if not public.os_service_worker(t.id) then raise exception 'Only the owner or Operations can do this' using errcode = '42501'; end if;
    if t.charge_status in ('quoted', 'accepted', 'paid') then raise exception 'The charge was sent; take it back first'; end if;
    delete from public.service_ticket_lines where ticket_id = t.id;
    for v_l in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
      v_sort := v_sort + 1;
      v_rate := null;
      if nullif(v_l->>'rate_id', '') is not null then
        select * into v_rate from public.service_rates where id = (v_l->>'rate_id')::uuid;
      end if;
      if coalesce(nullif(trim(v_l->>'description'), ''), v_rate.name) is null then raise exception 'Line %: write what it is', v_sort; end if;
      insert into public.service_ticket_lines (ticket_id, sort, kind, rate_id, product_id, description, shade, qty, rate, gst_rate, spare_status)
      values (t.id, v_sort, case when v_l->>'kind' = 'spare' then 'spare' else 'work' end, v_rate.id,
        nullif(v_l->>'product_id', '')::uuid, coalesce(nullif(left(trim(v_l->>'description'), 300), ''), v_rate.name),
        nullif(left(trim(coalesce(v_l->>'shade', '')), 120), ''),
        greatest(coalesce(nullif(v_l->>'qty', '')::numeric, 1), 0.01),
        case when t.cover in ('covered', 'goodwill') then 0
             else greatest(coalesce(nullif(v_l->>'rate', '')::numeric, v_rate.rate, 0), 0) end,
        coalesce(nullif(v_l->>'gst_rate', '')::numeric, v_rate.gst_rate, 18),
        case when v_l->>'kind' = 'spare' then 'to_arrange' end);
    end loop;
    perform public.os_service_recalc(t.id);
    perform public.os_service_event(t.id, 'lines', v_sort || ' line(s) saved');

  elsif p_action = 'send_charge' then
    if not public.os_service_worker(t.id) then raise exception 'Only the owner or Operations can do this' using errcode = '42501'; end if;
    if t.cover is distinct from 'not_covered' then raise exception 'A charge is only for work not covered by warranty'; end if;
    if t.charge_total <= 0 then raise exception 'Add the charge lines first'; end if;
    if t.charge_status not in ('none', 'declined') then raise exception 'The charge is already with the customer'; end if;
    update public.service_tickets set charge_status = 'quoted', charge_sent_at = now(), charge_reply_at = null, charge_reply_by = null,
      status = 'waiting_customer' where id = t.id;
    perform public.os_service_event(t.id, 'charge_sent', 'Repair charge ₹' || to_char(t.charge_total, 'FM99,99,99,990') || ' sent to the customer');

  elsif p_action = 'charge_reply' then
    -- Recorded by staff when the customer answers by phone; the customer can also answer on their link.
    if not public.os_service_worker(t.id) then raise exception 'Only the owner or Operations can do this' using errcode = '42501'; end if;
    if t.charge_status <> 'quoted' then raise exception 'No charge is waiting for an answer'; end if;
    if p->>'answer' not in ('accepted', 'declined') then raise exception 'Pick accepted or declined'; end if;
    if v_note is null then raise exception 'Write how the customer answered'; end if;
    perform public.os_service_charge_answer(t.id, p->>'answer', (select full_name from public.profiles where id = auth.uid()), v_note);

  elsif p_action = 'take_back' then
    if not public.os_service_worker(t.id) then raise exception 'Only the owner or Operations can do this' using errcode = '42501'; end if;
    if t.charge_status not in ('quoted', 'accepted') or t.paid_amount > 0 then raise exception 'Nothing to take back'; end if;
    update public.service_tickets set charge_status = 'none', charge_sent_at = null, charge_reply_at = null, charge_reply_by = null
    where id = t.id;
    perform public.os_service_event(t.id, 'charge_back', coalesce(v_note, 'Charge taken back to change it'));

  elsif p_action = 'waive' then
    if not public.os_is_top_exec() then raise exception 'Only the GM or MD can waive a charge' using errcode = '42501'; end if;
    if t.charge_status not in ('quoted', 'accepted', 'declined') then raise exception 'There is no charge to waive'; end if;
    if v_note is null then raise exception 'Write the reason'; end if;
    update public.service_tickets set charge_status = 'waived', waived_by = auth.uid(), waive_reason = v_note, status = 'to_fix'
    where id = t.id;
    perform public.os_service_event(t.id, 'waived', 'Charge waived: ' || v_note);

  elsif p_action = 'paid' then
    if not (public.os_accounts_staff() or public.os_is_top_exec()) then
      raise exception 'Accounts records payments' using errcode = '42501';
    end if;
    if t.charge_status not in ('accepted', 'quoted') then raise exception 'There is no accepted charge to pay'; end if;
    v_amt := nullif(p->>'amount', '')::numeric;
    if v_amt is null or v_amt <= 0 then raise exception 'Enter the amount received'; end if;
    if p->>'mode' not in ('upi', 'bank', 'cash', 'card', 'cheque', 'razorpay') then raise exception 'Pick how it was paid'; end if;
    if p->>'mode' <> 'cash' and nullif(trim(p->>'ref'), '') is null then raise exception 'Enter the payment reference'; end if;
    update public.service_tickets set paid_amount = paid_amount + v_amt, paid_on = coalesce(nullif(p->>'on', '')::date, public.os_today()),
      paid_mode = p->>'mode', paid_ref = nullif(trim(p->>'ref'), ''),
      charge_status = case when paid_amount + v_amt >= charge_total then 'paid' else 'accepted' end,
      charge_reply_at = coalesce(charge_reply_at, now()),
      status = case when status = 'resolved' then status else 'to_fix' end
    where id = t.id;
    perform public.os_service_event(t.id, 'paid', '₹' || to_char(v_amt, 'FM99,99,99,990') || ' received by ' || (p->>'mode'));

  elsif p_action = 'plan' then
    if not (public.os_service_worker(t.id) or public.os_install_planner()) then
      raise exception 'Only the owner, Logistics or Operations can plan a visit' using errcode = '42501';
    end if;
    if nullif(p->>'visit_on', '') is null then raise exception 'Pick the visit date'; end if;
    if (p->>'visit_on')::date < public.os_today() then raise exception 'The visit date has passed'; end if;
    update public.service_tickets set visit_on = (p->>'visit_on')::date, visit_slot = nullif(p->>'slot', ''),
      visit_team_id = nullif(p->>'team_id', '')::uuid, visit_note = v_note,
      status = case when status in ('open', 'waiting_customer') and (cover is not null or charge_status in ('paid', 'waived')) then 'to_fix'
                    else status end
    where id = t.id;
    perform public.os_service_event(t.id, 'visit', 'Visit on ' || to_char((p->>'visit_on')::date, 'DD Mon')
      || coalesce(' (' || (p->>'slot') || ')', '')
      || coalesce(' · ' || (select name from public.install_teams where id = nullif(p->>'team_id', '')::uuid), ''));
    if nullif(p->>'team_id', '') is not null then
      perform public.os_notify('service.visit', 'Service visit · ' || to_char((p->>'visit_on')::date, 'DD Mon') || ' · ' || coalesce(o.site_city, ''),
        left(t.title, 200), '/service/' || t.id, (select lead_id from public.install_teams where id = (p->>'team_id')::uuid),
        'service_ticket', t.id);
    end if;

  elsif p_action = 'spare' then
    -- Stores, Purchase or the owner moves a spare part along.
    if not (public.os_service_worker(t.id) or coalesce(public.os_has_permission('purchase', 'edit'), false)
            or coalesce(public.os_has_permission('inventory', 'edit'), false)) then
      raise exception 'You cannot update spares' using errcode = '42501';
    end if;
    if p->>'status' not in ('to_arrange', 'ordered', 'ready', 'fitted') then raise exception 'Pick the spare part status'; end if;
    update public.service_ticket_lines set spare_status = p->>'status', updated_at = now()
    where id = nullif(p->>'line_id', '')::uuid and ticket_id = t.id and kind = 'spare';
    if not found then raise exception 'Spare part not found'; end if;
    perform public.os_service_event(t.id, 'spare', (select description from public.service_ticket_lines where id = (p->>'line_id')::uuid)
      || ': ' || case p->>'status' when 'to_arrange' then 'to arrange' when 'ordered' then 'ordered' when 'ready' then 'ready'
                     else 'fitted' end);

  elsif p_action = 'resolve' then
    if not (public.os_service_worker(t.id) or (t.visit_team_id is not null and public.os_install_member(t.visit_team_id))) then
      raise exception 'Only the owner, the visiting team or Operations can resolve' using errcode = '42501';
    end if;
    if v_note is null then raise exception 'Write what was done'; end if;
    if t.kind not in ('low_rating', 'care') and t.cover is null and t.charge_status = 'none' and coalesce(p->>'no_fix', '') <> 'true' then
      raise exception 'Decide the warranty cover first, or mark that no repair was needed';
    end if;
    if t.charge_status in ('quoted', 'accepted') and t.paid_amount < t.charge_total then
      raise exception 'The repair charge is not paid yet; collect it or ask the GM to waive it';
    end if;
    if exists (select 1 from public.service_ticket_lines where ticket_id = t.id and kind = 'spare' and spare_status <> 'fitted') then
      raise exception 'Mark every spare part fitted first';
    end if;
    update public.service_tickets set status = 'resolved', resolved_at = now(), resolved_by = auth.uid(), resolution = v_note,
      first_response_at = coalesce(first_response_at, now())
    where id = t.id;
    perform public.os_service_event(t.id, 'resolved', v_note);
    if t.report_id is not null then
      update public.customer_reports set status = 'handled', handled_by = auth.uid(), handled_at = now(),
        handled_note = 'Service ticket ' || t.number || ': ' || v_note
      where id = t.report_id and status = 'open';
    end if;
    perform public.os_order_event(t.order_id, 'service', 'Service ticket ' || t.number || ' resolved: ' || left(v_note, 150));

  elsif p_action = 'reopen' then
    if not public.os_service_worker(t.id) then raise exception 'Only the owner or Operations can reopen' using errcode = '42501'; end if;
    if t.status <> 'resolved' then raise exception 'This ticket is not resolved'; end if;
    if t.resolved_at < now() - make_interval(days => public.os_setting_num('service.reopen_days', 30)::int) then
      raise exception 'Too long since it was resolved; open a new ticket';
    end if;
    if v_note is null then raise exception 'Write why'; end if;
    update public.service_tickets set status = 'to_fix', resolved_at = null, resolved_by = null, resolution = null,
      due_at = greatest(due_at, now() + interval '3 days'), escalation_level = 0 where id = t.id;
    perform public.os_service_event(t.id, 'reopened', v_note);

  elsif p_action = 'reassign' then
    if not (public.os_service_manager() or coalesce(public.os_has_permission('sales.leads', 'approve'), false)) then
      raise exception 'Only Operations or a sales manager can hand over a ticket' using errcode = '42501';
    end if;
    if nullif(p->>'owner_id', '') is null or not exists (select 1 from public.profiles where id = (p->>'owner_id')::uuid) then
      raise exception 'Pick the new owner';
    end if;
    update public.service_tickets set owner_id = (p->>'owner_id')::uuid where id = t.id;
    perform public.os_service_event(t.id, 'reassigned', 'Now with ' || (select full_name from public.profiles where id = (p->>'owner_id')::uuid)
      || coalesce(': ' || v_note, ''));
    perform public.os_notify('service.new', 'Service ticket handed to you · ' || t.number, left(t.title, 200), '/service/' || t.id,
      (p->>'owner_id')::uuid, 'service_ticket', t.id);

  elsif p_action = 'priority' then
    if not public.os_service_worker(t.id) then raise exception 'Only the owner or Operations can do this' using errcode = '42501'; end if;
    if p->>'priority' not in ('normal', 'urgent') then raise exception 'Pick normal or urgent'; end if;
    update public.service_tickets set priority = p->>'priority',
      due_at = least(due_at, created_at + make_interval(days => coalesce((select (value->>(p->>'priority'))::int
                 from public.os_settings where key = 'service.resolve_days'), 7)))
    where id = t.id;
    perform public.os_service_event(t.id, 'priority', 'Marked ' || (p->>'priority'));

  elsif p_action = 'cancel' then
    if not public.os_service_manager() then raise exception 'Only Operations or the GM can cancel a ticket' using errcode = '42501'; end if;
    if t.paid_amount > 0 then raise exception 'Money was received on this ticket; resolve it instead'; end if;
    if v_note is null then raise exception 'Write the reason (for example: opened twice)'; end if;
    update public.service_tickets set status = 'cancelled', cancelled_reason = v_note where id = t.id;
    perform public.os_service_event(t.id, 'cancelled', v_note);

  else
    raise exception 'Unknown action';
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- The customer's answer to a repair charge (from their link, or recorded by staff).
create or replace function public.os_service_charge_answer(p_id uuid, p_answer text, p_by text, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare
  t public.service_tickets;
begin
  select * into t from public.service_tickets where id = p_id for update;
  if t.charge_status <> 'quoted' then raise exception 'No charge is waiting for an answer'; end if;
  update public.service_tickets set charge_status = p_answer, charge_reply_at = now(), charge_reply_by = p_by,
    status = case when p_answer = 'accepted' then 'to_fix' else 'waiting_customer' end
  where id = t.id;
  insert into public.service_ticket_events (ticket_id, kind, body, by_user, by_name)
  values (t.id, 'charge_' || p_answer, case when p_answer = 'accepted' then 'Customer accepted the charge' else 'Customer declined the charge' end
    || coalesce(': ' || nullif(trim(p_note), ''), ''), auth.uid(), p_by);
  if p_answer = 'accepted' then
    perform public.os_notify('service.charge_accepted', 'Repair charge accepted · ' || t.number,
      '₹' || to_char(t.charge_total, 'FM99,99,99,990') || ' to collect', '/service/' || t.id, t.owner_id, 'service_ticket', t.id);
  end if;
end;
$$;

create or replace function public.os_service_rate_save(p_id uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := p_id;
begin
  if not public.os_service_manager() then raise exception 'Only Operations or the GM can change service rates' using errcode = '42501'; end if;
  if nullif(trim(p->>'name'), '') is null then raise exception 'Write the name'; end if;
  if nullif(p->>'rate', '') is null or (p->>'rate')::numeric < 0 then raise exception 'Enter the rate'; end if;
  if coalesce(nullif(p->>'gst_rate', '')::numeric, 18) not in (0, 5, 12, 18, 28) then raise exception 'Pick a GST rate'; end if;
  if v_id is null then
    insert into public.service_rates (code, name, unit, rate, gst_rate, hsn, active, sort, updated_by)
    values (coalesce(nullif(upper(trim(p->>'code')), ''), 'R' || to_char(now(), 'YYMMDDHH24MISS')), trim(p->>'name'),
      coalesce(nullif(trim(p->>'unit'), ''), 'job'), (p->>'rate')::numeric, coalesce(nullif(p->>'gst_rate', '')::numeric, 18),
      nullif(trim(p->>'hsn'), ''), coalesce((p->>'active')::boolean, true), coalesce(nullif(p->>'sort', '')::int, 100), auth.uid())
    returning id into v_id;
  else
    update public.service_rates set name = trim(p->>'name'), unit = coalesce(nullif(trim(p->>'unit'), ''), unit),
      rate = (p->>'rate')::numeric, gst_rate = coalesce(nullif(p->>'gst_rate', '')::numeric, gst_rate),
      hsn = nullif(trim(p->>'hsn'), ''), active = coalesce((p->>'active')::boolean, active), updated_by = auth.uid(), updated_at = now()
    where id = v_id;
    if not found then raise exception 'Rate not found'; end if;
  end if;
  return v_id;
end;
$$;

-- The salesperson marks the yearly care call done.
create or replace function public.os_care_called(p_order uuid, p_year int, p_note text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.os_service_manager() or public.os_order_money_viewer(p_order)) then
    raise exception 'You cannot update this order' using errcode = '42501';
  end if;
  if nullif(trim(p_note), '') is null then raise exception 'Write what the customer said'; end if;
  update public.service_care_reminders set called_at = now(), called_by = auth.uid(), note = left(trim(p_note), 500)
  where order_id = p_order and year_no = p_year;
  if not found then raise exception 'Reminder not found'; end if;
  perform public.os_order_event(p_order, 'service', 'Yearly care call done: ' || left(trim(p_note), 150));
end;
$$;

-- Everything on one ticket page.
create or replace function public.os_service_ticket(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  t public.service_tickets;
  o public.orders;
begin
  select * into t from public.service_tickets where id = p_id;
  if t.id is null or not public.os_service_visible(t.id) then return null; end if;
  select * into o from public.orders where id = t.order_id;
  return jsonb_build_object(
    'ticket', to_jsonb(t) || jsonb_build_object(
      'order_number', o.number, 'order_status', o.status, 'delivered_at', o.delivered_at, 'installed_at', o.installed_at,
      'site_city', o.site_city, 'contact_name', (select name from public.contacts where id = t.contact_id),
      'owner_name', (select full_name from public.profiles where id = t.owner_id),
      'cover_by_name', (select full_name from public.profiles where id = t.cover_by),
      'team_name', (select name from public.install_teams where id = t.visit_team_id),
      'line_name', (select coalesce(p.name, l.description) from public.order_lines l left join public.products p on p.id = l.product_id
                    where l.id = t.order_line_id),
      'brand_code', (select code from public.brands where id = t.brand_id)),
    'lines', coalesce((select jsonb_agg(to_jsonb(l) order by l.sort) from public.service_ticket_lines l where l.ticket_id = t.id), '[]'),
    'events', coalesce((select jsonb_agg(jsonb_build_object('kind', e.kind, 'body', e.body, 'by', e.by_name, 'at', e.created_at)
                          order by e.created_at) from public.service_ticket_events e where e.ticket_id = t.id), '[]'),
    'pieces', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'name', coalesce(p.name, l.description), 'qty', l.qty) order by l.sort)
                        from public.order_lines l left join public.products p on p.id = l.product_id
                        where l.order_id = o.id and l.line_kind = 'product'), '[]'),
    'can', jsonb_build_object('work', public.os_service_worker(t.id), 'cover', public.os_service_cover_checker(),
      'manage', public.os_service_manager(), 'waive', public.os_is_top_exec(),
      'pay', public.os_accounts_staff() or public.os_is_top_exec(), 'plan', public.os_service_worker(t.id) or public.os_install_planner(),
      'spares', public.os_service_worker(t.id) or coalesce(public.os_has_permission('purchase', 'edit'), false)
                or coalesce(public.os_has_permission('inventory', 'edit'), false),
      'resolve', public.os_service_worker(t.id) or (t.visit_team_id is not null and public.os_install_member(t.visit_team_id))),
    'company', jsonb_build_object('upi', (select value->>'upi' from public.os_settings where key = 'company.profile')),
    'teams', case when public.os_service_worker(t.id) or public.os_install_planner() then
      coalesce((select jsonb_agg(jsonb_build_object('id', tm.id, 'name', tm.name, 'kind', tm.kind) order by tm.kind desc, tm.name)
                from public.install_teams tm where tm.is_active), '[]') else '[]'::jsonb end);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. The customer's order link: ask for help, see the ticket, answer a repair charge, add photos
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_link_service_view(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  k public.public_links;
  o public.orders;
begin
  k := public.os_link_find(p_token);
  if k.id is null or k.kind <> 'customer' then return null; end if;
  select * into o from public.orders where id = k.ref_id;
  return jsonb_build_object(
    'can_ask', o.delivered_at is not null,
    'pieces', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'name', coalesce(p.name, l.description)) order by l.sort)
                        from public.order_lines l left join public.products p on p.id = l.product_id
                        where l.order_id = o.id and l.line_kind = 'product'), '[]'),
    'tickets', coalesce((select jsonb_agg(jsonb_build_object(
        'id', t.id, 'number', t.number, 'title', t.title, 'status', t.status, 'opened', t.created_at, 'visit_on', t.visit_on,
        'visit_slot', t.visit_slot, 'cover', t.cover, 'resolved_at', t.resolved_at, 'resolution', t.resolution,
        'charge_status', t.charge_status, 'charge_total', t.charge_total, 'paid', t.paid_amount,
        'charge_lines', case when t.charge_status in ('quoted', 'accepted', 'paid') then
          (select coalesce(jsonb_agg(jsonb_build_object('description', l.description, 'qty', l.qty, 'amount', l.amount) order by l.sort), '[]')
           from public.service_ticket_lines l where l.ticket_id = t.id and l.amount > 0) end)
        order by t.created_at desc)
      from public.service_tickets t where t.order_id = o.id and t.status <> 'cancelled' and t.kind <> 'low_rating'), '[]'));
end;
$$;

create or replace function public.os_link_service(p_token text, p_action text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.public_links;
  o public.orders;
  t public.service_tickets;
  v_id uuid;
  v_kind text;
begin
  k := public.os_link_find(p_token);
  if k.id is null or k.kind <> 'customer' then raise exception 'This link has expired or the work is finished'; end if;
  select * into o from public.orders where id = k.ref_id;
  p := coalesce(p, '{}');
  if p_action = 'help' then
    if o.delivered_at is null then raise exception 'You can ask for help once your order is delivered'; end if;
    if nullif(trim(p->>'note'), '') is null then raise exception 'Write what is wrong'; end if;
    if (select count(*) from public.service_tickets where order_id = o.id and source = 'customer_link'
          and created_at > now() - interval '1 day') >= 3 then
      raise exception 'Too many requests today; please call us';
    end if;
    v_kind := case p->>'kind' when 'defect' then 'defect' when 'wear' then 'wear' when 'care' then 'care' else 'other' end;
    v_id := public.os_service_open(o.id,
      (select l.id from public.order_lines l where l.id = nullif(p->>'line_id', '')::uuid and l.order_id = o.id),
      v_kind, 'customer_link',
      case v_kind when 'defect' then 'Something is not working' when 'wear' then 'Wear and tear' when 'care' then 'Care or re-cushioning'
                  else 'Customer asked for help' end
        || coalesce(' · ' || (select coalesce(pr.name, l.description) from public.order_lines l left join public.products pr on pr.id = l.product_id
                              where l.id = nullif(p->>'line_id', '')::uuid and l.order_id = o.id), ''),
      left(trim(p->>'note'), 1000), null, null, 'Customer');
    return jsonb_build_object('ok', true, 'ticket_id', v_id, 'number', (select number from public.service_tickets where id = v_id));
  elsif p_action in ('accept_charge', 'decline_charge') then
    select * into t from public.service_tickets where id = nullif(p->>'ticket_id', '')::uuid and order_id = o.id;
    if t.id is null then raise exception 'Ticket not found'; end if;
    if t.charge_status <> 'quoted' then raise exception 'Thank you, your answer is already saved'; end if;
    perform public.os_service_charge_answer(t.id, case when p_action = 'accept_charge' then 'accepted' else 'declined' end, 'Customer',
      nullif(left(trim(coalesce(p->>'note', '')), 500), ''));
    return jsonb_build_object('ok', true);
  end if;
  raise exception 'Unknown action';
end;
$$;

-- Photos and videos: 5b's damage photos, plus photos for a help ticket ('help', ref = the ticket).
create or replace function public.os_link_file_begin(p_token text, p_kind text, p_filename text, p_mime text, p_size bigint, p_ref uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.public_links;
  safe text := regexp_replace(coalesce(nullif(trim(p_filename), ''), 'file'), '[^A-Za-z0-9._-]+', '-', 'g');
  v_entity text;
  v_id uuid;
  v_label text;
  a public.attachments;
begin
  k := public.os_link_find(p_token);
  if k.id is null then raise exception 'This link has expired or the work is finished'; end if;
  if p_size is null or p_size > 15 * 1024 * 1024 then raise exception 'Files can be at most 15 MB'; end if;
  if coalesce(p_mime, '') !~ '^(image/(jpeg|png|webp|heic|heif)|video/(mp4|quicktime)|application/pdf)$' then
    raise exception 'Upload a photo, a short video or a PDF';
  end if;
  if k.kind = 'customer' then
    if p_kind = 'damage' then
      select id into v_id from public.customer_reports where id = p_ref and order_id = k.ref_id and kind = 'damage'
        and created_at > now() - interval '1 day';
      if v_id is null then raise exception 'Report the damage first'; end if;
      v_entity := 'customer_report'; v_label := 'Damage photo';
    elsif p_kind = 'help' then
      select id into v_id from public.service_tickets where id = p_ref and order_id = k.ref_id and status not in ('resolved', 'cancelled');
      if v_id is null then raise exception 'Ask for help first'; end if;
      v_entity := 'service_ticket'; v_label := 'Customer photo';
    else
      raise exception 'Unknown file kind';
    end if;
  else
    v_label := case p_kind when 'before' then 'Before photo' when 'after' then 'After photo' when 'signature' then 'Customer signature'
                           when 'site' then 'Site photo' when 'issue' then 'Problem photo' end;
    if v_label is null then raise exception 'Unknown file kind'; end if;
    v_entity := 'installation'; v_id := k.ref_id;
  end if;
  if (select count(*) from public.attachments where entity_type = v_entity and entity_id = v_id and uploaded_by is null
        and created_at > now() - interval '1 day') >= 30 then
    raise exception 'Too many files today from this link';
  end if;
  insert into public.attachments (entity_type, entity_id, path, filename, mime_type, size_bytes, label, version, status, uploaded_by)
  values (v_entity, v_id, v_entity || '/' || v_id || '/link-' || gen_random_uuid() || '-' || left(safe, 100),
          p_filename, p_mime, p_size, v_label, 1, 'pending', null)
  returning * into a;
  return jsonb_build_object('id', a.id, 'bucket', a.bucket, 'path', a.path);
end;
$$;

create or replace function public.os_link_file_done(p_token text, p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  k public.public_links;
begin
  k := public.os_link_find(p_token);
  if k.id is null then raise exception 'This link has expired or the work is finished'; end if;
  update public.attachments a set status = 'ready'
  where a.id = p_id and a.status = 'pending' and a.uploaded_by is null
    and ((k.kind = 'install_job' and a.entity_type = 'installation' and a.entity_id = k.ref_id)
      or (k.kind = 'customer' and a.entity_type = 'customer_report'
          and a.entity_id in (select r.id from public.customer_reports r where r.order_id = k.ref_id))
      or (k.kind = 'customer' and a.entity_type = 'service_ticket'
          and a.entity_id in (select s.id from public.service_tickets s where s.order_id = k.ref_id)));
  if not found then raise exception 'File not found'; end if;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Daily sweep: late tickets climb the ladder (owner, then Operations, then the GM); yearly care calls
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_service_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  r record;
  v_gap interval := make_interval(hours => public.os_setting_num('service.escalate_hours', 24)::int);
  v_to uuid;
  n_late int := 0;
  n_care int := 0;
  v_years int;
begin
  for r in select t.* from public.service_tickets t
           where t.status not in ('resolved', 'cancelled')
             and ((t.first_response_at is null and t.respond_by < now()) or t.due_at < now())
             and (t.escalated_at is null or t.escalated_at < now() - v_gap)
             and t.escalation_level < 3 loop
    v_to := case r.escalation_level
      when 0 then r.owner_id
      when 1 then (select ua.user_id from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
                   where rt.code = 'om' and ua.is_active limit 1)
      else (select ua.user_id from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
            where rt.code = 'gm' and ua.is_active limit 1) end;
    update public.service_tickets set escalation_level = escalation_level + 1, escalated_at = now() where id = r.id;
    insert into public.service_ticket_events (ticket_id, kind, body, by_name)
    values (r.id, 'late', case when r.first_response_at is null then 'Customer not called back in time' else 'Not fixed by the deadline' end
      || case r.escalation_level when 0 then '' when 1 then ' · told Operations' else ' · told the GM' end, 'System');
    perform public.os_notify('service.late', 'Service ticket late · ' || r.number,
      case when r.first_response_at is null then 'Customer not called back yet' else 'Due ' || to_char(r.due_at at time zone 'Asia/Kolkata', 'DD Mon') end
      || ' · ' || left(r.title, 150), '/service/' || r.id, coalesce(v_to, r.owner_id), 'service_ticket', r.id);
    n_late := n_late + 1;
  end loop;

  if coalesce((select value #>> '{}' from public.os_settings where key = 'service.care_reminder'), 'true') = 'true' then
    for r in select o.id, o.number, o.salesperson_id, o.delivered_at, c.name as contact_name from public.orders o
             left join public.contacts c on c.id = o.contact_id
             where o.delivered_at is not null and o.status <> 'cancelled' and o.delivered_at <= now() - interval '1 year'
               and coalesce(o.imported, false) = false loop
      v_years := extract(year from age(public.os_today(), (r.delivered_at at time zone 'Asia/Kolkata')::date))::int;
      if v_years >= 1 and not exists (select 1 from public.service_care_reminders where order_id = r.id and year_no = v_years) then
        insert into public.service_care_reminders (order_id, year_no) values (r.id, v_years);
        perform public.os_notify('service.care_due', 'Yearly care call · ' || coalesce(r.contact_name, r.number),
          r.number || ' was delivered ' || v_years || ' year' || case when v_years > 1 then 's' else '' end
          || ' ago. Call about care and re-cushioning.', '/service/care', r.salesperson_id, 'order', r.id);
        n_care := n_care + 1;
      end if;
    end loop;
  end if;
  return jsonb_build_object('tickets_late', n_late, 'care_calls', n_care);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Lists the app reads
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace view public.service_ticket_list as
select t.id, t.number, t.order_id, o.number as order_number, t.order_line_id,
       (select coalesce(p.name, l.description) from public.order_lines l left join public.products p on p.id = l.product_id
        where l.id = t.order_line_id) as line_name,
       c.name as contact_name, o.site_city, b.code as brand_code, t.kind, t.source, t.title, t.priority, t.owner_id,
       op.full_name as owner_name, t.status, t.in_warranty, t.cover, t.disputed_at, t.charge_status, t.charge_total, t.paid_amount,
       t.visit_on, t.visit_slot, t.visit_team_id, tm.name as team_name, t.respond_by, t.due_at, t.first_response_at,
       t.escalation_level, t.resolved_at, t.created_at, t.updated_at,
       (t.status not in ('resolved', 'cancelled') and (t.due_at < now() or (t.first_response_at is null and t.respond_by < now()))) as late,
       (select count(*) from public.service_ticket_lines sl where sl.ticket_id = t.id and sl.kind = 'spare'
          and sl.spare_status <> 'fitted') as spares_open,
       (select count(*) from public.attachments a where a.entity_type = 'service_ticket' and a.entity_id = t.id and a.status = 'ready') as files
from public.service_tickets t
join public.orders o on o.id = t.order_id
left join public.contacts c on c.id = t.contact_id
left join public.brands b on b.id = t.brand_id
left join public.profiles op on op.id = t.owner_id
left join public.install_teams tm on tm.id = t.visit_team_id
where public.os_service_visible(t.id);

-- Spare parts waiting, for Stores and Purchase.
create or replace view public.service_spare_list as
select l.id, l.ticket_id, t.number as ticket_number, o.number as order_number, c.name as contact_name, o.site_city,
       l.description, l.shade, l.qty, l.spare_status, l.product_id, t.visit_on, t.status as ticket_status, l.updated_at
from public.service_ticket_lines l
join public.service_tickets t on t.id = l.ticket_id
join public.orders o on o.id = t.order_id
left join public.contacts c on c.id = t.contact_id
where l.kind = 'spare' and t.status not in ('cancelled') and public.os_service_visible(t.id);

create or replace view public.service_rate_list as
select r.id, r.code, r.name, r.unit, r.rate, r.gst_rate, r.hsn, r.active, r.sort, r.updated_at
from public.service_rates r
where auth.uid() is not null and (coalesce(public.os_has_permission('service', 'view'), false) or public.os_service_manager());

create or replace view public.service_care_list as
select cr.order_id, cr.year_no, cr.sent_at, cr.called_at, cr.note, o.number as order_number, c.name as contact_name, o.site_city,
       o.salesperson_id, sp.full_name as salesperson_name, o.delivered_at, cb.full_name as called_by_name
from public.service_care_reminders cr
join public.orders o on o.id = cr.order_id
left join public.contacts c on c.id = o.contact_id
left join public.profiles sp on sp.id = o.salesperson_id
left join public.profiles cb on cb.id = cr.called_by
where auth.uid() is not null and (public.os_service_manager() or public.os_order_money_viewer(o.id));

-- Picker of orders a ticket can be opened on (delivered or dispatched, the user may see them).
create or replace view public.service_order_picker as
select o.id, o.number, c.name as contact_name, o.site_city, o.delivered_at, o.status
from public.orders o left join public.contacts c on c.id = o.contact_id
where o.status <> 'cancelled' and (o.dispatched_at is not null or o.delivered_at is not null or coalesce(o.imported, false))
  and auth.uid() is not null and (public.os_service_manager() or public.os_order_money_viewer(o.id)
       or coalesce(public.os_permission_scope('service', 'create') = 'all', false));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$
declare f text;
begin
  foreach f in array array[
    'os_service_manager()', 'os_service_cover_checker()', 'os_service_visible(uuid)', 'os_service_worker(uuid)',
    'os_service_event(uuid, text, text, text)', 'os_service_warranty(uuid, uuid, date)', 'os_service_recalc(uuid)',
    'os_service_open(uuid, uuid, text, text, text, text, text, uuid, text)', 'os_service_create(jsonb)', 'os_customer_report_ticket()',
    'os_service_act(uuid, text, jsonb)', 'os_service_charge_answer(uuid, text, text, text)', 'os_service_rate_save(uuid, jsonb)',
    'os_care_called(uuid, int, text)', 'os_service_ticket(uuid)', 'os_link_service_view(text)', 'os_link_service(text, text, jsonb)',
    'os_link_file_begin(text, text, text, text, bigint, uuid)', 'os_link_file_done(text, uuid)', 'os_service_sweep()'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
  end loop;
end $$;

grant execute on function public.os_service_manager(), public.os_service_cover_checker(), public.os_service_visible(uuid),
  public.os_service_worker(uuid), public.os_service_create(jsonb), public.os_service_act(uuid, text, jsonb),
  public.os_service_rate_save(uuid, jsonb), public.os_care_called(uuid, int, text), public.os_service_ticket(uuid)
  to authenticated;
grant execute on function public.os_link_service_view(text), public.os_link_service(text, text, jsonb),
  public.os_link_file_begin(text, text, text, text, bigint, uuid), public.os_link_file_done(text, uuid), public.os_service_sweep()
  to service_role;

revoke all on public.service_ticket_list, public.service_spare_list, public.service_rate_list, public.service_care_list,
  public.service_order_picker from public, anon;
grant select on public.service_ticket_list, public.service_spare_list, public.service_rate_list, public.service_care_list,
  public.service_order_picker to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270104100000', 'phase6a_after_sales');

-- ═════ 20270105100000_phase6b_exports.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270105100000') then raise exception 'Step already run: 20270105100000_phase6b_exports.sql is on live. Stop and tell Claude.'; end if; end $guard$;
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

insert into supabase_migrations.schema_migrations (version, name) values ('20270105100000', 'phase6b_exports');

commit;
select 'Step 07 of 10 done' as result;
