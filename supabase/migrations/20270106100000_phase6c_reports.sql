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
