-- Step 16: show the factory stage on orders, also for orders imported from Odoo (GM request, 23 Dec 2026).
-- Changes one read-only summary view and adds one; no data is changed. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270124140000') then raise exception 'Step already run: 20270124140000_mo_by_order_stage.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- The order list and order page show where an order is in the factory, also for orders imported from Odoo
-- (their own status stays 'released'). mo_by_order keeps its columns and adds, per order:
-- factory_stage: 'in_production' while any part is open and not ready, 'ready' when every open part is ready
-- for delivery, 'delivered' when every part is done; plus items ready / items in all parts.
create or replace view public.mo_by_order as
select m.order_id,
       string_agg(m.number, ', ' order by m.part_no) as mo_numbers,
       count(*)::int as parts,
       (array_agg(m.id order by m.part_no))[1] as first_mo_id,
       case when bool_and(m.status = 'done') then 'delivered'
            when bool_and(m.status = 'done' or m.work_status = 'material_ready'
                          or (m.source = 'tracker' and t.items > 0 and t.ready = t.items)) then 'ready'
            else 'in_production' end as factory_stage,
       coalesce(sum(t.items), 0)::int as items_total,
       coalesce(sum(t.ready), 0)::int as items_ready,
       (array_agg(m.work_status order by m.part_no) filter (where m.status = 'open'))[1] as work_status
from public.factory_orders m
left join lateral (
  select count(*)::int as items, count(*) filter (where i.steps ->> 'ready' = 'done')::int as ready
  from public.factory_order_items i where i.mo_id = m.id) t on true
where m.status <> 'cancelled' and m.order_id is not null
  and (public.os_mo_viewer() or coalesce(public.os_has_permission('purchase', 'view'), false)
       or coalesce(public.os_has_permission('sales.orders', 'view'), false))
group by m.order_id;
revoke all on public.mo_by_order from anon, public;
grant select on public.mo_by_order to authenticated;

-- What the factory has done for an order, item by item, for anyone who can see that order (the sales side included).
-- No costs or vendor rates: only item names, quantities, step ticks and the factory's status note.
create or replace view public.order_factory_items as
select m.order_id, m.id as mo_id, m.number as mo_number, m.part_no, m.status as mo_status, m.work_status, m.work_status_note,
       m.deliver_by, m.sheet_synced_at, i.id, i.sort, i.item_name, i.qty, i.steps, i.outside
from public.factory_orders m
join public.factory_order_items i on i.mo_id = m.id
where m.status <> 'cancelled' and m.order_id in (select o.id from public.sales_order_list o);
revoke all on public.order_factory_items from anon, public;
grant select on public.order_factory_items to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270124140000', 'mo_by_order_stage');
commit;
select 'Step 16 done: orders now show their factory stage' as result;
