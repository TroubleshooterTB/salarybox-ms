-- Phase 3a · for the screens: purchase order print details and terms; a stock correction may not take away
-- stock that is kept aside for orders.

insert into public.os_settings (key, value, description) values
  ('purchase.po_terms', jsonb_build_array(
     'Please quote our PO number on your delivery challan and invoice.',
     'Deliver to the address above by the due date. Tell us at once if the date will slip.',
     'Shade, size and material must match the vendor code on each line. Goods that fail our quality check are returned at your cost.',
     'Rates are before GST. GST is charged as shown.',
     'Payment as per agreed terms from the date of a correct invoice and accepted goods.'),
   'Terms printed on every purchase order')
on conflict (key) do nothing;

create or replace function public.os_po_print_settings()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select case when coalesce(public.os_has_permission('purchase', 'view'), false) or public.os_is_top_exec() then jsonb_build_object(
    'company', (select value from public.os_settings where key = 'company.profile'),
    'terms', (select value from public.os_settings where key = 'purchase.po_terms')) end;
$$;
revoke all on function public.os_po_print_settings() from public, anon;
grant execute on function public.os_po_print_settings() to authenticated, service_role;

-- Taking stock away from a store may not dip into what is kept aside for orders
create or replace function public.os_stock_adjust(p_item uuid, p_shade uuid, p_lot uuid, p_location uuid, p_qty numeric,
                                                  p_cost numeric default null, p_reason text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  m public.cost_materials;
  v_lot uuid := p_lot;
  v_id uuid;
  v_free numeric;
  v_lot_no text;
  v_n int := 1;
begin
  if not (coalesce(public.os_has_permission('inventory', 'approve'), false) or public.os_is_top_exec()) then
    raise exception 'Only the Purchase Manager or GM can adjust stock' using errcode = '42501';
  end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'Say why the stock is adjusted'; end if;
  if coalesce(p_qty, 0) = 0 then raise exception 'Enter the quantity'; end if;
  select * into m from public.cost_materials where id = p_item;
  if not found or not m.is_stocked then raise exception 'Not a stock item'; end if;
  if v_lot is null and m.track_lots then
    if p_qty < 0 then raise exception 'Pick the batch to take from'; end if;
    v_lot_no := 'Opening ' || to_char(current_date, 'DD Mon YYYY');
    while exists (select 1 from public.stock_lots where item_id = p_item and lot_no = v_lot_no) loop
      v_n := v_n + 1;
      v_lot_no := 'Opening ' || to_char(current_date, 'DD Mon YYYY') || ' (' || v_n || ')';
    end loop;
    insert into public.stock_lots (item_id, finish_option_id, lot_no, note)
    values (p_item, p_shade, v_lot_no, btrim(p_reason))
    returning id into v_lot;
  end if;
  if p_qty > 0 then
    v_id := public.os_stock_move(p_item, v_lot, p_qty, public.os_location('ADJUST'), p_location,
                                 case when p_cost is not null then 'opening' else 'adjust' end, p_cost, null, null, null, p_reason);
    perform public.os_stock_reserve_waiting(p_item);
  else
    if (select kind from public.stock_locations where id = p_location) = 'store' then
      v_free := public.os_stock_free(p_item, v_lot);
      if v_free < -p_qty then
        raise exception 'Only % is free; the rest is kept aside for orders', round(greatest(v_free, 0), 3);
      end if;
    end if;
    v_id := public.os_stock_move(p_item, v_lot, -p_qty, p_location, public.os_location('ADJUST'), 'adjust', null, null, null, null, p_reason);
  end if;
  return v_id;
end;
$$;

-- What is kept aside for each order, by batch: the stores give it to the factory from here
create or replace view public.order_stock_holds as
select r.id, r.order_id, o.number as order_number, c.name as contact_name, r.item_id, m.name as item_name, m.unit,
       r.lot_id, sl.lot_no, coalesce(sl.finish_option_id, r.finish_option_id) as finish_option_id, f.code as shade_code,
       f.name as shade_name, f.image_path as shade_image, r.qty as held_qty, r.issued_qty, r.status, r.updated_at
from public.stock_reservations r
join public.orders o on o.id = r.order_id
left join public.contacts c on c.id = o.contact_id
join public.cost_materials m on m.id = r.item_id
left join public.stock_lots sl on sl.id = r.lot_id
left join public.finish_options f on f.id = coalesce(sl.finish_option_id, r.finish_option_id)
where r.status in ('active', 'done') and (r.qty > 0 or r.issued_qty > 0) and public.os_stock_viewer();
revoke all on public.order_stock_holds from anon, public;
grant select on public.order_stock_holds to authenticated;

-- Draft POs from open requests, one per vendor; the vendor minimum applies to the item total, not each line
create or replace function public.os_po_from_requests(p_requests uuid[], p_vendor uuid default null)
returns uuid[]
language plpgsql
security definer
set search_path = public
as $$
declare
  v record;
  r record;
  vi public.vendor_items;
  v_po uuid;
  v_out uuid[] := '{}';
  v_sort int;
  v_qty numeric;
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can make POs' using errcode = '42501'; end if;
  if exists (select 1 from public.purchase_requests where id = any (p_requests) and status <> 'open') then
    raise exception 'Some requests are already on a PO or cancelled';
  end if;
  if exists (select 1 from public.purchase_requests where id = any (p_requests) and coalesce(p_vendor, vendor_id) is null) then
    raise exception 'Pick a vendor for every request';
  end if;
  for v in select coalesce(p_vendor, vendor_id) as vendor_id from public.purchase_requests where id = any (p_requests)
           group by 1 loop
    insert into public.purchase_orders (vendor_id, plant_id, created_by)
    values (v.vendor_id, public.os_default_plant(), auth.uid()) returning id into v_po;
    v_sort := 0;
    for r in select * from public.purchase_requests where id = any (p_requests) and coalesce(p_vendor, vendor_id) = v.vendor_id
             order by need_by nulls last loop
      v_sort := v_sort + 10;
      select * into vi from public.vendor_items where vendor_id = v.vendor_id and item_id = r.item_id;
      v_qty := r.qty;
      insert into public.purchase_order_lines (po_id, sort, item_id, finish_option_id, head_code, description, vendor_code,
                                               qty, unit, rate, agreed_rate, gst_pct, due_date, order_id)
      select v_po, v_sort, r.item_id, r.finish_option_id, r.head_code,
             coalesce(r.description, m.name) || coalesce(' · ' || nullif(concat_ws(' ', f.code, f.name), ''), ''),
             coalesce(f.vendor_code, vi.vendor_code), v_qty, r.unit, coalesce(vi.rate, r.rate, 0), vi.rate,
             coalesce(m.gst_pct, 18), r.need_by, r.order_id
      from (select 1) one
      left join public.cost_materials m on m.id = r.item_id
      left join public.finish_options f on f.id = r.finish_option_id
      returning id into r.po_line_id;
      update public.purchase_requests set status = 'on_po', po_line_id = r.po_line_id, vendor_id = v.vendor_id, updated_at = now()
      where id = r.id;
    end loop;
    -- The vendor's smallest order applies to the item's total on this PO: top up its last line
    update public.purchase_order_lines l set qty = l.qty + (x.min_qty - x.total)
    from (select distinct on (pl.item_id) pl.id, vi2.min_qty, sum(pl.qty) over (partition by pl.item_id) as total
          from public.purchase_order_lines pl
          join public.vendor_items vi2 on vi2.vendor_id = v.vendor_id and vi2.item_id = pl.item_id
          where pl.po_id = v_po and vi2.min_qty is not null
          order by pl.item_id, pl.sort desc) x
    where l.id = x.id and x.total < x.min_qty;
    perform public.os_po_refresh(v_po);
    v_out := v_out || v_po;
  end loop;
  return v_out;
end;
$$;

-- Per order (purchase orders not yet approved count too, flagged): what it needs, what is held or issued, what is short and when the PO is due. Quantities only.
create or replace view public.order_material_status as
select n.order_id, o.number as order_number, n.item_id, m.name as item_name, m.unit, n.finish_option_id,
       f.code as shade_code, f.name as shade_name, f.image_path as shade_image, n.qty as need_qty,
       coalesce(r.held, 0) as reserved_qty, coalesce(r.issued, 0) as issued_qty,
       greatest(n.qty - coalesce(r.held, 0) - coalesce(r.issued, 0), 0) as short_qty,
       coalesce(p.on_po, 0) as on_po_qty, p.due as po_due,
       (select string_agg(distinct sl.lot_no, ', ') from public.stock_reservations x join public.stock_lots sl on sl.id = x.lot_id
        where x.order_id = n.order_id and x.item_id = n.item_id and x.finish_option_id is not distinct from n.finish_option_id
          and x.status in ('active', 'done')) as lots,
       coalesce(p.waiting, false) as po_not_approved
from public.os_order_item_needs n
join public.orders o on o.id = n.order_id
join public.cost_materials m on m.id = n.item_id
left join public.finish_options f on f.id = n.finish_option_id
left join lateral (select sum(x.qty) as held, sum(x.issued_qty) as issued from public.stock_reservations x
                   where x.order_id = n.order_id and x.item_id = n.item_id
                     and x.finish_option_id is not distinct from n.finish_option_id and x.status in ('active', 'done')) r on true
left join lateral (select sum(pl.qty - pl.accepted_qty - pl.rejected_qty) as on_po, min(coalesce(pl.due_date, po.due_date)) as due,
                          bool_and(po.status in ('draft', 'to_approve')) as waiting
                   from public.purchase_order_lines pl join public.purchase_orders po on po.id = pl.po_id
                   where pl.order_id = n.order_id and pl.item_id = n.item_id
                     and pl.finish_option_id is not distinct from n.finish_option_id
                     and po.status in ('draft', 'to_approve', 'approved', 'sent', 'partial')) p on true
where public.os_stock_viewer() or public.os_can_see_owned('sales.orders', o.salesperson_id, o.brand_id)
   or public.os_order_sales_side(o.salesperson_id, o.brand_id);
revoke all on public.order_material_status from anon, public;
grant select on public.order_material_status to authenticated;
