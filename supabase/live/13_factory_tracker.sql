-- Step 13: factory starting point (GM decision, 23 Dec 2026): manufacturing orders from the factory trackers
-- (with or without an order in the system), their items with making steps, and the old stock register as history.
-- Production and Stores stay switched off. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270124110000') then raise exception 'Step already run: 20270124110000_factory_tracker.sql is on live. Stop and tell Claude.'; end if; end $guard$;
alter table public.factory_orders alter column order_id drop not null;
alter table public.factory_orders add column if not exists client_name text;
alter table public.factory_orders add column if not exists site_location text;
alter table public.factory_orders add column if not exists received_on date;
alter table public.factory_orders add column if not exists material_ready_by date;
alter table public.factory_orders add column if not exists stage_note text;
alter table public.factory_orders add column if not exists source text not null default 'os';

create table if not exists public.factory_order_items (
  id uuid primary key default gen_random_uuid(),
  mo_id uuid not null references public.factory_orders(id) on delete cascade,
  sort int not null default 10,
  item_name text not null,
  qty numeric(12,3),
  note text,
  steps jsonb not null default '{}',          -- {"fabrication": "done", "powder_coating": "pending", ...}
  legacy_ref text unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists factory_order_items_mo on public.factory_order_items (mo_id, sort);
alter table public.factory_order_items enable row level security;
revoke all on public.factory_order_items from anon, authenticated;

create table if not exists public.stock_register_history (
  id uuid primary key default gen_random_uuid(),
  entry_date date,
  kind text not null check (kind in ('inward', 'store_return', 'consumption')),
  item_id uuid references public.cost_materials(id) on delete set null,
  item_name text not null,
  qty numeric(14,3),
  vendor_id uuid references public.contacts(id) on delete set null,
  party_name text,
  doc_no text,
  doc_date date,
  invoice_no text,
  invoice_date date,
  po_ref text,
  finished_item text,
  customer_name text,
  remark text,
  legacy_ref text unique,
  created_at timestamptz not null default now()
);
create index if not exists stock_register_history_item on public.stock_register_history (item_id, entry_date desc);
create index if not exists stock_register_history_vendor on public.stock_register_history (vendor_id, entry_date desc);
alter table public.stock_register_history enable row level security;
revoke all on public.stock_register_history from anon, authenticated;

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
       (select count(*) from public.factory_order_items i where i.mo_id = m.id and i.steps->>'ready' = 'done')::int as tracker_ready
from public.factory_orders m
left join public.orders o on o.id = m.order_id
left join public.contacts c on c.id = o.contact_id
left join public.brands b on b.id = o.brand_id
left join public.profiles qc on qc.id = m.queries_cleared_by
left join public.profiles mc on mc.id = m.materials_checked_by
where public.os_mo_viewer();

create or replace view public.mo_item_list as
select i.id, i.mo_id, i.sort, i.item_name, i.qty, i.note, i.steps
from public.factory_order_items i
where public.os_mo_viewer();

create or replace view public.stock_history_list as
select h.id, h.entry_date, h.kind, h.item_id, coalesce(m.name, h.item_name) as item_name, m.code as item_code, h.qty, m.unit,
       h.vendor_id, coalesce(v.name, h.party_name) as party_name, h.doc_no, h.doc_date, h.invoice_no, h.invoice_date,
       h.po_ref, h.finished_item, h.customer_name, h.remark
from public.stock_register_history h
left join public.cost_materials m on m.id = h.item_id
left join public.contacts v on v.id = h.vendor_id
where public.os_stock_viewer();

grant select on public.mo_list, public.mo_item_list, public.stock_history_list to authenticated;
insert into supabase_migrations.schema_migrations (version, name) values ('20270124110000', 'factory_tracker');
commit;
select 'Step 13 done: ready for the factory data load' as result;
