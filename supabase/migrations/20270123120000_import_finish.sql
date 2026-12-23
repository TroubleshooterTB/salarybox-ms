-- After the Odoo records are loaded into a database that already has the OS tables (the live launch import), two steps
-- that otherwise only happened while the tables were first added:
--   os_import_people_matches()       proposes which SalaryBox login each Odoo salesperson name belongs to (read only)
--   os_import_apply_people(p jsonb)  sets owners from the GM-approved list {"Odoo name": "<profile id>", ...}
--   os_import_finish()               turns confirmed Odoo quotes into imported orders (already released, nothing started)
-- Service role only. Safe to run again: nothing is created twice.

create or replace function public.os_import_people_matches()
returns table (odoo_name text, leads int, quotes int, suggested_id uuid, suggested_name text, how text)
language sql stable security definer set search_path = public as $$
  with names as (
    select legacy_owner_name as n, count(*)::int as l, 0 as q from public.leads
     where owner_id is null and legacy_owner_name is not null group by 1
    union all
    select legacy_salesperson_name, 0, count(*)::int from public.quotes
     where salesperson_id is null and legacy_salesperson_name is not null group by 1
  ), agg as (select n, sum(l)::int l, sum(q)::int q from names group by n)
  select a.n, a.l, a.q, m.id, m.full_name, m.how
  from agg a
  left join lateral (
    select p.id, p.full_name,
           case when lower(btrim(p.full_name)) = lower(btrim(a.n)) then 'same name' else 'same first name' end as how
    from public.profiles p
    where lower(btrim(p.full_name)) = lower(btrim(a.n))
       or (split_part(lower(btrim(p.full_name)), ' ', 1) = split_part(lower(btrim(a.n)), ' ', 1)
           and (select count(*) from public.profiles p2
                 where split_part(lower(btrim(p2.full_name)), ' ', 1) = split_part(lower(btrim(a.n)), ' ', 1)) = 1)
    order by (lower(btrim(p.full_name)) = lower(btrim(a.n))) desc
    limit 1
  ) m on true
  order by a.l + a.q desc;
$$;

create or replace function public.os_import_apply_people(p jsonb)
returns table (what text, rows_set int)
language plpgsql security definer set search_path = public as $$
declare k text; v uuid; nl int := 0; nq int := 0; no int := 0; c int;
begin
  for k, v in select key, (value #>> '{}')::uuid from jsonb_each(p) loop
    if not exists (select 1 from public.profiles where id = v) then raise exception 'No login with id % (for %)', v, k; end if;
    update public.leads set owner_id = v where owner_id is null and legacy_owner_name = k; get diagnostics c = row_count; nl := nl + c;
    update public.quotes set salesperson_id = v where salesperson_id is null and legacy_salesperson_name = k; get diagnostics c = row_count; nq := nq + c;
    update public.orders set salesperson_id = v where salesperson_id is null and legacy_salesperson_name = k; get diagnostics c = row_count; no := no + c;
  end loop;
  return query values ('enquiries', nl), ('quotations', nq), ('orders', no);
end $$;

create or replace function public.os_import_finish()
returns table (what text, n int)
language plpgsql security definer set search_path = public as $$
declare n_orders int; n_lines int;
begin
  with ins as (
    insert into public.orders (quote_id, lead_id, contact_id, salesperson_id, legacy_salesperson_name, brand_id,
                               segment_code, order_date, status, price_includes_gst, total_mrp, amount_untaxed,
                               amount_total, advance_pct, advance_due, site_city, po_status, materials_status,
                               released_at, imported, legacy_number, legacy_stage, scope)
    select q.id, q.lead_id, q.contact_id, q.salesperson_id, q.legacy_salesperson_name, q.brand_id, q.segment_code,
           coalesce(q.quote_date, q.created_at::date), 'released', q.price_includes_gst, q.total_mrp, q.amount_untaxed,
           coalesce(q.amount_total, 0), coalesce(q.advance_pct, 50),
           round(coalesce(q.amount_total, 0) * coalesce(q.advance_pct, 50) / 100, 0), q.site_city,
           'missing', 'open', coalesce(q.quote_date, q.created_at::date)::timestamptz, true, q.legacy_number,
           l.stage, q.scope
    from public.quotes q
    left join public.leads l on l.id = q.lead_id
    where q.legacy_odoo_id is not null and q.state = 'confirmed' and q.scope = 'main'
      and not exists (select 1 from public.orders o where o.quote_id = q.id)
    returning id, quote_id
  ), lines as (
    insert into public.order_lines (order_id, quote_line_id, sort, line_kind, product_id, brand_id, description, qty,
                                    unit_mrp, discount_pct, amount, gst_rate, dims, placement, customisation_note)
    select ins.id, l.id, l.sort, l.line_kind, l.product_id, l.brand_id, l.description, l.qty, l.unit_mrp,
           l.discount_pct, l.amount, l.gst_rate, l.dims, l.placement, l.customisation_note
    from ins join public.quote_lines l on l.quote_id = ins.quote_id
    returning 1
  ), ev as (
    insert into public.order_events (order_id, kind, body) select ins.id, 'imported', 'Imported from Odoo' from ins returning 1
  )
  select (select count(*) from ins), (select count(*) from lines) into n_orders, n_lines;
  return query values ('orders created', n_orders), ('order lines', n_lines);
end $$;

revoke all on function public.os_import_people_matches() from public, anon, authenticated;
revoke all on function public.os_import_apply_people(jsonb) from public, anon, authenticated;
revoke all on function public.os_import_finish() from public, anon, authenticated;
grant execute on function public.os_import_people_matches() to service_role;
grant execute on function public.os_import_apply_people(jsonb) to service_role;
grant execute on function public.os_import_finish() to service_role;
