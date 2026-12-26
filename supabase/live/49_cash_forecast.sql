-- Step 49: 13-week cash forecast. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270212100000') then raise exception 'Step already run: 20270212100000_cash_forecast.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- 13-week cash forecast (GM, 26 Dec 2026).
--
-- Week by week for the next 13 weeks: money expected in and out, and the bank balance at the end of each week, so a tight
-- week is seen a month ahead, not on the day. Worked out from what the system already records:
--   In, sure:    advances still due on booked orders; payments waiting to be checked; order balances, due a set number of
--                days before the order's expected ready date (balance before dispatch); balances on delivered orders.
--   In, likely:  open enquiries × the salesperson's confidence × the segment's advance %, about a month out (can be switched off).
--   Out:         approved vendor bills on their due date (after TDS); approved purchase orders not billed yet, on delivery date
--                + the vendor's payment days; salaries on salary day (total from SalaryBox, read only); fixed costs entered
--                here (rent, loan EMIs, GST, TDS, PF, electricity) and one-off items.
--   Start:       today's bank and cash balances, typed by Accounts.
-- Only the GM, MD and Accounts see it (it includes the salary total). Monday morning the GM and Accounts are told if any week
-- ahead falls below the minimum balance. Additive; SalaryBox tables are only read.

insert into public.os_settings (key, value, description) values
  ('cash.salary_day', '7', 'Day of the month salaries are paid'),
  ('cash.balance_days_before', '8', 'Order balance is expected this many days before the order is ready'),
  ('cash.include_likely', 'true', 'Show likely money from open enquiries in the cash forecast'),
  ('cash.min_balance', '500000', 'Warn when the bank balance at the end of a week is expected to fall below this (₹)'),
  ('cash.include_imported', 'false', 'Count orders imported from Odoo (their payments are not in the system, so they are left out unless switched on)'),
  ('cash.delivered_balance_days', '14', 'A balance still unpaid on a delivered order is expected this many days from today')
on conflict (key) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('cash.low_ahead', 'accounts', 'Cash tight ahead', 'A week in the next 13 is expected to end below the minimum bank balance', false, 60)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values ('cash.low_ahead', 'role', 'gm', '{in_app,push}'), ('cash.low_ahead', 'role', 'md', '{in_app,push}'),
             ('cash.low_ahead', 'role', 'accountant', '{in_app,push}')) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

create table if not exists public.cash_positions (
  id uuid primary key default gen_random_uuid(),
  account text not null,
  as_on date not null default current_date,
  amount numeric(14,2) not null,
  note text,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now()
);
create index if not exists cash_positions_acc on public.cash_positions (account, as_on desc, created_at desc);
alter table public.cash_positions enable row level security;
revoke all on public.cash_positions from anon, authenticated;

create table if not exists public.cash_plan_items (
  id uuid primary key default gen_random_uuid(),
  direction text not null check (direction in ('in', 'out')),
  label text not null,
  category text not null default 'Fixed costs',
  amount numeric(14,2) not null check (amount > 0),
  every text not null default 'monthly' check (every in ('once', 'weekly', 'monthly', 'quarterly')),
  start_on date not null default current_date,
  day_of_month int check (day_of_month between 1 and 31),
  until date,
  active boolean not null default true,
  note text,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.cash_plan_items enable row level security;
revoke all on public.cash_plan_items from anon, authenticated;

create or replace function public.os_cash_viewer()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is null or public.os_is_top_exec() or coalesce(public.os_accounts_staff(), false);
$$;

-- Every expected movement in the window
create or replace function public.os_cash_lines(p_from date, p_to date)
returns table (on_date date, direction text, sure boolean, category text, label text, amount numeric, link text)
language plpgsql stable security definer set search_path = public as $$
declare
  v_today date := public.os_today();
  v_before int := public.os_setting_num('cash.balance_days_before', 8)::int;
  v_deliv int := public.os_setting_num('cash.delivered_balance_days', 14)::int;
  v_sal_day int := least(greatest(public.os_setting_num('cash.salary_day', 7)::int, 1), 28);
  v_likely boolean := coalesce((select (value #>> '{}')::boolean from public.os_settings where key = 'cash.include_likely'), true);
  v_imp boolean := coalesce((select (value #>> '{}')::boolean from public.os_settings where key = 'cash.include_imported'), false);
  v_salary numeric; m date; it public.cash_plan_items; d date;
begin
  if not public.os_cash_viewer() then raise exception 'Only the GM, MD and Accounts see the cash forecast' using errcode = '42501'; end if;

  -- In: payments recorded but not yet checked by Accounts
  return query select greatest(v_today + 2, p_from), 'in', true, 'Payments waiting to be checked', o.number || ' · ' || coalesce(c.name, ''),
    o.paid_pending, '/orders/' || o.id
  from public.orders o left join public.contacts c on c.id = o.contact_id
  where o.status <> 'cancelled' and coalesce(o.paid_pending, 0) > 0 and (v_imp or not coalesce(o.imported, false));

  -- In: advance still due on booked orders (now)
  return query select greatest(v_today, p_from), 'in', true, 'Advances due', o.number || ' · ' || coalesce(c.name, ''),
    o.advance_due - o.paid_verified - coalesce(o.paid_pending, 0), '/orders/' || o.id
  from public.orders o left join public.contacts c on c.id = o.contact_id
  where o.status <> 'cancelled' and (v_imp or not coalesce(o.imported, false)) and o.delivered_at is null and coalesce(o.advance_due, 0) - o.paid_verified - coalesce(o.paid_pending, 0) > 0;

  -- In: balance before dispatch, a few days before the order is ready; delivered orders still owing come in a fortnight
  return query
  with b as (
    select o.*, c.name as cname,
           o.amount_total - greatest(coalesce(o.advance_due, 0), o.paid_verified + coalesce(o.paid_pending, 0)) as bal
    from public.orders o left join public.contacts c on c.id = o.contact_id
    where o.status <> 'cancelled' and o.amount_total > 0 and (v_imp or not coalesce(o.imported, false))
  )
  select greatest(case when b.delivered_at is not null then v_today + v_deliv
                       else coalesce(b.forecast_date, b.promised_date, b.order_date + 60) - v_before end, v_today, p_from),
         'in', true, case when b.delivered_at is not null then 'Balances on delivered orders' else 'Order balances (before dispatch)' end,
         b.number || ' · ' || coalesce(b.cname, ''), b.bal, '/orders/' || b.id
  from b where b.bal > 0;

  -- In, likely: open enquiries × confidence × advance % of their segment, about a month out
  if v_likely then
    return query select greatest(v_today + 30, p_from), 'in', false, 'Likely advances from open enquiries',
      l.title || coalesce(' · ' || p.full_name, ''),
      round(l.expected_value * l.confidence_pct / 100.0 * coalesce(s.advance_pct, 50) / 100.0, 0), '/sales/leads/' || l.id
    from public.leads l left join public.sales_segments s on s.code = l.segment_code left join public.profiles p on p.id = l.owner_id
    where l.deleted_at is null and public.os_lead_is_open(l.stage_code) and coalesce(l.expected_value, 0) > 0 and coalesce(l.confidence_pct, 0) >= 30
      and not exists (select 1 from public.orders o where o.lead_id = l.id and o.status <> 'cancelled');
  end if;

  -- Out: approved vendor bills on their due date (overdue ones now)
  return query select greatest(coalesce(vb.due_date, v_today), v_today, p_from), 'out', true, 'Vendor bills',
    coalesce(vb.vendor_bill_no, vb.number) || ' · ' || coalesce(c.name, ''), vb.total - coalesce(vb.tds_amount, 0) - coalesce(vb.paid, 0), '/accounts/bills/' || vb.id
  from public.vendor_bills vb left join public.contacts c on c.id = vb.vendor_id
  where vb.status in ('approved', 'part_paid') and vb.total - coalesce(vb.tds_amount, 0) - coalesce(vb.paid, 0) > 0;

  -- Out: approved purchase orders not billed yet, on delivery + the vendor's payment days
  return query
  with po as (
    select p.*, c.name as vname, coalesce(vp.payment_days, 30) as pdays,
           p.total - coalesce((select sum(bl.total) from public.vendor_bill_lines bl join public.vendor_bills vb on vb.id = bl.bill_id
                                join public.purchase_order_lines pl on pl.id = bl.po_line_id
                               where pl.po_id = p.id and vb.status <> 'cancelled'), 0) as unbilled
    from public.purchase_orders p left join public.contacts c on c.id = p.vendor_id left join public.vendor_profiles vp on vp.contact_id = p.vendor_id
    where p.status in ('approved', 'sent', 'part_received')
  )
  select greatest(coalesce(po.vendor_confirmed_date, po.due_date, po.order_date + 15) + po.pdays, v_today, p_from), 'out', true,
         'Purchase orders not billed yet', po.number || ' · ' || coalesce(po.vname, ''), po.unbilled, '/purchase/orders/' || po.id
  from po where po.unbilled > 0;

  -- Out: salaries on salary day (monthly total from SalaryBox, read only)
  select coalesce(sum(case coalesce(salary_type, 'Monthly') when 'Daily' then ctc_amount * 26 when 'Hourly' then ctc_amount * 8 * 26 else ctc_amount end), 0)
  into v_salary from public.profiles where coalesce(status, 'active') ilike 'active' and date_of_leaving is null and coalesce(ctc_amount, 0) > 0;
  if v_salary > 0 then
    m := date_trunc('month', p_from)::date;
    while m <= p_to loop
      d := m + (v_sal_day - 1);
      if d between p_from and p_to then
        return query select d, 'out', true, 'Salaries', 'Salaries for ' || to_char(m - 1, 'Mon YYYY'), round(v_salary, 0), null::text;
      end if;
      m := (m + interval '1 month')::date;
    end loop;
  end if;

  -- Fixed costs and one-off items
  for it in select * from public.cash_plan_items where active loop
    if it.every = 'once' then
      if it.start_on between p_from and p_to then
        return query select it.start_on, it.direction, true, it.category, it.label, it.amount, null::text;
      elsif it.start_on < p_from and it.start_on >= v_today - 30 and it.direction = 'out' then
        null;
      end if;
    elsif it.every = 'weekly' then
      d := greatest(it.start_on, p_from);
      d := d + ((extract(isodow from it.start_on)::int - extract(isodow from d)::int + 7) % 7);
      while d <= least(p_to, coalesce(it.until, p_to)) loop
        return query select d, it.direction, true, it.category, it.label, it.amount, null::text;
        d := d + 7;
      end loop;
    else
      m := date_trunc('month', greatest(it.start_on, p_from))::date;
      while m <= least(p_to, coalesce(it.until, p_to)) loop
        d := m + (least(coalesce(it.day_of_month, extract(day from it.start_on)::int), extract(day from (m + interval '1 month' - interval '1 day'))::int) - 1);
        if d between greatest(p_from, it.start_on) and least(p_to, coalesce(it.until, p_to))
           and (it.every = 'monthly' or ((extract(year from m) * 12 + extract(month from m)) - (extract(year from it.start_on) * 12 + extract(month from it.start_on)))::int % 3 = 0) then
          return query select d, it.direction, true, it.category, it.label, it.amount, null::text;
        end if;
        m := (m + interval '1 month')::date;
      end loop;
    end if;
  end loop;
end;
$$;

-- Opening balance: the latest figure for each account
create or replace function public.os_cash_opening()
returns table (account text, as_on date, amount numeric) language sql stable security definer set search_path = public as $$
  select distinct on (account) account, as_on, amount from public.cash_positions
  where public.os_cash_viewer() order by account, as_on desc, created_at desc;
$$;

create or replace function public.os_cash_forecast(p_weeks int default 13)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_from date := date_trunc('week', public.os_today())::date;
  v_weeks int := least(greatest(coalesce(p_weeks, 13), 4), 26);
  v_to date; v_open numeric; v_min numeric := public.os_setting_num('cash.min_balance', 500000);
  w jsonb := '[]'; i int; ws date; we date; v_in numeric; v_likely numeric; v_out numeric; bal numeric; bal_l numeric;
  low jsonb := null;
begin
  if not public.os_cash_viewer() then raise exception 'Only the GM, MD and Accounts see the cash forecast' using errcode = '42501'; end if;
  v_to := v_from + v_weeks * 7 - 1;
  select coalesce(sum(amount), 0) into v_open from public.os_cash_opening();
  create temp table if not exists _cash_lines (on_date date, direction text, sure boolean, category text, label text, amount numeric, link text) on commit drop;
  truncate _cash_lines;
  insert into _cash_lines select * from public.os_cash_lines(v_from, v_to);
  bal := v_open; bal_l := v_open;
  for i in 0 .. v_weeks - 1 loop
    ws := v_from + i * 7; we := ws + 6;
    select coalesce(sum(amount) filter (where direction = 'in' and sure), 0), coalesce(sum(amount) filter (where direction = 'in' and not sure), 0),
           coalesce(sum(amount) filter (where direction = 'out'), 0)
    into v_in, v_likely, v_out from _cash_lines where on_date between ws and we;
    bal := bal + v_in - v_out; bal_l := bal_l + v_in + v_likely - v_out;
    w := w || jsonb_build_object('week', i + 1, 'from', ws, 'to', we, 'in', v_in, 'likely', v_likely, 'out', v_out,
      'net', v_in - v_out, 'closing', bal, 'closing_likely', bal_l, 'low', bal < v_min,
      'by_category', coalesce((select jsonb_agg(jsonb_build_object('direction', direction, 'sure', sure, 'category', category, 'amount', amt) order by direction, amt desc)
        from (select direction, sure, category, sum(amount) as amt from _cash_lines where on_date between ws and we group by 1, 2, 3) x), '[]'));
    if bal < v_min and low is null then low := jsonb_build_object('week', i + 1, 'from', ws, 'closing', bal); end if;
  end loop;
  return jsonb_build_object('from', v_from, 'to', v_to, 'opening', v_open, 'min_balance', v_min,
    'opening_accounts', coalesce((select jsonb_agg(jsonb_build_object('account', account, 'as_on', as_on, 'amount', amount) order by account) from public.os_cash_opening()), '[]'),
    'weeks', w, 'first_low', low,
    'lines', coalesce((select jsonb_agg(jsonb_build_object('on', on_date, 'direction', direction, 'sure', sure, 'category', category, 'label', label,
        'amount', round(amount, 0), 'link', link) order by on_date, direction, amount desc) from _cash_lines), '[]'),
    'plan', coalesce((select jsonb_agg(to_jsonb(p) order by p.direction, p.label) from public.cash_plan_items p where p.active), '[]'),
    'settings', jsonb_build_object('salary_day', public.os_setting_num('cash.salary_day', 7), 'balance_days_before', public.os_setting_num('cash.balance_days_before', 8),
      'include_likely', coalesce((select (value #>> '{}')::boolean from public.os_settings where key = 'cash.include_likely'), true),
      'delivered_balance_days', public.os_setting_num('cash.delivered_balance_days', 14),
      'include_imported', coalesce((select (value #>> '{}')::boolean from public.os_settings where key = 'cash.include_imported'), false),
      'imported_orders', (select count(*) from public.orders where imported and status <> 'cancelled')),
    'can_edit', public.os_is_top_exec() or coalesce(public.os_accounts_staff(), false));
end;
$$;

create or replace function public.os_cash_position_save(p_account text, p_amount numeric, p_as_on date default null, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.os_is_top_exec() or coalesce(public.os_accounts_staff(), false)) then raise exception 'Only Accounts, the GM or MD enter balances' using errcode = '42501'; end if;
  if nullif(btrim(p_account), '') is null then raise exception 'Name the account, e.g. "PNB current" or "Cash in hand"'; end if;
  if p_amount is null then raise exception 'Enter the balance'; end if;
  insert into public.cash_positions (account, as_on, amount, note) values (btrim(p_account), coalesce(p_as_on, public.os_today()), p_amount, nullif(btrim(p_note), ''));
end;
$$;

create or replace function public.os_cash_plan_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not (public.os_is_top_exec() or coalesce(public.os_accounts_staff(), false)) then raise exception 'Only Accounts, the GM or MD change this' using errcode = '42501'; end if;
  if p->>'remove' = 'true' and v_id is not null then
    update public.cash_plan_items set active = false, updated_at = now() where id = v_id; return v_id;
  end if;
  if nullif(btrim(p->>'label'), '') is null then raise exception 'Say what it is, e.g. "Factory rent"'; end if;
  if coalesce(public.os_num(p->>'amount'), 0) <= 0 then raise exception 'Enter the amount'; end if;
  if coalesce(p->>'direction', 'out') not in ('in', 'out') then raise exception 'In or out?'; end if;
  if coalesce(p->>'every', 'monthly') not in ('once', 'weekly', 'monthly', 'quarterly') then raise exception 'How often?'; end if;
  if v_id is null then
    insert into public.cash_plan_items (direction, label, category, amount, every, start_on, day_of_month, until, note)
    values (coalesce(p->>'direction', 'out'), btrim(p->>'label'), coalesce(nullif(btrim(p->>'category'), ''), 'Fixed costs'), public.os_num(p->>'amount'),
            coalesce(p->>'every', 'monthly'), coalesce(nullif(p->>'start_on', '')::date, public.os_today()), nullif(p->>'day_of_month', '')::int,
            nullif(p->>'until', '')::date, nullif(btrim(p->>'note'), ''))
    returning id into v_id;
  else
    update public.cash_plan_items set direction = coalesce(p->>'direction', direction), label = btrim(p->>'label'),
      category = coalesce(nullif(btrim(p->>'category'), ''), category), amount = public.os_num(p->>'amount'), every = coalesce(p->>'every', every),
      start_on = coalesce(nullif(p->>'start_on', '')::date, start_on), day_of_month = nullif(p->>'day_of_month', '')::int,
      until = nullif(p->>'until', '')::date, note = nullif(btrim(p->>'note'), ''), updated_at = now()
    where id = v_id;
  end if;
  return v_id;
end;
$$;

create or replace function public.os_cash_settings_save(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare k text;
begin
  if not public.os_is_top_exec() and not coalesce(public.os_accounts_staff(), false) then raise exception 'Only Accounts, the GM or MD change this' using errcode = '42501'; end if;
  foreach k in array array['salary_day', 'balance_days_before', 'min_balance', 'delivered_balance_days'] loop
    if p ? k then
      if public.os_num(p->>k) is null or public.os_num(p->>k) < 0 then raise exception 'Enter a number for %', k; end if;
      update public.os_settings set value = to_jsonb(public.os_num(p->>k)), updated_at = now(), updated_by = auth.uid() where key = 'cash.' || k;
    end if;
  end loop;
  if p ? 'include_imported' then
    update public.os_settings set value = to_jsonb((p->>'include_imported')::boolean), updated_at = now(), updated_by = auth.uid() where key = 'cash.include_imported';
  end if;
  if p ? 'include_likely' then
    update public.os_settings set value = to_jsonb((p->>'include_likely')::boolean), updated_at = now(), updated_by = auth.uid() where key = 'cash.include_likely';
  end if;
end;
$$;

-- Mondays: tell the GM, MD and Accounts if a week ahead dips below the minimum (once a week)
create or replace function public.os_cash_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare f jsonb; low jsonb;
begin
  if auth.uid() is not null and not public.os_is_top_exec() then raise exception 'Not allowed' using errcode = '42501'; end if;
  if extract(isodow from public.os_today()) <> 1 then return jsonb_build_object('skipped', 'not Monday'); end if;
  if not exists (select 1 from public.cash_positions) then return jsonb_build_object('skipped', 'no balances entered'); end if;
  f := public.os_cash_forecast(13);
  low := f->'first_low';
  if low is null or low = 'null'::jsonb then return jsonb_build_object('low', false); end if;
  perform public.os_notify('cash.low_ahead', 'Cash tight in week ' || (low->>'week') || ' (from ' || to_char((low->>'from')::date, 'DD Mon') || ')',
    'Expected bank balance ₹' || to_char(round((low->>'closing')::numeric), 'FM99,99,99,99,999') || ', below the minimum of ₹'
    || to_char(round((f->>'min_balance')::numeric), 'FM99,99,99,999') || '. Open the cash forecast to see why.', '/accounts/cash-forecast', null, null, null);
  return jsonb_build_object('low', true, 'week', low->'week');
end;
$$;

revoke all on function public.os_cash_viewer(), public.os_cash_lines(date, date), public.os_cash_opening(), public.os_cash_forecast(int),
  public.os_cash_position_save(text, numeric, date, text), public.os_cash_plan_save(jsonb), public.os_cash_settings_save(jsonb), public.os_cash_sweep()
  from public, anon;
grant execute on function public.os_cash_viewer(), public.os_cash_lines(date, date), public.os_cash_opening(), public.os_cash_forecast(int),
  public.os_cash_position_save(text, numeric, date, text), public.os_cash_plan_save(jsonb), public.os_cash_settings_save(jsonb), public.os_cash_sweep()
  to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270212100000', 'cash_forecast');
commit;
-- What the forecast will find (counts only, no amounts)
select (select count(*) from public.vendor_bills where status in ('approved', 'part_paid')) as vendor_bills_to_pay, (select count(*) from public.purchase_orders where status in ('approved', 'sent', 'part_received')) as open_purchase_orders, (select count(*) from public.orders where status <> 'cancelled' and not coalesce(imported, false)) as new_orders, (select count(*) from public.orders where status <> 'cancelled' and imported) as imported_orders_left_out;
