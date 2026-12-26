-- Step 50: GST purchase match against GSTR-2B. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270213100000') then raise exception 'Step already run: 20270213100000_gst_purchase_match.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- GST purchase match: our purchase bills against GSTR-2B (GM, 26 Dec 2026).
--
-- Input GST (ITC) can be claimed only on bills that the vendor has filed and that show in our GSTR-2B. Each month Accounts:
--  1. Uploads the GSTR-2B from the GST portal (JSON or Excel).
--  2. Uses our purchase list: the vendor bills in this system, or the purchase register exported from Tally (Excel).
--  3. Presses Match. Every bill lands in one of:
--       Matched            same vendor GSTIN, same bill number, amounts agree (within ₹10)
--       Amounts differ     same bill, but taxable value or tax differs
--       Likely match       same vendor and amount, bill number written differently
--       In 2B, not in our books   the vendor billed us but we have not entered the bill
--       In our books, not in 2B   the vendor has not filed it yet: ITC at risk; follow up with the vendor
--     and 2B lines marked "ITC not available" are flagged.
--  4. Fixes pairs by hand where needed, marks lines as checked, and sends vendors a ready message to file.
-- Accounts, GM and MD only. Additive; nothing is posted to Tally from here.

insert into public.os_settings (key, value, description) values
  ('gst.match_tolerance', '10', 'Amounts within this many rupees count as the same when matching GSTR-2B')
on conflict (key) do nothing;

create table if not exists public.gst_recon_periods (
  period text primary key check (period ~ '^\d{4}-\d{2}$'),
  books_source text not null default 'erp' check (books_source in ('erp', 'tally')),
  matched_at timestamptz,
  matched_by uuid references public.profiles(id) on delete set null,
  note text,
  updated_at timestamptz not null default now()
);

create table if not exists public.gst_recon_files (
  id uuid primary key default gen_random_uuid(),
  period text not null references public.gst_recon_periods(period) on delete cascade,
  source text not null check (source in ('2b', 'tally')),
  filename text,
  rows int not null default 0,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now()
);

create table if not exists public.gst_recon_rows (
  id uuid primary key default gen_random_uuid(),
  period text not null references public.gst_recon_periods(period) on delete cascade,
  source text not null check (source in ('2b', 'tally', 'erp')),
  gstin text,
  party text,
  party_norm text,
  doc_type text not null default 'inv' check (doc_type in ('inv', 'cn', 'dn')),
  doc_no text,
  doc_norm text,
  doc_digits text,
  doc_date date,
  taxable numeric(14,2) not null default 0,
  igst numeric(14,2) not null default 0,
  cgst numeric(14,2) not null default 0,
  sgst numeric(14,2) not null default 0,
  cess numeric(14,2) not null default 0,
  total numeric(14,2),
  itc_available boolean,
  reason text,
  bill_id uuid references public.vendor_bills(id) on delete set null,
  match_id uuid references public.gst_recon_rows(id) on delete set null,
  status text,
  by_hand boolean not null default false,
  checked boolean not null default false,
  note text,
  created_at timestamptz not null default now()
);
create index if not exists gst_recon_rows_p on public.gst_recon_rows (period, source);
create index if not exists gst_recon_rows_g on public.gst_recon_rows (gstin, doc_norm);
alter table public.gst_recon_periods enable row level security;
alter table public.gst_recon_files enable row level security;
alter table public.gst_recon_rows enable row level security;
revoke all on public.gst_recon_periods, public.gst_recon_files, public.gst_recon_rows from anon, authenticated;

create or replace function public.os_gst_user()
returns boolean language sql stable security definer set search_path = public as $$
  select public.os_is_top_exec() or coalesce(public.os_accounts_staff(), false);
$$;

create or replace function public.os_gst_norm_doc(t text)
returns text language sql immutable as $$
  select nullif(regexp_replace(regexp_replace(upper(coalesce(t, '')), '[^A-Z0-9]', '', 'g'), '^0+', ''), '');
$$;
create or replace function public.os_gst_doc_digits(t text)
returns text language sql immutable as $$
  -- the last run of digits, without leading zeros, ignoring a trailing financial year like 24-25 or 2024-25
  select nullif(ltrim((regexp_match(regexp_replace(coalesce(t, ''), '[/\-\s]*(20)?\d{2}\s*-\s*\d{2}\s*$', ''), '(\d+)\D*$'))[1], '0'), '');
$$;
create or replace function public.os_gst_norm_party(t text)
returns text language sql immutable as $$
  select nullif(regexp_replace(regexp_replace(upper(coalesce(t, '')),
    '\m(M/S|MS|PVT|PRIVATE|LTD|LIMITED|LLP|AND|THE|CO|COMPANY|ENTERPRISES?|INDUSTRIES|TRADERS)\M', '', 'g'), '[^A-Z0-9]', '', 'g'), '');
$$;

-- Load the rows of one file (2B or Tally register), already read in the browser. Replaces earlier rows of that source.
create or replace function public.os_gst_load(p_period text, p_source text, p_filename text, p_rows jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare r jsonb; n int := 0;
begin
  if not public.os_gst_user() then raise exception 'Only Accounts, the GM or MD do this' using errcode = '42501'; end if;
  if p_period !~ '^\d{4}-\d{2}$' then raise exception 'Pick the month'; end if;
  if p_source not in ('2b', 'tally') then raise exception 'Unknown file'; end if;
  if jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) = 0 then raise exception 'No bills found in the file'; end if;
  insert into public.gst_recon_periods (period, books_source) values (p_period, case when p_source = 'tally' then 'tally' else 'erp' end)
  on conflict (period) do update set books_source = case when p_source = 'tally' then 'tally' else gst_recon_periods.books_source end, updated_at = now();
  update public.gst_recon_rows set match_id = null, status = null where period = p_period and source <> p_source and match_id in
    (select id from public.gst_recon_rows where period = p_period and source = p_source);
  delete from public.gst_recon_rows where period = p_period and source = p_source;
  for r in select x from jsonb_array_elements(p_rows) x loop
    insert into public.gst_recon_rows (period, source, gstin, party, party_norm, doc_type, doc_no, doc_norm, doc_digits, doc_date, taxable, igst, cgst, sgst, cess, total, itc_available, reason)
    values (p_period, p_source, nullif(upper(btrim(r->>'gstin')), ''), nullif(btrim(r->>'party'), ''), public.os_gst_norm_party(r->>'party'),
            case when r->>'doc_type' in ('cn', 'dn') then r->>'doc_type' else 'inv' end, nullif(btrim(r->>'doc_no'), ''),
            public.os_gst_norm_doc(r->>'doc_no'), public.os_gst_doc_digits(r->>'doc_no'), nullif(r->>'doc_date', '')::date,
            coalesce(public.os_num(r->>'taxable'), 0), coalesce(public.os_num(r->>'igst'), 0), coalesce(public.os_num(r->>'cgst'), 0),
            coalesce(public.os_num(r->>'sgst'), 0), coalesce(public.os_num(r->>'cess'), 0), public.os_num(r->>'total'),
            case when r ? 'itc_available' and r->>'itc_available' <> '' then (r->>'itc_available')::boolean end, nullif(btrim(r->>'reason'), ''));
    n := n + 1;
  end loop;
  insert into public.gst_recon_files (period, source, filename, rows) values (p_period, p_source, p_filename, n);
  return n;
end;
$$;

-- Our books for the month from this system's vendor bills
create or replace function public.os_gst_erp_rows(p_period text)
returns int language plpgsql security definer set search_path = public as $$
declare v_from date := (p_period || '-01')::date; n int;
begin
  delete from public.gst_recon_rows where period = p_period and source = 'erp';
  insert into public.gst_recon_rows (period, source, gstin, party, party_norm, doc_type, doc_no, doc_norm, doc_digits, doc_date, taxable, igst, cgst, sgst, total, bill_id)
  select p_period, 'erp', nullif(upper(c.gstin), ''), c.name, public.os_gst_norm_party(c.name), 'inv', b.vendor_bill_no, public.os_gst_norm_doc(b.vendor_bill_no),
         public.os_gst_doc_digits(b.vendor_bill_no), b.bill_date, b.taxable, b.igst, b.cgst, b.sgst, b.total, b.id
  from public.vendor_bills b left join public.contacts c on c.id = b.vendor_id
  where b.status <> 'cancelled' and b.bill_date >= v_from and b.bill_date < (v_from + interval '1 month')::date
    and (coalesce(b.igst, 0) + coalesce(b.cgst, 0) + coalesce(b.sgst, 0)) > 0;
  get diagnostics n = row_count;
  return n;
end;
$$;

create or replace function public.os_gst_match(p_period text, p_books text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_books text; v_tol numeric := public.os_setting_num('gst.match_tolerance', 10); a record; b record;
begin
  if not public.os_gst_user() then raise exception 'Only Accounts, the GM or MD do this' using errcode = '42501'; end if;
  insert into public.gst_recon_periods (period) values (p_period) on conflict (period) do nothing;
  if p_books in ('erp', 'tally') then update public.gst_recon_periods set books_source = p_books where period = p_period; end if;
  select books_source into v_books from public.gst_recon_periods where period = p_period;
  if not exists (select 1 from public.gst_recon_rows where period = p_period and source = '2b') then raise exception 'Upload the GSTR-2B for this month first'; end if;
  if v_books = 'erp' then perform public.os_gst_erp_rows(p_period); end if;
  if not exists (select 1 from public.gst_recon_rows where period = p_period and source = v_books) then
    raise exception '%', case when v_books = 'tally' then 'Upload the purchase register from Tally for this month first' else 'No vendor bills with GST in this system for this month. Upload the purchase register from Tally instead.' end;
  end if;
  -- keep pairs made by hand; redo the rest
  update public.gst_recon_rows set match_id = null, status = null
  where period = p_period and source in ('2b', v_books) and not by_hand;
  update public.gst_recon_rows x set status = case when abs(x.taxable - y.taxable) <= v_tol and abs((x.igst + x.cgst + x.sgst) - (y.igst + y.cgst + y.sgst)) <= v_tol then 'matched' else 'differs' end
  from public.gst_recon_rows y where x.period = p_period and x.by_hand and y.id = x.match_id;

  -- 1. same GSTIN and the same bill number (as written, or by its number part)
  for a in select * from public.gst_recon_rows where period = p_period and source = '2b' and match_id is null order by doc_date loop
    select * into b from public.gst_recon_rows y
    where y.period = p_period and y.source = v_books and y.match_id is null and y.doc_type = a.doc_type and y.gstin = a.gstin
      and (y.doc_norm = a.doc_norm or (y.doc_digits is not null and y.doc_digits = a.doc_digits and abs(coalesce(y.total, y.taxable) - coalesce(a.total, a.taxable)) <= greatest(v_tol, 0.02 * coalesce(a.total, a.taxable))))
    order by (y.doc_norm = a.doc_norm) desc, abs(y.taxable - a.taxable) limit 1;
    if b.id is not null then
      update public.gst_recon_rows set match_id = b.id, status = case when abs(a.taxable - b.taxable) <= v_tol and abs((a.igst + a.cgst + a.sgst) - (b.igst + b.cgst + b.sgst)) <= v_tol then 'matched' else 'differs' end where id = a.id;
      update public.gst_recon_rows set match_id = a.id, status = (select status from public.gst_recon_rows where id = a.id) where id = b.id;
    end if;
  end loop;
  -- 2. same vendor (GSTIN, or the name when Tally has no GSTIN) and the same amount within 10 days: likely the same bill
  for a in select * from public.gst_recon_rows where period = p_period and source = '2b' and match_id is null order by doc_date loop
    select * into b from public.gst_recon_rows y
    where y.period = p_period and y.source = v_books and y.match_id is null and y.doc_type = a.doc_type
      and (y.gstin = a.gstin or (y.gstin is null and y.party_norm is not null and (y.party_norm = a.party_norm or a.party_norm like y.party_norm || '%' or y.party_norm like a.party_norm || '%')))
      and abs(y.taxable - a.taxable) <= v_tol and abs((a.igst + a.cgst + a.sgst) - (y.igst + y.cgst + y.sgst)) <= v_tol
      and (y.doc_date is null or a.doc_date is null or abs(y.doc_date - a.doc_date) <= 10)
    order by abs(coalesce(y.doc_date, a.doc_date) - a.doc_date) limit 1;
    if b.id is not null then
      update public.gst_recon_rows set match_id = b.id, status = 'likely' where id = a.id;
      update public.gst_recon_rows set match_id = a.id, status = 'likely' where id = b.id;
    end if;
  end loop;
  update public.gst_recon_rows set status = 'only_2b' where period = p_period and source = '2b' and match_id is null;
  update public.gst_recon_rows set status = 'only_books' where period = p_period and source = v_books and match_id is null;
  -- the vendor may have filed it in an earlier or later month's 2B already loaded
  update public.gst_recon_rows y set status = 'other_month', note = coalesce(y.note, 'In GSTR-2B of ' || o.period)
  from public.gst_recon_rows o
  where y.period = p_period and y.source = v_books and y.status = 'only_books' and o.source = '2b' and o.period <> p_period
    and o.gstin = y.gstin and o.doc_norm = y.doc_norm;
  update public.gst_recon_periods set matched_at = now(), matched_by = auth.uid(), updated_at = now() where period = p_period;
  return public.os_gst_summary(p_period);
end;
$$;

create or replace function public.os_gst_summary(p_period text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare pr public.gst_recon_periods;
begin
  if not public.os_gst_user() then raise exception 'Only Accounts, the GM or MD see this' using errcode = '42501'; end if;
  select * into pr from public.gst_recon_periods where period = p_period;
  return jsonb_build_object('period', p_period, 'books_source', coalesce(pr.books_source, 'erp'), 'matched_at', pr.matched_at,
    'tolerance', public.os_setting_num('gst.match_tolerance', 10),
    'files', coalesce((select jsonb_agg(jsonb_build_object('source', source, 'filename', filename, 'rows', rows, 'at', created_at) order by created_at desc)
      from public.gst_recon_files where period = p_period), '[]'),
    'counts', coalesce((select jsonb_object_agg(k, v) from (
      select source || ':' || coalesce(status, 'new') as k, jsonb_build_object('n', count(*), 'tax', round(sum(igst + cgst + sgst + cess), 0)) as v
      from public.gst_recon_rows where period = p_period group by source, status) s), '{}'),
    'itc_2b', (select round(coalesce(sum(igst + cgst + sgst + cess) filter (where doc_type <> 'cn'), 0) - coalesce(sum(igst + cgst + sgst + cess) filter (where doc_type = 'cn'), 0), 0)
               from public.gst_recon_rows where period = p_period and source = '2b' and coalesce(itc_available, true)),
    'itc_not_available', (select count(*) from public.gst_recon_rows where period = p_period and source = '2b' and itc_available = false),
    'at_risk', (select round(coalesce(sum(igst + cgst + sgst + cess), 0), 0) from public.gst_recon_rows
                where period = p_period and source = coalesce(pr.books_source, 'erp') and status = 'only_books'));
end;
$$;

create or replace view public.gst_recon_row_list as
select r.*, m.doc_no as match_doc_no, m.doc_date as match_doc_date, m.taxable as match_taxable,
       (m.igst + m.cgst + m.sgst + m.cess) as match_tax, (r.igst + r.cgst + r.sgst + r.cess) as tax, vb.number as bill_number
from public.gst_recon_rows r
left join public.gst_recon_rows m on m.id = r.match_id
left join public.vendor_bills vb on vb.id = r.bill_id
where public.os_gst_user();

create or replace function public.os_gst_pair(p_a uuid, p_b uuid)
returns void language plpgsql security definer set search_path = public as $$
declare a public.gst_recon_rows; b public.gst_recon_rows; v_tol numeric := public.os_setting_num('gst.match_tolerance', 10); v_status text;
begin
  if not public.os_gst_user() then raise exception 'Only Accounts, the GM or MD do this' using errcode = '42501'; end if;
  select * into a from public.gst_recon_rows where id = p_a for update;
  select * into b from public.gst_recon_rows where id = p_b for update;
  if a.id is null or b.id is null or a.period <> b.period or (a.source = '2b') = (b.source = '2b') then raise exception 'Pick one GSTR-2B line and one of our bills'; end if;
  update public.gst_recon_rows set match_id = null, status = case when source = '2b' then 'only_2b' else 'only_books' end, by_hand = false
  where id in (a.match_id, b.match_id) and id not in (a.id, b.id);
  v_status := case when abs(a.taxable - b.taxable) <= v_tol and abs((a.igst + a.cgst + a.sgst) - (b.igst + b.cgst + b.sgst)) <= v_tol then 'matched' else 'differs' end;
  update public.gst_recon_rows set match_id = b.id, status = v_status, by_hand = true where id = a.id;
  update public.gst_recon_rows set match_id = a.id, status = v_status, by_hand = true where id = b.id;
end;
$$;

create or replace function public.os_gst_unpair(p_row uuid)
returns void language plpgsql security definer set search_path = public as $$
declare a public.gst_recon_rows;
begin
  if not public.os_gst_user() then raise exception 'Only Accounts, the GM or MD do this' using errcode = '42501'; end if;
  select * into a from public.gst_recon_rows where id = p_row;
  update public.gst_recon_rows set match_id = null, by_hand = false, status = case when source = '2b' then 'only_2b' else 'only_books' end
  where id in (a.id, a.match_id);
end;
$$;

create or replace function public.os_gst_mark(p_row uuid, p_checked boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_gst_user() then raise exception 'Only Accounts, the GM or MD do this' using errcode = '42501'; end if;
  update public.gst_recon_rows set checked = p_checked, note = coalesce(nullif(btrim(p_note), ''), note) where id = p_row;
end;
$$;

create or replace function public.os_gst_periods()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('period', p.period, 'books_source', p.books_source, 'matched_at', p.matched_at,
    'open', (select count(*) from public.gst_recon_rows r where r.period = p.period and r.status in ('only_2b', 'only_books', 'differs', 'likely') and not r.checked))
    order by p.period desc), '[]')
  from public.gst_recon_periods p where public.os_gst_user();
$$;

revoke all on function public.os_gst_user(), public.os_gst_load(text, text, text, jsonb), public.os_gst_erp_rows(text), public.os_gst_match(text, text),
  public.os_gst_summary(text), public.os_gst_pair(uuid, uuid), public.os_gst_unpair(uuid), public.os_gst_mark(uuid, boolean, text), public.os_gst_periods() from public, anon;
revoke all on function public.os_gst_erp_rows(text) from authenticated;
grant execute on function public.os_gst_user(), public.os_gst_load(text, text, text, jsonb), public.os_gst_match(text, text),
  public.os_gst_summary(text), public.os_gst_pair(uuid, uuid), public.os_gst_unpair(uuid), public.os_gst_mark(uuid, boolean, text), public.os_gst_periods() to authenticated;
grant select on public.gst_recon_row_list to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270213100000', 'gst_purchase_match');
commit;
-- What it will find (counts only)
select (select count(*) from public.vendor_bills where status <> 'cancelled' and (coalesce(igst,0)+coalesce(cgst,0)+coalesce(sgst,0)) > 0) as vendor_bills_with_gst, (select count(*) from public.contacts where kind = 'vendor' and coalesce(gstin, '') <> '') as vendors_with_gstin, (select count(*) from public.contacts where kind = 'vendor') as vendors;
