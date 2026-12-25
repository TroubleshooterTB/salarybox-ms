-- Step 45: scorecard figures for every role, and the 'ready for promotion' check. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270208100000') then raise exception 'Step already run: 20270208100000_scorecards_every_role.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Scorecards for every role, and a "ready for promotion" check (GM, 25 Dec 2026).
--
-- Until now only sales, costing, factory, purchase, logistics, OM and accounts had figures on their monthly scorecard;
-- everyone else was scored on the manager's rating alone. This adds figures the app already records for every role:
-- attendance and punctuality (read from SalaryBox punches, leave, holidays and weekly offs; nothing in SalaryBox is
-- changed), tasks done on time, designs on time, materials lists checked, dispatch and installation on time, customer
-- ratings, stock counts that match, materials given to the floor, a worker's own job cards and quality, posts on time,
-- enquiries from marketing, filing deadlines, payments verified, problems fixed, Reconnect calls and follow-ups with a
-- next step agreed. Sales booked now counts before GST, like the incentive. HR and the GM can change every target and
-- weight on the Scorecards page as before; the weights below are only a start.
--
-- Promotion: a person is flagged "ready for promotion" when, over the last 12 months, their approved scorecards average
-- 80 or more with no month below 60 (at least 9 months scored), attendance is 95% or more, they have been with us at
-- least a year, and their last two yearly ratings are 4 or 5. Every number is a setting. The GM / MD record the decision
-- (promoted, not yet, look again later). The rule only flags; it never changes a role or salary.

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings
insert into public.os_settings (key, value, description) values
  ('kpi.dispatch_days', '2', 'Days allowed from "ready and paid" to dispatch for dispatch on time'),
  ('promotion.min_avg_score', '80', 'Promotion: average approved scorecard score over the period'),
  ('promotion.min_month_score', '60', 'Promotion: no approved scorecard below this'),
  ('promotion.months', '12', 'Promotion: months of scorecards looked at'),
  ('promotion.min_months_scored', '9', 'Promotion: approved scorecards needed in that period'),
  ('promotion.min_attendance', '95', 'Promotion: attendance % over the period'),
  ('promotion.min_months_with_us', '12', 'Promotion: months since joining'),
  ('promotion.min_year_rating', '4', 'Promotion: yearly review rating needed'),
  ('promotion.years', '2', 'Promotion: last yearly reviews that must reach that rating')
on conflict (key) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('hr.promotion_ready', 'hr.recruitment', 'Ready for promotion', 'Someone now meets the promotion rule', false, 171)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values ('hr.promotion_ready', 'role', 'hr_manager', '{in_app,push}'), ('hr.promotion_ready', 'role', 'gm', '{in_app}')) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. The figures
alter table public.kpi_targets drop constraint if exists kpi_targets_metric_check;
alter table public.kpi_targets add constraint kpi_targets_metric_check check (metric in (
  'sales_booked', 'lead_response_pct', 'quote_win_pct', 'service_on_time_pct', 'costing_on_time_pct', 'first_pass_yield_pct',
  'cards_on_time_pct', 'delivery_on_time_pct', 'po_on_time_pct', 'collections',
  'attendance_pct', 'punctuality_pct', 'tasks_on_time_pct', 'design_on_time_pct', 'bom_checked_pct', 'dispatch_on_time_pct',
  'install_on_time_pct', 'install_rating', 'count_accuracy_pct', 'material_issue_pct', 'worker_cards_on_time_pct',
  'worker_quality_pct', 'content_on_time_pct', 'leads_generated', 'reconnect_contacted', 'next_step_pct',
  'payments_verified_pct', 'deadlines_on_time_pct', 'problems_fixed_pct'));

create or replace function public.os_kpi_label(p_metric text)
returns text language sql immutable as $$
  select case p_metric
    when 'sales_booked' then 'Sales booked, before GST (₹)' when 'lead_response_pct' then 'New enquiries answered in time (%)'
    when 'quote_win_pct' then 'Deals won out of deals closed (%)' when 'service_on_time_pct' then 'Service tickets fixed in time (%)'
    when 'costing_on_time_pct' then 'Costing requests priced in time (%)' when 'first_pass_yield_pct' then 'Pieces passing the check first time (%)'
    when 'cards_on_time_pct' then 'Job cards finished by their date (%)' when 'delivery_on_time_pct' then 'Orders delivered by the promised date (%)'
    when 'po_on_time_pct' then 'Purchase orders received by their date (%)' when 'collections' then 'Money collected (₹)'
    when 'attendance_pct' then 'Attendance on working days (%)' when 'punctuality_pct' then 'Days punched in on time (%)'
    when 'tasks_on_time_pct' then 'Order tasks done by their date (%)' when 'design_on_time_pct' then 'Designs signed off by their date (%)'
    when 'bom_checked_pct' then 'Materials lists checked within 2 days (%)' when 'dispatch_on_time_pct' then 'Orders dispatched within 2 days of ready and paid (%)'
    when 'install_on_time_pct' then 'Installations finished on the planned day (%)' when 'install_rating' then 'Customer rating after installation (out of 5)'
    when 'count_accuracy_pct' then 'Stock counts matching the system (%)' when 'material_issue_pct' then 'Floor material requests closed within a day (%)'
    when 'worker_cards_on_time_pct' then 'My job cards finished by their date (%)' when 'worker_quality_pct' then 'My pieces passing the check (%)'
    when 'content_on_time_pct' then 'Posts published by their planned date (%)' when 'leads_generated' then 'Enquiries from ads, website, WhatsApp, Instagram, email'
    when 'reconnect_contacted' then 'Reconnect contacts called or messaged' when 'next_step_pct' then 'Follow-ups ending with a next step agreed (%)'
    when 'payments_verified_pct' then 'Customer payments verified within a day (%)' when 'deadlines_on_time_pct' then 'Filing deadlines done on time (%)'
    when 'problems_fixed_pct' then 'Reported app problems answered within 3 days (%)' else p_metric end;
$$;

-- Attendance units for one person and day: what was expected (1, a half day of approved leave 0.5, a day off 0) and
-- what they gave (an In punch 1, a punch marked Half Day 0.5). Read only from SalaryBox data.
create or replace function public.os_kpi_attendance(p_user uuid, p_from date, p_to date)
returns table (expected numeric, present numeric, punched int, on_time int)
language sql stable security definer set search_path = public as $$
  -- Same day rules as SalaryBox payroll: weekly off (Sunday if not set; the second weekly off counts from 1 Dec 2026),
  -- holidays for all branches or the person's branches, approved leave (a half day counts half). A punch marked Half Day
  -- or Late Half Day counts half; Late counts as present but not on time; Absent counts nothing.
  with p as (select pr.*, b.shift_start, coalesce(b.buffer_minutes, 0) as buffer_minutes
             from public.profiles pr left join public.branches b on b.name = pr.branch where pr.id = p_user),
  d as (select g::date as day from generate_series(greatest(p_from, coalesce((select joining_date from p), p_from)),
                                                    least(p_to, public.os_today() - 1, coalesce((select date_of_leaving from p), p_to)), interval '1 day') g),
  e as (
    select d.day,
      case
        when extract(dow from d.day)::int = coalesce((select weekly_off_day from p), 0) then 0
        when coalesce((select weekly_off_day_2 from p), -1) >= 0 and extract(dow from d.day)::int = (select weekly_off_day_2 from p)
             and d.day >= date '2026-12-01' then 0
        when exists (select 1 from public.holidays h, p where h.date = d.day
                     and (h.branch is null or h.branch = 'All Branches' or h.branch = p.branch or h.branch = any (coalesce(p.multiple_branches, '{}')))) then 0
        when exists (select 1 from public.leave_requests l where l.user_id = p_user and lower(l.status) = 'approved'
                     and d.day between l.start_date and l.end_date and not coalesce(l.is_half_day, false)) then 0
        when exists (select 1 from public.leave_requests l where l.user_id = p_user and lower(l.status) = 'approved'
                     and d.day between l.start_date and l.end_date and coalesce(l.is_half_day, false)) then 0.5
        else 1 end as expected,
      fi.first_in, fi.first_status
    from d
    left join lateral (select a."timestamp" as first_in, a.status as first_status from public.attendance a
                       where a.user_id = p_user and a.type = 'In' and (a."timestamp" at time zone 'Asia/Kolkata')::date = d.day
                       order by a."timestamp" limit 1) fi on true)
  select coalesce(sum(e.expected), 0),
         coalesce(sum(case when e.expected = 0 or e.first_in is null or e.first_status = 'Absent' then 0
                           when e.first_status in ('Half Day', 'Late Half Day') then least(0.5, e.expected) else e.expected end), 0),
         count(*) filter (where e.first_in is not null and coalesce(e.first_status, '') <> 'Absent')::int,
         count(*) filter (where e.first_in is not null and coalesce(e.first_status, '') not in ('Absent', 'Late', 'Late Half Day', 'Half Day')
                          and (e.first_in at time zone 'Asia/Kolkata')::time
                              <= coalesce((select shift_start from p), time '09:30') + make_interval(mins => (select buffer_minutes from p)::int))::int
  from e;
$$;
revoke all on function public.os_kpi_attendance(uuid, date, date) from public, anon, authenticated;

-- The figure for one person and month. Returns null when there is nothing to measure (then it does not count).
create or replace function public.os_kpi_value(p_metric text, p_user uuid, p_from date, p_to date)
returns numeric language plpgsql stable security definer set search_path = public as $$
declare v_role text := public.os_my_role_code(p_user); a record;
  v_team uuid[] := array(select t.id from public.install_teams t where t.lead_id = p_user or p_user = any (t.member_ids));
  v_all boolean := v_role in ('logistics_manager', 'om', 'gm', 'md');
begin
  if p_metric in ('attendance_pct', 'punctuality_pct') then
    select * into a from public.os_kpi_attendance(p_user, p_from, p_to);
    return case p_metric
      when 'attendance_pct' then case when a.expected > 0 then least(100, round(100.0 * a.present / a.expected, 1)) end
      else case when a.punched > 0 then round(100.0 * a.on_time / a.punched, 1) end end;
  end if;
  return case p_metric
    when 'sales_booked' then (select coalesce(sum(coalesce(o.amount_untaxed, round(o.amount_total / 1.18, 2))), 0)
      from public.orders o join public.mis_order_base b on b.id = o.id where b.salesperson_id = p_user and b.order_date between p_from and p_to)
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
        and (v_role <> 'qc_supervisor' or inspected_by = p_user))
    when 'cards_on_time_pct' then (select round(100.0 * count(*) filter (where finished_at::date <= due_date) / nullif(count(*), 0), 1) from public.job_cards
      where status = 'done' and due_date is not null and finished_at::date between p_from and p_to)
    when 'delivery_on_time_pct' then (select round(100.0 * count(*) filter (where delivered_at::date <= promised_date) / nullif(count(*), 0), 1)
      from public.mis_order_base where promised_date is not null and delivered_at::date between p_from and p_to)
    when 'po_on_time_pct' then (select round(100.0 * count(*) filter (where r.first_at::date <= p.due_date) / nullif(count(*), 0), 1)
      from public.purchase_orders p cross join lateral (select min(received_at) first_at from public.goods_receipts g where g.po_id = p.id) r
      where p.due_date between p_from and p_to and p.status not in ('draft', 'to_approve', 'cancelled'))
    when 'collections' then (select coalesce(sum(amount), 0) from public.order_payments where status = 'verified' and received_on between p_from and p_to)

    when 'tasks_on_time_pct' then (select round(100.0 * count(*) filter (where status = 'done' and done_at <= due_at) / nullif(count(*), 0), 1)
      from public.order_tasks where assigned_to = p_user and status <> 'skipped' and due_at is not null and due_at::date between p_from and p_to and due_at < now())
    when 'design_on_time_pct' then (select round(100.0 * count(*) filter (where frozen_at is not null and frozen_at <= due_at) / nullif(count(*), 0), 1)
      from public.design_jobs where status <> 'cancelled' and due_at is not null and due_at::date between p_from and p_to and due_at < now()
        and (v_role = 'design_lead' or designer_id = p_user))
    when 'bom_checked_pct' then (select round(100.0 * count(*) filter (where checked_at is not null and checked_at <= drafted_at + interval '2 days') / nullif(count(*), 0), 1)
      from public.order_boms where version = 1 and drafted_at::date between p_from and p_to and drafted_at < now() - interval '2 days')
    when 'dispatch_on_time_pct' then (select round(100.0 * count(*) filter (where o.dispatched_at <= greatest(o.ready_at, coalesce(o.dispatch_release_at, o.ready_at),
          coalesce((select max(pm.verified_at) from public.order_payments pm where pm.order_id = o.id and pm.status = 'verified'), o.ready_at))
          + make_interval(days => public.os_setting_num('kpi.dispatch_days', 2)::int)) / nullif(count(*), 0), 1)
      from public.orders o where o.ready_at is not null and o.dispatched_at::date between p_from and p_to)
    when 'install_on_time_pct' then (select round(100.0 * count(*) filter (where done_at is not null and (done_at at time zone 'Asia/Kolkata')::date <= scheduled_on) / nullif(count(*), 0), 1)
      from public.installations where scheduled_on between p_from and least(p_to, public.os_today() - 1) and cancel_reason is null and status <> 'cancelled'
        and (v_all or team_id = any (v_team)))
    when 'install_rating' then (select round(avg(r.rating)::numeric, 2) from public.customer_reports r join public.installations i on i.id = r.installation_id
      where r.rating is not null and r.created_at::date between p_from and p_to and (v_all or i.team_id = any (v_team)))
    when 'count_accuracy_pct' then (select round(100.0 * count(*) filter (where abs(coalesce(diff_qty, 0)) <= greatest(0.02 * abs(coalesce(system_qty, 0)), 0)) / nullif(count(*), 0), 1)
      from public.stock_count_lines where counted_by = p_user and counted_at::date between p_from and p_to and counted_qty is not null)
    when 'material_issue_pct' then (select round(100.0 * count(*) filter (where closed_at is not null and closed_at <= created_at + interval '1 day') / nullif(count(*), 0), 1)
      from public.material_requests where status <> 'cancelled' and created_at::date between p_from and p_to and created_at < now() - interval '1 day')
    when 'worker_cards_on_time_pct' then (select round(100.0 * count(*) filter (where c.finished_at::date <= c.due_date) / nullif(count(*), 0), 1)
      from public.job_cards c where c.status = 'done' and c.due_date is not null and c.finished_at::date between p_from and p_to
        and exists (select 1 from public.job_time_logs t where t.job_card_id = c.id and t.worker_id = p_user))
    when 'worker_quality_pct' then (select round(100.0 * sum(c.passed_qty) / nullif(sum(c.passed_qty + c.failed_qty), 0), 1)
      from public.job_cards c where c.finished_at::date between p_from and p_to
        and exists (select 1 from public.job_time_logs t where t.job_card_id = c.id and t.worker_id = p_user))
    when 'content_on_time_pct' then (select round(100.0 * count(*) filter (where published_at is not null and (published_at at time zone 'Asia/Kolkata')::date <= planned_for) / nullif(count(*), 0), 1)
      from public.content_posts where owner_id = p_user and planned_for between p_from and least(p_to, public.os_today() - 1) and status not in ('declined', 'cancelled'))
    when 'leads_generated' then (select count(*) from public.leads where deleted_at is null and created_at::date between p_from and p_to
      and source_code in ('meta_ads', 'instagram_dm', 'website', 'whatsapp', 'email'))
    when 'reconnect_contacted' then (select nullif(count(distinct target_id), 0) from public.reconnect_attempts
      where created_by = p_user and kind <> 'system' and created_at::date between p_from and p_to)
    when 'next_step_pct' then (select round(100.0 * count(*) filter (where coalesce(meta->>'next_step', 'none') <> 'none') / nullif(count(*), 0), 1)
      from public.lead_activities where created_by = p_user and kind in ('call', 'whatsapp', 'visit', 'meeting', 'email')
        and created_at::date between p_from and p_to and created_at >= timestamptz '2026-12-26' and coalesce(meta->>'source', '') <> 'odoo')
    when 'payments_verified_pct' then (select round(100.0 * count(*) filter (where verified_at is not null and verified_at <= created_at + interval '1 day') / nullif(count(*), 0), 1)
      from public.order_payments where created_at::date between p_from and p_to and created_at < now() - interval '1 day'
        and recorded_by is distinct from verified_by and (v_role = 'accountant' or verified_by = p_user))
    when 'deadlines_on_time_pct' then (select round(100.0 * count(*) filter (where status = 'done' and done_at::date <= due_on) / nullif(count(*), 0), 1)
      from public.compliance_tasks where owner_id = p_user and status <> 'not_needed' and due_on between p_from and least(p_to, public.os_today() - 1))
    when 'problems_fixed_pct' then (select round(100.0 * count(*) filter (where handled_at is not null and handled_at <= created_at + interval '3 days') / nullif(count(*), 0), 1)
      from public.problem_reports where created_at::date between p_from and p_to and created_at < now() - interval '3 days')
  end;
end;
$$;
revoke all on function public.os_kpi_value(text, uuid, date, date) from public, anon, authenticated;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Which figures each role is scored on (a start; HR / GM change them on the Scorecards page)
insert into public.kpi_targets (role_code, metric, target, weight)
select r.role_code, r.metric, r.target, r.weight
from (values
  -- sales: the new habits, plus attendance
  ('field_sales', 'reconnect_contacted', 150::numeric, 10), ('field_sales', 'next_step_pct', 80, 10),
  ('asst_store_manager', 'reconnect_contacted', 150, 10), ('asst_store_manager', 'next_step_pct', 80, 10),
  ('store_manager', 'reconnect_contacted', 150, 10), ('store_manager', 'next_step_pct', 80, 10),
  ('bdm', 'reconnect_contacted', 150, 10), ('bdm', 'next_step_pct', 80, 10),
  ('sales_head', 'reconnect_contacted', 150, 10), ('sales_head', 'next_step_pct', 80, 10),
  -- roles that had figures: add their order tasks
  ('cost_accountant', 'tasks_on_time_pct', 90, 10), ('production_manager', 'tasks_on_time_pct', 90, 10),
  ('factory_manager', 'tasks_on_time_pct', 90, 10), ('logistics_manager', 'install_on_time_pct', 90, 30),
  ('logistics_manager', 'tasks_on_time_pct', 90, 10), ('purchase_manager', 'tasks_on_time_pct', 90, 20),
  ('om', 'tasks_on_time_pct', 90, 20), ('accountant', 'payments_verified_pct', 90, 30), ('accountant', 'deadlines_on_time_pct', 100, 30),
  -- design
  ('design_lead', 'design_on_time_pct', 85, 60), ('design_lead', 'tasks_on_time_pct', 90, 20),
  ('product_designer', 'design_on_time_pct', 85, 70), ('product_designer', 'tasks_on_time_pct', 90, 15),
  ('jr_designer', 'design_on_time_pct', 85, 70), ('jr_designer', 'tasks_on_time_pct', 90, 15),
  ('production_engineer', 'bom_checked_pct', 90, 50), ('production_engineer', 'first_pass_yield_pct', 95, 20), ('production_engineer', 'tasks_on_time_pct', 90, 15),
  -- dispatch and installation
  ('dispatch_exec', 'dispatch_on_time_pct', 90, 70), ('dispatch_exec', 'tasks_on_time_pct', 90, 15),
  ('install_lead', 'install_on_time_pct', 90, 50), ('install_lead', 'install_rating', 4.5, 35),
  ('installer', 'install_on_time_pct', 90, 40), ('installer', 'install_rating', 4.5, 30),
  ('helper_loader', 'dispatch_on_time_pct', 90, 20),
  -- stores and floor
  ('stores_keeper', 'count_accuracy_pct', 95, 40), ('stores_keeper', 'material_issue_pct', 90, 30), ('stores_keeper', 'tasks_on_time_pct', 90, 10),
  ('factory_worker', 'worker_cards_on_time_pct', 85, 35), ('factory_worker', 'worker_quality_pct', 95, 30),
  -- marketing
  ('digital_marketer', 'leads_generated', 150, 50), ('digital_marketer', 'content_on_time_pct', 90, 25),
  ('social_media', 'content_on_time_pct', 90, 70),
  -- office
  ('hr_manager', 'deadlines_on_time_pct', 100, 40), ('hr_manager', 'tasks_on_time_pct', 90, 30),
  ('admin_exec', 'deadlines_on_time_pct', 100, 35), ('admin_exec', 'tasks_on_time_pct', 90, 35),
  ('factory_admin', 'deadlines_on_time_pct', 100, 35), ('factory_admin', 'tasks_on_time_pct', 90, 35),
  ('mis_exec', 'problems_fixed_pct', 90, 30), ('mis_exec', 'tasks_on_time_pct', 90, 30),
  ('developer', 'problems_fixed_pct', 90, 60)
) as r(role_code, metric, target, weight)
where exists (select 1 from public.role_templates where code = r.role_code)
on conflict (role_code, metric) do nothing;

-- attendance and punctuality for every staff role (more weight where there is little else to measure)
insert into public.kpi_targets (role_code, metric, target, weight)
select rt.code, m.metric, m.target,
       case when rt.code in ('security_guard', 'helper_loader') then m.heavy when rt.code in ('factory_worker', 'installer') then m.mid else m.normal end
from public.role_templates rt
cross join (values ('attendance_pct', 95::numeric, 10, 20, 60), ('punctuality_pct', 90, 5, 10, 40)) as m(metric, target, normal, mid, heavy)
where rt.code not in ('gm', 'md', 'architect', 'partner_owner', 'partner_staff', 'ca_readonly')
on conflict (role_code, metric) do nothing;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Ready for promotion
create table if not exists public.promotion_flags (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  ready boolean not null default false,
  ready_since date,
  notified_at timestamptz,
  detail jsonb,
  decision text check (decision in ('promoted', 'not_yet', 'later')),
  decision_note text,
  decided_by uuid references public.profiles(id) on delete set null,
  decided_at timestamptz,
  checked_at timestamptz not null default now()
);
alter table public.promotion_flags enable row level security;
revoke all on public.promotion_flags from anon, authenticated;

create or replace function public.os_promotion_viewer()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or coalesce(public.os_my_role_code(), '') = 'hr_manager')
$$;

-- One person against the rule: each check with its value, what is needed, and whether it is met.
create or replace function public.os_promotion_check(p_user uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_months int := public.os_setting_num('promotion.months', 12)::int;
  v_from date := (date_trunc('month', public.os_today()) - make_interval(months => v_months))::date;
  v_to date := (date_trunc('month', public.os_today()) - interval '1 day')::date;
  v_avg numeric; v_min numeric; v_n int; v_att record; v_att_pct numeric; v_join date; v_with int;
  v_years int := public.os_setting_num('promotion.years', 2)::int; v_need numeric := public.os_setting_num('promotion.min_year_rating', 4);
  v_ratings int[]; checks jsonb; v_ready boolean;
begin
  select round(avg(score), 1), min(score), count(*) into v_avg, v_min, v_n
  from public.kpi_scorecards where user_id = p_user and status = 'approved' and month between v_from and v_to and score is not null;
  select * into v_att from public.os_kpi_attendance(p_user, v_from, v_to);
  v_att_pct := case when v_att.expected > 0 then least(100, round(100.0 * v_att.present / v_att.expected, 1)) end;
  select joining_date into v_join from public.profiles where id = p_user;
  v_with := case when v_join is null then null else (extract(year from age(public.os_today(), v_join)) * 12 + extract(month from age(public.os_today(), v_join)))::int end;
  v_ratings := array(select rating from public.hr_reviews where profile_id = p_user and kind = 'year' and rating is not null
                     and status in ('to_approve', 'approved', 'entered') order by created_at desc limit v_years);
  checks := jsonb_build_array(
    jsonb_build_object('key', 'avg', 'label', 'Average scorecard score', 'value', v_avg, 'need', public.os_setting_num('promotion.min_avg_score', 80),
      'met', coalesce(v_avg >= public.os_setting_num('promotion.min_avg_score', 80), false)),
    jsonb_build_object('key', 'min', 'label', 'Lowest month', 'value', v_min, 'need', public.os_setting_num('promotion.min_month_score', 60),
      'met', coalesce(v_min >= public.os_setting_num('promotion.min_month_score', 60), false)),
    jsonb_build_object('key', 'months', 'label', 'Months scored', 'value', v_n, 'need', public.os_setting_num('promotion.min_months_scored', 9),
      'met', v_n >= public.os_setting_num('promotion.min_months_scored', 9)),
    jsonb_build_object('key', 'attendance', 'label', 'Attendance %', 'value', v_att_pct, 'need', public.os_setting_num('promotion.min_attendance', 95),
      'met', coalesce(v_att_pct >= public.os_setting_num('promotion.min_attendance', 95), false)),
    jsonb_build_object('key', 'with_us', 'label', 'Months with us', 'value', v_with, 'need', public.os_setting_num('promotion.min_months_with_us', 12),
      'met', coalesce(v_with >= public.os_setting_num('promotion.min_months_with_us', 12), false)),
    jsonb_build_object('key', 'yearly', 'label', 'Last yearly ratings', 'value', array_to_string(v_ratings, ', '), 'need', v_years || ' × ' || v_need || '+',
      'met', coalesce(array_length(v_ratings, 1), 0) >= v_years and not exists (select 1 from unnest(v_ratings) x where x < v_need)));
  select bool_and((c->>'met')::boolean) into v_ready from jsonb_array_elements(checks) c;
  return jsonb_build_object('ready', coalesce(v_ready, false), 'met', (select count(*) from jsonb_array_elements(checks) c where (c->>'met')::boolean),
    'of', jsonb_array_length(checks), 'checks', checks, 'period', jsonb_build_object('from', v_from, 'to', v_to));
end;
$$;

-- Everyone (or one person) against the rule, for HR, the GM and the MD
create or replace function public.os_promotion_board()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v jsonb;
begin
  if not public.os_promotion_viewer() then raise exception 'Only HR, the GM or the MD see promotion readiness' using errcode = '42501'; end if;
  select coalesce(jsonb_agg(x order by (x->'check'->>'ready')::boolean desc, (x->'check'->>'met')::int desc, x->>'full_name'), '[]') into v from (
    select jsonb_build_object('user_id', p.id, 'full_name', p.full_name, 'job_title', p.job_title, 'department', p.department,
      'role_name', rt.name, 'joining_date', p.joining_date, 'check', public.os_promotion_check(p.id),
      'decision', f.decision, 'decision_note', f.decision_note, 'decided_at', f.decided_at, 'ready_since', f.ready_since) as x
    from public.user_access ua join public.profiles p on p.id = ua.user_id join public.role_templates rt on rt.id = ua.role_template_id
    left join public.promotion_flags f on f.user_id = p.id
    where ua.is_active and coalesce(ua.user_type, 'staff') = 'staff' and coalesce(p.is_active, true) and p.date_of_leaving is null
      and rt.code not in ('gm', 'md', 'ca_readonly')
  ) s;
  return jsonb_build_object('people', v, 'rule', jsonb_build_object(
    'min_avg_score', public.os_setting_num('promotion.min_avg_score', 80), 'min_month_score', public.os_setting_num('promotion.min_month_score', 60),
    'months', public.os_setting_num('promotion.months', 12), 'min_months_scored', public.os_setting_num('promotion.min_months_scored', 9),
    'min_attendance', public.os_setting_num('promotion.min_attendance', 95), 'min_months_with_us', public.os_setting_num('promotion.min_months_with_us', 12),
    'min_year_rating', public.os_setting_num('promotion.min_year_rating', 4), 'years', public.os_setting_num('promotion.years', 2)),
    'can_decide', public.os_is_top_exec());
end;
$$;

create or replace function public.os_promotion_decide(p_user uuid, p_decision text, p_note text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD record a promotion decision' using errcode = '42501'; end if;
  if p_decision not in ('promoted', 'not_yet', 'later') then raise exception 'Choose promoted, not yet or look again later'; end if;
  if p_decision <> 'promoted' and nullif(btrim(p_note), '') is null then raise exception 'Add a short note for the person''s file'; end if;
  insert into public.promotion_flags (user_id, decision, decision_note, decided_by, decided_at)
  values (p_user, p_decision, nullif(btrim(p_note), ''), auth.uid(), now())
  on conflict (user_id) do update set decision = excluded.decision, decision_note = excluded.decision_note,
    decided_by = excluded.decided_by, decided_at = excluded.decided_at;
end;
$$;

create or replace function public.os_promotion_rule_save(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare k text;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD change the promotion rule' using errcode = '42501'; end if;
  foreach k in array array['min_avg_score', 'min_month_score', 'months', 'min_months_scored', 'min_attendance', 'min_months_with_us', 'min_year_rating', 'years'] loop
    if p ? k then
      if coalesce(nullif(p->>k, '')::numeric, -1) < 0 then raise exception 'Enter a number for %', replace(k, '_', ' '); end if;
      insert into public.os_settings (key, value, updated_at, updated_by) values ('promotion.' || k, to_jsonb((p->>k)::numeric), now(), auth.uid())
      on conflict (key) do update set value = excluded.value, updated_at = now(), updated_by = auth.uid();
    end if;
  end loop;
end;
$$;

-- Daily: refresh who meets the rule; tell HR and the GM once when someone newly does
create or replace function public.os_promotion_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; c jsonb; n_new int := 0; n int := 0;
begin
  if auth.uid() is not null and not public.os_promotion_viewer() then raise exception 'Not allowed' using errcode = '42501'; end if;
  if exists (select 1 from public.promotion_flags where checked_at > now() - interval '20 hours') and auth.uid() is null then
    return jsonb_build_object('skipped', true);
  end if;
  for r in select p.id, p.full_name from public.user_access ua join public.profiles p on p.id = ua.user_id join public.role_templates rt on rt.id = ua.role_template_id
           where ua.is_active and coalesce(ua.user_type, 'staff') = 'staff' and coalesce(p.is_active, true) and p.date_of_leaving is null
             and rt.code not in ('gm', 'md', 'ca_readonly') loop
    c := public.os_promotion_check(r.id);
    n := n + 1;
    insert into public.promotion_flags as f (user_id, ready, ready_since, detail, checked_at)
    values (r.id, (c->>'ready')::boolean, case when (c->>'ready')::boolean then public.os_today() end, c, now())
    on conflict (user_id) do update set ready = excluded.ready, detail = excluded.detail, checked_at = now(),
      ready_since = case when excluded.ready then coalesce(f.ready_since, public.os_today()) end,
      notified_at = case when excluded.ready then f.notified_at end;
    if (c->>'ready')::boolean and (select notified_at from public.promotion_flags where user_id = r.id) is null then
      perform public.os_notify('hr.promotion_ready', r.full_name || ' is ready for promotion',
        'Meets the promotion rule: strong scorecards, attendance and yearly ratings. Decide on the Promotions page.', '/hr/promotions', null, 'profile', r.id);
      update public.promotion_flags set notified_at = now() where user_id = r.id;
      n_new := n_new + 1;
    end if;
  end loop;
  return jsonb_build_object('checked', n, 'newly_ready', n_new);
end;
$$;

-- My own progress (on My page): the same checks, for me only
create or replace function public.os_my_promotion()
returns jsonb language sql stable security definer set search_path = public as $$
  select case when auth.uid() is null then null else public.os_promotion_check(auth.uid()) end
$$;

revoke all on function public.os_promotion_viewer(), public.os_promotion_check(uuid), public.os_promotion_board(), public.os_promotion_decide(uuid, text, text),
  public.os_promotion_rule_save(jsonb), public.os_promotion_sweep(), public.os_my_promotion() from public, anon;
grant execute on function public.os_promotion_board(), public.os_promotion_decide(uuid, text, text), public.os_promotion_rule_save(jsonb),
  public.os_promotion_sweep(), public.os_my_promotion() to authenticated, service_role;
grant execute on function public.os_promotion_check(uuid), public.os_promotion_viewer() to service_role;

insert into supabase_migrations.schema_migrations (version, name) values ('20270208100000', 'scorecards_every_role');
commit;
-- What each role is now scored on
select coalesce(rt.name, k.role_code) as role, count(*) as figures, string_agg(public.os_kpi_label(k.metric) || ' ' || k.weight, '; ' order by k.weight desc) as what_counts from public.kpi_targets k left join public.role_templates rt on rt.code = k.role_code where k.active group by 1 order by 1;
