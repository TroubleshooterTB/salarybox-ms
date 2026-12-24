-- Step 25: material forecast and quote hints. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270125110000') then raise exception 'Step already run: 20270125110000_forecast_and_hints.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Material forecast and "customers also took" hints (GM request, 24 Dec 2026).
--
-- 1. Material forecast for Purchase: what the open pipeline will need over the next 3 months, by material, from each
--    open enquiry's latest quote × the product's approved cost sheet (quantity × wastage), weighted by how sure the
--    salesperson is (or the stage), placed in the expected closing month. Compared with free stock and what is on
--    order. A suggestion only: purchase orders still go through approval. Quantities only, no rates.
--    Seasonality note per month from last year's bookings. Shades customers are choosing, for shade-lot buying.
-- 2. Quote hints: products often taken together with what is already on the quote (confirmed orders count most,
--    then other quotes), plus sets. The salesperson adds one in a tap; each hint shown and taken is counted.

create or replace function public.os_material_forecast(p_months int default 3)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_start date := date_trunc('month', now())::date;
  v_n int := least(greatest(coalesce(p_months, 3), 1), 6);
  v jsonb;
begin
  if not (public.os_has_permission('purchase', 'view') or public.os_am_super_admin()) then
    raise exception 'You do not have permission to see the material forecast' using errcode = '42501';
  end if;
  with open_quote as (                 -- latest quote of each open enquiry
    select distinct on (q.lead_id) q.id, q.lead_id,
      least(greatest(coalesce(date_trunc('month', l.deadline)::date, v_start), v_start), (v_start + (v_n - 1) * interval '1 month')::date) as month,
      l.deadline is null as no_month,
      coalesce(l.confidence_pct, case l.stage_code when 'qualified' then 25 when 'site_visit' then 40 when 'quote_sent' then 50
                                     when 'negotiation' then 70 else 10 end) / 100.0 as p
    from public.quotes q join public.leads l on l.id = q.lead_id
    where q.state in ('draft', 'sent') and not coalesce(q.archived, false)
      and l.closed_at is null and l.deleted_at is null and not coalesce(l.archived, false)
      and (l.deadline is null or l.deadline < v_start + v_n * interval '1 month')
    order by q.lead_id, q.created_at desc
  ), line as (
    select oq.*, ql.id as line_id, ql.qty, ql.product_id,
      coalesce(ql.cost_sheet_id, (select cs.id from public.cost_sheets cs where cs.product_id = ql.product_id and cs.status = 'approved'
                                  order by cs.approved_at desc nulls last limit 1)) as sheet_id
    from open_quote oq join public.quote_lines ql on ql.quote_id = oq.id
    where ql.product_id is not null and coalesce(ql.qty, 0) > 0
  ), need as (
    select m.id as material_id, l.month, l.no_month,
      sum(l.qty * sl.qty * (1 + coalesce(sl.wastage_pct, m.wastage_pct, 0) / 100.0) * l.p) as qty
    from line l join public.cost_sheet_lines sl on sl.sheet_id = l.sheet_id and sl.line_type = 'material'
    join public.cost_materials m on m.id = sl.material_id
    group by 1, 2, 3
  ), have as (
    select item_id as material_id, sum(qty - coalesce(reserved, 0)) as free
    from public.stock_on_hand where location_kind = 'store' group by 1
  ), coming as (
    select pl.item_id as material_id, sum(greatest(pl.qty - coalesce(pl.received_qty, 0), 0)) as on_order
    from public.purchase_order_lines pl join public.purchase_orders po on po.id = pl.po_id
    where po.status in ('approved', 'sent', 'partial') and pl.order_id is null group by 1
  ), mat as (
    select m.id, m.code, m.name, m.kind, coalesce(m.purchase_unit, m.unit) as buy_unit, m.unit,
      round(coalesce(h.free, 0)::numeric, 1) as free, round(coalesce(c.on_order, 0)::numeric, 1) as on_order,
      array(select round(coalesce(sum(n.qty) filter (where not n.no_month and n.month = (v_start + g * interval '1 month')::date), 0)::numeric, 1)
            from generate_series(0, v_n - 1) g left join need n on n.material_id = m.id group by g order by g) as months,
      round(coalesce((select sum(qty) from need n where n.material_id = m.id and n.no_month), 0)::numeric, 1) as no_month_qty,
      round(coalesce((select sum(qty) from need n where n.material_id = m.id), 0)::numeric, 1) as total
    from public.cost_materials m
    left join have h on h.material_id = m.id left join coming c on c.material_id = m.id
    where m.id in (select material_id from need)
  ), season as (
    select g, (v_start + g * interval '1 month')::date as month,
      (select count(*) from public.quotes q where q.state = 'confirmed'
         and date_trunc('month', q.quote_date) = (v_start + g * interval '1 month' - interval '1 year')) as last_year,
      (select count(*) / nullif(count(distinct date_trunc('month', q.quote_date)), 0)::numeric from public.quotes q
         where q.state = 'confirmed' and q.quote_date >= v_start - interval '12 months' and q.quote_date < v_start) as usual
    from generate_series(0, v_n - 1) g
  ), first_booking as (
    select min(date_trunc('month', quote_date))::date as m from public.quotes where state = 'confirmed'
  ), shade as (
    select fo.id, fo.family_code, ff.name as family, fo.code, fo.name, fo.image_path,
      round(sum(s.qty * l.p)::numeric, 1) as units
    from line l join public.quote_line_material_sets s on s.line_id = l.line_id
    join public.quote_material_choices c on c.set_id = s.id
    join public.finish_options fo on fo.id = c.finish_option_id
    left join public.finish_families ff on ff.code = fo.family_code
    where fo.family_code in ('fabric', 'wicker_rope', 'powder_coat')
    group by 1, 2, 3, 4, 5, 6
  )
  select jsonb_build_object(
    'months', (select jsonb_agg(jsonb_build_object('month', month, 'last_year', last_year, 'usual', round(coalesce(usual, 0), 1),
                 'factor', case when coalesce(usual, 0) > 0 and (month - interval '1 year') >= (select m from first_booking) + interval '3 months'
                   then round(last_year / usual, 1) end) order by g) from season),
    'materials', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'code', code, 'name', name, 'kind', kind, 'unit', unit,
                 'free', free, 'on_order', on_order, 'months', to_jsonb(months), 'no_month', no_month_qty, 'total', total,
                 'short', round(greatest(total - free - on_order, 0), 1)) order by greatest(total - free - on_order, 0) desc, total desc) from mat), '[]'::jsonb),
    'shades', coalesce((select jsonb_agg(to_jsonb(s) order by s.units desc) from (select * from shade order by units desc limit 40) s), '[]'::jsonb),
    'counts', jsonb_build_object(
      'enquiries', (select count(*) from open_quote),
      'lines', (select count(*) from line),
      'lines_without_sheet', (select count(*) from line where sheet_id is null),
      'no_month', (select count(*) from open_quote where no_month)))
  into v;
  return v;
end;
$$;

-- ── Quote hints
create table if not exists public.quote_hint_log (
  id bigint generated always as identity primary key,
  quote_id uuid not null references public.quotes(id) on delete cascade,
  product_id uuid not null references public.products(id),
  shown_by uuid default auth.uid(),
  shown_at timestamptz not null default now(),
  taken_at timestamptz,
  unique (quote_id, product_id)
);
alter table public.quote_hint_log enable row level security;
revoke all on public.quote_hint_log from anon, authenticated, public;

create or replace function public.os_quote_hints(p_quote uuid, p_products uuid[] default null, p_limit int default 5)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v jsonb;
begin
  if not public.os_has_permission('sales.quotes', 'view') then raise exception 'You do not have permission' using errcode = '42501'; end if;
  if not exists (select 1 from public.sales_quote_list where id = p_quote) then raise exception 'Quote not found'; end if;
  with mine as (
    select distinct x as product_id from unnest(p_products) x where p_products is not null      -- what is on screen, saved or not
    union select distinct product_id from public.quote_lines where p_products is null and quote_id = p_quote and product_id is not null
  ), anchor as (                          -- delivery and other service lines are not a reason to suggest anything
    select m.product_id from mine m join public.products p on p.id = m.product_id
    where coalesce(p.product_type, '') <> 'service' and p.name !~* '(deliver|install|transport|freight|courier|shipping|packing|charges)'
  ), together as (                        -- other quotes holding any of these products
    select ql2.product_id, ql.product_id as with_product,
      sum(case when q.state = 'confirmed' then 3 else 1 end) as score,
      count(distinct q.id) filter (where q.state = 'confirmed') as orders,
      count(distinct q.id) as quotes
    from public.quote_lines ql join anchor on anchor.product_id = ql.product_id
    join public.quotes q on q.id = ql.quote_id and q.id <> p_quote and q.state <> 'cancelled'
      and (q.state = 'confirmed' or coalesce(q.quote_type, '') <> 'selection')   -- selection quotes list alternatives, not extras
    join public.quote_lines ql2 on ql2.quote_id = q.id and ql2.product_id is not null and ql2.product_id <> ql.product_id
    group by 1, 2
  ), from_sets as (
    select bi2.product_id, bi.product_id as with_product, 10 as score, b.name as set_name
    from public.bundle_items bi join anchor on anchor.product_id = bi.product_id
    join public.bundles b on b.id = bi.bundle_id and b.active
    join public.bundle_items bi2 on bi2.bundle_id = b.id and bi2.product_id <> bi.product_id
  ), ranked as (
    select x.product_id, sum(x.score) as score,
      (array_agg(x.with_product order by x.score desc))[1] as with_product,
      max(x.orders) as orders, max(x.quotes) as quotes, max(x.set_name) as set_name
    from (select product_id, with_product, score, orders, quotes, null::text as set_name from together
          union all select product_id, with_product, score, null, null, set_name from from_sets) x
    where x.product_id not in (select product_id from mine)
    group by 1
  )
  select coalesce(jsonb_agg(h order by h.score desc), '[]'::jsonb) into v
  from (
    select r.product_id as id, p.name, coalesce(p.code, p.legacy_code) as code, p.mrp, p.image_path, r.score,
      w.name as with_name, coalesce(r.orders, 0) as orders, coalesce(r.quotes, 0) as quotes, r.set_name
    from ranked r join public.products p on p.id = r.product_id
    left join public.products w on w.id = r.with_product
    where p.is_catalogue and not coalesce(p.archived, false) and coalesce(p.mrp, 0) > 0
      and coalesce(p.product_type, '') <> 'service' and p.name !~* '(deliver|install|transport|freight|courier|shipping|packing|charges)'
      and (r.set_name is not null or r.orders >= 2 or r.quotes >= 3)
    order by r.score desc limit least(greatest(coalesce(p_limit, 5), 1), 10)
  ) h;
  insert into public.quote_hint_log (quote_id, product_id)
  select p_quote, (e->>'id')::uuid from jsonb_array_elements(v) e
  on conflict (quote_id, product_id) do nothing;
  return v;
end;
$$;

create or replace function public.os_quote_hint_taken(p_quote uuid, p_product uuid)
returns void language sql security definer set search_path = public as $$
  update public.quote_hint_log set taken_at = coalesce(taken_at, now())
  where quote_id = p_quote and product_id = p_product and public.os_has_permission('sales.quotes', 'create');
$$;

-- How often hints are taken, for the Sales Head and GM.
create or replace function public.os_quote_hint_stats(p_days int default 90)
returns jsonb language sql stable security definer set search_path = public as $$
  select case when public.os_has_permission('sales.leads', 'approve') or public.os_am_super_admin() then
    jsonb_build_object('shown', count(*), 'taken', count(taken_at),
      'value_added', coalesce((select sum(ql.amount) from public.quote_hint_log h2 join public.quote_lines ql
                               on ql.quote_id = h2.quote_id and ql.product_id = h2.product_id
                               where h2.taken_at is not null and h2.shown_at > now() - make_interval(days => p_days)), 0))
  end
  from public.quote_hint_log where shown_at > now() - make_interval(days => p_days);
$$;

revoke all on function public.os_material_forecast(int), public.os_quote_hints(uuid, uuid[], int), public.os_quote_hint_taken(uuid, uuid),
  public.os_quote_hint_stats(int) from public, anon;
grant execute on function public.os_material_forecast(int), public.os_quote_hints(uuid, uuid[], int), public.os_quote_hint_taken(uuid, uuid),
  public.os_quote_hint_stats(int) to authenticated;
insert into supabase_migrations.schema_migrations (version, name) values ('20270125110000', 'forecast_and_hints');
commit;
select 'Step 25 done: material forecast and quote hints are on' as result;
