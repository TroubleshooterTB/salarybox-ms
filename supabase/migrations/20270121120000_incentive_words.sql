-- Salespeople earn "incentives", not commission (GM, 22 Dec 2026). Only words people read change:
-- alert names, alert titles and messages. Table and function names stay as they are.

update public.notification_events set name = 'Incentives worked out', description = 'Last month''s sales incentives are ready to check and approve'
where key = 'sales.commission_ready';

CREATE OR REPLACE FUNCTION public.os_commission_slab_save(p jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare x jsonb;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD set incentive slabs' using errcode = '42501'; end if;
  delete from public.commission_slabs;
  for x in select * from jsonb_array_elements(coalesce(p->'slabs', '[]')) loop
    insert into public.commission_slabs (role_code, brand_id, from_pct, to_pct, rate_pct)
    values (nullif(x->>'role_code', ''), nullif(x->>'brand_id', '')::uuid, coalesce(nullif(x->>'from_pct', '')::numeric, 0),
            nullif(x->>'to_pct', '')::numeric, (x->>'rate_pct')::numeric);
  end loop;
end;
$function$

;
CREATE OR REPLACE FUNCTION public.os_commission_run(p_month date)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m date := date_trunc('month', p_month)::date; r record; v_coll numeric; v_ach numeric; v_rate numeric; n int := 0; v_detail jsonb; v_role text;
  v_cash numeric := case when coalesce((select value from public.os_settings where key = 'commission.count_cash'), 'true'::jsonb) = 'false'::jsonb then 0
                         else public.os_setting_num('commission.cash_share_pct', 100) / 100 end;
begin
  if auth.uid() is not null and not public.os_is_top_exec() and coalesce(public.os_my_role_code(), '') not in ('hr_manager', 'accountant') then
    raise exception 'Only the GM, MD, HR or Accounts work out incentives' using errcode = '42501';
  end if;
  for r in select user_id, sum(amount) as target from public.sales_targets where month = m and user_id is not null group by user_id loop
    if exists (select 1 from public.commission_statements where user_id = r.user_id and month = m and status <> 'to_approve') then continue; end if;
    select coalesce(sum(case when pm.mode = 'cash' then pm.amount * v_cash else pm.amount end), 0),
           coalesce(jsonb_agg(jsonb_build_object('order', o.number, 'received_on', pm.received_on, 'mode', pm.mode, 'amount', pm.amount,
             'counted', case when pm.mode = 'cash' then round(pm.amount * v_cash, 2) else pm.amount end) order by pm.received_on), '[]')
      into v_coll, v_detail
    from public.order_payments pm join public.orders o on o.id = pm.order_id
    where o.salesperson_id = r.user_id and pm.status = 'verified' and pm.received_on >= m and pm.received_on < m + interval '1 month';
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
    perform public.os_notify('sales.commission_ready', 'Incentives for ' || to_char(m, 'Mon YYYY') || ' is ready', n || ' people. Check and approve.', '/sales/commission', null, 'commission', null);
  end if;
  return n;
end;
$function$

;
CREATE OR REPLACE FUNCTION public.os_commission_approve(p_ids uuid[])
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD approve incentives' using errcode = '42501'; end if;
  update public.commission_statements set status = 'approved', approved_by = auth.uid(), approved_at = now()
  where id = any (p_ids) and status = 'to_approve';
  get diagnostics n = row_count;
  return n;
end;
$function$

;
