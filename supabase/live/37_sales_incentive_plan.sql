-- Step 37: sales incentive plan (₹ per ₹10 lakh of net sales by % of target, minimum, above-target rate, quarterly catch-up, Sales Head team bonus, paid as customers pay). Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270203100000') then raise exception 'Step already run: 20270203100000_sales_incentive_plan.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Sales incentive plan (GM, 25 Dec 2026)
--   Paid per ₹10 lakh of net sales (orders booked in the month, before GST, delivery and installation lines left out),
--   at a rate set by how much of the personal target was reached:
--     90% or more → ₹7,500 per ₹10 lakh · 70% → ₹5,000 · 50% → ₹2,500 · 25% → ₹1,000 once (minimum incentive)
--   Additions the GM approved:
--     1. Above target: the part of sales above 100% earns ₹10,000 per ₹10 lakh
--     2. Quarterly catch-up: reach 90% over a quarter and each month of it is topped up to the 90% rate
--     3. Team bonus for the Sales Head on the team's total target (₹15,000 at 90%, ₹25,000 at 100%)
--     4. Paid when the money is in: the incentive is released in step with what customers have paid on those orders
--     5. Orders that needed the GM's pricing approval (below the price floor) count at half
--   Everything above is one setting the GM or MD can change on the Sales incentives page.
-- Additive: the old % slabs table stays but is no longer used for the monthly run.


insert into public.os_settings (key, value, description) values
  ('incentive.sales_plan', '{
     "per": 1000000, "pro_rata": true,
     "levels": [{"min": 90, "per_amount": 7500}, {"min": 70, "per_amount": 5000}, {"min": 50, "per_amount": 2500}],
     "minimum": {"min": 25, "amount": 1000},
     "above_target_per_amount": 10000,
     "quarter_catch_up_min": 90,
     "below_floor_share_pct": 50,
     "pay_when_paid": true,
     "team_bonus_role": "sales_head",
     "team_bonus": [{"min": 90, "amount": 15000}, {"min": 100, "amount": 25000}]
   }'::jsonb, 'Sales incentive: rupees per ₹10 lakh of net sales by % of target reached, with the minimum, above-target rate, quarterly catch-up, Sales Head team bonus and payout rules')
on conflict (key) do nothing;

alter table public.commission_statements
  add column if not exists net_sales numeric(14,2),
  add column if not exists base_amount numeric(14,2) not null default 0,
  add column if not exists above_amount numeric(14,2) not null default 0,
  add column if not exists minimum_amount numeric(14,2) not null default 0,
  add column if not exists catch_up_amount numeric(14,2) not null default 0,
  add column if not exists team_bonus numeric(14,2) not null default 0,
  add column if not exists team_detail jsonb,
  add column if not exists per_amount numeric(14,2),
  add column if not exists released_amount numeric(14,2) not null default 0,
  add column if not exists released_at timestamptz;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- A delivery, transport or installation line is not a sale of furniture.
create or replace function public.os_line_is_delivery(p_description text, p_product uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select p.product_type = 'service' or p.name ~* '(deliver|install|transport|freight|courier|shipping|loading)'
                   from public.products p where p.id = p_product), false)
      or (p_product is null and coalesce(p_description, '') ~* '(deliver|install|transport|freight|courier|shipping|loading)');
$$;

-- Net sales of one salesperson's orders booked in a period, one row per order.
create or replace function public.os_incentive_orders(p_user uuid, p_from date, p_to date, p_floor_share numeric)
returns table (order_id uuid, number text, order_date date, net numeric, counted numeric, below_floor boolean, paid_share numeric)
language sql stable security definer set search_path = public as $$
  select o.id, o.number, o.order_date,
    round(coalesce(n.net, 0), 2),
    round(coalesce(n.net, 0) * case when q.approval_reason in ('pricing', 'both') then p_floor_share / 100 else 1 end, 2),
    coalesce(q.approval_reason in ('pricing', 'both'), false),
    case when coalesce(o.amount_total, 0) <= 0 then 1 else least(greatest(coalesce(o.paid_verified, 0) / o.amount_total, 0), 1) end
  from public.orders o
  left join public.quotes q on q.id = o.quote_id
  left join lateral (
    select sum(case when coalesce(o.price_includes_gst, true) then l.amount / (1 + coalesce(l.gst_rate, 18) / 100) else l.amount end) as net
    from public.order_lines l
    where l.order_id = o.id and l.line_kind = 'product' and not public.os_line_is_delivery(l.description, l.product_id)
  ) n on true
  where o.salesperson_id = p_user and o.order_date >= p_from and o.order_date < p_to
    and o.status <> 'cancelled' and o.cancelled_at is null and coalesce(o.order_kind, 'customer') = 'customer';
$$;

-- One person's incentive for one month (before the quarterly catch-up and team bonus).
create or replace function public.os_incentive_calc(p_user uuid, p_month date, p_plan jsonb default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m date := date_trunc('month', p_month)::date;
  plan jsonb := coalesce(p_plan, (select value from public.os_settings where key = 'incentive.sales_plan'));
  per numeric := coalesce((plan->>'per')::numeric, 1000000);
  pro boolean := coalesce((plan->>'pro_rata')::boolean, true);
  v_target numeric; v_net numeric; v_counted numeric; v_paid numeric; v_ach numeric; lv jsonb; v_rate numeric := 0;
  v_base numeric := 0; v_above numeric := 0; v_min numeric := 0; v_orders jsonb; v_above_rate numeric;
begin
  select coalesce(sum(amount), 0) into v_target from public.sales_targets where month = m and user_id = p_user;
  select coalesce(sum(net), 0), coalesce(sum(counted), 0), coalesce(sum(counted * paid_share), 0),
         coalesce(jsonb_agg(jsonb_build_object('order', number, 'order_id', order_id, 'date', order_date, 'net', net, 'counted', counted,
           'below_floor', below_floor, 'paid_pct', round(paid_share * 100)) order by order_date), '[]')
    into v_net, v_counted, v_paid, v_orders
  from public.os_incentive_orders(p_user, m, (m + interval '1 month')::date, coalesce((plan->>'below_floor_share_pct')::numeric, 100));
  v_ach := case when v_target > 0 then round(v_counted / v_target * 100, 2) else 0 end;
  select x into lv from jsonb_array_elements(coalesce(plan->'levels', '[]')) x
  where (x->>'min')::numeric <= v_ach order by (x->>'min')::numeric desc limit 1;
  v_above_rate := nullif(plan->>'above_target_per_amount', '')::numeric;
  if lv is not null and v_target > 0 then
    v_rate := (lv->>'per_amount')::numeric;
    if v_above_rate is not null and v_counted > v_target then
      v_base := v_target / per * v_rate;
      v_above := (v_counted - v_target) / per * v_above_rate;
    else
      v_base := v_counted / per * v_rate;
    end if;
    if not pro then
      v_base := floor(least(v_counted, case when v_above_rate is not null then v_target else v_counted end) / per) * v_rate;
      v_above := case when v_above_rate is not null and v_counted > v_target then floor((v_counted - v_target) / per) * v_above_rate else 0 end;
    end if;
  elsif v_target > 0 and plan ? 'minimum' and v_ach >= coalesce((plan->'minimum'->>'min')::numeric, 1000) then
    v_min := coalesce((plan->'minimum'->>'amount')::numeric, 0);
  end if;
  return jsonb_build_object('month', m, 'target', v_target, 'net', v_net, 'counted', v_counted, 'paid_counted', v_paid,
    'achievement_pct', v_ach, 'per_amount', v_rate, 'base', round(v_base), 'above', round(v_above), 'minimum', v_min,
    'amount', round(v_base) + round(v_above) + v_min,
    'paid_share', case when v_counted > 0 then round(v_paid / v_counted, 4) else 1 end, 'orders', v_orders);
end;
$$;

-- Quarterly catch-up for the quarter that ends with this month (Jun, Sep, Dec, Mar): if the quarter reached the
-- catch-up level, each month is topped up to that level's rate on its own sales.
create or replace function public.os_incentive_catch_up(p_user uuid, p_month date, p_plan jsonb)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m date := date_trunc('month', p_month)::date; k int; c jsonb; v_t numeric := 0; v_c numeric := 0; v_min numeric; v_rate numeric;
  per numeric := coalesce((p_plan->>'per')::numeric, 1000000); v_top numeric := 0; v_rows jsonb := '[]'; v_at numeric; v_had numeric;
begin
  v_min := nullif(p_plan->>'quarter_catch_up_min', '')::numeric;
  if v_min is null or extract(month from m)::int % 3 <> 0 then return jsonb_build_object('amount', 0); end if;
  select (x->>'per_amount')::numeric into v_rate from jsonb_array_elements(coalesce(p_plan->'levels', '[]')) x
  where (x->>'min')::numeric <= v_min order by (x->>'min')::numeric desc limit 1;
  if v_rate is null then return jsonb_build_object('amount', 0); end if;
  for k in 0..2 loop
    c := public.os_incentive_calc(p_user, (m - make_interval(months => k))::date, p_plan);
    v_t := v_t + (c->>'target')::numeric; v_c := v_c + (c->>'counted')::numeric;
    v_at := round((c->>'counted')::numeric / per * v_rate);
    v_had := (c->>'amount')::numeric;
    v_rows := v_rows || jsonb_build_object('month', c->>'month', 'had', v_had, 'at_rate', v_at, 'top_up', greatest(v_at - v_had, 0));
    v_top := v_top + greatest(v_at - v_had, 0);
  end loop;
  if v_t <= 0 or v_c / v_t * 100 < v_min then
    return jsonb_build_object('amount', 0, 'quarter_pct', case when v_t > 0 then round(v_c / v_t * 100, 1) end);
  end if;
  return jsonb_build_object('amount', v_top, 'quarter_pct', round(v_c / v_t * 100, 1), 'months', v_rows);
end;
$$;

-- Team bonus for a team head (by default the Sales Head): the head and everyone they manage who has a target.
create or replace function public.os_incentive_team(p_user uuid, p_month date, p_plan jsonb)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m date := date_trunc('month', p_month)::date; r record; c jsonb; v_t numeric := 0; v_c numeric := 0; v_people jsonb := '[]'; v_pct numeric; v_bonus numeric := 0;
begin
  if coalesce(p_plan->>'team_bonus_role', '') = '' or public.os_my_role_code(p_user) is distinct from p_plan->>'team_bonus_role' then return null; end if;
  for r in select st.user_id, p.full_name from public.sales_targets st join public.profiles p on p.id = st.user_id
           where st.month = m and st.user_id is not null and (st.user_id = p_user or public.os_is_manager_of(p_user, st.user_id))
           group by st.user_id, p.full_name loop
    c := public.os_incentive_calc(r.user_id, m, p_plan);
    v_t := v_t + (c->>'target')::numeric; v_c := v_c + (c->>'counted')::numeric;
    v_people := v_people || jsonb_build_object('name', r.full_name, 'target', c->'target', 'counted', c->'counted', 'pct', c->'achievement_pct');
  end loop;
  v_pct := case when v_t > 0 then round(v_c / v_t * 100, 1) else 0 end;
  select coalesce((x->>'amount')::numeric, 0) into v_bonus from jsonb_array_elements(coalesce(p_plan->'team_bonus', '[]')) x
  where (x->>'min')::numeric <= v_pct order by (x->>'min')::numeric desc limit 1;
  return jsonb_build_object('target', v_t, 'counted', v_c, 'pct', v_pct, 'bonus', coalesce(v_bonus, 0), 'people', v_people);
end;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- The monthly run (2nd of the month for last month, or "Work it out now"). Approved months are kept.
create or replace function public.os_commission_run(p_month date)
returns integer language plpgsql security definer set search_path = public as $$
declare m date := date_trunc('month', p_month)::date; r record; c jsonb; cu jsonb; tb jsonb; n int := 0;
  plan jsonb := (select value from public.os_settings where key = 'incentive.sales_plan');
  v_total numeric; v_share numeric; v_rel numeric;
begin
  if auth.uid() is not null and not public.os_is_top_exec() and coalesce(public.os_my_role_code(), '') not in ('hr_manager', 'accountant') then
    raise exception 'Only the GM, MD, HR or Accounts work out incentives' using errcode = '42501';
  end if;
  if plan is null then raise exception 'The sales incentive plan is not set' using errcode = '22023'; end if;
  for r in select user_id, sum(amount) as target from public.sales_targets where month = m and user_id is not null group by user_id loop
    if exists (select 1 from public.commission_statements where user_id = r.user_id and month = m and status <> 'to_approve') then continue; end if;
    c := public.os_incentive_calc(r.user_id, m, plan);
    cu := public.os_incentive_catch_up(r.user_id, m, plan);
    tb := public.os_incentive_team(r.user_id, m, plan);
    v_total := (c->>'amount')::numeric + coalesce((cu->>'amount')::numeric, 0) + coalesce((tb->>'bonus')::numeric, 0);
    v_share := case when coalesce((plan->>'pay_when_paid')::boolean, true) then (c->>'paid_share')::numeric else 1 end;
    v_rel := round(v_total * v_share);
    insert into public.commission_statements (user_id, month, target, collected, net_sales, achievement_pct, rate_pct, per_amount, amount,
      base_amount, above_amount, minimum_amount, catch_up_amount, team_bonus, team_detail, released_amount, detail)
    values (r.user_id, m, r.target, (c->>'counted')::numeric, (c->>'net')::numeric, (c->>'achievement_pct')::numeric, 0, (c->>'per_amount')::numeric,
      v_total, (c->>'base')::numeric, (c->>'above')::numeric, (c->>'minimum')::numeric, coalesce((cu->>'amount')::numeric, 0),
      coalesce((tb->>'bonus')::numeric, 0), case when tb is not null or coalesce((cu->>'amount')::numeric, 0) > 0 then jsonb_build_object('team', tb, 'catch_up', cu) end,
      v_rel, c->'orders')
    on conflict (user_id, month) do update set target = excluded.target, collected = excluded.collected, net_sales = excluded.net_sales,
      achievement_pct = excluded.achievement_pct, rate_pct = 0, per_amount = excluded.per_amount, amount = excluded.amount,
      base_amount = excluded.base_amount, above_amount = excluded.above_amount, minimum_amount = excluded.minimum_amount,
      catch_up_amount = excluded.catch_up_amount, team_bonus = excluded.team_bonus, team_detail = excluded.team_detail,
      released_amount = excluded.released_amount, detail = excluded.detail;
    n := n + 1;
  end loop;
  if n > 0 then
    perform public.os_notify('sales.commission_ready', 'Incentives for ' || to_char(m, 'Mon YYYY') || ' are ready', n || ' people. Check and approve.', '/sales/commission', null, 'commission', null);
  end if;
  return n;
end;
$$;

-- As customers pay, more of an approved incentive becomes payable (daily). Never goes down.
create or replace function public.os_incentive_release_sweep()
returns int language plpgsql security definer set search_path = public as $$
declare r record; v_c numeric; v_p numeric; v_rel numeric; n int := 0;
begin
  if coalesce(((select value from public.os_settings where key = 'incentive.sales_plan')->>'pay_when_paid')::boolean, true) is false then return 0; end if;
  for r in select * from public.commission_statements where released_amount < amount and month >= (date_trunc('month', current_date) - interval '12 months')::date loop
    select coalesce(sum((d->>'counted')::numeric), 0),
           coalesce(sum((d->>'counted')::numeric * case when coalesce(o.amount_total, 0) <= 0 then 1 else least(coalesce(o.paid_verified, 0) / o.amount_total, 1) end), 0)
      into v_c, v_p
    from jsonb_array_elements(r.detail) d left join public.orders o on o.id = (d->>'order_id')::uuid
    where d ? 'order_id';
    v_rel := case when v_c > 0 then round(r.amount * v_p / v_c) else r.amount end;
    if v_rel > r.released_amount then
      update public.commission_statements set released_amount = least(v_rel, amount), released_at = now() where id = r.id;
      n := n + 1;
    end if;
  end loop;
  return n;
end;
$$;

create or replace function public.os_incentive_plan_save(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare x jsonb;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD change the incentive plan' using errcode = '42501'; end if;
  if coalesce((p->>'per')::numeric, 0) <= 0 then raise exception 'Enter the sales amount the rates are for (for example 1000000 for ₹10 lakh)'; end if;
  for x in select * from jsonb_array_elements(coalesce(p->'levels', '[]')) loop
    if (x->>'min') is null or (x->>'per_amount') is null then raise exception 'Each level needs a %% of target and an amount'; end if;
  end loop;
  insert into public.os_settings (key, value) values ('incentive.sales_plan', p)
  on conflict (key) do update set value = excluded.value;
end;
$$;

create or replace function public.os_incentive_plan()
returns jsonb language sql stable security definer set search_path = public as $$
  select value from public.os_settings where key = 'incentive.sales_plan';
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- My incentive this month (Sales day card), live.
create or replace function public.os_my_incentive(p_month date default null, p_user uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m date := date_trunc('month', coalesce(p_month, current_date))::date; u uuid := coalesce(p_user, auth.uid());
  plan jsonb := (select value from public.os_settings where key = 'incentive.sales_plan'); c jsonb; tb jsonb; nx jsonb;
  per numeric; v_target numeric; v_counted numeric; v_next_amt numeric; v_pipe numeric; v_pipe_n int; v_stmt record; v_to_next numeric;
begin
  if u <> auth.uid() and not public.os_is_top_exec() and public.os_my_role_code() not in ('hr_manager', 'accountant')
     and not (public.os_my_role_code() = 'sales_head' and public.os_is_manager_of(auth.uid(), u)) then
    raise exception 'You can see only your own incentive' using errcode = '42501';
  end if;
  per := coalesce((plan->>'per')::numeric, 1000000);
  c := public.os_incentive_calc(u, m, plan);
  tb := public.os_incentive_team(u, m, plan);
  v_target := (c->>'target')::numeric; v_counted := (c->>'counted')::numeric;
  -- the next level to reach
  select x into nx from (
    select jsonb_build_object('min', (x->>'min')::numeric, 'per_amount', (x->>'per_amount')::numeric) as x
    from jsonb_array_elements(coalesce(plan->'levels', '[]')) x
    union all select jsonb_build_object('min', (plan->'minimum'->>'min')::numeric, 'lump', (plan->'minimum'->>'amount')::numeric) where plan ? 'minimum'
    union all select jsonb_build_object('min', 100, 'above', (plan->>'above_target_per_amount')::numeric) where plan->>'above_target_per_amount' is not null
  ) s where (x->>'min')::numeric > (c->>'achievement_pct')::numeric order by (x->>'min')::numeric limit 1;
  if nx is not null and v_target > 0 then
    v_to_next := greatest(round(v_target * (nx->>'min')::numeric / 100 - v_counted), 0);
    v_next_amt := case when nx ? 'lump' then (nx->>'lump')::numeric
                       when nx ? 'above' then round(v_target / per * coalesce(
                         (select (x->>'per_amount')::numeric from jsonb_array_elements(plan->'levels') x order by (x->>'min')::numeric desc limit 1), 0))
                       else round(v_target * (nx->>'min')::numeric / 100 / per * (nx->>'per_amount')::numeric) end;
  end if;
  select coalesce(sum(round(coalesce(l.expected_value, 0) * coalesce(l.confidence_pct, l.probability, 0) / 100)), 0), count(*)
    into v_pipe, v_pipe_n
  from public.leads l where l.owner_id = u and l.deleted_at is null and public.os_lead_is_open(l.stage_code)
    and l.deadline >= m and l.deadline < m + interval '1 month';
  select status, amount, released_amount into v_stmt from public.commission_statements where user_id = u and month = m;
  return jsonb_build_object(
    'month', m, 'target', v_target, 'net', c->'net', 'counted', v_counted, 'achievement_pct', c->'achievement_pct',
    'per_amount', c->'per_amount', 'per', per, 'base', c->'base', 'above', c->'above', 'minimum', c->'minimum', 'earned', c->'amount',
    'paid_share', c->'paid_share', 'team', tb,
    'next_min', nx->'min', 'next_per_amount', nx->'per_amount', 'next_lump', nx->'lump', 'next_above', nx->'above',
    'to_next', v_to_next, 'earned_at_next', v_next_amt,
    'levels', coalesce(plan->'levels', '[]'), 'minimum_rule', plan->'minimum', 'above_target_per_amount', plan->'above_target_per_amount',
    'below_floor_share_pct', plan->'below_floor_share_pct', 'pay_when_paid', coalesce((plan->>'pay_when_paid')::boolean, true),
    'pipeline_this_month', v_pipe, 'pipeline_count', v_pipe_n,
    'days_left', greatest((m + interval '1 month')::date - current_date, 0),
    'statement_status', v_stmt.status, 'statement_amount', v_stmt.amount, 'statement_released', v_stmt.released_amount);
end;
$$;

-- The list now carries the new parts of each statement.
drop view if exists public.commission_list;
create view public.commission_list as
select s.id, s.user_id, p.full_name, s.month, s.target, s.collected, s.net_sales, s.achievement_pct, s.rate_pct, s.per_amount, s.amount,
  s.base_amount, s.above_amount, s.minimum_amount, s.catch_up_amount, s.team_bonus, s.team_detail, s.released_amount,
  s.status, s.approved_at, s.detail
from public.commission_statements s join public.profiles p on p.id = s.user_id
where s.user_id = auth.uid() or public.os_is_top_exec() or public.os_my_role_code() = any (array['hr_manager', 'accountant'])
   or (public.os_my_role_code() = 'sales_head' and public.os_mis_sees_person(s.user_id));
grant select on public.commission_list to authenticated;

revoke all on function public.os_incentive_orders(uuid, date, date, numeric), public.os_incentive_calc(uuid, date, jsonb),
  public.os_incentive_catch_up(uuid, date, jsonb), public.os_incentive_team(uuid, date, jsonb), public.os_incentive_release_sweep(),
  public.os_line_is_delivery(text, uuid) from public, anon, authenticated;
grant execute on function public.os_incentive_release_sweep() to service_role;
grant execute on function public.os_incentive_plan_save(jsonb), public.os_incentive_plan(), public.os_my_incentive(date, uuid),
  public.os_commission_run(date) to authenticated;



insert into supabase_migrations.schema_migrations (version, name) values ('20270203100000', 'sales_incentive_plan');
commit;
select 'Step 37 done: sales incentive plan' as result;
