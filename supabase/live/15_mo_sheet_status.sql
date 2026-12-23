-- Step 15: the factory sheet's status on each manufacturing order (MO) (GM request, 23 Dec 2026).
-- Adds columns only; SalaryBox is not touched. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270124130000') then raise exception 'Step already run: 20270124130000_mo_sheet_status.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Factory sheet status on manufacturing orders (GM request, 23 Dec 2026).
-- From the FACTORY WORK UPDATE sheet: each MO's factory status and the vendor orders behind it (ALL PO MASTER TRACK),
-- and per item the cushion maker, fabric status and glass / stone needs (Cushion glass stone update).
-- Additive only; the two views gain columns at the end.

alter table public.factory_orders add column if not exists work_status text
  check (work_status in ('in_work', 'material_ready', 'waiting_selection', 'on_hold', 'po_pending', 'delivered', 'cancelled'));
alter table public.factory_orders add column if not exists work_status_note text;
alter table public.factory_orders add column if not exists vendor_orders jsonb not null default '[]';
alter table public.factory_orders add column if not exists sheet_synced_at timestamptz;
alter table public.factory_order_items add column if not exists outside jsonb not null default '{}';

create or replace view public.mo_list as
select m.id, m.number, m.legacy_number, m.part_no, m.status, m.deliver_by, m.notes, m.order_id,
       o.number as order_number, o.legacy_number as order_legacy_number, o.status as order_status, o.segment_code,
       coalesce(c.name, m.client_name) as customer_name, b.code as brand_code, o.promised_date, o.forecast_date,
       m.queries_cleared_at, qc.full_name as queries_cleared_by_name, m.queries_note,
       m.materials_checked_at, mc.full_name as materials_checked_by_name, m.materials_note,
       m.created_at,
       (select count(*) from public.factory_order_lines x where x.mo_id = m.id)::int as line_count,
       (select coalesce(sum(l.qty), 0) from public.factory_order_lines x join public.order_lines l on l.id = x.order_line_id where x.mo_id = m.id) as pieces,
       (select count(*) from public.job_cards j join public.factory_order_lines x on x.order_line_id = j.order_line_id
         where x.mo_id = m.id and j.status <> 'cancelled')::int as cards,
       (select count(*) from public.job_cards j join public.factory_order_lines x on x.order_line_id = j.order_line_id
         where x.mo_id = m.id and j.status = 'done')::int as cards_done,
       (select count(distinct cl.challan_id) from public.job_work_challan_lines cl join public.job_work_challans ch on ch.id = cl.challan_id
         where cl.order_id = m.order_id and ch.status <> 'cancelled')::int as job_work_orders,
       (select count(distinct pl.po_id) from public.purchase_order_lines pl join public.purchase_orders po on po.id = pl.po_id
         where pl.order_id = m.order_id and po.status <> 'cancelled')::int as purchase_orders,
       public.os_mo_editor() as can_edit,
       m.client_name, m.site_location, m.received_on, m.material_ready_by, m.stage_note, m.source,
       (select count(*) from public.factory_order_items i where i.mo_id = m.id)::int as tracker_items,
       (select coalesce(sum(coalesce(i.qty, 1)), 0) from public.factory_order_items i where i.mo_id = m.id) as tracker_pieces,
       (select count(*) from public.factory_order_items i where i.mo_id = m.id and i.steps->>'ready' = 'done')::int as tracker_ready,
       m.work_status, m.work_status_note, m.vendor_orders, m.sheet_synced_at
from public.factory_orders m
left join public.orders o on o.id = m.order_id
left join public.contacts c on c.id = o.contact_id
left join public.brands b on b.id = o.brand_id
left join public.profiles qc on qc.id = m.queries_cleared_by
left join public.profiles mc on mc.id = m.materials_checked_by
where public.os_mo_viewer();

create or replace view public.mo_item_list as
select i.id, i.mo_id, i.sort, i.item_name, i.qty, i.note, i.steps, i.outside
from public.factory_order_items i
where public.os_mo_viewer();

grant select on public.mo_list, public.mo_item_list to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270124130000', 'mo_sheet_status');
commit;
select 'Step 15 done: MOs can now hold the factory sheet status' as result;
