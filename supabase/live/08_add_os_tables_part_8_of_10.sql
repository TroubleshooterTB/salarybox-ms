-- STEP 08 of 10 · adds Minimal Stroke OS tables (new tables only; SalaryBox tables are not changed).
-- Paste ALL of this file into a NEW query in the LIVE SQL Editor and press Run. It is all-or-nothing: if anything fails,
-- nothing from this step stays. Then run the next step. Files: 20270106100000_phase6c_reports.sql, 20270107100000_phase7a_partners.sql, 20270107110000_phase7a_partner_photos.sql, 20270108100000_phase7b_sales_tools.sql, 20270108110000_phase7b_quote_tools.sql

begin;

create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text);

-- ═════ 20270106100000_phase6c_reports.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270106100000') then raise exception 'Step already run: 20270106100000_phase6c_reports.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 6c: reports (MIS). Everything is worked out from what the other workspaces already record, so nobody keeps an
-- Excel MIS: an overview with "needs attention" and the cause of each item, the sales report (replaces the Power BI
-- dashboard), money to collect with ageing, factory / delivery / quality / stock / purchase figures, monthly sales
-- targets, the GM/MD morning brief, the Monday weekly pack with meeting action points, and monthly KPI scorecards
-- with the manager's review and the GM's approval.
-- Additive only. SalaryBox tables are only read.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, alerts
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('mis.big_quote', '100000', 'A quote of this value (₹) or more that expires within 3 days shows in "Needs attention"'),
  ('mis.balance_wait_days', '7', 'Days a ready order may wait for its balance before it shows in "Needs attention"'),
  ('kpi.rating_weight', '20', 'Share (%) of the manager''s rating in a monthly scorecard; the rest comes from the figures')
on conflict (key) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('mis.morning_brief', 'mis.reports', 'Morning brief', 'The day''s brief: approvals, pipeline, cash, factory and what needs attention', false, 210),
  ('mis.weekly_pack', 'mis.reports', 'Weekly pack', 'Last week against targets, flags and the action points from the meeting', false, 211),
  ('kpi.scorecards_ready', 'mis.reports', 'Scorecards ready', 'Last month''s scorecards are worked out and wait for review', false, 212),
  ('kpi.scorecard_to_review', 'mis.reports', 'Scorecard to review', 'A scorecard of someone in your team waits for your rating', false, 213)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('mis.morning_brief', 'role', 'gm', '{in_app,push,email}'),
  ('mis.morning_brief', 'role', 'md', '{in_app,push,email}'),
  ('mis.weekly_pack', 'role', 'gm', '{in_app,email}'),
  ('mis.weekly_pack', 'role', 'md', '{in_app,email}'),
  ('mis.weekly_pack', 'role', 'om', '{in_app}'),
  ('mis.weekly_pack', 'role', 'sales_head', '{in_app}'),
  ('mis.weekly_pack', 'role', 'factory_manager', '{in_app}'),
  ('mis.weekly_pack', 'role', 'mis_exec', '{in_app}'),
  ('kpi.scorecards_ready', 'role', 'hr_manager', '{in_app,push}'),
  ('kpi.scorecards_ready', 'role', 'gm', '{in_app}'),
  ('kpi.scorecard_to_review', 'owner_manager', null, '{in_app,push}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Monthly sales targets in ₹ (bookings). A row with no person is the GM's target for the brand/segment; rows with a
-- person are the Sales Head's split.
create table if not exists public.sales_targets (
  id uuid primary key default gen_random_uuid(),
  month date not null check (extract(day from month) = 1),
  brand_id uuid references public.brands(id) on delete cascade,
  segment_code text,
  user_id uuid references public.profiles(id) on delete cascade,
  amount numeric(14,2) not null check (amount >= 0),
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);
create unique index if not exists sales_targets_key on public.sales_targets
  (month, coalesce(brand_id, '00000000-0000-0000-0000-000000000000'), coalesce(segment_code, ''),
   coalesce(user_id, '00000000-0000-0000-0000-000000000000'));

-- Saved morning briefs and weekly packs, so they read the same later.
create table if not exists public.mis_briefs (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('daily', 'weekly')),
  period_start date not null,
  period_end date not null,
  data jsonb not null,
  created_at timestamptz not null default now(),
  unique (kind, period_start)
);

-- Action points from the weekly review meeting.
create table if not exists public.mis_actions (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  owner_id uuid references public.profiles(id) on delete set null,
  department_code text,
  due_on date,
  status text not null default 'open' check (status in ('open', 'done', 'dropped')),
  note text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  done_at timestamptz
);

-- Which figures count on a role's scorecard, the target and the weight.
create table if not exists public.kpi_targets (
  id uuid primary key default gen_random_uuid(),
  role_code text not null,
  metric text not null check (metric in ('sales_booked', 'lead_response_pct', 'quote_win_pct', 'service_on_time_pct',
    'costing_on_time_pct', 'first_pass_yield_pct', 'cards_on_time_pct', 'delivery_on_time_pct', 'po_on_time_pct',
    'collections')),
  target numeric(14,2),                                -- null for sales_booked: the person's sales target is used
  weight int not null default 25 check (weight between 0 and 100),
  active boolean not null default true,
  unique (role_code, metric)
);
insert into public.kpi_targets (role_code, metric, target, weight)
select r.role_code, r.metric, r.target, r.weight
from (values
  ('field_sales', 'sales_booked', null::numeric, 40), ('field_sales', 'lead_response_pct', 90, 20), ('field_sales', 'quote_win_pct', 30, 20), ('field_sales', 'service_on_time_pct', 90, 20),
  ('asst_store_manager', 'sales_booked', null, 40), ('asst_store_manager', 'lead_response_pct', 90, 20), ('asst_store_manager', 'quote_win_pct', 30, 20), ('asst_store_manager', 'service_on_time_pct', 90, 20),
  ('store_manager', 'sales_booked', null, 40), ('store_manager', 'lead_response_pct', 90, 20), ('store_manager', 'quote_win_pct', 30, 20), ('store_manager', 'service_on_time_pct', 90, 20),
  ('bdm', 'sales_booked', null, 50), ('bdm', 'lead_response_pct', 90, 20), ('bdm', 'quote_win_pct', 30, 30),
  ('sales_head', 'sales_booked', null, 60), ('sales_head', 'lead_response_pct', 90, 20), ('sales_head', 'quote_win_pct', 30, 20),
  ('cost_accountant', 'costing_on_time_pct', 90, 100),
  ('qc_supervisor', 'first_pass_yield_pct', 95, 100),
  ('production_manager', 'cards_on_time_pct', 85, 60), ('production_manager', 'first_pass_yield_pct', 95, 40),
  ('factory_manager', 'cards_on_time_pct', 85, 50), ('factory_manager', 'first_pass_yield_pct', 95, 25), ('factory_manager', 'delivery_on_time_pct', 90, 25),
  ('line_supervisor', 'cards_on_time_pct', 85, 70), ('line_supervisor', 'first_pass_yield_pct', 95, 30),
  ('logistics_manager', 'delivery_on_time_pct', 90, 100),
  ('purchase_manager', 'po_on_time_pct', 90, 100),
  ('om', 'delivery_on_time_pct', 90, 60), ('om', 'cards_on_time_pct', 85, 40),
  ('accountant', 'collections', 5000000, 100)
) as r(role_code, metric, target, weight)
where exists (select 1 from public.role_templates where code = r.role_code)
on conflict (role_code, metric) do nothing;

create table if not exists public.kpi_scorecards (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  month date not null check (extract(day from month) = 1),
  role_code text not null,
  metrics jsonb not null default '[]',                -- [{metric, label, actual, target, weight, score}]
  auto_score numeric(5,1),
  rating int check (rating between 1 and 5),          -- manager's rating
  rating_note text,
  rated_by uuid references public.profiles(id) on delete set null,
  rated_at timestamptz,
  score numeric(5,1),
  status text not null default 'to_review' check (status in ('to_review', 'reviewed', 'approved')),
  approved_by uuid references public.profiles(id) on delete set null,
  approved_at timestamptz,
  created_at timestamptz not null default now(),
  unique (user_id, month)
);

alter table public.sales_targets enable row level security;
alter table public.mis_briefs enable row level security;
alter table public.mis_actions enable row level security;
alter table public.kpi_targets enable row level security;
alter table public.kpi_scorecards enable row level security;
revoke all on public.sales_targets, public.mis_briefs, public.mis_actions, public.kpi_targets, public.kpi_scorecards from anon, authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Who may see what
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Company-wide reports: the top executives, Operations, the MIS team, Accounts and whoever has reports for all.
create or replace function public.os_mis_viewer()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or public.os_is_ops_manager()
    or coalesce(public.os_permission_scope('mis.reports', 'view') = 'all', false));
$$;
-- Money (collections, balances to collect, bills to pay): management, Accounts and the MIS team only.
create or replace function public.os_mis_money_viewer()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or public.os_is_ops_manager() or public.os_accounts_viewer()
    or coalesce(public.os_my_role_code() = 'mis_exec', false));
$$;
-- The sales report: also a Sales Head for their own team.
create or replace function public.os_mis_sales_viewer()
returns boolean language sql stable security definer set search_path = public as $$
  select public.os_mis_viewer() or coalesce(public.os_has_permission('mis.reports', 'view'), false);
$$;
create or replace function public.os_mis_sees_person(p_user uuid, p_brand uuid default null)
returns boolean language sql stable security definer set search_path = public as $$
  select public.os_mis_viewer() or p_user = auth.uid() or coalesce(public.os_can_see_owned('sales.orders', p_user, p_brand), false);
$$;
-- Targets: the GM / MD set company targets; a Sales Head splits them per person.
create or replace function public.os_target_editor(p_person boolean)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or (p_person and public.os_my_role_code() = 'sales_head'));
$$;
-- Scorecards: the person, their manager, HR and the top executives.
create or replace function public.os_scorecard_viewer(p_user uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (p_user = auth.uid() or public.os_is_top_exec() or public.os_my_role_code() = 'hr_manager'
    or exists (select 1 from public.user_access where user_id = p_user and reports_to = auth.uid()));
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Building blocks
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Orders that count as sales: real customer orders, not cancelled.
create or replace view public.mis_order_base as
select o.id, o.number, o.brand_id, o.segment_code, o.salesperson_id, o.status, o.order_date, o.amount_total, o.paid_verified,
       o.promised_date, o.forecast_date, o.forecast_reason, o.ready_at, o.delivered_at, o.imported, o.contact_id
from public.orders o
where o.status <> 'cancelled' and coalesce(o.order_kind, 'customer') = 'customer';
revoke all on public.mis_order_base from public, anon, authenticated;

-- Balance still to collect on invoiced orders, with the age from the invoice date.
create or replace function public.os_mis_receivables_rows()
returns table (order_id uuid, order_number text, contact_name text, salesperson_id uuid, brand_id uuid, invoice_number text,
  invoice_date date, balance numeric, days int)
language sql stable security definer set search_path = public as $$
  select o.id, o.number, c.name, o.salesperson_id, o.brand_id, i.number, i.invoice_date,
         (public.os_order_due(o.id)->>'balance')::numeric, public.os_today() - i.invoice_date
  from public.mis_order_base o
  join public.invoices i on i.order_id = o.id and i.status = 'issued'
  left join public.contacts c on c.id = o.contact_id
  where (public.os_order_due(o.id)->>'balance')::numeric > 1;
$$;
revoke all on function public.os_mis_receivables_rows() from public, anon, authenticated;

-- The company target for a month: the whole-company figure if set, otherwise the brand / segment figures added up.
create or replace function public.os_company_target(p_month date)
returns numeric language sql stable security definer set search_path = public as $$
  select coalesce((select sum(amount) from public.sales_targets where month = date_trunc('month', p_month)::date and user_id is null
                     and brand_id is null and segment_code is null),
                  (select sum(amount) from public.sales_targets where month = date_trunc('month', p_month)::date and user_id is null), 0);
$$;
revoke all on function public.os_company_target(date) from public, anon, authenticated;

-- What needs attention, each with its cause in plain words. Ordered most serious first.
create or replace function public.os_mis_attention(p_limit int default 25)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v jsonb := '[]';
  v_today date := public.os_today();
begin
  -- late orders
  v := v || coalesce((select jsonb_agg(x order by (x->>'days')::int desc) from (
    select jsonb_build_object('kind', 'late_order', 'severity', 3, 'title', o.number || ' · ' || coalesce(c.name, 'Customer') || ' is late',
      'cause', coalesce(nullif(o.forecast_reason, ''),
        case when o.forecast_date > o.promised_date then 'Now expected ' || to_char(o.forecast_date, 'DD Mon') || ', promised ' || to_char(o.promised_date, 'DD Mon')
             else 'Promised ' || to_char(o.promised_date, 'DD Mon') || ', not delivered yet' end),
      'link', '/orders/' || o.id, 'days', greatest(v_today - o.promised_date, coalesce(o.forecast_date - o.promised_date, 0))) as x
    from public.mis_order_base o left join public.contacts c on c.id = o.contact_id
    where o.status in ('released', 'in_design', 'in_production', 'ready') and not coalesce(o.imported, false) and o.promised_date is not null
      and (o.promised_date < v_today or o.forecast_date > o.promised_date)) y), '[]');
  -- ready, waiting for the balance
  v := v || coalesce((select jsonb_agg(x) from (
    select jsonb_build_object('kind', 'balance', 'severity', 2, 'title', o.number || ' · ' || coalesce(c.name, 'Customer') || ' waits for payment',
      'cause', 'Ready ' || (v_today - o.ready_at::date) || ' days ago, ₹' || to_char((public.os_order_due(o.id)->>'balance')::numeric, 'FM99,99,99,990') || ' to collect',
      'link', '/orders/' || o.id, 'days', v_today - o.ready_at::date) as x
    from public.mis_order_base o left join public.contacts c on c.id = o.contact_id
    where o.status = 'ready' and o.ready_at < now() - make_interval(days => public.os_setting_num('mis.balance_wait_days', 7)::int)
      and (public.os_order_due(o.id)->>'balance')::numeric > 1) y), '[]');
  -- late purchase orders
  v := v || coalesce((select jsonb_agg(x) from (
    select jsonb_build_object('kind', 'late_po', 'severity', 2, 'title', p.number || ' from ' || coalesce(c.name, 'vendor') || ' is late',
      'cause', 'Due ' || to_char(p.due_date, 'DD Mon') || coalesce(', vendor now says ' || to_char(p.vendor_proposed_date, 'DD Mon'), ''),
      'link', '/purchase/orders/' || p.id, 'days', v_today - p.due_date) as x
    from public.purchase_orders p left join public.contacts c on c.id = p.vendor_id
    where p.status in ('approved', 'sent', 'partial') and p.due_date < v_today) y), '[]');
  -- late service tickets
  v := v || coalesce((select jsonb_agg(x) from (
    select jsonb_build_object('kind', 'service', 'severity', 2, 'title', t.number || ' · ' || t.title,
      'cause', case when t.first_response_at is null then 'Customer not called back yet' else 'Not fixed by ' || to_char(t.due_at, 'DD Mon') end,
      'link', '/service/' || t.id, 'days', greatest(0, v_today - t.due_at::date)) as x
    from public.service_tickets t
    where t.status not in ('resolved', 'cancelled') and (t.due_at < now() or (t.first_response_at is null and t.respond_by < now()))) y), '[]');
  -- costing requests past their time
  v := v || coalesce((select jsonb_agg(x) from (
    select jsonb_build_object('kind', 'costing', 'severity', 1, 'title', r.number || ' · ' || r.title || ' waits for costing',
      'cause', 'Was due ' || to_char(r.due_at, 'DD Mon HH24:MI'), 'link', '/costing/requests/' || r.id, 'days', v_today - r.due_at::date) as x
    from public.costing_requests r where r.status in ('new', 'in_progress', 'need_info') and r.due_at < now()) y), '[]');
  -- big quotes about to expire
  v := v || coalesce((select jsonb_agg(x) from (
    select jsonb_build_object('kind', 'quote', 'severity', 1, 'title', coalesce(q.number, q.legacy_number, 'Quote') || ' · ₹' || to_char(q.amount_total, 'FM99,99,99,990') || ' expires ' || to_char(q.valid_until, 'DD Mon'),
      'cause', 'Follow up with ' || coalesce(c.name, 'the customer') || ' before it lapses', 'link', '/sales/quotes/' || q.id, 'days', 0) as x
    from public.quotes q left join public.contacts c on c.id = q.contact_id
    where q.state in ('draft', 'sent') and not coalesce(q.archived, false) and q.valid_until between v_today and v_today + 3
      and q.amount_total >= public.os_setting_num('mis.big_quote', 100000)
      and not exists (select 1 from public.quotes r where r.parent_quote_id = q.id)
    order by q.amount_total desc limit 5) y), '[]');
  -- export papers
  v := v || coalesce((select jsonb_agg(x) from (
    select jsonb_build_object('kind', 'export', 'severity', 2, 'title', e.order_number || ' · shipping bill missing',
      'cause', 'Export invoice ' || e.invoice_number || ' of ' || to_char(e.invoice_date, 'DD Mon') || ' under LUT', 'link', '/orders/' || e.order_id || '/export',
      'days', v_today - e.invoice_date) as x
    from public.export_details d join public.orders o on o.id = d.order_id
    cross join lateral (select o.id as order_id, o.number as order_number, i.number as invoice_number, i.invoice_date
                        from public.invoices i where i.order_id = o.id and i.kind = 'export_invoice' and i.status = 'issued' limit 1) e
    where d.lut and d.shipping_bill_no is null and e.invoice_date < v_today - 60) y), '[]');
  return coalesce((select jsonb_agg(e order by (e->>'severity')::int desc, (e->>'days')::int desc)
                   from (select e from jsonb_array_elements(v) e limit 1000) z
                   limit p_limit), '[]');
end;
$$;
revoke all on function public.os_mis_attention(int) from public, anon, authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Reports
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_mis_overview_data(p_on date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  m1 date := date_trunc('month', p_on)::date;
  m0 date := (date_trunc('month', p_on) - interval '1 month')::date;
  v_target numeric;
begin
  v_target := public.os_company_target(m1);
  return jsonb_build_object(
    'on', p_on,
    'bookings', jsonb_build_object(
      'this_month', (select coalesce(sum(amount_total), 0) from public.mis_order_base where order_date between m1 and p_on),
      'this_month_count', (select count(*) from public.mis_order_base where order_date between m1 and p_on),
      'last_month', (select coalesce(sum(amount_total), 0) from public.mis_order_base where order_date >= m0 and order_date < m1),
      'last_month_same_day', (select coalesce(sum(amount_total), 0) from public.mis_order_base where order_date between m0 and (m0 + (p_on - m1))),
      'target', v_target,
      'by_brand', (select coalesce(jsonb_agg(jsonb_build_object('brand', b.code, 'amount', s.amt) order by s.amt desc), '[]') from
        (select brand_id, sum(amount_total) amt from public.mis_order_base where order_date between m1 and p_on group by 1) s
        left join public.brands b on b.id = s.brand_id),
      'by_month', (select coalesce(jsonb_agg(jsonb_build_object('month', to_char(g, 'Mon YY'), 'amount',
          (select coalesce(sum(amount_total), 0) from public.mis_order_base where order_date >= g and order_date < g + interval '1 month')) order by g), '[]')
        from generate_series(m1 - interval '11 months', m1, interval '1 month') g)),
    'order_book', (select jsonb_build_object('count', count(*), 'amount', coalesce(sum(amount_total), 0),
        'by_stage', jsonb_build_object('booked', count(*) filter (where status = 'booked'), 'design', count(*) filter (where status in ('released', 'in_design')),
          'production', count(*) filter (where status = 'in_production'), 'ready', count(*) filter (where status = 'ready')))
      from public.mis_order_base where status in ('booked', 'released', 'in_design', 'in_production', 'ready') and not coalesce(imported, false)),
    'on_time', (select jsonb_build_object('delivered', count(*), 'on_time', count(*) filter (where delivered_at::date <= promised_date),
        'pct', round(100.0 * count(*) filter (where delivered_at::date <= promised_date) / nullif(count(*), 0), 1), 'target', 90)
      from public.mis_order_base where delivered_at >= p_on - 90 and promised_date is not null),
    'cash', jsonb_build_object(
      'collected_month', (select coalesce(sum(amount), 0) from public.order_payments where status = 'verified' and received_on between m1 and p_on),
      'collected_today', (select coalesce(sum(amount), 0) from public.order_payments where status = 'verified' and received_on = p_on),
      'by_mode', (select coalesce(jsonb_object_agg(mode, amt), '{}') from (select mode, sum(amount) amt from public.order_payments
        where status = 'verified' and received_on between m1 and p_on group by 1) s),
      'to_collect', (select coalesce(sum(balance), 0) from public.os_mis_receivables_rows()),
      'over_60', (select coalesce(sum(balance), 0) from public.os_mis_receivables_rows() where days > 60),
      'to_pay_week', (select coalesce(sum(b.payable - b.paid - b.debited), 0) from public.vendor_bills b
        where b.status in ('approved', 'part_paid') and b.due_date <= p_on + 7)),
    'pipeline', jsonb_build_object(
      'open_quotes', (select count(*) from public.quotes q where q.state in ('draft', 'sent') and not coalesce(q.archived, false)
        and coalesce(q.valid_until, p_on) >= p_on and not exists (select 1 from public.quotes r where r.parent_quote_id = q.id)),
      'open_value', (select coalesce(sum(amount_total), 0) from public.quotes q where q.state in ('draft', 'sent') and not coalesce(q.archived, false)
        and coalesce(q.valid_until, p_on) >= p_on and not exists (select 1 from public.quotes r where r.parent_quote_id = q.id)),
      'new_leads_week', (select count(*) from public.leads where created_at >= p_on - 7 and deleted_at is null),
      'leads_waiting', (select count(*) from public.leads where deleted_at is null and stage_code = 'new' and first_response_at is null)),
    'factory', jsonb_build_object(
      'cards_open', (select count(*) from public.job_cards where status in ('waiting', 'ready', 'in_progress')),
      'cards_late', (select count(*) from public.job_cards where status in ('waiting', 'ready', 'in_progress') and due_date < p_on),
      'fpy_pct', (select round(100.0 * sum(qty_passed) / nullif(sum(qty_checked), 0), 1) from public.qc_inspections where created_at >= p_on - 30)),
    'today', jsonb_build_object(
      'dispatches', (select count(*) from public.shipments where booked_at::date = p_on or loaded_at::date = p_on),
      'installations', (select count(*) from public.installations where scheduled_on = p_on and status <> 'cancelled'),
      'approvals', (select count(*) from public.quote_approvals where status = 'pending')),
    'attention', public.os_mis_attention(25));
end;
$$;
revoke all on function public.os_mis_overview_data(date) from public, anon, authenticated;

create or replace function public.os_mis_overview(p_on date default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.os_mis_viewer() then raise exception 'Reports are for the management team' using errcode = '42501'; end if;
  return public.os_mis_overview_data(coalesce(p_on, public.os_today()))
    - (case when public.os_mis_money_viewer() then '' else 'cash' end)
    || jsonb_build_object('can', jsonb_build_object('money', public.os_mis_money_viewer(), 'targets', public.os_target_editor(false)));
end;
$$;

-- Sales report for a period (replaces the Power BI dashboard). A Sales Head sees their own team only.
create or replace function public.os_mis_sales(p_from date, p_to date, p_brand uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_all boolean := public.os_mis_viewer();
begin
  if not public.os_mis_sales_viewer() then raise exception 'You cannot see the sales report' using errcode = '42501'; end if;
  if p_to < p_from then raise exception 'The period ends before it starts'; end if;
  return (
  with o as (select * from public.mis_order_base where order_date between p_from and p_to and (p_brand is null or brand_id = p_brand)
             and (v_all or public.os_mis_sees_person(salesperson_id, brand_id))),
  q as (select * from public.quotes x where x.quote_date between p_from and p_to and not coalesce(x.archived, false) and x.state <> 'cancelled'
        and (p_brand is null or x.brand_id = p_brand) and not exists (select 1 from public.quotes r where r.parent_quote_id = x.id)
        and (v_all or public.os_mis_sees_person(x.salesperson_id, x.brand_id))),
  l as (select * from public.leads x where x.deleted_at is null and (p_brand is null or x.brand_id = p_brand)
        and (v_all or public.os_mis_sees_person(x.owner_id, x.brand_id))),
  closed as (select * from l where stage_code in ('won', 'lost') and coalesce(closed_at, updated_at)::date between p_from and p_to),
  t as (select user_id, sum(amount) amount from public.sales_targets
        where month between date_trunc('month', p_from)::date and p_to and user_id is not null and (p_brand is null or brand_id = p_brand or brand_id is null)
        group by 1),
  people as (select salesperson_id as id from o union select salesperson_id from q union select owner_id from l where created_at::date between p_from and p_to
             union select user_id from t where v_all or public.os_mis_sees_person(user_id))
  select jsonb_build_object(
    'from', p_from, 'to', p_to,
    'totals', jsonb_build_object(
      'bookings', (select coalesce(sum(amount_total), 0) from o), 'orders', (select count(*) from o),
      'quotes', (select count(*) from q), 'quote_value', (select coalesce(sum(amount_total), 0) from q),
      'leads', (select count(*) from l where created_at::date between p_from and p_to),
      'won', (select count(*) from closed where stage_code = 'won'), 'lost', (select count(*) from closed where stage_code = 'lost'),
      'win_pct', (select round(100.0 * count(*) filter (where stage_code = 'won') / nullif(count(*), 0), 1) from closed),
      'avg_order', (select round(avg(amount_total)) from o),
      'target', (select coalesce(sum(amount), 0) from t),
      'open_pipeline', (select coalesce(sum(amount_total), 0) from public.quotes x where x.state in ('draft', 'sent') and not coalesce(x.archived, false)
        and coalesce(x.valid_until, public.os_today()) >= public.os_today() and (p_brand is null or x.brand_id = p_brand)
        and not exists (select 1 from public.quotes r where r.parent_quote_id = x.id) and (v_all or public.os_mis_sees_person(x.salesperson_id, x.brand_id)))),
    'people', (select coalesce(jsonb_agg(r order by (r->>'bookings')::numeric desc), '[]') from (
      select jsonb_build_object('id', p.id, 'name', coalesce(pr.full_name, 'Not assigned'),
        'bookings', (select coalesce(sum(amount_total), 0) from o where salesperson_id is not distinct from p.id),
        'orders', (select count(*) from o where salesperson_id is not distinct from p.id),
        'target', (select amount from t where user_id = p.id),
        'quotes', (select count(*) from q where salesperson_id is not distinct from p.id),
        'quote_value', (select coalesce(sum(amount_total), 0) from q where salesperson_id is not distinct from p.id),
        'leads', (select count(*) from l where owner_id is not distinct from p.id and created_at::date between p_from and p_to),
        'win_pct', (select round(100.0 * count(*) filter (where stage_code = 'won') / nullif(count(*), 0), 1) from closed where owner_id is not distinct from p.id)) r
      from (select distinct id from people) p left join public.profiles pr on pr.id = p.id) z),
    'segments', (select coalesce(jsonb_agg(jsonb_build_object('segment', coalesce(sg.name, s.code, 'Not set'), 'bookings', s.amt, 'orders', s.n) order by s.amt desc), '[]')
      from (select segment_code code, sum(amount_total) amt, count(*) n from o group by 1) s left join public.sales_segments sg on sg.code = s.code),
    'brands', (select coalesce(jsonb_agg(jsonb_build_object('brand', coalesce(b.name, 'Not set'), 'bookings', s.amt, 'orders', s.n) order by s.amt desc), '[]')
      from (select brand_id, sum(amount_total) amt, count(*) n from o group by 1) s left join public.brands b on b.id = s.brand_id),
    'sources', (select coalesce(jsonb_agg(jsonb_build_object('source', coalesce(ls.name, s.code, 'Not set'), 'leads', s.n, 'won', s.won) order by s.n desc), '[]')
      from (select source_code code, count(*) n, count(*) filter (where stage_code = 'won') won from l where created_at::date between p_from and p_to group by 1) s
      left join public.lead_sources ls on ls.code = s.code),
    'lost_reasons', (select coalesce(jsonb_agg(jsonb_build_object('reason', coalesce(lr.name, s.code, 'Not given'), 'count', s.n) order by s.n desc), '[]')
      from (select coalesce(lost_reason_code, nullif(lost_reason, '')) code, count(*) n from closed where stage_code = 'lost' group by 1) s
      left join public.lost_reasons lr on lr.code = s.code),
    'months', (select coalesce(jsonb_agg(jsonb_build_object('month', to_char(g, 'Mon YY'),
        'amount', (select coalesce(sum(amount_total), 0) from public.mis_order_base x where x.order_date >= g and x.order_date < g + interval '1 month'
          and (p_brand is null or x.brand_id = p_brand) and (v_all or public.os_mis_sees_person(x.salesperson_id, x.brand_id)))) order by g), '[]')
      from generate_series(date_trunc('month', p_to) - interval '11 months', date_trunc('month', p_to), interval '1 month') g),
    'stages', (select coalesce(jsonb_object_agg(stage_code, n), '{}') from (select stage_code, count(*) n from l
      where stage_code not in ('won', 'lost') group by 1) s),
    'all', v_all));
end;
$$;

-- Money to collect: ageing of invoiced balances, advances not received, collections by month.
create or replace function public.os_mis_money(p_on date default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_on date := coalesce(p_on, public.os_today());
begin
  if not public.os_mis_money_viewer() then raise exception 'Money reports are for management and Accounts' using errcode = '42501'; end if;
  return jsonb_build_object(
    'ageing', (select jsonb_build_object('d0_30', coalesce(sum(balance) filter (where days <= 30), 0),
        'd31_60', coalesce(sum(balance) filter (where days between 31 and 60), 0), 'd61_90', coalesce(sum(balance) filter (where days between 61 and 90), 0),
        'd90', coalesce(sum(balance) filter (where days > 90), 0), 'total', coalesce(sum(balance), 0), 'count', count(*))
      from public.os_mis_receivables_rows()),
    'rows', (select coalesce(jsonb_agg(jsonb_build_object('order_id', r.order_id, 'order_number', r.order_number, 'customer', r.contact_name,
        'salesperson', p.full_name, 'invoice', r.invoice_number, 'invoice_date', r.invoice_date, 'balance', r.balance, 'days', r.days)
        order by r.days desc), '[]') from public.os_mis_receivables_rows() r left join public.profiles p on p.id = r.salesperson_id),
    'advances_due', (select coalesce(jsonb_agg(jsonb_build_object('order_id', o.id, 'order_number', o.number, 'customer', c.name,
        'due', o.advance_due - o.paid_verified, 'days', v_on - o.order_date) order by o.order_date), '[]')
      from public.orders o left join public.contacts c on c.id = o.contact_id
      where o.status = 'booked' and coalesce(o.advance_due, 0) - o.paid_verified > 1),
    'collections', (select coalesce(jsonb_agg(jsonb_build_object('month', to_char(g, 'Mon YY'),
        'amount', (select coalesce(sum(amount), 0) from public.order_payments where status = 'verified' and received_on >= g and received_on < g + interval '1 month')) order by g), '[]')
      from generate_series(date_trunc('month', v_on) - interval '5 months', date_trunc('month', v_on), interval '1 month') g),
    'payables', (select jsonb_build_object('due_week', coalesce(sum(payable - paid - debited) filter (where due_date <= v_on + 7), 0),
        'overdue', coalesce(sum(payable - paid - debited) filter (where due_date < v_on), 0), 'total', coalesce(sum(payable - paid - debited), 0))
      from public.vendor_bills where status in ('approved', 'part_paid')));
end;
$$;

-- Factory, delivery, quality, stock and purchase for a period.
create or replace function public.os_mis_operations(p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.os_mis_viewer() then raise exception 'Reports are for the management team' using errcode = '42501'; end if;
  return jsonb_build_object(
    'cards', (select jsonb_build_object('finished', count(*), 'on_time', count(*) filter (where finished_at::date <= due_date),
        'pct', round(100.0 * count(*) filter (where finished_at::date <= due_date) / nullif(count(*) filter (where due_date is not null), 0), 1))
      from public.job_cards where status = 'done' and finished_at::date between p_from and p_to),
    'work_centres', (select coalesce(jsonb_agg(jsonb_build_object('name', w.name, 'open', s.open, 'late', s.late) order by s.late desc, s.open desc), '[]')
      from (select work_centre_id, count(*) open, count(*) filter (where due_date < public.os_today()) late from public.job_cards
            where status in ('waiting', 'ready', 'in_progress') group by 1) s join public.work_centres w on w.id = s.work_centre_id),
    'quality', (select jsonb_build_object('checked', coalesce(sum(qty_checked), 0), 'passed', coalesce(sum(qty_passed), 0),
        'fpy_pct', round(100.0 * sum(qty_passed) / nullif(sum(qty_checked), 0), 1)) from public.qc_inspections where created_at::date between p_from and p_to),
    'rework', (select coalesce(jsonb_agg(jsonb_build_object('cause', coalesce(nullif(cause, ''), 'Not given'), 'count', n, 'qty', qty) order by n desc), '[]')
      from (select cause, count(*) n, sum(qty) qty from public.rework_requests where created_at::date between p_from and p_to group by 1) s),
    'delivery', (select jsonb_build_object('delivered', count(*), 'on_time', count(*) filter (where delivered_at::date <= promised_date),
        'pct', round(100.0 * count(*) filter (where delivered_at::date <= promised_date) / nullif(count(*) filter (where promised_date is not null), 0), 1))
      from public.mis_order_base where delivered_at::date between p_from and p_to),
    'installations', (select jsonb_build_object('done', count(*) filter (where status = 'done' and done_at::date between p_from and p_to),
        'to_plan', count(*) filter (where status in ('to_plan', 'site_check')))
      from public.installations),
    'stock', (select jsonb_build_object('value', round(coalesce(sum(s.qty * coalesce(c.avg_cost, 0)), 0)),
        'by_place', (select coalesce(jsonb_object_agg(k, v), '{}') from (select h.location_kind k, round(sum(h.qty * coalesce(ic.avg_cost, 0))) v
          from public.stock_on_hand h left join public.stock_item_costs ic on ic.item_id = h.item_id group by 1) x))
      from public.stock_on_hand s left join public.stock_item_costs c on c.item_id = s.item_id),
    'below_min', (select count(*) from public.cost_materials m where m.is_stocked and coalesce(m.reorder_min, 0) > 0
      and coalesce((select sum(qty - reserved) from public.stock_on_hand h where h.item_id = m.id and h.location_kind in ('store', 'rm_store', 'raw')), 0) < m.reorder_min),
    'purchase', (select jsonb_build_object('open', count(*) filter (where status in ('approved', 'sent', 'partial')),
        'late', count(*) filter (where status in ('approved', 'sent', 'partial') and due_date < public.os_today()),
        'to_approve', count(*) filter (where status = 'to_approve'),
        'value_month', coalesce(sum(total) filter (where approved_at::date between p_from and p_to), 0))
      from public.purchase_orders),
    'vendors_flagged', (select coalesce(jsonb_agg(jsonb_build_object('vendor', vendor_name, 'on_time_pct', on_time_pct, 'rejected_pct', delivery_rejected_pct)), '[]')
      from public.vendor_scorecard where flagged),
    'service', (select jsonb_build_object('open', count(*) filter (where status not in ('resolved', 'cancelled')),
        'late', count(*) filter (where status not in ('resolved', 'cancelled') and due_at < now()),
        'resolved', count(*) filter (where resolved_at::date between p_from and p_to),
        'on_time_pct', round(100.0 * count(*) filter (where resolved_at::date between p_from and p_to and resolved_at <= due_at)
          / nullif(count(*) filter (where resolved_at::date between p_from and p_to), 0), 1),
        'transit_damage', count(*) filter (where kind = 'transit_damage' and created_at::date between p_from and p_to))
      from public.service_tickets));
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Targets
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- p: {month, brand_id, segment_code, user_id, amount}. Amount 0 removes the row.
create or replace function public.os_target_save(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_month date := date_trunc('month', (p->>'month')::date)::date;
  v_user uuid := nullif(p->>'user_id', '')::uuid;
  v_brand uuid := nullif(p->>'brand_id', '')::uuid;
  v_seg text := nullif(p->>'segment_code', '');
  v_amt numeric := round(coalesce((p->>'amount')::numeric, 0), 2);
begin
  if not public.os_target_editor(v_user is not null) then
    raise exception 'Only the GM or MD set targets; the Sales Head splits them per person' using errcode = '42501';
  end if;
  if v_month is null then raise exception 'Pick the month'; end if;
  if v_amt < 0 then raise exception 'A target cannot be negative'; end if;
  if v_user is not null and not public.os_is_top_exec() and not public.os_mis_sees_person(v_user) then
    raise exception 'This person is not in your team' using errcode = '42501';
  end if;
  delete from public.sales_targets where month = v_month and brand_id is not distinct from v_brand
    and segment_code is not distinct from v_seg and user_id is not distinct from v_user;
  if v_amt > 0 then
    insert into public.sales_targets (month, brand_id, segment_code, user_id, amount, updated_by)
    values (v_month, v_brand, v_seg, v_user, v_amt, auth.uid());
  end if;
end;
$$;

create or replace function public.os_targets(p_month date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_month date := date_trunc('month', p_month)::date;
  v_end date := (date_trunc('month', p_month) + interval '1 month - 1 day')::date;
begin
  if not public.os_mis_sales_viewer() then raise exception 'You cannot see targets' using errcode = '42501'; end if;
  return jsonb_build_object(
    'month', v_month,
    'company', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'brand_id', t.brand_id, 'brand', b.name, 'segment_code', t.segment_code,
        'segment', sg.name, 'amount', t.amount,
        'achieved', (select coalesce(sum(amount_total), 0) from public.mis_order_base o where o.order_date between v_month and v_end
          and (t.brand_id is null or o.brand_id = t.brand_id) and (t.segment_code is null or o.segment_code = t.segment_code)))
        order by b.name nulls first, sg.name nulls first), '[]')
      from public.sales_targets t left join public.brands b on b.id = t.brand_id left join public.sales_segments sg on sg.code = t.segment_code
      where t.month = v_month and t.user_id is null),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('user_id', p.id, 'name', p.full_name, 'role', rt.name,
        'amount', (select sum(amount) from public.sales_targets t where t.month = v_month and t.user_id = p.id),
        'achieved', (select coalesce(sum(amount_total), 0) from public.mis_order_base o where o.order_date between v_month and v_end and o.salesperson_id = p.id))
        order by p.full_name), '[]')
      from public.user_access ua join public.profiles p on p.id = ua.user_id join public.role_templates rt on rt.id = ua.role_template_id
      where ua.is_active and rt.code in ('field_sales', 'asst_store_manager', 'store_manager', 'bdm', 'sales_head')
        and (public.os_mis_viewer() or public.os_mis_sees_person(p.id))),
    'can', jsonb_build_object('company', public.os_target_editor(false), 'people', public.os_target_editor(true)));
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Morning brief, weekly pack, action points
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_mis_brief_make(p_kind text, p_on date)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_start date; v_end date; v jsonb; v_id uuid;
  v_prev_start date;
begin
  if p_kind = 'daily' then
    v_start := p_on; v_end := p_on;
    v := public.os_mis_overview_data(p_on) || jsonb_build_object(
      'yesterday', jsonb_build_object(
        'bookings', (select coalesce(sum(amount_total), 0) from public.mis_order_base where order_date = p_on - 1),
        'orders', (select count(*) from public.mis_order_base where order_date = p_on - 1),
        'collected', (select coalesce(sum(amount), 0) from public.order_payments where status = 'verified' and received_on = p_on - 1),
        'leads', (select count(*) from public.leads where created_at::date = p_on - 1 and deleted_at is null),
        'quotes_sent', (select count(*) from public.quotes where sent_at::date = p_on - 1),
        'delivered', (select count(*) from public.mis_order_base where delivered_at::date = p_on - 1)));
  else
    v_start := (date_trunc('week', p_on) - interval '7 days')::date; v_end := v_start + 6;   -- last Monday to Sunday
    v_prev_start := v_start - 7;
    v := jsonb_build_object(
      'week', jsonb_build_object('from', v_start, 'to', v_end),
      'sales', jsonb_build_object(
        'bookings', (select coalesce(sum(amount_total), 0) from public.mis_order_base where order_date between v_start and v_end),
        'prev_bookings', (select coalesce(sum(amount_total), 0) from public.mis_order_base where order_date between v_prev_start and v_start - 1),
        'orders', (select count(*) from public.mis_order_base where order_date between v_start and v_end),
        'leads', (select count(*) from public.leads where created_at::date between v_start and v_end and deleted_at is null),
        'quotes', (select count(*) from public.quotes where quote_date between v_start and v_end and not coalesce(archived, false)),
        'month_to_date', (select coalesce(sum(amount_total), 0) from public.mis_order_base where order_date between date_trunc('month', v_end)::date and v_end),
        'month_target', public.os_company_target(v_end)),
      'money', jsonb_build_object(
        'collected', (select coalesce(sum(amount), 0) from public.order_payments where status = 'verified' and received_on between v_start and v_end),
        'to_collect', (select coalesce(sum(balance), 0) from public.os_mis_receivables_rows()),
        'over_60', (select coalesce(sum(balance), 0) from public.os_mis_receivables_rows() where days > 60)),
      'operations', jsonb_build_object(
        'cards_done', (select count(*) from public.job_cards where status = 'done' and finished_at::date between v_start and v_end),
        'cards_late', (select count(*) from public.job_cards where status in ('waiting', 'ready', 'in_progress') and due_date < v_end),
        'delivered', (select count(*) from public.mis_order_base where delivered_at::date between v_start and v_end),
        'delivered_on_time', (select count(*) from public.mis_order_base where delivered_at::date between v_start and v_end and delivered_at::date <= promised_date),
        'fpy_pct', (select round(100.0 * sum(qty_passed) / nullif(sum(qty_checked), 0), 1) from public.qc_inspections where created_at::date between v_start and v_end),
        'service_open', (select count(*) from public.service_tickets where status not in ('resolved', 'cancelled')),
        'late_pos', (select count(*) from public.purchase_orders where status in ('approved', 'sent', 'partial') and due_date < v_end)),
      'attention', public.os_mis_attention(15),
      'actions', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'title', a.title, 'owner', p.full_name, 'due_on', a.due_on, 'status', a.status,
          'late', a.status = 'open' and a.due_on < p_on) order by a.due_on nulls last), '[]')
        from public.mis_actions a left join public.profiles p on p.id = a.owner_id
        where a.status = 'open' or a.done_at::date >= v_start));
  end if;
  insert into public.mis_briefs (kind, period_start, period_end, data) values (p_kind, v_start, v_end, v)
  on conflict (kind, period_start) do update set data = excluded.data, created_at = now()
  returning id into v_id;
  return v_id;
end;
$$;
revoke all on function public.os_mis_brief_make(text, date) from public, anon, authenticated;

-- Make the latest brief now (management only); the daily sweep makes them on its own.
create or replace function public.os_mis_brief_refresh(p_kind text)
returns uuid language plpgsql security definer set search_path = public as $$
begin
  if not public.os_mis_viewer() then raise exception 'Reports are for the management team' using errcode = '42501'; end if;
  if p_kind not in ('daily', 'weekly') then raise exception 'Daily or weekly'; end if;
  return public.os_mis_brief_make(p_kind, public.os_today());
end;
$$;

create or replace function public.os_mis_brief(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b public.mis_briefs;
begin
  if not public.os_mis_viewer() then raise exception 'Reports are for the management team' using errcode = '42501'; end if;
  if p_id is null then
    select * into b from public.mis_briefs where kind = 'daily' order by period_start desc limit 1;
  else
    select * into b from public.mis_briefs where id = p_id;
  end if;
  if b.id is null then return null; end if;
  return jsonb_build_object('id', b.id, 'kind', b.kind, 'period_start', b.period_start, 'period_end', b.period_end,
    'data', case when public.os_mis_money_viewer() then b.data else b.data - 'cash' - 'money' end, 'money', public.os_mis_money_viewer(),
    'created_at', b.created_at,
    'others', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'kind', x.kind, 'period_start', x.period_start) order by x.period_start desc), '[]')
      from (select * from public.mis_briefs where kind = b.kind order by period_start desc limit 14) x));
end;
$$;

create or replace function public.os_mis_latest(p_kind text)
returns uuid language sql stable security definer set search_path = public as $$
  select id from public.mis_briefs where kind = p_kind and public.os_mis_viewer() order by period_start desc limit 1;
$$;

-- p: {id?, title, owner_id, department_code, due_on, status, note}
create or replace function public.os_mis_action_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; a public.mis_actions;
begin
  if v_id is not null then select * into a from public.mis_actions where id = v_id; end if;
  if not (public.os_mis_viewer() or (a.id is not null and a.owner_id = auth.uid())) then
    raise exception 'Only the review meeting team can add action points' using errcode = '42501';
  end if;
  if v_id is null then
    if nullif(trim(p->>'title'), '') is null then raise exception 'What is the action?'; end if;
    insert into public.mis_actions (title, owner_id, department_code, due_on, note, created_by)
    values (trim(p->>'title'), nullif(p->>'owner_id', '')::uuid, nullif(p->>'department_code', ''), nullif(p->>'due_on', '')::date,
            nullif(trim(p->>'note'), ''), auth.uid())
    returning id into v_id;
  else
    update public.mis_actions set
      title = case when public.os_mis_viewer() then coalesce(nullif(trim(p->>'title'), ''), title) else title end,
      owner_id = case when public.os_mis_viewer() and p ? 'owner_id' then nullif(p->>'owner_id', '')::uuid else owner_id end,
      due_on = case when public.os_mis_viewer() and p ? 'due_on' then nullif(p->>'due_on', '')::date else due_on end,
      status = coalesce(nullif(p->>'status', ''), status),
      done_at = case when p->>'status' = 'done' and status <> 'done' then now() when p->>'status' = 'open' then null else done_at end,
      note = case when p ? 'note' then nullif(trim(p->>'note'), '') else note end
    where id = v_id;
  end if;
  return v_id;
end;
$$;

create or replace view public.mis_action_list as
select a.id, a.title, a.owner_id, p.full_name as owner_name, a.department_code, a.due_on, a.status, a.note, a.created_at, a.done_at,
       cb.full_name as created_by_name, (a.status = 'open' and a.due_on < public.os_today()) as late
from public.mis_actions a
left join public.profiles p on p.id = a.owner_id
left join public.profiles cb on cb.id = a.created_by
where auth.uid() is not null and (public.os_mis_viewer() or a.owner_id = auth.uid());

-- Owners to pick for action points (management only): active staff with their role.
create or replace view public.mis_people as
select p.id, p.full_name, rt.name as role_name, ua.department_code
from public.user_access ua join public.profiles p on p.id = ua.user_id left join public.role_templates rt on rt.id = ua.role_template_id
where ua.is_active and ua.user_type = 'staff' and public.os_mis_viewer();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. KPI scorecards
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_kpi_label(p_metric text)
returns text language sql immutable as $$
  select case p_metric
    when 'sales_booked' then 'Sales booked (₹)' when 'lead_response_pct' then 'New enquiries answered in time (%)'
    when 'quote_win_pct' then 'Deals won out of deals closed (%)' when 'service_on_time_pct' then 'Service tickets fixed in time (%)'
    when 'costing_on_time_pct' then 'Costing requests priced in time (%)' when 'first_pass_yield_pct' then 'Pieces passing the check first time (%)'
    when 'cards_on_time_pct' then 'Job cards finished by their date (%)' when 'delivery_on_time_pct' then 'Orders delivered by the promised date (%)'
    when 'po_on_time_pct' then 'Purchase orders received by their date (%)' when 'collections' then 'Money collected (₹)' else p_metric end;
$$;

-- The figure for one person and month. Returns null when there is nothing to measure.
create or replace function public.os_kpi_value(p_metric text, p_user uuid, p_from date, p_to date)
returns numeric language plpgsql stable security definer set search_path = public as $$
begin
  return case p_metric
    when 'sales_booked' then (select coalesce(sum(amount_total), 0) from public.mis_order_base where salesperson_id = p_user and order_date between p_from and p_to)
    when 'lead_response_pct' then (select round(100.0 * count(*) filter (where l.first_response_at <= l.created_at + make_interval(mins => coalesce(s.sla_minutes, 1440)))
        / nullif(count(*), 0), 1)
      from public.leads l left join public.lead_sources s on s.code = l.source_code
      where l.owner_id = p_user and l.created_at::date between p_from and p_to and l.deleted_at is null)
    when 'quote_win_pct' then (select round(100.0 * count(*) filter (where stage_code = 'won') / nullif(count(*), 0), 1) from public.leads
      where owner_id = p_user and stage_code in ('won', 'lost') and coalesce(closed_at, updated_at)::date between p_from and p_to)
    when 'service_on_time_pct' then (select round(100.0 * count(*) filter (where resolved_at <= due_at) / nullif(count(*), 0), 1) from public.service_tickets
      where owner_id = p_user and resolved_at::date between p_from and p_to)
    when 'costing_on_time_pct' then (select round(100.0 * count(*) filter (where priced_at <= due_at) / nullif(count(*), 0), 1) from public.costing_requests
      where assigned_to = p_user and priced_at::date between p_from and p_to)
    when 'first_pass_yield_pct' then (select round(100.0 * sum(qty_passed) / nullif(sum(qty_checked), 0), 1) from public.qc_inspections
      where created_at::date between p_from and p_to
        and (public.os_my_role_code(p_user) <> 'qc_supervisor' or inspected_by = p_user))
    when 'cards_on_time_pct' then (select round(100.0 * count(*) filter (where finished_at::date <= due_date) / nullif(count(*), 0), 1) from public.job_cards
      where status = 'done' and due_date is not null and finished_at::date between p_from and p_to)
    when 'delivery_on_time_pct' then (select round(100.0 * count(*) filter (where delivered_at::date <= promised_date) / nullif(count(*), 0), 1)
      from public.mis_order_base where promised_date is not null and delivered_at::date between p_from and p_to)
    when 'po_on_time_pct' then (select round(100.0 * count(*) filter (where r.first_at::date <= p.due_date) / nullif(count(*), 0), 1)
      from public.purchase_orders p cross join lateral (select min(received_at) first_at from public.goods_receipts g where g.po_id = p.id) r
      where p.due_date between p_from and p_to and p.status not in ('draft', 'to_approve', 'cancelled'))
    when 'collections' then (select coalesce(sum(amount), 0) from public.order_payments where status = 'verified' and received_on between p_from and p_to)
  end;
end;
$$;
revoke all on function public.os_kpi_value(text, uuid, date, date) from public, anon, authenticated;

-- Work out (or refresh, while not approved) the scorecards of everyone whose role has KPIs, for a month.
create or replace function public.os_kpi_generate(p_month date)
returns int language plpgsql security definer set search_path = public as $$
declare
  v_month date := date_trunc('month', p_month)::date;
  v_end date := (date_trunc('month', p_month) + interval '1 month - 1 day')::date;
  r record;
  m record;
  v_metrics jsonb;
  v_actual numeric; v_target numeric; v_score numeric; v_wsum numeric; v_w int;
  n int := 0;
begin
  if auth.uid() is not null and not (public.os_is_top_exec() or public.os_my_role_code() = 'hr_manager') then
    raise exception 'Only HR or the GM work out scorecards' using errcode = '42501';
  end if;
  for r in select ua.user_id, rt.code as role_code from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
           join public.profiles p on p.id = ua.user_id
           where ua.is_active and coalesce(p.is_active, true) and exists (select 1 from public.kpi_targets k where k.role_code = rt.code and k.active) loop
    if exists (select 1 from public.kpi_scorecards where user_id = r.user_id and month = v_month and status = 'approved') then continue; end if;
    v_metrics := '[]'; v_wsum := 0; v_w := 0;
    for m in select * from public.kpi_targets where role_code = r.role_code and active order by weight desc, metric loop
      v_actual := public.os_kpi_value(m.metric, r.user_id, v_month, v_end);
      v_target := case when m.metric = 'sales_booked'
        then (select sum(amount) from public.sales_targets where month = v_month and user_id = r.user_id) else m.target end;
      v_score := case when v_actual is null or coalesce(v_target, 0) <= 0 then null else least(120, round(100.0 * v_actual / v_target, 1)) end;
      v_metrics := v_metrics || jsonb_build_array(jsonb_build_object('metric', m.metric, 'label', public.os_kpi_label(m.metric),
        'actual', v_actual, 'target', v_target, 'weight', m.weight, 'score', v_score));
      if v_score is not null then v_wsum := v_wsum + v_score * m.weight; v_w := v_w + m.weight; end if;
    end loop;
    insert into public.kpi_scorecards as s (user_id, month, role_code, metrics, auto_score, score)
    values (r.user_id, v_month, r.role_code, v_metrics, case when v_w > 0 then round(v_wsum / v_w, 1) end, case when v_w > 0 then round(v_wsum / v_w, 1) end)
    on conflict (user_id, month) do update set role_code = excluded.role_code, metrics = excluded.metrics, auto_score = excluded.auto_score,
      score = case when s.rating is null then excluded.auto_score
                   else round(excluded.auto_score * (100 - public.os_setting_num('kpi.rating_weight', 20)) / 100.0
                              + s.rating * 20 * public.os_setting_num('kpi.rating_weight', 20) / 100.0, 1) end;
    n := n + 1;
  end loop;
  return n;
end;
$$;

-- The manager rates a scorecard 1-5 with a note.
create or replace function public.os_scorecard_rate(p_id uuid, p_rating int, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare s public.kpi_scorecards; v_w numeric := public.os_setting_num('kpi.rating_weight', 20);
begin
  select * into s from public.kpi_scorecards where id = p_id for update;
  if s.id is null then raise exception 'Scorecard not found'; end if;
  if not (public.os_is_top_exec() or exists (select 1 from public.user_access where user_id = s.user_id and reports_to = auth.uid())) then
    raise exception 'Only the person''s manager rates this scorecard' using errcode = '42501';
  end if;
  if s.user_id = auth.uid() then raise exception 'You cannot rate your own scorecard'; end if;
  if s.status = 'approved' then raise exception 'This scorecard is already approved'; end if;
  if p_rating not between 1 and 5 then raise exception 'Rate from 1 to 5'; end if;
  if p_rating in (1, 5) and nullif(trim(p_note), '') is null then raise exception 'Say why for a rating of 1 or 5'; end if;
  update public.kpi_scorecards set rating = p_rating, rating_note = nullif(trim(p_note), ''), rated_by = auth.uid(), rated_at = now(),
    status = 'reviewed',
    score = case when auto_score is null then p_rating * 20 else round(auto_score * (100 - v_w) / 100.0 + p_rating * 20 * v_w / 100.0, 1) end
  where id = p_id;
end;
$$;

-- The GM / MD approve the month's reviewed scorecards (all at once, or one).
create or replace function public.os_scorecard_approve(p_month date, p_id uuid default null)
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD approve scorecards' using errcode = '42501'; end if;
  update public.kpi_scorecards set status = 'approved', approved_by = auth.uid(), approved_at = now()
  where status = 'reviewed' and (p_id is null and month = date_trunc('month', p_month)::date or id = p_id);
  get diagnostics n = row_count;
  return n;
end;
$$;

create or replace view public.kpi_scorecard_list as
select s.id, s.user_id, p.full_name, p.department, s.month, s.role_code, rt.name as role_name, s.metrics, s.auto_score, s.rating, s.rating_note,
       rb.full_name as rated_by_name, s.rated_at, s.score, s.status, ab.full_name as approved_by_name, s.approved_at,
       ua.reports_to, mgr.full_name as manager_name,
       (s.status <> 'approved' and s.user_id <> auth.uid()
        and (public.os_is_top_exec() or ua.reports_to = auth.uid())) as can_rate,
       public.os_is_top_exec() as can_approve
from public.kpi_scorecards s
join public.profiles p on p.id = s.user_id
left join public.role_templates rt on rt.code = s.role_code
left join public.user_access ua on ua.user_id = s.user_id
left join public.profiles mgr on mgr.id = ua.reports_to
left join public.profiles rb on rb.id = s.rated_by
left join public.profiles ab on ab.id = s.approved_by
where public.os_scorecard_viewer(s.user_id);

create or replace view public.kpi_target_list as
select k.id, k.role_code, rt.name as role_name, k.metric, public.os_kpi_label(k.metric) as label, k.target, k.weight, k.active
from public.kpi_targets k left join public.role_templates rt on rt.code = k.role_code
where auth.uid() is not null;

-- p: {role_code, metric, target, weight, active}
create or replace function public.os_kpi_target_save(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.os_is_top_exec() or public.os_my_role_code() = 'hr_manager') then
    raise exception 'Only HR or the GM change KPI targets' using errcode = '42501';
  end if;
  if coalesce((p->>'weight')::int, 0) not between 0 and 100 then raise exception 'Weight is from 0 to 100'; end if;
  insert into public.kpi_targets (role_code, metric, target, weight, active)
  values (p->>'role_code', p->>'metric', nullif(p->>'target', '')::numeric, (p->>'weight')::int, coalesce((p->>'active')::boolean, true))
  on conflict (role_code, metric) do update set target = excluded.target, weight = excluded.weight, active = excluded.active;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Sweep: morning brief daily, weekly pack on Monday, scorecards on the 1st
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_mis_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_today date := public.os_today();
  v_id uuid; v jsonb; out jsonb := '{}';
  r record;
begin
  if not exists (select 1 from public.mis_briefs where kind = 'daily' and period_start = v_today) then
    v_id := public.os_mis_brief_make('daily', v_today);
    select data into v from public.mis_briefs where id = v_id;
    perform public.os_notify('mis.morning_brief', 'Morning brief · ' || to_char(v_today, 'Dy DD Mon'),
      'Yesterday ₹' || to_char((v->'yesterday'->>'bookings')::numeric, 'FM99,99,99,990') || ' booked, ₹'
        || to_char((v->'yesterday'->>'collected')::numeric, 'FM99,99,99,990') || ' collected. '
        || jsonb_array_length(v->'attention') || ' things need attention.',
      '/mis/brief/' || v_id, null, 'mis_brief', v_id);
    out := out || jsonb_build_object('daily', v_id);
  end if;
  if extract(isodow from v_today) = 1 and not exists (select 1 from public.mis_briefs where kind = 'weekly' and period_start = v_today - 7) then
    v_id := public.os_mis_brief_make('weekly', v_today);
    perform public.os_notify('mis.weekly_pack', 'Weekly pack · week of ' || to_char(v_today - 7, 'DD Mon'),
      'Last week against targets, flags and the meeting''s action points.', '/mis/week/' || v_id, null, 'mis_brief', v_id);
    out := out || jsonb_build_object('weekly', v_id);
  end if;
  if extract(day from v_today) = 1 and not exists (select 1 from public.kpi_scorecards where month = date_trunc('month', v_today - 1)::date) then
    out := out || jsonb_build_object('scorecards', public.os_kpi_generate(v_today - 1));
    perform public.os_notify('kpi.scorecards_ready', 'Scorecards for ' || to_char(v_today - 1, 'Mon YYYY') || ' are ready',
      'Managers rate their team; the GM approves.', '/mis/scorecards', null, 'kpi', null);
    for r in select s.user_id, p.full_name from public.kpi_scorecards s join public.profiles p on p.id = s.user_id
             where s.month = date_trunc('month', v_today - 1)::date and s.status = 'to_review' loop
      perform public.os_notify('kpi.scorecard_to_review', 'Rate ' || r.full_name || '''s scorecard', to_char(v_today - 1, 'Mon YYYY'),
        '/mis/scorecards', r.user_id, 'kpi', null);
    end loop;
  end if;
  return out;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 10. Grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$
declare f text;
begin
  foreach f in array array[
    'os_mis_viewer()', 'os_mis_money_viewer()', 'os_mis_sales_viewer()', 'os_mis_sees_person(uuid, uuid)', 'os_target_editor(boolean)', 'os_scorecard_viewer(uuid)',
    'os_mis_overview(date)', 'os_mis_sales(date, date, uuid)', 'os_mis_money(date)', 'os_mis_operations(date, date)',
    'os_target_save(jsonb)', 'os_targets(date)', 'os_mis_brief_refresh(text)', 'os_mis_brief(uuid)', 'os_mis_latest(text)',
    'os_mis_action_save(jsonb)', 'os_kpi_label(text)', 'os_kpi_generate(date)', 'os_scorecard_rate(uuid, int, text)',
    'os_scorecard_approve(date, uuid)', 'os_kpi_target_save(jsonb)', 'os_mis_sweep()'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
  end loop;
end $$;

grant execute on function public.os_mis_viewer(), public.os_mis_money_viewer(), public.os_mis_sales_viewer(), public.os_mis_sees_person(uuid, uuid),
  public.os_target_editor(boolean), public.os_scorecard_viewer(uuid), public.os_mis_overview(date), public.os_mis_sales(date, date, uuid),
  public.os_mis_money(date), public.os_mis_operations(date, date), public.os_target_save(jsonb), public.os_targets(date),
  public.os_mis_brief_refresh(text), public.os_mis_brief(uuid), public.os_mis_latest(text), public.os_mis_action_save(jsonb),
  public.os_kpi_label(text), public.os_kpi_generate(date), public.os_scorecard_rate(uuid, int, text),
  public.os_scorecard_approve(date, uuid), public.os_kpi_target_save(jsonb)
  to authenticated;
grant execute on function public.os_mis_sweep(), public.os_kpi_generate(date) to service_role;

revoke all on public.mis_action_list, public.mis_people, public.kpi_scorecard_list, public.kpi_target_list from public, anon;
grant select on public.mis_action_list, public.mis_people, public.kpi_scorecard_list, public.kpi_target_list to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270106100000', 'phase6c_reports');

-- ═════ 20270107100000_phase7a_partners.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270107100000') then raise exception 'Step already run: 20270107100000_phase7a_partners.sql is on live. Stop and tell Claude.'; end if; end $guard$;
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

insert into supabase_migrations.schema_migrations (version, name) values ('20270107100000', 'phase7a_partners');

-- ═════ 20270107110000_phase7a_partner_photos.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270107110000') then raise exception 'Step already run: 20270107110000_phase7a_partner_photos.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 7a follow-up: partner and architect logins can open the photos of catalogue products in their brands.
-- Staff keep the existing rule (catalogue access). Read only.
drop policy if exists "OS catalogue: partners open their brands' product photos" on storage.objects;
create policy "OS catalogue: partners open their brands' product photos" on storage.objects
  for select to authenticated
  using (bucket_id = 'os-catalogue' and public.os_my_partner() is not null and exists (
    select 1 from public.products p
    join public.partner_brands pb on pb.brand_id = p.brand_id and pb.partner_id = public.os_my_partner() and pb.active
    where p.image_path = storage.objects.name and p.is_catalogue and not p.archived));

-- Find an existing login by its email, to link it to a partner (network team only). Logins are not created here:
-- a new account also needs a row in the people list SalaryBox uses, which waits for a decision on keeping partners
-- out of attendance and payroll.
create or replace function public.os_partner_find_login(p_email text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r record;
begin
  if not public.os_network_staff() then raise exception 'Only the network team can link logins' using errcode = '42501'; end if;
  select u.id, p.full_name, ua.user_type into r from auth.users u join public.profiles p on p.id = u.id
    left join public.user_access ua on ua.user_id = u.id where lower(u.email) = lower(trim(p_email));
  if r.id is null then return null; end if;
  return jsonb_build_object('user_id', r.id, 'name', r.full_name, 'user_type', r.user_type);
end;
$$;
revoke all on function public.os_partner_find_login(text) from public, anon;
grant execute on function public.os_partner_find_login(text) to authenticated;

-- The partner owner's team (portal → Team): their logins and each staff member's discount limit.
create or replace function public.os_partner_team()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.os_partner_owner() then raise exception 'Only the partner owner manages the team' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('user_id', ua.user_id, 'name', p.full_name, 'type', ua.user_type, 'active', ua.is_active,
      'max_discount_pct', sl.max_discount_pct, 'me', ua.user_id = auth.uid()) order by ua.user_type, p.full_name), '[]')
    from public.user_access ua join public.profiles p on p.id = ua.user_id left join public.partner_staff_limits sl on sl.user_id = ua.user_id
    where ua.partner_id = public.os_my_partner());
end;
$$;
revoke all on function public.os_partner_team() from public, anon;
grant execute on function public.os_partner_team() to authenticated;

-- The architect on one order and their fee (sales side of the order, Accounts, network team), with the architects
-- who can be picked.
create or replace function public.os_order_architect(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null or not (public.os_order_sales_side(o.salesperson_id, o.brand_id) or public.os_accounts_viewer() or public.os_network_viewer()) then
    raise exception 'Order not found' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'architect_id', o.architect_contact_id, 'architect', (select name from public.contacts where id = o.architect_contact_id),
    'fee_pct', o.architect_fee_pct, 'fee_amount', o.architect_fee_amount,
    'fee', coalesce(o.architect_fee_amount, round(o.amount_untaxed * coalesce(o.architect_fee_pct, 0) / 100, 0)),
    'fee_due', exists (select 1 from public.partner_ledger where order_id = o.id and kind = 'architect_fee'),
    'choices', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'city', pp.city) order by c.name), '[]')
      from public.partner_profiles pp join public.contacts c on c.id = pp.contact_id where pp.partner_type = 'architect' and pp.status = 'active'));
end;
$$;
revoke all on function public.os_order_architect(uuid) from public, anon;
grant execute on function public.os_order_architect(uuid) to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270107110000', 'phase7a_partner_photos');

-- ═════ 20270108100000_phase7b_sales_tools.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270108100000') then raise exception 'Step already run: 20270108100000_phase7b_sales_tools.sql is on live. Stop and tell Claude.'; end if; end $guard$;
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

insert into supabase_migrations.schema_migrations (version, name) values ('20270108100000', 'phase7b_sales_tools');

-- ═════ 20270108110000_phase7b_quote_tools.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270108110000') then raise exception 'Step already run: 20270108110000_phase7b_quote_tools.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 7b follow-up: what the quote page shows for offers: the partner a quote is made for, the sets added,
-- the active partners to choose from (with their discount for the quote's brand) and the sets of that brand.
create or replace function public.os_quote_tools(p_quote uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare q public.quotes;
begin
  select * into q from public.quotes where id = p_quote;
  if q.id is null or not public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id) then raise exception 'Quote not found'; end if;
  return jsonb_build_object(
    'partner_id', q.partner_id,
    'partner_name', (select name from public.contacts where id = q.partner_id),
    'bundle_note', q.bundle_note,
    'partners', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'city', c.city, 'discount_pct', pb.discount_pct) order by c.name), '[]')
                 from public.partner_profiles pp join public.contacts c on c.id = pp.contact_id
                 join public.partner_brands pb on pb.partner_id = pp.contact_id and pb.active and pb.brand_id = q.brand_id
                 where pp.status = 'active' and pp.partner_type <> 'architect'),
    'sets', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'bundle_price', b.bundle_price,
                 'items', (select count(*) from public.bundle_items bi where bi.bundle_id = b.id)) order by b.name), '[]')
             from public.bundles b where b.active and (b.brand_id is null or b.brand_id = q.brand_id)));
end;
$$;
revoke all on function public.os_quote_tools(uuid) from public, anon;
grant execute on function public.os_quote_tools(uuid) to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270108110000', 'phase7b_quote_tools');

commit;
select 'Step 08 of 10 done' as result;
