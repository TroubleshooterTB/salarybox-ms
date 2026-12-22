-- Answers from the question round (22 Dec 2026), part 2: settings and the job work rate card per product.
-- Additive only; earlier migrations are not edited.

-- 1. Settings -----------------------------------------------------------------------------------------------------
-- Staff purchases: 60% off MRP (the ₹1,00,000 yearly limit stays).
update public.os_settings set value = '60' where key = 'staff_purchase.pct_off';
-- No commission to a franchise when we sell directly into its territory.
update public.os_settings set value = '0' where key = 'partner.territory_commission_pct';
update public.partner_profiles set territory_commission_pct = 0 where territory_commission_pct is distinct from 0;
-- Ask the ERP: 20 questions a day each (GM and MD have no limit; see the app).
update public.os_settings set value = jsonb_set(value, '{per_user_daily}', '20') where key = 'ai.ask';
-- Cash payments count at half their value towards a salesperson's commission.
insert into public.os_settings (key, value, description) values
  ('commission.cash_share_pct', '50', 'Share (%) of a cash payment that counts towards a salesperson''s collections for commission')
on conflict (key) do update set value = excluded.value;
-- Approved devices: required for office staff only; factory, sales, logistics and partners are not asked.
insert into public.os_settings (key, value, description) values
  ('devices.exempt_departments', '["factory", "sales", "logistics", "partners"]', 'Departments that may sign in from any device')
on conflict (key) do nothing;
update public.os_settings set value = 'true' where key = 'devices.required';

-- A zero commission line is not worth a ledger row.
create or replace function public.os_trg_ledger_skip_zero()
returns trigger language plpgsql as $$
begin
  if new.kind in ('territory_commission', 'lead_commission') and coalesce(new.amount, 0) = 0 then return null; end if;
  return new;
end;
$$;
drop trigger if exists os_ledger_skip_zero on public.partner_ledger;
create trigger os_ledger_skip_zero before insert on public.partner_ledger for each row execute function public.os_trg_ledger_skip_zero();

-- Commission run: cash counts at the set share (was all or nothing).
create or replace function public.os_commission_run(p_month date)
returns int language plpgsql security definer set search_path = public as $$
declare m date := date_trunc('month', p_month)::date; r record; v_coll numeric; v_ach numeric; v_rate numeric; n int := 0; v_detail jsonb; v_role text;
  v_cash numeric := case when coalesce((select value from public.os_settings where key = 'commission.count_cash'), 'true'::jsonb) = 'false'::jsonb then 0
                         else public.os_setting_num('commission.cash_share_pct', 100) / 100 end;
begin
  if auth.uid() is not null and not public.os_is_top_exec() and public.os_my_role_code() not in ('hr_manager', 'accountant') then
    raise exception 'Only the GM, MD, HR or Accounts work out commission' using errcode = '42501';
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
    perform public.os_notify('sales.commission_ready', 'Commission for ' || to_char(m, 'Mon YYYY') || ' is ready', n || ' people. Check and approve.', '/sales/commission', null, 'commission', null);
  end if;
  return n;
end;
$$;

-- 2. Job work rate card: a rate per vendor, work and product (e.g. Seiza teak base at Deccan Wood Craft ₹6,500) ---------
create table if not exists public.vendor_product_rates (
  id uuid primary key default gen_random_uuid(),
  vendor_id uuid not null references public.contacts(id) on delete cascade,
  work_centre_id uuid not null references public.work_centres(id),
  product_id uuid not null references public.products(id) on delete cascade,
  rate numeric(14,2) not null check (rate >= 0),
  note text,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (vendor_id, work_centre_id, product_id)
);
alter table public.vendor_product_rates enable row level security;
revoke all on public.vendor_product_rates from anon, authenticated;

create or replace function public.os_jw_product_rate(p_vendor uuid, p_wc uuid, p_need uuid)
returns numeric language sql stable security definer set search_path = public as $$
  select r.rate from public.job_work_needs n join public.order_lines ol on ol.id = n.order_line_id
  join public.vendor_product_rates r on r.vendor_id = p_vendor and r.work_centre_id = p_wc and r.product_id = ol.product_id
  where n.id = p_need;
$$;

-- On a job work order line the product's rate wins over the vendor's general rate for that work.
create or replace function public.os_trg_jw_line_product_rate()
returns trigger language plpgsql security definer set search_path = public as $$
declare c public.job_work_challans; v numeric;
begin
  if new.kind <> 'pieces' or new.need_id is null then return new; end if;
  select * into c from public.job_work_challans where id = new.challan_id;
  v := public.os_jw_product_rate(c.vendor_id, c.work_centre_id, new.need_id);
  if v is null then return new; end if;
  if tg_op = 'INSERT' then
    new.agreed_rate := v; new.rate := v;
  elsif new.agreed_rate is distinct from old.agreed_rate then
    -- the vendor changed and the general rate was put back: use this vendor's product rate instead
    new.agreed_rate := v; new.rate := v;
  end if;
  return new;
end;
$$;
drop trigger if exists os_jw_line_product_rate on public.job_work_challan_lines;
create trigger os_jw_line_product_rate before insert or update of agreed_rate on public.job_work_challan_lines
  for each row execute function public.os_trg_jw_line_product_rate();

create or replace function public.os_vendor_product_rate_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can change rates' using errcode = '42501'; end if;
  if (p->>'remove')::boolean then
    delete from public.vendor_product_rates where id = (p->>'id')::uuid; return null;
  end if;
  if nullif(p->>'rate', '') is null then raise exception 'Enter the rate'; end if;
  insert into public.vendor_product_rates (vendor_id, work_centre_id, product_id, rate, note, updated_by)
  values ((p->>'vendor_id')::uuid, (p->>'work_centre_id')::uuid, (p->>'product_id')::uuid, (p->>'rate')::numeric, nullif(btrim(p->>'note'), ''), auth.uid())
  on conflict (vendor_id, work_centre_id, product_id) do update set rate = excluded.rate, note = excluded.note, updated_by = auth.uid(), updated_at = now()
  returning id into v_id;
  return v_id;
end;
$$;

create or replace view public.vendor_product_rate_list as
select r.id, r.vendor_id, v.name as vendor_name, r.work_centre_id, w.name as work_centre_name, r.product_id, p.name as product_name,
       p.code as product_code, r.rate, r.note, r.updated_at, public.os_purchase_editor() as can_edit
from public.vendor_product_rates r join public.contacts v on v.id = r.vendor_id join public.work_centres w on w.id = r.work_centre_id
join public.products p on p.id = r.product_id
where public.os_purchase_rates_viewer();
revoke all on public.vendor_product_rate_list from anon, public;
grant select on public.vendor_product_rate_list to authenticated;

revoke all on function public.os_vendor_product_rate_save(jsonb) from public, anon;
grant execute on function public.os_vendor_product_rate_save(jsonb) to authenticated;
revoke all on function public.os_jw_product_rate(uuid, uuid, uuid) from public, anon;

-- 3. Approved devices: only people outside the exempt departments are held for approval --------------------------------
create or replace function public.os_device_required_for(p_user uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select value::text = 'true' from public.os_settings where key = 'devices.required'), false)
     and not exists (
       select 1 from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
       where ua.user_id = p_user and ua.is_active
         and rt.department_code in (select jsonb_array_elements_text(coalesce((select value from public.os_settings where key = 'devices.exempt_departments'), '[]'))));
$$;

create or replace function public.os_device_checkin(p_device text, p_label text default null, p_agent text default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_hash text; d public.os_devices; v_req boolean; v_new boolean := false;
begin
  if auth.uid() is null then return null; end if;
  v_req := public.os_device_required_for(auth.uid());
  if p_device is null or length(p_device) < 16 or length(p_device) > 100 then raise exception 'Bad device id'; end if;
  v_hash := encode(digest(p_device, 'sha256'), 'hex');
  select * into d from public.os_devices where user_id = auth.uid() and device_hash = v_hash;
  if d.id is null then
    insert into public.os_devices (user_id, device_hash, label, user_agent, status)
    values (auth.uid(), v_hash, left(p_label, 100), left(p_agent, 300),
      case when not v_req or not exists (select 1 from public.os_devices where user_id = auth.uid()) then 'approved' else 'pending' end)
    returning * into d;
    v_new := true;
    if d.status = 'pending' then
      perform public.os_notify('office.device', 'New device for ' || coalesce((select full_name from public.profiles where id = auth.uid()), ''), left(p_label, 100), '/studio/devices', null, 'device', d.id);
    end if;
  else
    update public.os_devices set last_seen = now(), user_agent = coalesce(left(p_agent, 300), user_agent) where id = d.id;
  end if;
  -- a blocked device stays blocked for everyone; pending only holds people who need approval
  return jsonb_build_object('status', case when d.status = 'pending' and not v_req then 'approved' else d.status end, 'required', v_req, 'new', v_new);
end;
$$;
