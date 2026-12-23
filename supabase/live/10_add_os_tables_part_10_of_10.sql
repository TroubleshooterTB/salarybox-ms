-- STEP 10 of 10 · adds Minimal Stroke OS tables (new tables only; SalaryBox tables are not changed).
-- Paste ALL of this file into a NEW query in the LIVE SQL Editor and press Run. It is all-or-nothing: if anything fails,
-- nothing from this step stays. Then run the next step. Files: 20270114100000_phase8d_factory_orders.sql, 20270115100000_auto_po_om_approval.sql, 20270116100000_answers_settings_rate_card.sql, 20270117100000_partner_extras.sql, 20270118100000_connections_more.sql, 20270119100000_partner_logins_hidden.sql, 20270120100000_app_menu.sql, 20270121100000_sales_needs.sql, 20270121110000_import_owner_map.sql, 20270121120000_incentive_words.sql, 20270121130000_partner_incentive_words.sql, 20270121140000_contacts_projects.sql, 20270122100000_easy_day.sql, 20270123100000_os_own_alerts.sql, 20270123110000_never_block_salarybox.sql, 20270123120000_import_finish.sql

begin;

create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text);

-- ═════ 20270114100000_phase8d_factory_orders.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270114100000') then raise exception 'Step already run: 20270114100000_phase8d_factory_orders.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 8d: manufacturing orders, job work orders, vendor advances. Additive only.
-- From the user's PO folders (22 Dec 2026). Their documents, with the right names:
--   • manufacturing order (MO): "PO MS OD 26-27/270 <client>", also cited as "FPO 270". One per customer order,
--     sometimes in parts ("PART I"). The factory works from it, and every vendor order cites it.
--   • job work order: wood work, polish, cushions… done by a vendor for an MO (wrongly called "vendor PO").
--     Some vendors make the part from their own material (wood bases), so nothing goes out to them.
--   • purchase order: material bought, against a requisition or for one MO.
-- (Tables are factory_orders/factory_order_lines: the old operations screens already own a table called manufacturing_orders,
-- which this leaves alone.)
-- Vendors are usually paid an advance (about 40 %) on the order, and the rest after the bill.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Manufacturing orders
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.number_series (code, name, format, per_brand) values
  ('manufacturing_order', 'Manufacturing order', 'MO/{FY}/{SEQ}', false)
on conflict (code) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('production.mo_new', 'production', 'New manufacturing order', 'An order was released and its manufacturing order is ready for the factory', false, 160)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('production.mo_new', 'role', 'factory_manager', '{in_app,push}'),
  ('production.mo_new', 'role', 'production_manager', '{in_app}'),
  ('production.mo_new', 'role', 'purchase_manager', '{in_app}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key and x.audience_value = r.audience_value);


create table if not exists public.factory_orders (
  id uuid primary key default gen_random_uuid(),
  number text unique,
  order_id uuid not null references public.orders(id) on delete cascade,
  part_no int not null default 1,
  status text not null default 'open' check (status in ('open', 'done', 'cancelled')),
  deliver_by date,
  notes text,
  queries_cleared_at timestamptz, queries_cleared_by uuid references public.profiles(id) on delete set null, queries_note text,
  materials_checked_at timestamptz, materials_checked_by uuid references public.profiles(id) on delete set null, materials_note text,
  legacy_number text,                     -- the old "PO MS OD 26-27/270" number when imported
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (order_id, part_no)
);
create table if not exists public.factory_order_lines (
  mo_id uuid not null references public.factory_orders(id) on delete cascade,
  order_line_id uuid not null unique references public.order_lines(id) on delete cascade,
  primary key (mo_id, order_line_id)
);
alter table public.factory_orders enable row level security;
alter table public.factory_order_lines enable row level security;
revoke all on public.factory_orders, public.factory_order_lines from anon, authenticated;
drop trigger if exists os_audit on public.factory_orders;
create trigger os_audit after insert or update or delete on public.factory_orders for each row execute function public.os_audit_trigger();
drop trigger if exists os_touch on public.factory_orders;
create trigger os_touch before update on public.factory_orders for each row execute function public.os_touch_updated();

create or replace function public.os_mo_editor()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (coalesce(public.os_has_permission('production', 'edit'), false)
    or public.os_is_ops_manager() or public.os_is_top_exec());
$$;

-- Who may read MOs: production, design, purchase, stores, operations, costing, management.
create or replace function public.os_mo_viewer()
returns boolean language sql stable security definer set search_path = public as $$
  select public.os_bom_viewer() or public.os_stock_viewer();
$$;

-- Make the MO for an order (all its product lines not yet on an MO). Returns the MO id, or null if nothing is left.
create or replace function public.os_mo_make(p_order uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  v_id uuid;
  v_part int;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null or o.status = 'cancelled' then return null; end if;
  if not exists (select 1 from public.order_lines l where l.order_id = p_order and l.line_kind = 'product'
                 and not exists (select 1 from public.factory_order_lines m where m.order_line_id = l.id)) then
    return null;
  end if;
  select coalesce(max(part_no), 0) + 1 into v_part from public.factory_orders where order_id = p_order;
  insert into public.factory_orders (order_id, part_no, number, deliver_by, created_by)
  values (p_order, v_part, public.next_document_number('manufacturing_order', null, public.os_today()),
          coalesce(o.promised_date, o.forecast_date), auth.uid())
  returning id into v_id;
  insert into public.factory_order_lines (mo_id, order_line_id)
  select v_id, l.id from public.order_lines l where l.order_id = p_order and l.line_kind = 'product'
    and not exists (select 1 from public.factory_order_lines m where m.order_line_id = l.id);
  perform public.os_notify('production.mo_new',
    'New manufacturing order ' || (select number from public.factory_orders where id = v_id),
    'Order ' || coalesce(o.number, o.legacy_number, '') || ' is released to the factory', '/production/mo/' || v_id,
    null, 'manufacturing_order', v_id);
  return v_id;
end;
$$;
revoke all on function public.os_mo_make(uuid) from public, anon, authenticated;

create or replace function public.os_trg_order_mo()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.imported then return new; end if;
  if new.status = 'cancelled' and (tg_op = 'INSERT' or old.status is distinct from 'cancelled') then
    update public.factory_orders set status = 'cancelled' where order_id = new.id and status = 'open';
  elsif new.released_at is not null and (tg_op = 'INSERT' or old.released_at is null) then
    perform public.os_mo_make(new.id);
  end if;
  return new;
end;
$$;
drop trigger if exists os_order_mo on public.orders;
create trigger os_order_mo after insert or update of released_at, status on public.orders
  for each row execute function public.os_trg_order_mo();

-- Orders already released before this change get their MO now.
do $$
declare r record;
begin
  for r in select o.id from public.orders o
           where not o.imported and o.released_at is not null and o.status <> 'cancelled'
             and not exists (select 1 from public.factory_orders m where m.order_id = o.id)
           order by o.released_at loop
    perform public.os_mo_make(r.id);
  end loop;
end $$;

-- Split: move lines that have not started into a new part (Part II…).
create or replace function public.os_mo_split(p_mo uuid, p_lines uuid[])
returns uuid language plpgsql security definer set search_path = public as $$
declare
  m public.factory_orders;
  v_id uuid;
  v_part int;
begin
  if not public.os_mo_editor() then raise exception 'Only production or operations can split a manufacturing order' using errcode = '42501'; end if;
  select * into m from public.factory_orders where id = p_mo for update;
  if m.id is null or m.status <> 'open' then raise exception 'This manufacturing order is not open'; end if;
  if coalesce(array_length(p_lines, 1), 0) = 0 then raise exception 'Pick the items to move to a new part'; end if;
  if (select count(*) from public.factory_order_lines where mo_id = p_mo and order_line_id = any(p_lines)) <> array_length(p_lines, 1) then
    raise exception 'An item is not on this manufacturing order';
  end if;
  if (select count(*) from public.factory_order_lines where mo_id = p_mo) <= array_length(p_lines, 1) then
    raise exception 'Keep at least one item on this part';
  end if;
  if exists (select 1 from public.job_cards j where j.order_line_id = any(p_lines) and j.status in ('in_progress', 'done')) then
    raise exception 'Work has already started on an item you picked';
  end if;
  select coalesce(max(part_no), 0) + 1 into v_part from public.factory_orders where order_id = m.order_id;
  insert into public.factory_orders (order_id, part_no, number, deliver_by, notes, created_by)
  values (m.order_id, v_part, public.next_document_number('manufacturing_order', null, public.os_today()), m.deliver_by,
          'Split from ' || m.number, auth.uid())
  returning id into v_id;
  update public.factory_order_lines set mo_id = v_id where mo_id = p_mo and order_line_id = any(p_lines);
  return v_id;
end;
$$;

-- p: {deliver_by, notes}
create or replace function public.os_mo_save(p_mo uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_mo_editor() then raise exception 'Only production or operations can change a manufacturing order' using errcode = '42501'; end if;
  update public.factory_orders set
    deliver_by = case when p ? 'deliver_by' then nullif(p->>'deliver_by', '')::date else deliver_by end,
    notes = case when p ? 'notes' then nullif(trim(p->>'notes'), '') else notes end
  where id = p_mo and status = 'open';
  if not found then raise exception 'This manufacturing order is not open'; end if;
end;
$$;

-- The two checks the factory makes before starting: queries cleared with sales/design, materials list checked against stock.
create or replace function public.os_mo_check(p_mo uuid, p_check text, p_done boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.os_mo_editor() or coalesce(public.os_has_permission('inventory', 'edit'), false)) then
    raise exception 'You cannot tick checks on manufacturing orders' using errcode = '42501';
  end if;
  if p_check = 'queries' then
    update public.factory_orders set queries_cleared_at = case when p_done then now() end,
      queries_cleared_by = case when p_done then auth.uid() end, queries_note = nullif(trim(p_note), '')
    where id = p_mo and status = 'open';
  elsif p_check = 'materials' then
    update public.factory_orders set materials_checked_at = case when p_done then now() end,
      materials_checked_by = case when p_done then auth.uid() end, materials_note = nullif(trim(p_note), '')
    where id = p_mo and status = 'open';
  else
    raise exception 'Unknown check';
  end if;
  if not found then raise exception 'This manufacturing order is not open'; end if;
end;
$$;

-- Done when every job card on its lines is done (or there are none and the order is ready or later).
create or replace function public.os_mo_close(p_mo uuid, p_done boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_mo_editor() then raise exception 'Only production or operations can close a manufacturing order' using errcode = '42501'; end if;
  update public.factory_orders set status = case when p_done then 'done' else 'open' end
  where id = p_mo and status in ('open', 'done');
end;
$$;

create or replace view public.mo_list as
select m.id, m.number, m.legacy_number, m.part_no, m.status, m.deliver_by, m.notes, m.order_id,
       o.number as order_number, o.legacy_number as order_legacy_number, o.status as order_status, o.segment_code,
       c.name as customer_name, b.code as brand_code, o.promised_date, o.forecast_date,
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
       public.os_mo_editor() as can_edit
from public.factory_orders m
join public.orders o on o.id = m.order_id
left join public.contacts c on c.id = o.contact_id
left join public.brands b on b.id = o.brand_id
left join public.profiles qc on qc.id = m.queries_cleared_by
left join public.profiles mc on mc.id = m.materials_checked_by
where public.os_mo_viewer();

-- MO numbers per order, for job work orders, POs, job cards and the order page.
create or replace view public.mo_by_order as
select m.order_id, string_agg(m.number, ', ' order by m.part_no) as mo_numbers, count(*)::int as parts,
       (array_agg(m.id order by m.part_no))[1] as first_mo_id
from public.factory_orders m
where m.status <> 'cancelled' and (public.os_mo_viewer() or coalesce(public.os_has_permission('purchase', 'view'), false)
  or coalesce(public.os_has_permission('sales.orders', 'view'), false))
group by m.order_id;

create or replace view public.mo_line_list as
select x.mo_id, m.number as mo_number, l.id as order_line_id, l.sort, l.description, l.qty, l.dims, l.placement, l.customisation_note,
       l.quote_line_id, p.name as product_name, p.code as product_code, p.image_path,
       (select count(*) from public.job_cards j where j.order_line_id = l.id and j.status <> 'cancelled')::int as cards,
       (select count(*) from public.job_cards j where j.order_line_id = l.id and j.status = 'done')::int as cards_done,
       (select count(*) from public.job_cards j where j.order_line_id = l.id and j.status in ('in_progress', 'done'))::int as cards_started
from public.factory_order_lines x
join public.factory_orders m on m.id = x.mo_id
join public.order_lines l on l.id = x.order_line_id
left join public.products p on p.id = l.product_id
where public.os_mo_viewer();

-- The chosen materials of each MO line (shades, fabrics, wood and polish), for the factory sheet.
create or replace view public.mo_material_list as
select x.mo_id, l.id as order_line_id, s.id as set_id, s.qty as set_qty, ch.slot_key, f.name as finish_name, f.code as finish_code,
       fam.name as family_name, f.image_path
from public.factory_order_lines x
join public.order_lines l on l.id = x.order_line_id
join public.quote_line_material_sets s on s.line_id = l.quote_line_id
join public.quote_material_choices ch on ch.set_id = s.id
left join public.finish_options f on f.id = ch.finish_option_id
left join public.finish_families fam on fam.code = f.family_code
where public.os_mo_viewer();

revoke all on public.mo_list, public.mo_by_order, public.mo_line_list, public.mo_material_list from anon, public;
grant select on public.mo_list, public.mo_by_order, public.mo_line_list, public.mo_material_list to authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Job work orders: "vendor makes it" (nothing goes out) and the work centres the factory sheet uses
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.work_centres add column if not exists vendor_makes boolean not null default false;
alter table public.job_work_challans add column if not exists vendor_makes boolean not null default false;

update public.work_centres set vendor_makes = true, name = 'Wood work', process = 'Wooden frames, bases, tops and backs made by the vendor'
where code = 'wood_work' and not vendor_makes;

insert into public.work_centres (code, name, plant_id, process, default_mode, sort, vendor_makes)
select v.code, v.name, (select id from public.plants where code = 'A'), v.process, v.mode, v.sort, v.makes
from (values
  ('wood_polish', 'Wood polish', 'Polish, melamine, PU or duco paint on wooden parts', 'job_work', 55, false),
  ('rope_making', 'Hanging rope making', 'Ropes and chains for swings', 'in_house', 65, false),
  ('cushion_farma', 'Cushion farma', 'Frame template for the cushion maker', 'in_house', 68, false),
  ('stone', 'Stone work', 'Stone tops cut to size', 'bought', 76, false),
  ('fitting', 'Fitting', 'Fitting hardware, glass and parts before the final check', 'in_house', 85, false)
) as v(code, name, process, mode, sort, makes)
on conflict (code) do nothing;

-- A new job work order follows its work centre; purchase can change it while it is a draft.
create or replace function public.os_trg_jobwork_makes()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  new.vendor_makes := coalesce((select vendor_makes from public.work_centres where id = new.work_centre_id), false);
  return new;
end;
$$;
drop trigger if exists os_jobwork_makes on public.job_work_challans;
create trigger os_jobwork_makes before insert on public.job_work_challans for each row execute function public.os_trg_jobwork_makes();

create or replace function public.os_jobwork_set_makes(p_challan uuid, p_makes boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (coalesce(public.os_has_permission('purchase', 'edit'), false) or coalesce(public.os_has_permission('inventory', 'edit'), false)) then
    raise exception 'You cannot change job work orders' using errcode = '42501';
  end if;
  update public.job_work_challans set vendor_makes = p_makes where id = p_challan and status in ('draft', 'to_approve', 'approved');
  if not found then raise exception 'Only a job work order that has not gone to the vendor can change'; end if;
end;
$$;

create or replace view public.job_work_order_extra as
select ch.id as challan_id, ch.vendor_makes, mb.mo_numbers,
       (ch.status in ('draft', 'to_approve', 'approved') and (public.os_stock_handler() or public.os_purchase_editor())) as can_set_makes
from public.job_work_challans ch
left join lateral (
  select string_agg(distinct m.number, ', ') as mo_numbers
  from public.job_work_challan_lines cl join public.factory_orders m on m.order_id = cl.order_id and m.status <> 'cancelled'
  where cl.challan_id = ch.id) mb on true
where public.os_stock_viewer() or coalesce(public.os_has_permission('purchase', 'view'), false);
revoke all on public.job_work_order_extra from anon, public;
grant select on public.job_work_order_extra to authenticated;

-- Frame weight record (from the factory tracker): a weight reading on the fabrication check, no limits set.
do $$
declare v_wc uuid; v_list uuid;
begin
  select id into v_wc from public.work_centres where code = 'fabrication';
  if v_wc is null then return; end if;
  if not exists (select 1 from public.qc_checklists where work_centre_id = v_wc and is_active) then
    insert into public.qc_checklists (name, work_centre_id, note) values ('Frame check', v_wc, 'Checked when a frame leaves fabrication')
    returning id into v_list;
  end if;
  insert into public.qc_checklist_items (checklist_id, sort, label, kind, unit, required)
  select c.id, 5, 'Frame weight', 'measure', 'kg', true from public.qc_checklists c
  where c.work_centre_id = v_wc and c.is_active
    and not exists (select 1 from public.qc_checklist_items i where i.checklist_id = c.id and i.label = 'Frame weight');
end $$;

-- Plain words: these were "outside work"; the business calls them job work.
update public.notification_events set name = replace(name, 'Outside work', 'Job work'),
  description = replace(replace(description, 'outside work', 'job work'), 'job-work challan', 'job work order')
where key like 'jobwork.%';


-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3b. Automation: draft job work orders and purchase orders without anyone typing them
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Release → manufacturing order (above) → materials list locked → job work needs and items to buy (existing) →
-- this run drafts the job work orders (by vendor and process, for work due to go within N days) and the purchase orders
-- (by vendor, for items to buy that have a vendor) and sends the POs to the Purchase Manager for approval.
-- People still approve, send and receive; nothing is ordered from a vendor without the Purchase Manager's OK.
insert into public.os_settings (key, value, description) values
  ('automation.factory', '{"jobwork_autodraft": true, "jobwork_days_ahead": 3, "po_autodraft": true, "po_autosubmit": true}',
   'Draft job work orders and purchase orders by themselves each day')
on conflict (key) do nothing;

create table if not exists public.automation_runs (
  id uuid primary key default gen_random_uuid(),
  kind text not null,
  ran_at timestamptz not null default now(),
  acted_as uuid references public.profiles(id) on delete set null,
  result jsonb not null default '{}'
);
alter table public.automation_runs enable row level security;
revoke all on public.automation_runs from anon, authenticated;

create or replace function public.os_factory_autodraft()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  cfg jsonb := coalesce((select value from public.os_settings where key = 'automation.factory'), '{}');
  v_actor uuid := auth.uid();
  v_old text := current_setting('request.jwt.claims', true);
  v_old_sub text := current_setting('request.jwt.claim.sub', true);
  v_needs uuid[];
  v_reqs uuid[];
  v_jw uuid[] := '{}';
  v_po uuid[] := '{}';
  v_id uuid;
  v_res jsonb;
begin
  if v_actor is null then
    -- The daily run acts as the Purchase Manager, so drafts look and behave as if they had made them.
    select ua.user_id into v_actor from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
    where rt.code = 'purchase_manager' and ua.is_active order by ua.user_id limit 1;
    if v_actor is null then return jsonb_build_object('skipped', 'No active Purchase Manager to draft for'); end if;
    perform set_config('request.jwt.claims', json_build_object('sub', v_actor, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', v_actor::text, true);
  elsif not public.os_purchase_editor() then
    raise exception 'Only purchase can draft orders' using errcode = '42501';
  end if;

  if coalesce((cfg->>'jobwork_autodraft')::boolean, true) then
    select array_agg(n.id) into v_needs from public.job_work_needs n
    where n.status = 'open' and n.vendor_id is not null
      and coalesce(n.send_by, public.os_today()) <= public.os_today() + coalesce((cfg->>'jobwork_days_ahead')::int, 3);
    if v_needs is not null then
      v_jw := public.os_jobwork_challan_make(v_needs, null);
      update public.job_work_challans set notes = concat_ws(' · ', notes, 'Drafted automatically') where id = any(v_jw);
      perform public.os_notify('jobwork.to_send', cardinality(v_jw) || ' job work order(s) drafted',
        'Check and send them to the vendors', '/stores/outside', null, null, null);
    end if;
  end if;

  if coalesce((cfg->>'po_autodraft')::boolean, true) then
    select array_agg(r.id) into v_reqs from public.purchase_requests r where r.status = 'open' and r.vendor_id is not null;
    if v_reqs is not null then
      v_po := public.os_po_from_requests(v_reqs, null);
      update public.purchase_orders set notes = concat_ws(' · ', notes, 'Drafted automatically from items to buy') where id = any(v_po);
      if coalesce((cfg->>'po_autosubmit')::boolean, true) then
        foreach v_id in array v_po loop perform public.os_po_submit(v_id); end loop;
      end if;
    end if;
  end if;

  v_res := jsonb_build_object('job_work_orders', cardinality(v_jw), 'purchase_orders', cardinality(v_po));
  insert into public.automation_runs (kind, acted_as, result) values ('factory_autodraft', v_actor, v_res);
  perform set_config('request.jwt.claims', coalesce(v_old, ''), true);
  perform set_config('request.jwt.claim.sub', coalesce(v_old_sub, ''), true);
  return v_res;
end;
$$;
revoke all on function public.os_factory_autodraft() from public, anon;
grant execute on function public.os_factory_autodraft() to authenticated, service_role;

create or replace view public.automation_run_list as
select r.id, r.kind, r.ran_at, p.full_name as acted_as_name, r.result from public.automation_runs r
left join public.profiles p on p.id = r.acted_as
where coalesce(public.os_has_permission('purchase', 'view'), false) or public.os_is_top_exec() or public.os_has_permission('studio.settings', 'view');
revoke all on public.automation_run_list from anon, public;
grant select on public.automation_run_list to authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Vendor advances: paid against a purchase order or job work order, set against the bill later
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('purchase.advance_pct', '40', 'Usual advance to vendors on a job work order or purchase order (%)')
on conflict (key) do nothing;

alter table public.vendor_payments add column if not exists is_advance boolean not null default false;
alter table public.vendor_payments add column if not exists po_id uuid references public.purchase_orders(id) on delete set null;
alter table public.vendor_payments add column if not exists jw_challan_id uuid references public.job_work_challans(id) on delete set null;

-- p: {po_id | challan_id, amount, paid_on, mode, reference, note}
create or replace function public.os_vendor_advance(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_vendor uuid;
  v_total numeric;
  v_paid numeric;
  v_amt numeric := round(coalesce((p->>'amount')::numeric, 0), 2);
  v_mode text := p->>'mode';
  v_id uuid;
  v_po uuid := nullif(p->>'po_id', '')::uuid;
  v_ch uuid := nullif(p->>'challan_id', '')::uuid;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can record payments to vendors' using errcode = '42501'; end if;
  if (v_po is null) = (v_ch is null) then raise exception 'Pick the purchase order or job work order this advance is for'; end if;
  if v_amt <= 0 then raise exception 'Enter the advance amount'; end if;
  if v_mode is null or v_mode not in ('bank', 'upi', 'cheque', 'cash') then raise exception 'Pick how it was paid'; end if;
  if nullif(p->>'paid_on', '') is null then raise exception 'Give the payment date'; end if;
  if (p->>'paid_on')::date > public.os_today() then raise exception 'The payment date cannot be in the future'; end if;
  if v_mode <> 'cash' and nullif(trim(p->>'reference'), '') is null then raise exception 'Give the UTR, UPI or cheque reference'; end if;
  if v_po is not null then
    select vendor_id, total into v_vendor, v_total from public.purchase_orders where id = v_po and status not in ('draft', 'to_approve', 'cancelled');
    if v_vendor is null then raise exception 'Advances go only on approved purchase orders'; end if;
  else
    select vendor_id, (select coalesce(sum(l.qty * coalesce(l.rate, 0)), 0) from public.job_work_challan_lines l where l.challan_id = v_ch)
    into v_vendor, v_total from public.job_work_challans where id = v_ch and status not in ('draft', 'to_approve', 'cancelled');
    if v_vendor is null then raise exception 'Advances go only on approved job work orders'; end if;
  end if;
  select coalesce(sum(amount), 0) into v_paid from public.vendor_payments
  where status = 'done' and is_advance and (po_id = v_po or jw_challan_id = v_ch);
  if coalesce(v_total, 0) > 0 and v_paid + v_amt > v_total * 1.18 + 0.5 then
    raise exception 'Advances would be more than the order with GST (₹%)', round(v_total * 1.18);
  end if;
  insert into public.vendor_payments (vendor_id, paid_on, mode, reference, amount, note, created_by, number, is_advance, po_id, jw_challan_id)
  values (v_vendor, (p->>'paid_on')::date, v_mode, nullif(trim(p->>'reference'), ''), v_amt, nullif(trim(p->>'note'), ''), auth.uid(),
          public.next_document_number('vendor_payment', null, (p->>'paid_on')::date), true, v_po, v_ch)
  returning id into v_id;
  return v_id;
end;
$$;

-- Set (part of) an advance against an approved bill of the same vendor.
create or replace function public.os_vendor_advance_apply(p_payment uuid, p_bill uuid, p_amount numeric)
returns void language plpgsql security definer set search_path = public as $$
declare
  v public.vendor_payments;
  b public.vendor_bills;
  v_left numeric;
  v_amt numeric := round(coalesce(p_amount, 0), 2);
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can set advances against bills' using errcode = '42501'; end if;
  select * into v from public.vendor_payments where id = p_payment for update;
  if v.id is null or not v.is_advance or v.status <> 'done' then raise exception 'Advance not found'; end if;
  select * into b from public.vendor_bills where id = p_bill for update;
  if b.id is null or b.vendor_id <> v.vendor_id then raise exception 'The bill is not from this vendor'; end if;
  if b.status not in ('approved', 'part_paid') then raise exception 'The bill must be approved and not yet paid'; end if;
  select v.amount - coalesce(sum(amount), 0) into v_left from public.vendor_payment_allocations where payment_id = p_payment;
  if v_amt <= 0 then raise exception 'Enter an amount'; end if;
  if v_amt > v_left + 0.005 then raise exception 'Only ₹% of this advance is left', v_left; end if;
  if v_amt > b.payable - b.paid - b.debited + 0.005 then raise exception 'Only ₹% is left to pay on this bill', b.payable - b.paid - b.debited; end if;
  insert into public.vendor_payment_allocations (payment_id, bill_id, amount) values (p_payment, p_bill, v_amt);
  perform public.os_bill_settle(p_bill);
end;
$$;

create or replace view public.vendor_advance_list as
select v.id, v.number, v.vendor_id, c.name as vendor_name, v.paid_on, v.mode, v.reference, v.amount, v.note, v.status,
       v.po_id, po.number as po_number, v.jw_challan_id, ch.number as challan_number,
       coalesce((select sum(a.amount) from public.vendor_payment_allocations a where a.payment_id = v.id), 0) as used,
       v.amount - coalesce((select sum(a.amount) from public.vendor_payment_allocations a where a.payment_id = v.id), 0) as left_over,
       (select b.id from public.vendor_bills b where b.vendor_id = v.vendor_id and b.status in ('approved', 'part_paid')
          and exists (select 1 from public.vendor_bill_lines bl
                      left join public.purchase_order_lines pl on pl.id = bl.po_line_id
                      left join public.job_work_challan_lines jl on jl.id = bl.jw_line_id
                      where bl.bill_id = b.id and (pl.po_id = v.po_id or jl.challan_id = v.jw_challan_id))
        order by b.bill_date limit 1) as suggested_bill_id
from public.vendor_payments v
join public.contacts c on c.id = v.vendor_id
left join public.purchase_orders po on po.id = v.po_id
left join public.job_work_challans ch on ch.id = v.jw_challan_id
where v.is_advance and (public.os_accounts_viewer() or coalesce(public.os_has_permission('purchase', 'view'), false));

-- What the PO / job work order page shows: order value, advances paid so far, the usual advance and who may pay.
create or replace function public.os_advance_info(p_po uuid default null, p_challan uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_total numeric; v_status text; v_paid numeric; v_pct numeric;
begin
  if not (public.os_accounts_viewer() or coalesce(public.os_has_permission('purchase', 'view'), false)) then return null; end if;
  if p_po is not null then
    select total, status into v_total, v_status from public.purchase_orders where id = p_po;
  elsif p_challan is not null then
    select (select coalesce(sum(l.qty * coalesce(l.rate, 0)), 0) from public.job_work_challan_lines l where l.challan_id = ch.id), ch.status
    into v_total, v_status from public.job_work_challans ch where ch.id = p_challan;
  end if;
  if v_status is null then return null; end if;
  select coalesce(sum(amount), 0) into v_paid from public.vendor_payments
  where status = 'done' and is_advance and ((p_po is not null and po_id = p_po) or (p_challan is not null and jw_challan_id = p_challan));
  v_pct := coalesce(nullif((select value from public.os_settings where key = 'purchase.advance_pct') #>> '{}', '')::numeric, 40);
  return jsonb_build_object(
    'order_value', round(coalesce(v_total, 0), 2),
    'with_gst', case when p_po is not null then round(coalesce(v_total, 0), 2) else round(coalesce(v_total, 0) * 1.18, 2) end,
    'paid', v_paid, 'pct', v_pct,
    'suggested', greatest(round((case when p_po is not null then coalesce(v_total, 0) else coalesce(v_total, 0) * 1.18 end) * v_pct / 100) - v_paid, 0),
    'can_pay', public.os_accounts_staff() and v_status not in ('draft', 'to_approve', 'cancelled'),
    'open', v_status not in ('draft', 'to_approve', 'cancelled'));
end;
$$;

revoke all on public.vendor_advance_list from anon, public;
grant select on public.vendor_advance_list to authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Notifications and grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.attachment_entity_types (entity_type, module_code, table_name) values ('manufacturing_order', 'production', null)
on conflict (entity_type) do nothing;

do $$
declare f text;
begin
  foreach f in array array['os_mo_split(uuid, uuid[])', 'os_mo_save(uuid, jsonb)', 'os_mo_check(uuid, text, boolean, text)',
    'os_mo_close(uuid, boolean)', 'os_jobwork_set_makes(uuid, boolean)', 'os_vendor_advance(jsonb)',
    'os_vendor_advance_apply(uuid, uuid, numeric)', 'os_advance_info(uuid, uuid)', 'os_mo_editor()', 'os_mo_viewer()'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;

insert into supabase_migrations.schema_migrations (version, name) values ('20270114100000', 'phase8d_factory_orders');

-- ═════ 20270115100000_auto_po_om_approval.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270115100000') then raise exception 'Step already run: 20270115100000_auto_po_om_approval.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Answers from the question round (22 Dec 2026):
-- 1. Purchase orders drafted by the daily run are approved by the Operations Manager, not the Purchase Manager.
--    POs made by hand still go to the Purchase Manager.
-- 2. Manufacturing orders carry on from the last paper number: this year's series continues after 270.
-- Additive only.

-- 1. Who approves an automatic PO -------------------------------------------------------------------------------
alter table public.purchase_orders add column if not exists auto_drafted boolean not null default false;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('purchase.auto_po_to_approve', 'purchase', 'Automatic purchase order to approve',
   'A purchase order drafted by the daily run waits for the Operations Manager', false, 102)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select 'purchase.auto_po_to_approve', 'role', 'om', '{in_app,push}'
where not exists (select 1 from public.notification_rules where event_key = 'purchase.auto_po_to_approve');

-- The daily run notes its POs "Drafted automatically"; mark them when they go for approval and tell the OM.
create or replace function public.os_trg_po_auto()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' and new.status = 'to_approve' and old.status = 'draft' then
    if not new.auto_drafted and coalesce(new.notes, '') like '%Drafted automatically%' then new.auto_drafted := true; end if;
    if new.auto_drafted then
      perform public.os_notify('purchase.auto_po_to_approve', 'Automatic PO to approve · ' || coalesce(new.number, ''),
        (select name from public.contacts where id = new.vendor_id) || ' · ₹' || to_char(new.total, 'FM99,99,99,990'),
        '/purchase/orders/' || new.id, null, 'purchase_order', new.id);
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists os_po_auto on public.purchase_orders;
create trigger os_po_auto before update of status on public.purchase_orders for each row execute function public.os_trg_po_auto();

create or replace function public.os_po_can_decide(p_po uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select case when po.auto_drafted then public.os_is_ops_manager() else public.os_purchase_approver() end
  from public.purchase_orders po where po.id = p_po;
$$;

create or replace function public.os_po_decide(p_po uuid, p_approve boolean, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  po public.purchase_orders;
begin
  select * into po from public.purchase_orders where id = p_po for update;
  if po.id is null then raise exception 'Purchase order not found'; end if;
  if po.auto_drafted and not public.os_is_ops_manager() then
    raise exception 'Purchase orders drafted automatically are approved by the Operations Manager' using errcode = '42501';
  end if;
  if not po.auto_drafted and not public.os_purchase_approver() then
    raise exception 'Only the Purchase Manager approves POs' using errcode = '42501';
  end if;
  if po.status <> 'to_approve' then raise exception 'This PO is not waiting for approval'; end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Say what to change'; end if;
  if p_approve and cardinality(po.flags) > 0 and nullif(btrim(p_note), '') is null then
    raise exception 'This PO has flags (%); add a note to approve it anyway', array_to_string(po.flags, '; ');
  end if;
  update public.purchase_orders set status = case when p_approve then 'approved' else 'draft' end,
         approved_by = case when p_approve then auth.uid() end, approved_at = case when p_approve then now() end,
         approval_note = nullif(btrim(p_note), '')
  where id = p_po;
  perform public.os_notify('purchase.po_decided', case when p_approve then 'PO approved · ' else 'PO sent back · ' end || po.number,
    nullif(btrim(p_note), ''), '/purchase/orders/' || p_po, coalesce(po.submitted_by, po.created_by), 'purchase_order', p_po);
end;
$$;

revoke all on function public.os_po_can_decide(uuid) from public, anon;
grant execute on function public.os_po_can_decide(uuid) to authenticated;
revoke all on function public.os_po_decide(uuid, boolean, text) from public, anon;
grant execute on function public.os_po_decide(uuid, boolean, text) to authenticated;

-- 2. MO numbers carry on after 270 for 2026-27 -------------------------------------------------------------------
insert into public.number_series_counters as c (series_code, brand_code, period, last_value)
values ('manufacturing_order', '', public.financial_year_label(date '2026-12-01'), 270)
on conflict (series_code, brand_code, period) do update set last_value = greatest(c.last_value, 270), updated_at = now();

insert into supabase_migrations.schema_migrations (version, name) values ('20270115100000', 'auto_po_om_approval');

-- ═════ 20270116100000_answers_settings_rate_card.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270116100000') then raise exception 'Step already run: 20270116100000_answers_settings_rate_card.sql is on live. Stop and tell Claude.'; end if; end $guard$;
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

insert into supabase_migrations.schema_migrations (version, name) values ('20270116100000', 'answers_settings_rate_card');

-- ═════ 20270117100000_partner_extras.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270117100000') then raise exception 'Step already run: 20270117100000_partner_extras.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Partner extras from the question round (22 Dec 2026):
-- 1. A brand's sample set (fabric, rope and coat swatches, catalogues) is added by itself, at its own price with no
--    discount, to a new partner's first order.
-- 2. Partner requests: training, marketing kit, account questions, complaints and display pieces, each to the right
--    person with a reply time. Display pieces are approved by the Sales Head; for a partner the approval drafts the order.
-- 3. Partner stock: pieces arrive in their stock when our delivery to their store is done; they mark pieces sold; the
--    portal suggests what to reorder from the last 90 days of sales.
-- Additive only.

-- 1. Sample sets ----------------------------------------------------------------------------------------------------
create table if not exists public.brand_sample_sets (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid not null references public.brands(id),
  product_id uuid not null unique references public.products(id) on delete cascade,
  contents text,
  active boolean not null default true,
  updated_at timestamptz not null default now()
);
alter table public.brand_sample_sets enable row level security;
revoke all on public.brand_sample_sets from anon, authenticated;

-- p: {id?, brand_id, name, price, contents, active}
create or replace function public.os_sample_set_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare s public.brand_sample_sets; v_prod uuid;
begin
  if not public.os_network_staff() then raise exception 'Only the network team sets sample sets' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Give the sample set a name'; end if;
  if nullif(p->>'price', '') is null then raise exception 'Give the price'; end if;
  if nullif(p->>'id', '') is not null then select * into s from public.brand_sample_sets where id = (p->>'id')::uuid; end if;
  if s.id is null then
    insert into public.products (name, brand_id, mrp, price_includes_gst, gst_rate, hsn_code, is_catalogue, archived, source, description)
    values ('Sample set · ' || btrim(p->>'name'), (p->>'brand_id')::uuid, (p->>'price')::numeric, true, 18, '9403', false, false, 'manual', p->>'contents')
    returning id into v_prod;
    insert into public.brand_sample_sets (brand_id, product_id, contents, active)
    values ((p->>'brand_id')::uuid, v_prod, nullif(btrim(p->>'contents'), ''), coalesce((p->>'active')::boolean, true)) returning * into s;
  else
    update public.products set name = 'Sample set · ' || btrim(p->>'name'), mrp = (p->>'price')::numeric, description = p->>'contents' where id = s.product_id;
    update public.brand_sample_sets set contents = nullif(btrim(p->>'contents'), ''), active = coalesce((p->>'active')::boolean, active), updated_at = now()
    where id = s.id returning * into s;
  end if;
  return s.id;
end;
$$;

create or replace view public.sample_set_list as
select s.id, s.brand_id, b.name as brand_name, s.product_id, replace(p.name, 'Sample set · ', '') as name, p.mrp as price, s.contents, s.active
from public.brand_sample_sets s join public.products p on p.id = s.product_id join public.brands b on b.id = s.brand_id
where public.os_network_viewer();
revoke all on public.sample_set_list from anon, public;
grant select on public.sample_set_list to authenticated;

-- When a partner sends its first order, add one sample set per brand on that order (if the brand has one).
create or replace function public.os_trg_partner_first_order_samples()
returns trigger language plpgsql security definer set search_path = public as $$
declare r record; v_add numeric := 0; v_sort int;
begin
  if old.number is not null or new.number is null then return new; end if;
  if exists (select 1 from public.partner_orders o where o.partner_id = new.partner_id and o.id <> new.id and o.number is not null
             and o.status not in ('cancelled', 'declined')) then return new; end if;
  select coalesce(max(sort), 0) into v_sort from public.partner_order_lines where partner_order_id = new.id;
  for r in select distinct on (s.brand_id) s.product_id, p.name, p.mrp
           from public.brand_sample_sets s join public.products p on p.id = s.product_id
           where s.active and s.brand_id in (
             select pr.brand_id from public.partner_order_lines l join public.products pr on pr.id = l.product_id where l.partner_order_id = new.id
             union select pb.brand_id from public.partner_brands pb where pb.partner_id = new.partner_id and pb.active)
             and not exists (select 1 from public.partner_order_lines l where l.partner_order_id = new.id and l.product_id = s.product_id)
           order by s.brand_id, s.updated_at desc loop
    v_sort := v_sort + 1;
    insert into public.partner_order_lines (partner_order_id, sort, product_id, description, qty, unit_mrp, discount_pct, amount, finish_note)
    values (new.id, v_sort, r.product_id, r.name, 1, r.mrp, 0, r.mrp, 'Added to your first order');
    v_add := v_add + r.mrp;
  end loop;
  if v_add > 0 then
    new.total_mrp := coalesce(new.total_mrp, 0) + v_add;
    new.total := coalesce(new.total, 0) + v_add;
  end if;
  return new;
end;
$$;
drop trigger if exists os_partner_first_order_samples on public.partner_orders;
create trigger os_partner_first_order_samples before update of number on public.partner_orders
  for each row execute function public.os_trg_partner_first_order_samples();

-- Sample sets never take the partner's discount, even if the order is priced again.
create or replace function public.os_trg_partner_line_sample_price()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.product_id is not null and exists (select 1 from public.brand_sample_sets where product_id = new.product_id) then
    new.discount_pct := 0;
    new.amount := round(new.qty * coalesce(new.unit_mrp, 0), 2);
  end if;
  return new;
end;
$$;
drop trigger if exists os_partner_line_sample_price on public.partner_order_lines;
create trigger os_partner_line_sample_price before insert or update on public.partner_order_lines
  for each row execute function public.os_trg_partner_line_sample_price();

-- 2. Partner requests ---------------------------------------------------------------------------------------------
insert into public.number_series (code, name, format, per_brand) values ('partner_request', 'Partner request', 'PRQ/{FY}/{SEQ}', false)
on conflict (code) do nothing;
insert into public.os_settings (key, value, description) values
  ('partner.request_routes', '{"training": {"role": "sales_head", "hours": 48}, "marketing_kit": {"role": "digital_marketer", "hours": 48}, "display": {"role": "sales_head", "hours": 48}, "account": {"role": "accountant", "hours": 24}, "complaint": {"role": "sales_head", "hours": 24}, "other": {"role": "sales_head", "hours": 24}}',
   'Who answers each kind of partner request, and within how many hours')
on conflict (key) do nothing;

create table if not exists public.partner_requests (
  id uuid primary key default gen_random_uuid(),
  number text unique,
  partner_id uuid references public.partner_profiles(contact_id) on delete cascade,
  showroom_id uuid references public.showrooms(id) on delete cascade,
  kind text not null check (kind in ('training', 'marketing_kit', 'display', 'account', 'complaint', 'other')),
  subject text not null,
  body text,
  items jsonb not null default '[]',              -- display pieces: [{product_id, qty, note}]
  status text not null default 'open' check (status in ('open', 'in_progress', 'approved', 'done', 'declined')),
  owner_role text,
  owner_id uuid references public.profiles(id) on delete set null,
  due_at timestamptz,
  answer text,
  partner_order_id uuid references public.partner_orders(id) on delete set null,
  escalated_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  answered_by uuid references public.profiles(id) on delete set null,
  answered_at timestamptz,
  check (partner_id is not null or showroom_id is not null)
);
create index if not exists partner_requests_open on public.partner_requests (status, due_at);
alter table public.partner_requests enable row level security;
revoke all on public.partner_requests from anon, authenticated;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('partner.request_new', 'partners', 'Partner request', 'A partner or showroom asks for something', false, 330),
  ('partner.request_answered', 'partners', 'Your request was answered', 'We replied to your request', false, 331),
  ('partner.request_late', 'partners', 'Partner request past its time', 'A partner request was not answered in time', false, 332)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select 'partner.request_late', 'role', 'gm', '{in_app,push}'
where not exists (select 1 from public.notification_rules where event_key = 'partner.request_late');

-- p: {kind, subject, body, items, showroom_id?}
create or replace function public.os_partner_request_new(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_partner uuid := public.os_my_partner(); v_show uuid := nullif(p->>'showroom_id', '')::uuid; v_route jsonb; v_id uuid; v_no text; v_owner uuid;
begin
  if v_partner is null and v_show is null then raise exception 'Only partners and our showrooms raise these requests' using errcode = '42501'; end if;
  if v_partner is null and not public.os_network_viewer() and not coalesce(public.os_has_permission('sales.leads', 'create'), false) then
    raise exception 'Only showroom staff raise requests for a showroom' using errcode = '42501';
  end if;
  if coalesce(p->>'kind', '') not in ('training', 'marketing_kit', 'display', 'account', 'complaint', 'other') then raise exception 'Pick what the request is about'; end if;
  if nullif(btrim(p->>'subject'), '') is null then raise exception 'Write a short subject'; end if;
  if p->>'kind' = 'display' and jsonb_array_length(coalesce(p->'items', '[]')) = 0 then raise exception 'Pick the display pieces'; end if;
  if v_partner is not null and (select user_type from public.user_access where user_id = auth.uid()) = 'partner_staff' and p->>'kind' in ('display', 'account') then
    raise exception 'Only the owner asks for display pieces or account matters' using errcode = '42501';
  end if;
  v_route := coalesce((select value->(p->>'kind') from public.os_settings where key = 'partner.request_routes'), '{"role": "sales_head", "hours": 24}');
  select ua.user_id into v_owner from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
  where rt.code = v_route->>'role' and ua.is_active order by ua.user_id limit 1;
  v_no := public.next_document_number('partner_request');
  insert into public.partner_requests (number, partner_id, showroom_id, kind, subject, body, items, owner_role, owner_id, due_at, created_by)
  values (v_no, v_partner, case when v_partner is null then v_show end, p->>'kind', btrim(p->>'subject'), nullif(btrim(p->>'body'), ''),
          coalesce(p->'items', '[]'), v_route->>'role', v_owner, now() + make_interval(hours => coalesce((v_route->>'hours')::int, 24)), auth.uid())
  returning id into v_id;
  perform public.os_notify('partner.request_new', 'Request ' || v_no || ' · ' || btrim(p->>'subject'),
    coalesce((select name from public.contacts where id = v_partner), (select name from public.showrooms where id = v_show), ''),
    '/network/requests', v_owner, 'partner_request', v_id);
  return v_id;
end;
$$;

-- p: {status: in_progress|approved|done|declined, answer}. Approving a partner's display request drafts its order.
create or replace function public.os_partner_request_answer(p_id uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare r public.partner_requests; v_status text := p->>'status'; v_po uuid; x jsonb; i int := 0;
begin
  select * into r from public.partner_requests where id = p_id for update;
  if r.id is null then raise exception 'Request not found'; end if;
  if not coalesce(public.os_network_staff() or r.owner_id = auth.uid() or public.os_my_role_code() = r.owner_role or public.os_is_top_exec(), false) then
    raise exception 'This request is for someone else' using errcode = '42501';
  end if;
  if r.status in ('done', 'declined') then raise exception 'This request is closed'; end if;
  if v_status not in ('in_progress', 'approved', 'done', 'declined') then raise exception 'Unknown status'; end if;
  if v_status = 'approved' and r.kind <> 'display' then raise exception 'Only display requests are approved'; end if;
  if v_status = 'approved' and not coalesce(public.os_my_role_code() = 'sales_head' or public.os_is_top_exec(), false) then
    raise exception 'The Sales Head approves display pieces' using errcode = '42501';
  end if;
  if v_status in ('done', 'declined') and nullif(btrim(p->>'answer'), '') is null then raise exception 'Write the answer'; end if;
  if v_status = 'approved' and r.partner_id is not null then
    insert into public.partner_orders (partner_id, note, created_by) values (r.partner_id, 'Display pieces · request ' || r.number, auth.uid()) returning id into v_po;
    for x in select * from jsonb_array_elements(r.items) loop
      i := i + 1;
      insert into public.partner_order_lines (partner_order_id, sort, product_id, description, qty, finish_note)
      values (v_po, i, (x->>'product_id')::uuid, coalesce((select name from public.products where id = (x->>'product_id')::uuid), 'Display piece'),
              greatest(coalesce((x->>'qty')::numeric, 1), 1), nullif(x->>'note', ''));
    end loop;
  end if;
  update public.partner_requests set status = v_status, answer = coalesce(nullif(btrim(p->>'answer'), ''), answer),
    answered_by = auth.uid(), answered_at = now(), partner_order_id = coalesce(v_po, partner_order_id)
  where id = p_id;
  perform public.os_notify('partner.request_answered', 'Request ' || r.number || ': ' || case v_status when 'approved' then 'approved'
    when 'declined' then 'declined' when 'done' then 'answered' else 'being worked on' end,
    coalesce(nullif(btrim(p->>'answer'), ''), case when v_po is not null then 'Your display order is ready to send from Orders.' end),
    case when r.partner_id is not null then '/p/requests' else '/network/requests' end, r.created_by, 'partner_request', p_id);
end;
$$;

create or replace function public.os_partner_request_sweep()
returns int language plpgsql security definer set search_path = public as $$
declare r record; n int := 0;
begin
  for r in select * from public.partner_requests where status in ('open', 'in_progress') and due_at < now() and escalated_at is null loop
    perform public.os_notify('partner.request_late', 'Request ' || r.number || ' not answered in time', r.subject, '/network/requests', null, 'partner_request', r.id);
    update public.partner_requests set escalated_at = now() where id = r.id;
    n := n + 1;
  end loop;
  return n;
end;
$$;

create or replace view public.partner_request_list as
select r.id, r.number, r.partner_id, c.name as partner_name, r.showroom_id, s.name as showroom_name, r.kind, r.subject, r.body, r.items,
       (select coalesce(jsonb_agg(jsonb_build_object('product_id', p.id, 'name', p.name, 'code', p.code, 'qty', x->>'qty', 'note', x->>'note')), '[]')
        from jsonb_array_elements(r.items) x left join public.products p on p.id = (x->>'product_id')::uuid) as item_list,
       r.status, r.owner_role, o.full_name as owner_name, r.due_at, (r.status in ('open', 'in_progress') and r.due_at < now()) as late,
       r.answer, r.answered_at, a.full_name as answered_by_name, r.partner_order_id, po.number as partner_order_number,
       r.created_at, cb.full_name as created_by_name,
       coalesce(public.os_network_staff() or r.owner_id = auth.uid() or public.os_my_role_code() = r.owner_role or public.os_is_top_exec(), false) as can_answer,
       coalesce(public.os_my_role_code() = 'sales_head' or public.os_is_top_exec(), false) as can_approve
from public.partner_requests r
left join public.contacts c on c.id = r.partner_id
left join public.showrooms s on s.id = r.showroom_id
left join public.profiles o on o.id = r.owner_id
left join public.profiles a on a.id = r.answered_by
left join public.profiles cb on cb.id = r.created_by
left join public.partner_orders po on po.id = r.partner_order_id
where (r.partner_id is not null and r.partner_id = public.os_my_partner())
   or public.os_network_viewer() or r.owner_id = auth.uid() or public.os_my_role_code() = r.owner_role or public.os_is_top_exec()
   or (r.showroom_id is not null and r.created_by = auth.uid());
revoke all on public.partner_request_list from anon, public;
grant select on public.partner_request_list to authenticated;

-- 3. Partner stock and sales ----------------------------------------------------------------------------------------
create table if not exists public.partner_stock_moves (
  id uuid primary key default gen_random_uuid(),
  partner_id uuid not null references public.partner_profiles(contact_id) on delete cascade,
  product_id uuid not null references public.products(id),
  qty numeric(10,2) not null,                 -- + received, − sold or written off
  kind text not null check (kind in ('received', 'sold', 'adjust')),
  order_id uuid references public.orders(id) on delete set null,
  customer_name text,
  note text,
  moved_on date not null default current_date,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists partner_stock_moves_p on public.partner_stock_moves (partner_id, product_id);
create unique index if not exists partner_stock_moves_recv on public.partner_stock_moves (order_id, product_id) where kind = 'received';
alter table public.partner_stock_moves enable row level security;
revoke all on public.partner_stock_moves from anon, authenticated;

-- Delivered to the partner's own store: the pieces join its stock (sample sets are not stock).
create or replace function public.os_trg_order_partner_stock()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.delivered_at is not null and old.delivered_at is null and new.partner_id is not null
     and exists (select 1 from public.partner_orders po where po.order_id = new.id and po.deliver_to = 'store') then
    insert into public.partner_stock_moves (partner_id, product_id, qty, kind, order_id, note)
    select new.partner_id, l.product_id, sum(l.qty), 'received', new.id, 'Delivered on order ' || new.number
    from public.order_lines l
    where l.order_id = new.id and l.product_id is not null and l.line_kind = 'product'
      and not exists (select 1 from public.brand_sample_sets s where s.product_id = l.product_id)
    group by l.product_id
    on conflict do nothing;
  end if;
  return new;
end;
$$;
drop trigger if exists os_order_partner_stock on public.orders;
create trigger os_order_partner_stock after update of delivered_at on public.orders for each row execute function public.os_trg_order_partner_stock();

-- p: {product_id, qty, kind: sold|adjust, customer_name, note, moved_on}
create or replace function public.os_partner_stock_move(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare v_partner uuid := public.os_my_partner(); v_have numeric; v_qty numeric := (p->>'qty')::numeric;
begin
  if v_partner is null then raise exception 'Only partners record their own sales' using errcode = '42501'; end if;
  if coalesce(p->>'kind', 'sold') not in ('sold', 'adjust') then raise exception 'Unknown entry'; end if;
  if coalesce(v_qty, 0) <= 0 then raise exception 'Give a quantity'; end if;
  select coalesce(sum(qty), 0) into v_have from public.partner_stock_moves where partner_id = v_partner and product_id = (p->>'product_id')::uuid;
  if v_qty > v_have then raise exception 'You have only % of this in stock', v_have; end if;
  if p->>'kind' = 'adjust' and nullif(btrim(p->>'note'), '') is null then raise exception 'Say why (damaged, display, …)'; end if;
  insert into public.partner_stock_moves (partner_id, product_id, qty, kind, customer_name, note, moved_on, created_by)
  values (v_partner, (p->>'product_id')::uuid, -v_qty, coalesce(p->>'kind', 'sold'), nullif(btrim(p->>'customer_name'), ''),
          nullif(btrim(p->>'note'), ''), coalesce(nullif(p->>'moved_on', '')::date, public.os_today()), auth.uid());
end;
$$;

-- On hand, sold in the last 90 days and a reorder hint (one month of sales, less what is on hand).
create or replace view public.partner_stock_list as
select m.partner_id, c.name as partner_name, m.product_id, p.name as product_name, p.code as product_code, p.image_path, p.mrp,
       sum(m.qty) as on_hand,
       -sum(case when m.kind = 'sold' and m.moved_on >= current_date - 90 then m.qty else 0 end) as sold_90,
       greatest(ceil(-sum(case when m.kind = 'sold' and m.moved_on >= current_date - 90 then m.qty else 0 end) / 3.0) - sum(m.qty), 0) as reorder_hint,
       max(m.moved_on) filter (where m.kind = 'sold') as last_sold
from public.partner_stock_moves m join public.products p on p.id = m.product_id join public.contacts c on c.id = m.partner_id
where m.partner_id = public.os_my_partner() or public.os_network_viewer()
group by m.partner_id, c.name, m.product_id, p.name, p.code, p.image_path, p.mrp;
revoke all on public.partner_stock_list from anon, public;
grant select on public.partner_stock_list to authenticated;

create or replace view public.partner_stock_move_list as
select m.id, m.partner_id, m.product_id, p.name as product_name, m.qty, m.kind, m.customer_name, m.note, m.moved_on, o.number as order_number
from public.partner_stock_moves m join public.products p on p.id = m.product_id left join public.orders o on o.id = m.order_id
where m.partner_id = public.os_my_partner() or public.os_network_viewer();
revoke all on public.partner_stock_move_list from anon, public;
grant select on public.partner_stock_move_list to authenticated;

do $$
declare f text;
begin
  foreach f in array array['os_sample_set_save(jsonb)', 'os_partner_request_new(jsonb)', 'os_partner_request_answer(uuid, jsonb)',
    'os_partner_stock_move(jsonb)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
revoke all on function public.os_partner_request_sweep() from public, anon, authenticated;
grant execute on function public.os_partner_request_sweep() to service_role;

-- 4. Fix: someone with no role at all could start the commission run (the role check came out empty, not "no").
create or replace function public.os_commission_run(p_month date)
returns int language plpgsql security definer set search_path = public as $$
declare m date := date_trunc('month', p_month)::date; r record; v_coll numeric; v_ach numeric; v_rate numeric; n int := 0; v_detail jsonb; v_role text;
  v_cash numeric := case when coalesce((select value from public.os_settings where key = 'commission.count_cash'), 'true'::jsonb) = 'false'::jsonb then 0
                         else public.os_setting_num('commission.cash_share_pct', 100) / 100 end;
begin
  if auth.uid() is not null and not public.os_is_top_exec() and coalesce(public.os_my_role_code(), '') not in ('hr_manager', 'accountant') then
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

insert into supabase_migrations.schema_migrations (version, name) values ('20270117100000', 'partner_extras');

-- ═════ 20270118100000_connections_more.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270118100000') then raise exception 'Step already run: 20270118100000_connections_more.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Connections asked for in the question round (22 Dec 2026), all idle until their keys are saved on the server:
-- Shiprocket Cargo (part-truck freight) beside Shiprocket and Porter; Meta ad spend into campaign returns; Google reviews
-- in and replies out; customer emails (offers and monthly news) through the email service; Google Calendar invites on
-- each person's own calendar, connected from their My page. Additive only.

-- 1. Shiprocket Cargo ----------------------------------------------------------------------------------------------
alter table public.shipments drop constraint if exists shipments_mode_check;
alter table public.shipments add constraint shipments_mode_check
  check (mode in ('porter', 'shiprocket', 'shiprocket_cargo', 'transporter', 'own_pickup', 'customer_pickup'));
insert into public.integration_status (key) values ('shiprocket_cargo'), ('meta_ads'), ('google_reviews'), ('customer_email') on conflict do nothing;
insert into public.os_settings (key, value, description) values
  ('cargo.pickup_warehouse', '"Chakan Factory"', 'Pickup warehouse name exactly as saved in Shiprocket Cargo'),
  ('email.customer_daily_limit', '90', 'Customer emails sent per day at most (the free email plan allows 100 a day)'),
  ('nurture.template', '{"subject": "New from {brand}", "body": "Hello {name},\n\nHere is what is new at {brand} this month: new designs, finishes and offers for your home and garden.\n\nReply to this email or call us to see them in person.\n\nTeam {brand}"}',
   'The monthly email to customers who said yes to news. {name} and {brand} are filled in.')
on conflict (key) do nothing;

create or replace function public.os_shipment_book(p_order uuid, p_mode text, p_carrier text, p_ref text, p_vehicle text,
  p_driver text, p_driver_phone text, p_freight numeric, p_insured boolean)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  v_gate jsonb;
  v_id uuid;
begin
  if not public.os_dispatch_staff() then raise exception 'Only dispatch can book vehicles' using errcode = '42501'; end if;
  select * into o from public.orders where id = p_order for update;
  if o.id is null then raise exception 'Order not found'; end if;
  v_gate := public.os_dispatch_gate(o.id);
  if not (v_gate->>'ok')::boolean then
    raise exception 'Cannot leave yet: %', (select string_agg(x, ', ') from jsonb_array_elements_text(v_gate->'reasons') x);
  end if;
  if not exists (select 1 from public.order_boxes where order_id = o.id and shipment_id is null and status = 'packed') then
    raise exception 'Every box is already on a shipment';
  end if;
  if p_mode not in ('porter', 'shiprocket', 'shiprocket_cargo', 'transporter', 'own_pickup', 'customer_pickup') then raise exception 'Pick how it goes'; end if;
  if p_mode = 'transporter' and nullif(trim(p_carrier), '') is null then raise exception 'Name the transporter'; end if;
  insert into public.shipments (order_id, mode, carrier, ref, vehicle, driver_name, driver_phone, freight, insured, booked_by)
  values (o.id, p_mode, nullif(trim(p_carrier), ''), nullif(trim(p_ref), ''), nullif(upper(trim(p_vehicle)), ''),
          nullif(trim(p_driver), ''), nullif(trim(p_driver_phone), ''), p_freight, coalesce(p_insured, false), auth.uid())
  returning id into v_id;
  update public.order_boxes set shipment_id = v_id where order_id = o.id and shipment_id is null and status = 'packed';
  perform public.os_order_event(o.id, 'shipment', 'Vehicle booked: ' || replace(p_mode, '_', ' ')
    || coalesce(' · ' || nullif(trim(p_carrier), ''), '') || coalesce(' · ' || nullif(upper(trim(p_vehicle)), ''), ''));
  return v_id;
end;
$$;

create or replace view public.ship_track_queue as
select s.id, s.mode, s.awb, s.provider_order_id, s.tracking_status, s.last_tracked_at
from public.shipments s
where s.mode in ('shiprocket', 'shiprocket_cargo', 'porter') and s.status in ('booked', 'loaded') and (s.awb is not null or s.provider_order_id is not null)
  and s.booked_at > now() - interval '60 days';

-- 2. Meta ad spend --------------------------------------------------------------------------------------------------
alter table public.marketing_campaigns add column if not exists meta_campaign_id text;
create unique index if not exists marketing_campaigns_meta on public.marketing_campaigns (meta_campaign_id) where meta_campaign_id is not null;
create unique index if not exists marketing_spend_meta_day on public.marketing_spend (campaign_id, spent_on) where source = 'meta';

-- Service: daily spend per Meta campaign, rows [{campaign_id, campaign_name, date, spend}]. A Meta campaign is matched by its
-- id once linked, else by our campaign code appearing in its name (the first match links it). Unmatched names come back.
create or replace function public.os_meta_spend_import(p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare x jsonb; v_c uuid; n int := 0; v_miss text[] := '{}';
begin
  for x in select * from jsonb_array_elements(coalesce(p_rows, '[]')) loop
    select id into v_c from public.marketing_campaigns where meta_campaign_id = x->>'campaign_id';
    if v_c is null then
      select id into v_c from public.marketing_campaigns
      where meta_campaign_id is null and code is not null and length(code) >= 3 and lower(x->>'campaign_name') like '%' || lower(code) || '%'
      order by length(code) desc limit 1;
      if v_c is not null then update public.marketing_campaigns set meta_campaign_id = x->>'campaign_id' where id = v_c; end if;
    end if;
    if v_c is null then
      if not (x->>'campaign_name' = any (v_miss)) then v_miss := v_miss || (x->>'campaign_name'); end if;
      continue;
    end if;
    if coalesce((x->>'spend')::numeric, 0) <= 0 then
      delete from public.marketing_spend where campaign_id = v_c and spent_on = (x->>'date')::date and source = 'meta';
      continue;
    end if;
    insert into public.marketing_spend (campaign_id, spent_on, amount, kind, source, note)
    values (v_c, (x->>'date')::date, round((x->>'spend')::numeric, 2), 'ads', 'meta', 'From Meta: ' || left(x->>'campaign_name', 80))
    on conflict (campaign_id, spent_on) where source = 'meta' do update set amount = excluded.amount;
    n := n + 1;
  end loop;
  return jsonb_build_object('saved', n, 'not_matched', to_jsonb(v_miss));
end;
$$;

-- 3. Google reviews in and replies out ------------------------------------------------------------------------------
alter table public.showrooms add column if not exists google_location text;    -- accounts/…/locations/… in Google Business Profile
alter table public.google_reviews add column if not exists reply_posted_at timestamptz;
alter table public.google_reviews add column if not exists reply_error text;

create or replace function public.os_showroom_google_location(p_showroom uuid, p_location text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.os_is_top_exec() or public.os_marketing_staff() or public.os_network_staff()) then raise exception 'Not allowed' using errcode = '42501'; end if;
  if nullif(btrim(p_location), '') is not null and btrim(p_location) !~ '^accounts/[0-9]+/locations/[0-9]+$' then
    raise exception 'Paste it as accounts/<number>/locations/<number>';
  end if;
  update public.showrooms set google_location = nullif(btrim(p_location), '') where id = p_showroom;
end;
$$;

create or replace view public.showroom_google_list as
select s.id, s.name, s.city, s.google_location from public.showrooms s
where s.active and (public.os_is_top_exec() or public.os_marketing_viewer() or public.os_network_viewer());
revoke all on public.showroom_google_list from anon, public;
grant select on public.showroom_google_list to authenticated;

-- Service: reviews read from Google, rows [{external_id, showroom_id, reviewer, rating, body, reviewed_on, reply}].
-- New ones get a reply draft and a customer match; 3 stars or less alert Marketing (as for typed-in reviews).
create or replace function public.os_google_reviews_import(p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare x jsonb; g public.google_reviews; v_r int; v_c uuid; v_brand uuid; n_new int := 0; v_id uuid;
begin
  for x in select * from jsonb_array_elements(coalesce(p_rows, '[]')) loop
    v_r := (x->>'rating')::int;
    if v_r is null or v_r not between 1 and 5 or nullif(x->>'external_id', '') is null then continue; end if;
    select * into g from public.google_reviews where external_id = x->>'external_id';
    if g.id is null then
      select id into v_c from public.contacts where lower(name) = lower(btrim(x->>'reviewer')) and kind = 'customer' and not archived limit 1;
      select (brand_ids)[1] into v_brand from public.showrooms where id = nullif(x->>'showroom_id', '')::uuid;
      insert into public.google_reviews (showroom_id, brand_id, reviewer, rating, body, reviewed_on, contact_id, reply_draft, external_id,
        reply, replied_at, status, reply_posted_at)
      values (nullif(x->>'showroom_id', '')::uuid, v_brand, coalesce(nullif(btrim(x->>'reviewer'), ''), 'Google user'), v_r, nullif(btrim(x->>'body'), ''),
        coalesce(nullif(x->>'reviewed_on', '')::date, current_date), v_c, public.os_review_draft(v_r, x->>'reviewer'), x->>'external_id',
        nullif(btrim(x->>'reply'), ''), case when nullif(btrim(x->>'reply'), '') is not null then now() end,
        case when nullif(btrim(x->>'reply'), '') is not null then 'replied' else 'new' end,
        case when nullif(btrim(x->>'reply'), '') is not null then now() end)
      returning id into v_id;
      n_new := n_new + 1;
      if v_r <= 3 and nullif(btrim(x->>'reply'), '') is null then
        perform public.os_notify('marketing.review_low', v_r || '★ Google review from ' || coalesce(x->>'reviewer', 'a customer'),
          left(coalesce(x->>'body', ''), 140), '/marketing/reviews', null, 'review', v_id);
      end if;
    elsif g.reply is null and nullif(btrim(x->>'reply'), '') is not null then
      update public.google_reviews set reply = btrim(x->>'reply'), replied_at = now(), status = 'replied', reply_posted_at = now() where id = g.id;
    end if;
  end loop;
  return jsonb_build_object('new', n_new);
end;
$$;

-- Service: replies written here that still have to go to Google.
create or replace function public.os_google_reply_queue()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'external_id', g.external_id, 'reply', g.reply)), '[]')
  from public.google_reviews g
  where g.status = 'replied' and g.reply is not null and g.reply_posted_at is null and g.external_id like 'accounts/%';
$$;
create or replace function public.os_google_reply_done(p_id uuid, p_ok boolean, p_error text default null)
returns void language sql security definer set search_path = public as $$
  update public.google_reviews set reply_posted_at = case when p_ok then now() end, reply_error = case when p_ok then null else left(p_error, 300) end
  where id = p_id;
$$;

-- 4. Customer emails (approved broadcasts and the monthly news) ---------------------------------------------------
alter table public.broadcast_recipients add column if not exists attempts int not null default 0;
alter table public.broadcast_recipients add column if not exists last_error text;
alter table public.nurture_sends add column if not exists token_hash text;
alter table public.nurture_sends add column if not exists attempts int not null default 0;
alter table public.nurture_sends add column if not exists last_error text;
alter table public.nurture_sends add column if not exists sent_at timestamptz;

-- Service: the next customer emails, within today's limit. Each gets a fresh stop link (only its hash is kept).
create or replace function public.os_customer_mail_claim(p_limit int default 50)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_left int; r record; v_tok text; out jsonb := '[]'; t jsonb := (select value from public.os_settings where key = 'nurture.template'); v_brand text;
begin
  v_left := least(p_limit, public.os_setting_num('email.customer_daily_limit', 90)::int
    - (select count(*) from public.broadcast_recipients where status = 'sent' and sent_at >= date_trunc('day', now()))::int
    - (select count(*) from public.nurture_sends where status = 'sent' and sent_at >= date_trunc('day', now()))::int);
  if v_left <= 0 then return out; end if;
  for r in select br.id, br.address, b.subject, b.body, coalesce(bd.name, 'Minimal Stroke') as brand, c.name, c.opt_out_at, c.marketing_opt_in
           from public.broadcast_recipients br join public.broadcasts b on b.id = br.broadcast_id join public.contacts c on c.id = br.contact_id
           left join public.brands bd on bd.id = b.brand_id
           where br.status = 'queued' and b.channel = 'email' and b.status = 'queued' and br.attempts < 3
           order by br.id limit v_left loop
    if r.opt_out_at is not null or not r.marketing_opt_in then update public.broadcast_recipients set status = 'skipped' where id = r.id; continue; end if;
    v_tok := encode(gen_random_bytes(16), 'hex');
    update public.broadcast_recipients set token_hash = encode(digest(v_tok, 'sha256'), 'hex') where id = r.id;
    out := out || jsonb_build_object('kind', 'broadcast', 'id', r.id::text, 'to', r.address, 'brand', r.brand,
      'subject', coalesce(r.subject, r.brand), 'text', replace(r.body, '{name}', coalesce(split_part(r.name, ' ', 1), '')), 'stop', v_tok);
    v_left := v_left - 1;
  end loop;
  if v_left <= 0 then return out; end if;
  for r in select s.id, c.email, c.name, c.opt_out_at, c.marketing_opt_in, l.brand_id
           from public.nurture_sends s join public.leads l on l.id = s.lead_id join public.contacts c on c.id = l.contact_id
           where s.status = 'queued' and s.attempts < 3 order by s.id limit v_left loop
    if r.opt_out_at is not null or not r.marketing_opt_in or nullif(btrim(r.email), '') is null then
      update public.nurture_sends set status = 'skipped' where id = r.id; continue;
    end if;
    v_brand := coalesce((select name from public.brands where id = r.brand_id), 'Minimal Stroke');
    v_tok := encode(gen_random_bytes(16), 'hex');
    update public.nurture_sends set token_hash = encode(digest(v_tok, 'sha256'), 'hex') where id = r.id;
    out := out || jsonb_build_object('kind', 'nurture', 'id', r.id::text, 'to', btrim(r.email), 'brand', v_brand,
      'subject', replace(t->>'subject', '{brand}', v_brand),
      'text', replace(replace(t->>'body', '{brand}', v_brand), '{name}', coalesce(split_part(r.name, ' ', 1), '')), 'stop', v_tok);
  end loop;
  return out;
end;
$$;

create or replace function public.os_customer_mail_done(p_kind text, p_id bigint, p_ok boolean, p_error text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_kind = 'broadcast' then
    update public.broadcast_recipients set status = case when p_ok then 'sent' when attempts >= 2 then 'failed' else status end,
      sent_at = case when p_ok then now() end, attempts = attempts + case when p_ok then 0 else 1 end, last_error = case when p_ok then null else left(p_error, 300) end
    where id = p_id;
  else
    update public.nurture_sends set status = case when p_ok then 'sent' when attempts >= 2 then 'skipped' else status end,
      sent_at = case when p_ok then now() end, attempts = attempts + case when p_ok then 0 else 1 end, last_error = case when p_ok then null else left(p_error, 300) end
    where id = p_id;
  end if;
end;
$$;

-- The stop link now also works from the monthly news email.
create or replace function public.os_marketing_stop(p_token text)
returns boolean language plpgsql security definer set search_path = public, extensions as $$
declare v_c uuid; v_h text;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{32}$' then return false; end if;
  v_h := encode(digest(p_token, 'sha256'), 'hex');
  select contact_id into v_c from public.broadcast_recipients where token_hash = v_h;
  if v_c is null then
    select l.contact_id into v_c from public.nurture_sends s join public.leads l on l.id = s.lead_id where s.token_hash = v_h;
  end if;
  if v_c is null then return false; end if;
  update public.contacts set marketing_opt_in = false, opt_out_at = now() where id = v_c;
  return true;
end;
$$;

-- 5. Google Calendar on each person's own account -------------------------------------------------------------------
-- The sign-in is kept encrypted by the server (the key is a server setting, never in the database).
create table if not exists public.user_google_accounts (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  email text not null,
  token_enc text not null,
  connected_at timestamptz not null default now(),
  last_error text, last_error_at timestamptz
);
alter table public.user_google_accounts enable row level security;
revoke all on public.user_google_accounts from anon, authenticated;
alter table public.calendar_events add column if not exists held_by uuid;    -- whose calendar the event is on (null: the company calendar)

create or replace view public.my_google_account as
select email, connected_at, last_error from public.user_google_accounts where user_id = auth.uid();
revoke all on public.my_google_account from anon, public;
grant select on public.my_google_account to authenticated;

create or replace function public.os_google_account_drop()
returns void language sql security definer set search_path = public as $$
  delete from public.user_google_accounts where user_id = auth.uid();
$$;

-- Service: the events to sync now carry the person whose calendar should hold them, and where each one is now.
create or replace function public.os_calendar_owners(p_ids uuid[])
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_object_agg(e.id, jsonb_build_object(
    'owner', case e.entity_type when 'interview' then (select coalesce(i.interviewer_id, i.created_by) from public.interviews i where i.id = e.entity_id)
                                else (select v.person_id from public.visit_bookings v where v.id = e.entity_id) end,
    'held_by', e.held_by)), '{}')
  from public.calendar_events e where e.id = any (p_ids);
$$;
create or replace function public.os_calendar_held(p_id uuid, p_user uuid)
returns void language sql security definer set search_path = public as $$
  update public.calendar_events set held_by = p_user where id = p_id;
$$;

-- revoke from everyone but the server
do $$
declare f text;
begin
  foreach f in array array['os_meta_spend_import(jsonb)', 'os_google_reviews_import(jsonb)', 'os_google_reply_queue()',
    'os_google_reply_done(uuid, boolean, text)', 'os_customer_mail_claim(integer)', 'os_customer_mail_done(text, bigint, boolean, text)',
    'os_calendar_owners(uuid[])', 'os_calendar_held(uuid, uuid)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;
revoke all on function public.os_showroom_google_location(uuid, text) from public, anon;
grant execute on function public.os_showroom_google_location(uuid, text) to authenticated;
revoke all on function public.os_google_account_drop() from public, anon;
grant execute on function public.os_google_account_drop() to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270118100000', 'connections_more');

-- ═════ 20270119100000_partner_logins_hidden.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270119100000') then raise exception 'Step already run: 20270119100000_partner_logins_hidden.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Partner logins are a separate type of user (dealer, franchise, architect) kept out of SalaryBox: the SalaryBox screens
-- ask this list and leave these people out of staff, attendance, leave, loans and payroll. Ids only. Additive only.
create or replace function public.os_non_staff_ids()
returns uuid[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(user_id), '{}') from public.user_access where user_type is distinct from 'staff' and user_type is not null;
$$;
revoke all on function public.os_non_staff_ids() from public, anon;
grant execute on function public.os_non_staff_ids() to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270119100000', 'partner_logins_hidden');

-- ═════ 20270120100000_app_menu.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270120100000') then raise exception 'Step already run: 20270120100000_app_menu.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- One menu for the whole app: which areas a person may open (switched-on modules) and the name of their job role,
-- so the sidebar can show every area at once instead of one workspace at a time. Read only. Additive only.
create or replace function public.os_my_menu()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'features', coalesce((select jsonb_agg(f.key order by f.key) from public.os_feature_flags f where public.os_feature_enabled(f.key)), '[]'::jsonb),
    'role_code', (select rt.code from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
                  where ua.user_id = auth.uid() and ua.is_active),
    'role_name', (select rt.name from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
                  where ua.user_id = auth.uid() and ua.is_active),
    'user_type', (select ua.user_type from public.user_access ua where ua.user_id = auth.uid()),
    'super_admin', coalesce(public.is_super_admin(auth.uid()), false)
  );
$$;
revoke all on function public.os_my_menu() from public, anon;
grant execute on function public.os_my_menu() to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270120100000', 'app_menu');

-- ═════ 20270121100000_sales_needs.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270121100000') then raise exception 'Step already run: 20270121100000_sales_needs.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Sales needs (22 Dec 2026): what the sales team asked for after the first look.
--  1. a picture per quote line (photo, render or drawing) for the printed quote and its material-selection pages
--  2. the salesperson's confidence (%) and the expected closing month on every enquiry
--  3. "my incentive": earned so far, the next slab and how much more to collect
--  5. discussion on an enquiry with @tags; tagged people are told and can open it
--  6. collaborators (architects, interior designers, PMCs, builders, purchase managers, developers):
--     a relationship owner, how often to meet them, every meeting logged, and the clients they bring
--  8. WhatsApp sent from the salesperson's own phone, logged on the enquiry
-- 10. ask for help: a salesperson asks the Sales Head, GM or MD about an enquiry, quote or order
-- Additive only. Words on screens for collaborators never say commission or fee.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 0. Settings and alerts
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('collaborator.meet_every_days', '30', 'How often a salesperson meets each collaborator (architect, ID, PMC, builder), in days'),
  ('whatsapp.templates', jsonb_build_array(
     jsonb_build_object('name', 'First hello', 'text', 'Hello {name}, this is {me} from Minimal Stroke. Thank you for your interest. When would be a good time to talk?'),
     jsonb_build_object('name', 'Follow-up', 'text', 'Hello {name}, {me} from Minimal Stroke here. Just checking if you had a chance to look at our proposal. Happy to help with anything.'),
     jsonb_build_object('name', 'Showroom invite', 'text', 'Hello {name}, we would love to show you the pieces in person. Our Baner showroom is open 10 am to 8 pm. Shall I book a time for you?'),
     jsonb_build_object('name', 'Quotation', 'text', 'Hello {name}, please find your quotation {quote} here: {link}. Let me know if you would like any changes.'),
     jsonb_build_object('name', 'Collaborator catch-up', 'text', 'Hello {name}, {me} from Minimal Stroke. We have some new pieces I think your clients would love. Could I drop by this week?')
   ), 'WhatsApp message templates. {name} customer, {me} salesperson, {quote} quote number, {link} link')
on conflict (key) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('sales.mention', 'sales.leads', 'Tagged in a discussion', 'Someone tagged you in a discussion on an enquiry', false, 40),
  ('sales.help_asked', 'sales.leads', 'Help asked', 'A salesperson asked you for help', false, 41),
  ('sales.help_answered', 'sales.leads', 'Help answered', 'Your request for help was answered', false, 42),
  ('sales.collaborator_due', 'sales.leads', 'Collaborator to meet', 'A collaborator is due for a meeting', false, 43)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select e, 'owner', null, '{in_app,push}'
from unnest(array['sales.mention', 'sales.help_asked', 'sales.help_answered', 'sales.collaborator_due']) e
where not exists (select 1 from public.notification_rules where event_key = e);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Quote line pictures
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.quote_lines add column if not exists image_path text;   -- os-files path of a quotes attachment
alter table public.order_lines add column if not exists image_path text;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Confidence and closing month; 6. collaborators
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.leads add column if not exists confidence_pct int check (confidence_pct between 0 and 100);
-- leads.deadline (date) already exists: it now holds the expected closing month (first day of the month)

alter table public.contacts drop constraint if exists contacts_kind_check;
alter table public.contacts add constraint contacts_kind_check check (kind in
  ('customer', 'architect', 'interior_designer', 'pmc', 'builder', 'purchase_manager', 'developer', 'partner', 'vendor', 'other'));
alter table public.contacts add column if not exists salutation text;                 -- Mr., Mrs., Ms., Dr., Ar., ID
alter table public.contacts add column if not exists owner_id uuid references public.profiles(id) on delete set null;
alter table public.contacts add column if not exists meet_every_days int check (meet_every_days between 7 and 365);
alter table public.contacts add column if not exists next_meet_on date;
alter table public.contacts add column if not exists collaborator_id uuid references public.contacts(id) on delete set null;  -- the firm / principal they work with
alter table public.contacts add column if not exists site_supervisor text;

create or replace function public.os_is_collaborator_kind(p_kind text)
returns boolean language sql immutable as $$
  select p_kind in ('architect', 'interior_designer', 'pmc', 'builder', 'purchase_manager', 'developer')
$$;

-- Quotes and orders remember the collaborator too (copied from the enquiry, changeable on the quote)
alter table public.quotes add column if not exists collaborator_id uuid references public.contacts(id) on delete set null;
alter table public.orders add column if not exists collaborator_id uuid references public.contacts(id) on delete set null;

create or replace function public.os_quote_collaborator_default()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.collaborator_id is null and new.lead_id is not null then
    select architect_contact_id into new.collaborator_id from public.leads where id = new.lead_id;
  end if;
  return new;
end;
$$;
drop trigger if exists quotes_collaborator_default on public.quotes;
create trigger quotes_collaborator_default before insert on public.quotes
  for each row execute function public.os_quote_collaborator_default();

create or replace function public.os_order_collaborator_default()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.collaborator_id is null then
    select coalesce(q.collaborator_id, l.architect_contact_id) into new.collaborator_id
    from public.quotes q left join public.leads l on l.id = q.lead_id where q.id = new.quote_id;
  end if;
  return new;
end;
$$;
drop trigger if exists orders_collaborator_default on public.orders;
create trigger orders_collaborator_default before insert on public.orders
  for each row execute function public.os_order_collaborator_default();

update public.quotes q set collaborator_id = l.architect_contact_id
from public.leads l where l.id = q.lead_id and q.collaborator_id is null and l.architect_contact_id is not null;
update public.orders o set collaborator_id = q.collaborator_id
from public.quotes q where q.id = o.quote_id and o.collaborator_id is null and q.collaborator_id is not null;

-- Linking (or changing) the collaborator on an enquiry carries to its quotes and orders that had none or the old one
create or replace function public.os_lead_collab_sync()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.quotes set collaborator_id = new.architect_contact_id
  where lead_id = new.id and (collaborator_id is null or collaborator_id = old.architect_contact_id);
  update public.orders o set collaborator_id = new.architect_contact_id
  from public.quotes q
  where q.id = o.quote_id and q.lead_id = new.id and (o.collaborator_id is null or o.collaborator_id = old.architect_contact_id);
  return new;
end;
$$;
drop trigger if exists leads_collab_sync on public.leads;
create trigger leads_collab_sync after update of architect_contact_id on public.leads
  for each row when (new.architect_contact_id is distinct from old.architect_contact_id)
  execute function public.os_lead_collab_sync();

-- Every meeting, call or message with a collaborator
create table if not exists public.collaborator_touches (
  id uuid primary key default gen_random_uuid(),
  contact_id uuid not null references public.contacts(id) on delete cascade,
  kind text not null check (kind in ('call', 'whatsapp', 'visit', 'meeting', 'showroom', 'event', 'gift', 'note')),
  note text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists collaborator_touches_contact on public.collaborator_touches (contact_id, created_at desc);
alter table public.collaborator_touches enable row level security;
revoke all on public.collaborator_touches from anon, authenticated;

create or replace function public.os_sales_staff()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and coalesce(public.os_has_permission('sales.leads', 'view'), false)
     and coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') = 'staff'
$$;

create or replace function public.os_collaborator_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_kind text := coalesce(nullif(p->>'kind', ''), 'architect'); v_name text := nullif(btrim(p->>'name'), '');
  v_owner uuid; c public.contacts;
begin
  if not public.os_sales_staff() then raise exception 'Only the sales team keeps collaborators' using errcode = '42501'; end if;
  if not public.os_is_collaborator_kind(v_kind) then raise exception 'Choose architect, interior designer, PMC, builder, purchase manager or developer'; end if;
  if v_name is null then raise exception 'Enter the name'; end if;
  v_owner := coalesce(nullif(p->>'owner_id', '')::uuid, auth.uid());
  if v_id is null then
    if nullif(btrim(p->>'phone'), '') is null and nullif(btrim(p->>'email'), '') is null then raise exception 'Enter a mobile number or email'; end if;
    insert into public.contacts (kind, is_company, name, salutation, job_title, phone, email, city, notes, owner_id, meet_every_days,
                                 next_meet_on, collaborator_id, client_type, lead_source)
    values (v_kind, coalesce((p->>'is_company')::boolean, false), v_name, nullif(btrim(p->>'salutation'), ''), nullif(btrim(p->>'job_title'), ''),
            nullif(btrim(p->>'phone'), ''), nullif(btrim(p->>'email'), ''), nullif(btrim(p->>'city'), ''), nullif(btrim(p->>'notes'), ''),
            v_owner, nullif(p->>'meet_every_days', '')::int, current_date + coalesce(nullif(p->>'meet_every_days', '')::int, 7),
            nullif(p->>'collaborator_id', '')::uuid, initcap(replace(v_kind, '_', ' ')), 'sales')
    returning id into v_id;
    return v_id;
  end if;
  select * into c from public.contacts where id = v_id for update;
  if not found then raise exception 'Collaborator not found'; end if;
  if c.owner_id is not null and c.owner_id <> auth.uid() and not public.os_is_top_exec()
     and public.os_my_role_code() <> 'sales_head' and not public.os_is_manager_of(auth.uid(), c.owner_id) then
    raise exception 'Only %''s owner or their manager can change this', c.name using errcode = '42501';
  end if;
  update public.contacts set
    kind = v_kind, name = v_name,
    salutation = case when p ? 'salutation' then nullif(btrim(p->>'salutation'), '') else salutation end,
    job_title = case when p ? 'job_title' then nullif(btrim(p->>'job_title'), '') else job_title end,
    phone = case when p ? 'phone' and coalesce(p->>'phone', '') !~ '•' then nullif(btrim(p->>'phone'), '') else phone end,
    email = case when p ? 'email' and coalesce(p->>'email', '') !~ '•' then nullif(btrim(p->>'email'), '') else email end,
    city = case when p ? 'city' then nullif(btrim(p->>'city'), '') else city end,
    notes = case when p ? 'notes' then nullif(btrim(p->>'notes'), '') else notes end,
    owner_id = v_owner,
    meet_every_days = case when p ? 'meet_every_days' then nullif(p->>'meet_every_days', '')::int else meet_every_days end,
    next_meet_on = case when p ? 'next_meet_on' then nullif(p->>'next_meet_on', '')::date else next_meet_on end,
    collaborator_id = case when p ? 'collaborator_id' then nullif(p->>'collaborator_id', '')::uuid else collaborator_id end,
    updated_at = now()
  where id = v_id;
  return v_id;
end;
$$;

-- A contact (customer) can be turned into a collaborator, or a collaborator's kind changed, without a new record
create or replace function public.os_contact_set_kind(p_contact uuid, p_kind text, p_salutation text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_sales_staff() then raise exception 'Only the sales team can change this' using errcode = '42501'; end if;
  if p_kind not in ('customer', 'architect', 'interior_designer', 'pmc', 'builder', 'purchase_manager', 'developer', 'other') then
    raise exception 'Unknown kind';
  end if;
  update public.contacts set kind = p_kind, salutation = coalesce(nullif(btrim(p_salutation), ''), salutation),
    owner_id = case when public.os_is_collaborator_kind(p_kind) then coalesce(owner_id, auth.uid()) else owner_id end,
    next_meet_on = case when public.os_is_collaborator_kind(p_kind) then coalesce(next_meet_on, current_date + 7) else next_meet_on end,
    updated_at = now()
  where id = p_contact;
end;
$$;

create or replace function public.os_collaborator_touch(p_contact uuid, p_kind text, p_note text, p_next_on date default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; c public.contacts; v_every int;
begin
  if not public.os_sales_staff() then raise exception 'Only the sales team logs collaborator meetings' using errcode = '42501'; end if;
  select * into c from public.contacts where id = p_contact;
  if not found or not public.os_is_collaborator_kind(c.kind) then raise exception 'Collaborator not found'; end if;
  if p_next_on is not null and p_next_on < current_date then raise exception 'The next meeting must be today or later'; end if;
  insert into public.collaborator_touches (contact_id, kind, note, created_by)
  values (p_contact, p_kind, nullif(btrim(p_note), ''), auth.uid()) returning id into v_id;
  v_every := coalesce(c.meet_every_days, (select (value #>> '{}')::int from public.os_settings where key = 'collaborator.meet_every_days'), 30);
  update public.contacts set next_meet_on = coalesce(p_next_on, current_date + v_every),
    owner_id = coalesce(owner_id, auth.uid()), updated_at = now()
  where id = p_contact;
  return v_id;
end;
$$;

-- Collaborators with what they brought. "Brought" = enquiries linked to them, and orders from those
create or replace view public.collaborator_list as
with lk as (
  select l.architect_contact_id as cid, count(*) as enquiries,
         count(*) filter (where public.os_lead_is_open(l.stage_code) and l.deleted_at is null) as open_enquiries,
         max(l.created_at) as last_enquiry_at
  from public.leads l where l.architect_contact_id is not null and l.deleted_at is null group by 1
), od as (
  select o.collaborator_id as cid, count(*) as orders, coalesce(sum(o.amount_total), 0) as order_value,
         coalesce(sum(o.amount_total) filter (where o.created_at >= date_trunc('year', now() - interval '3 months') + interval '3 months'), 0) as order_value_fy,
         max(o.created_at) as last_order_at
  from public.orders o where o.collaborator_id is not null and o.status <> 'cancelled' group by 1
), tc as (
  select contact_id as cid, count(*) as touches, max(created_at) as last_touch_at from public.collaborator_touches group by 1
)
select c.id, c.kind, c.salutation, c.name, c.is_company, c.job_title, c.city, c.notes,
  case when public.os_phone_visible(c.owner_id) or c.owner_id is null then c.phone else public.os_mask_phone(c.phone) end as phone,
  case when public.os_phone_visible(c.owner_id) or c.owner_id is null then c.email else public.os_mask_email(c.email) end as email,
  (public.os_phone_visible(c.owner_id) or c.owner_id is null) as phone_visible,
  c.owner_id, op.full_name as owner_name, c.meet_every_days, c.next_meet_on,
  (c.next_meet_on is not null and c.next_meet_on < current_date) as meet_overdue,
  c.collaborator_id, fc.name as collaborator_name,
  coalesce(lk.enquiries, 0) as enquiries, coalesce(lk.open_enquiries, 0) as open_enquiries, lk.last_enquiry_at,
  coalesce(od.orders, 0) as orders, coalesce(od.order_value, 0) as order_value, coalesce(od.order_value_fy, 0) as order_value_fy, od.last_order_at,
  coalesce(tc.touches, 0) as touches, tc.last_touch_at, c.legacy_odoo_id, c.created_at
from public.contacts c
left join lk on lk.cid = c.id
left join od on od.cid = c.id
left join tc on tc.cid = c.id
left join public.profiles op on op.id = c.owner_id
left join public.contacts fc on fc.id = c.collaborator_id
where public.os_is_collaborator_kind(c.kind) and c.scope = 'main' and not c.archived and public.os_sales_staff();

create or replace view public.collaborator_touch_list as
select t.id, t.contact_id, t.kind, t.note, t.created_by, p.full_name as by_name, t.created_at
from public.collaborator_touches t left join public.profiles p on p.id = t.created_by
where public.os_sales_staff();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Discussion with @tags
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.lead_comments (
  id uuid primary key default gen_random_uuid(),
  lead_id uuid not null references public.leads(id) on delete cascade,
  body text not null,
  mentions uuid[] not null default '{}',
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists lead_comments_lead on public.lead_comments (lead_id, created_at);
create index if not exists lead_comments_mentions on public.lead_comments using gin (mentions);
alter table public.lead_comments enable row level security;
revoke all on public.lead_comments from anon, authenticated;

create or replace function public.os_lead_tagged(p_lead uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.lead_comments where lead_id = p_lead and auth.uid() = any (mentions))
$$;

create or replace function public.os_lead_comment(p_lead uuid, p_body text, p_mentions uuid[] default '{}')
returns uuid language plpgsql security definer set search_path = public as $$
declare l public.leads; v_id uuid; u uuid; v_me text;
begin
  select * into l from public.leads where id = p_lead;
  if not found or l.deleted_at is not null then raise exception 'Enquiry not found'; end if;
  if not (public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id) or public.os_lead_tagged(p_lead)) then
    raise exception 'You cannot see this enquiry' using errcode = '42501';
  end if;
  if nullif(btrim(p_body), '') is null then raise exception 'Write something first'; end if;
  insert into public.lead_comments (lead_id, body, mentions, created_by)
  values (p_lead, btrim(p_body), coalesce((select array_agg(distinct m) from unnest(p_mentions) m where m <> auth.uid()), '{}'), auth.uid())
  returning id into v_id;
  select full_name into v_me from public.profiles where id = auth.uid();
  for u in select distinct m from unnest(p_mentions) m where m <> auth.uid() loop
    perform public.os_notify('sales.mention', coalesce(v_me, 'Someone') || ' tagged you: ' || l.title, left(btrim(p_body), 140),
                             '/sales/leads/' || p_lead || '#discussion', u, 'lead', p_lead);
  end loop;
  -- the owner hears about comments on their enquiry from others
  if l.owner_id is not null and l.owner_id <> auth.uid() and not (l.owner_id = any (p_mentions)) then
    perform public.os_notify('sales.mention', coalesce(v_me, 'Someone') || ' wrote on ' || l.title, left(btrim(p_body), 140),
                             '/sales/leads/' || p_lead || '#discussion', l.owner_id, 'lead', p_lead);
  end if;
  return v_id;
end;
$$;

create or replace view public.lead_comment_list as
select k.id, k.lead_id, k.body, k.mentions, k.created_by, p.full_name as by_name, k.created_at,
  l.title as lead_title, (auth.uid() = any (k.mentions)) as mentions_me
from public.lead_comments k
join public.leads l on l.id = k.lead_id
left join public.profiles p on p.id = k.created_by
where public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id) or auth.uid() = any (k.mentions)
   or exists (select 1 from public.lead_comments k2 where k2.lead_id = k.lead_id and auth.uid() = any (k2.mentions));

-- People who can be tagged: active staff with sales access
create or replace view public.sales_people_tag_list as
select p.id, p.full_name, rt.name as role_name, rt.code as role_code
from public.profiles p
join public.user_access ua on ua.user_id = p.id and ua.is_active and ua.user_type = 'staff'
left join public.role_templates rt on rt.id = ua.role_template_id
where public.os_sales_staff() and coalesce(p.is_active, true)
  and rt.code in ('sales_head', 'bdm', 'field_sales', 'store_manager', 'asst_store_manager', 'gm', 'md', 'om',
                  'cost_accountant', 'design_lead', 'product_designer', 'jr_designer', 'production_engineer', 'accountant', 'mis_exec');

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 10. Ask for help
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.help_requests (
  id uuid primary key default gen_random_uuid(),
  lead_id uuid references public.leads(id) on delete cascade,
  quote_id uuid references public.quotes(id) on delete cascade,
  order_id uuid references public.orders(id) on delete cascade,
  topic text not null default 'other' check (topic in ('price', 'discount', 'design', 'delivery', 'customer', 'other')),
  message text not null,
  asked_by uuid not null references public.profiles(id) on delete cascade,
  asked_to uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'open' check (status in ('open', 'answered', 'closed')),
  answer text,
  answered_by uuid references public.profiles(id) on delete set null,
  answered_at timestamptz,
  closed_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists help_requests_to on public.help_requests (asked_to, status);
create index if not exists help_requests_by on public.help_requests (asked_by, status);
alter table public.help_requests enable row level security;
revoke all on public.help_requests from anon, authenticated;

create or replace view public.help_people_list as
select p.id, p.full_name, rt.code as role_code, rt.name as role_name
from public.profiles p
join public.user_access ua on ua.user_id = p.id and ua.is_active and ua.user_type = 'staff'
join public.role_templates rt on rt.id = ua.role_template_id
where rt.code in ('sales_head', 'gm', 'md') and coalesce(p.is_active, true) and p.id <> auth.uid() and public.os_sales_staff();

create or replace function public.os_help_ask(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_to uuid := nullif(p->>'asked_to', '')::uuid; v_lead uuid := nullif(p->>'lead_id', '')::uuid;
  v_quote uuid := nullif(p->>'quote_id', '')::uuid; v_order uuid := nullif(p->>'order_id', '')::uuid; v_title text; v_link text; v_me text;
begin
  if not public.os_sales_staff() then raise exception 'Only the sales team can ask here' using errcode = '42501'; end if;
  if nullif(btrim(p->>'message'), '') is null then raise exception 'Write what you need help with'; end if;
  if v_to is null or not exists (select 1 from public.help_people_list where id = v_to) then
    raise exception 'Choose the Sales Head, GM or MD';
  end if;
  if v_quote is not null and v_lead is null then select lead_id into v_lead from public.quotes where id = v_quote; end if;
  if v_order is not null and v_quote is null then select quote_id into v_quote from public.orders where id = v_order; end if;
  insert into public.help_requests (lead_id, quote_id, order_id, topic, message, asked_by, asked_to)
  values (v_lead, v_quote, v_order, coalesce(nullif(p->>'topic', ''), 'other'), btrim(p->>'message'), auth.uid(), v_to)
  returning id into v_id;
  v_title := coalesce((select number from public.orders where id = v_order), (select coalesce(number, legacy_number) from public.quotes where id = v_quote),
                      (select title from public.leads where id = v_lead), 'a question');
  v_link := case when v_order is not null then '/orders/' || v_order when v_quote is not null then '/sales/quotes/' || v_quote
                 when v_lead is not null then '/sales/leads/' || v_lead else '/sales/help' end;
  select full_name into v_me from public.profiles where id = auth.uid();
  perform public.os_notify('sales.help_asked', coalesce(v_me, 'A salesperson') || ' needs help: ' || v_title, left(btrim(p->>'message'), 140),
                           '/sales/help', v_to, 'help', v_id);
  if v_lead is not null then
    insert into public.lead_activities (lead_id, kind, body, created_by)
    select v_lead, 'note', 'Asked ' || (select full_name from public.profiles where id = v_to) || ' for help: ' || btrim(p->>'message'), auth.uid()
    where exists (select 1 from public.leads where id = v_lead);
  end if;
  return v_id;
end;
$$;

create or replace function public.os_help_answer(p_id uuid, p_answer text, p_close boolean default false)
returns void language plpgsql security definer set search_path = public as $$
declare h public.help_requests; v_me text;
begin
  select * into h from public.help_requests where id = p_id for update;
  if not found then raise exception 'Request not found'; end if;
  if h.asked_to <> auth.uid() and not public.os_is_top_exec() then raise exception 'Only the person asked can answer' using errcode = '42501'; end if;
  if nullif(btrim(p_answer), '') is null then raise exception 'Write your answer'; end if;
  update public.help_requests set answer = btrim(p_answer), answered_by = auth.uid(), answered_at = now(),
    status = case when p_close then 'closed' else 'answered' end, closed_at = case when p_close then now() end
  where id = p_id;
  select full_name into v_me from public.profiles where id = auth.uid();
  perform public.os_notify('sales.help_answered', coalesce(v_me, 'Your manager') || ' answered', left(btrim(p_answer), 140),
                           '/sales/help', h.asked_by, 'help', p_id);
  if h.lead_id is not null then
    insert into public.lead_activities (lead_id, kind, body, created_by) values (h.lead_id, 'note', coalesce(v_me, 'Manager') || ' answered: ' || btrim(p_answer), auth.uid());
  end if;
end;
$$;

create or replace function public.os_help_close(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.help_requests set status = 'closed', closed_at = now()
  where id = p_id and (asked_by = auth.uid() or asked_to = auth.uid() or public.os_is_top_exec()) and status <> 'closed';
  if not found then raise exception 'Request not found or already closed'; end if;
end;
$$;

create or replace view public.help_request_list as
select h.id, h.lead_id, h.quote_id, h.order_id, h.topic, h.message, h.status, h.answer, h.answered_at, h.closed_at, h.created_at,
  h.asked_by, pb.full_name as asked_by_name, h.asked_to, pt.full_name as asked_to_name, pa.full_name as answered_by_name,
  l.title as lead_title, coalesce(q.number, q.legacy_number) as quote_number, o.number as order_number,
  (h.asked_to = auth.uid()) as for_me, (h.asked_by = auth.uid()) as mine
from public.help_requests h
join public.profiles pb on pb.id = h.asked_by
join public.profiles pt on pt.id = h.asked_to
left join public.profiles pa on pa.id = h.answered_by
left join public.leads l on l.id = h.lead_id
left join public.quotes q on q.id = h.quote_id
left join public.orders o on o.id = h.order_id
where h.asked_by = auth.uid() or h.asked_to = auth.uid() or public.os_is_top_exec()
   or (public.os_my_role_code() = 'sales_head' and public.os_is_manager_of(auth.uid(), h.asked_by));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Forecast on an enquiry; 8. WhatsApp sent from the salesperson's phone
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_lead_forecast(p_lead uuid, p_confidence int, p_close_month date)
returns void language plpgsql security definer set search_path = public as $$
declare l public.leads;
begin
  select * into l from public.leads where id = p_lead for update;
  if not found or l.deleted_at is not null then raise exception 'Enquiry not found'; end if;
  if not public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id) then
    raise exception 'You do not have permission to change this enquiry' using errcode = '42501';
  end if;
  if p_confidence is not null and (p_confidence < 0 or p_confidence > 100) then raise exception 'Confidence is between 0 and 100%%'; end if;
  if p_close_month is not null and p_close_month < date_trunc('month', now())::date then raise exception 'The closing month cannot be in the past'; end if;
  update public.leads set confidence_pct = p_confidence,
    deadline = case when p_close_month is null then null else date_trunc('month', p_close_month)::date end
  where id = p_lead;
  if p_confidence is distinct from l.confidence_pct or date_trunc('month', p_close_month) is distinct from date_trunc('month', l.deadline) then
    insert into public.lead_activities (lead_id, kind, body, created_by)
    values (p_lead, 'note', 'Forecast: ' || coalesce(p_confidence || '% sure', 'no confidence set') ||
            coalesce(', closing in ' || to_char(p_close_month, 'Mon YYYY'), ''), auth.uid());
  end if;
end;
$$;

create or replace function public.os_lead_whatsapp_sent(p_lead uuid, p_text text)
returns void language plpgsql security definer set search_path = public as $$
declare l public.leads;
begin
  select * into l from public.leads where id = p_lead;
  if not found then raise exception 'Enquiry not found'; end if;
  if not public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id) then
    raise exception 'You do not have permission to update this enquiry' using errcode = '42501';
  end if;
  insert into public.lead_activities (lead_id, kind, body, created_by) values (p_lead, 'whatsapp', 'Sent on WhatsApp: ' || left(btrim(p_text), 600), auth.uid());
  update public.leads set last_activity_at = now(), first_response_at = coalesce(first_response_at, now()),
    stage_code = case when stage_code = 'new' then 'qualified' else stage_code end
  where id = p_lead;
end;
$$;

-- Enquiry list: confidence, weighted value, collaborator kind, discussion count, open help; tagged people can see it
create or replace view public.sales_lead_list as
select
  l.id, l.title, l.stage_code, l.segment_code, l.source_code, l.temperature, l.kind, l.product_interest,
  l.brand_id, b.code as brand_code, l.owner_id, coalesce(op.full_name, l.legacy_owner_name) as owner_name,
  l.contact_id, c.name as contact_name, c.is_company as contact_is_company,
  case when public.os_phone_visible(l.owner_id) then c.phone else public.os_mask_phone(c.phone) end as contact_phone,
  case when public.os_phone_visible(l.owner_id) then c.email else public.os_mask_email(c.email) end as contact_email,
  public.os_phone_visible(l.owner_id) as phone_visible,
  coalesce(l.city, c.city) as city, l.expected_value, l.probability, l.lost_reason_code, l.lost_note,
  l.next_followup_at, l.first_response_at, l.last_activity_at, l.deadline, l.closed_at,
  l.archived, l.scope, l.deleted_at, l.legacy_odoo_id, l.created_at, l.updated_at,
  l.architect_contact_id, ac.name as architect_name, l.stage as legacy_stage,
  l.confidence_pct, round(coalesce(l.expected_value, 0) * coalesce(l.confidence_pct, l.probability, 0) / 100, 0) as weighted_value,
  ac.kind as architect_kind, c.salutation as contact_salutation, c.kind as contact_kind,
  (select count(*) from public.lead_comments k where k.lead_id = l.id) as comment_count,
  (select count(*) from public.help_requests h where h.lead_id = l.id and h.status = 'open') as open_help
from public.leads l
left join public.contacts c on c.id = l.contact_id
left join public.contacts ac on ac.id = l.architect_contact_id
left join public.profiles op on op.id = l.owner_id
left join public.brands b on b.id = l.brand_id
where (public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id) or public.os_lead_tagged(l.id))
  and (l.deleted_at is null or public.os_permission_scope('sales.leads', 'edit') = 'all');

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. My incentive this month
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_my_incentive(p_month date default null, p_user uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m date := date_trunc('month', coalesce(p_month, current_date))::date; u uuid := coalesce(p_user, auth.uid());
  v_target numeric; v_coll numeric; v_pending numeric; v_ach numeric; v_rate numeric; v_role text; v_next record; v_slabs jsonb;
  v_cash boolean; v_pipe numeric; v_pipe_n int; v_stmt record; v_days_left int;
begin
  if u <> auth.uid() and not public.os_is_top_exec() and public.os_my_role_code() not in ('hr_manager', 'accountant')
     and not (public.os_my_role_code() = 'sales_head' and public.os_is_manager_of(auth.uid(), u)) then
    raise exception 'You can see only your own incentive' using errcode = '42501';
  end if;
  v_role := public.os_my_role_code(u);
  v_cash := coalesce((select value from public.os_settings where key = 'commission.count_cash'), 'true'::jsonb) <> 'false'::jsonb;
  select coalesce(sum(amount), 0) into v_target from public.sales_targets where month = m and user_id = u;
  select coalesce(sum(pm.amount) filter (where pm.status = 'verified'), 0), coalesce(sum(pm.amount) filter (where pm.status = 'pending'), 0)
    into v_coll, v_pending
  from public.order_payments pm join public.orders o on o.id = pm.order_id
  where o.salesperson_id = u and pm.received_on >= m and pm.received_on < m + interval '1 month' and (v_cash or pm.mode <> 'cash');
  v_ach := case when v_target > 0 then round(v_coll / v_target * 100, 1) else null end;
  select rate_pct into v_rate from public.commission_slabs s
  where s.active and (s.role_code is null or s.role_code = v_role) and coalesce(v_ach, 0) >= s.from_pct and (s.to_pct is null or coalesce(v_ach, 0) < s.to_pct)
  order by (s.role_code is not null) desc, s.from_pct desc limit 1;
  select s.from_pct, s.rate_pct into v_next from public.commission_slabs s
  where s.active and (s.role_code is null or s.role_code = v_role) and s.from_pct > coalesce(v_ach, 0)
  order by s.from_pct limit 1;
  select coalesce(jsonb_agg(jsonb_build_object('from_pct', s.from_pct, 'to_pct', s.to_pct, 'rate_pct', s.rate_pct) order by s.from_pct), '[]')
    into v_slabs
  from public.commission_slabs s where s.active and (s.role_code is null or s.role_code = v_role);
  select coalesce(sum(round(coalesce(l.expected_value, 0) * coalesce(l.confidence_pct, l.probability, 0) / 100)), 0), count(*)
    into v_pipe, v_pipe_n
  from public.leads l where l.owner_id = u and l.deleted_at is null and public.os_lead_is_open(l.stage_code)
    and l.deadline >= m and l.deadline < m + interval '1 month';
  select status, amount into v_stmt from public.commission_statements where user_id = u and month = m;
  v_days_left := greatest((m + interval '1 month')::date - current_date, 0);
  return jsonb_build_object(
    'month', m, 'target', v_target, 'collected', v_coll, 'pending', v_pending, 'achievement_pct', v_ach,
    'rate_pct', coalesce(v_rate, 0), 'earned', round(v_coll * coalesce(v_rate, 0) / 100),
    'next_from_pct', v_next.from_pct, 'next_rate_pct', v_next.rate_pct,
    'to_next', case when v_next.from_pct is not null and v_target > 0 then greatest(round(v_target * v_next.from_pct / 100 - v_coll), 0) end,
    'earned_at_next', case when v_next.from_pct is not null and v_target > 0 then round(v_target * v_next.from_pct / 100 * v_next.rate_pct / 100) end,
    'slabs', v_slabs, 'pipeline_this_month', v_pipe, 'pipeline_count', v_pipe_n, 'days_left', v_days_left,
    'statement_status', v_stmt.status, 'statement_amount', v_stmt.amount);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Collaborators due: reminder once a day to the owner (from the daily alert run)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_collaborator_sweep()
returns int language plpgsql security definer set search_path = public as $$
declare r record; n int := 0;
begin
  for r in select owner_id, count(*) as due, min(name) as first_name from public.contacts
           where public.os_is_collaborator_kind(kind) and owner_id is not null and next_meet_on = current_date and scope = 'main' and not archived
           group by owner_id loop
    perform public.os_notify('sales.collaborator_due', r.due || ' collaborator' || case when r.due = 1 then '' else 's' end || ' to meet today',
                             case when r.due = 1 then r.first_name else r.first_name || ' and others' end, '/sales/collaborators', r.owner_id, 'contact', null);
    n := n + 1;
  end loop;
  return n;
end;
$$;

grant execute on function public.os_collaborator_save(jsonb), public.os_contact_set_kind(uuid, text, text),
  public.os_collaborator_touch(uuid, text, text, date), public.os_lead_comment(uuid, text, uuid[]),
  public.os_help_ask(jsonb), public.os_help_answer(uuid, text, boolean), public.os_help_close(uuid),
  public.os_lead_forecast(uuid, int, date), public.os_lead_whatsapp_sent(uuid, text), public.os_my_incentive(date, uuid)
  to authenticated;
revoke execute on function public.os_collaborator_sweep() from public, anon, authenticated;
grant select on public.collaborator_list, public.collaborator_touch_list, public.lead_comment_list, public.sales_people_tag_list,
  public.help_people_list, public.help_request_list, public.sales_lead_list to authenticated;

-- Quote lines keep their picture when the quote is saved or a revision / primary quote is made
CREATE OR REPLACE FUNCTION public.os_quote_save(p_quote uuid, p jsonb)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me uuid := auth.uid();
  q public.quotes;
  ln jsonb;
  st jsonb;
  ch record;
  v_line uuid;
  v_set uuid;
  v_sort int := 0;
  v_ssort int;
  pr public.products;
  v_mrp numeric;
  v_qty numeric;
  v_disc numeric;
  v_kind text;
  v_max numeric := 0;
  v_status text;
  v_sheet uuid;
  v_req uuid;
begin
  select * into q from public.quotes where id = p_quote for update;
  if not found then raise exception 'Quote not found'; end if;
  if not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
    raise exception 'You do not have permission to change this quote' using errcode = '42501';
  end if;
  if q.state <> 'draft' then raise exception 'Only a draft can be changed. Make a revision instead.'; end if;
  if q.approval_status = 'pending' then raise exception 'Waiting for discount approval. Withdraw the request to edit.'; end if;

  update public.quotes set
    show_gst = coalesce((p->>'show_gst')::boolean, show_gst),
    show_total = coalesce((p->>'show_total')::boolean, show_total),
    show_unit_discounted = coalesce((p->>'show_unit_discounted')::boolean, show_unit_discounted),
    show_discount_total = coalesce((p->>'show_discount_total')::boolean, show_discount_total),
    cover_page = coalesce((p->>'cover_page')::boolean, cover_page),
    notes = case when p ? 'notes' then nullif(btrim(p->>'notes'), '') else notes end,
    site_city = case when p ? 'site_city' then nullif(btrim(p->>'site_city'), '') else site_city end,
    advance_pct = case when p ? 'advance_pct' then least(greatest(coalesce(nullif(p->>'advance_pct', '')::numeric, advance_pct), 0), 100) else advance_pct end,
    valid_until = case when p ? 'valid_until' and nullif(p->>'valid_until', '') is not null
                       then least((p->>'valid_until')::date, coalesce(quote_date, current_date) + 90) else valid_until end
  where id = p_quote;

  if p ? 'lines' then
    delete from public.quote_lines where quote_id = p_quote;
    for ln in select * from jsonb_array_elements(coalesce(p->'lines', '[]'::jsonb)) loop
      v_sort := v_sort + 10;
      v_kind := coalesce(nullif(ln->>'line_kind', ''), 'product');
      if v_kind not in ('product', 'section', 'note') then raise exception 'Unknown line type'; end if;
      if v_kind <> 'product' then
        insert into public.quote_lines (quote_id, sort, line_kind, description, qty, unit_mrp, discount_pct, amount, option_group)
        values (p_quote, v_sort, v_kind, nullif(btrim(ln->>'description'), ''), 0, null, 0, null, nullif(btrim(ln->>'option_group'), ''));
        continue;
      end if;
      pr := null;
      if nullif(ln->>'product_id', '') is not null then
        select * into pr from public.products where id = (ln->>'product_id')::uuid;
        if not found then raise exception 'A product on this quote no longer exists'; end if;
      end if;
      -- a costed item keeps its sheet only if that sheet was priced for Sales
      v_sheet := null;
      v_req := null;
      if nullif(ln->>'cost_sheet_id', '') is not null then
        select s.id, r.id into v_sheet, v_req from public.cost_sheets s
        left join public.costing_requests r on r.sheet_id = s.id and r.status in ('costed', 'approved')
        where s.id = (ln->>'cost_sheet_id')::uuid and (s.status = 'approved' or r.id is not null);
      end if;
      v_qty := coalesce(nullif(ln->>'qty', '')::numeric, 1);
      if v_qty <= 0 then raise exception 'Quantity must be more than 0'; end if;
      v_mrp := round(coalesce(nullif(ln->>'unit_mrp', '')::numeric, pr.mrp, 0), 2);
      if v_mrp < 0 then raise exception 'MRP cannot be negative'; end if;
      v_disc := round(coalesce(nullif(ln->>'discount_pct', '')::numeric, 0), 2);
      if v_disc < 0 or v_disc > 100 then raise exception 'Discount must be between 0 and 100%%'; end if;
      if v_mrp > 0 then v_max := greatest(v_max, v_disc); end if;

      insert into public.quote_lines (quote_id, sort, line_kind, product_id, brand_id, description, qty, unit_mrp,
                                      discount_pct, amount, dims, placement, customisation_required,
                                      customisation_note, option_group, mrp_overridden, gst_rate, cost_sheet_id, costing_request_id, image_path)
      values (p_quote, v_sort, 'product', pr.id, coalesce(pr.brand_id, nullif(ln->>'brand_id', '')::uuid),
              coalesce(nullif(btrim(ln->>'description'), ''), pr.name, 'Item'), v_qty, v_mrp, v_disc,
              round(v_qty * v_mrp * (1 - v_disc / 100), 0), coalesce(ln->'dims', '{}'::jsonb),
              nullif(btrim(ln->>'placement'), ''), nullif(btrim(ln->>'customisation_note'), '') is not null or v_sheet is not null,
              nullif(btrim(ln->>'customisation_note'), ''), nullif(btrim(ln->>'option_group'), ''),
              pr.id is not null and pr.mrp is not null and v_mrp <> pr.mrp, coalesce(pr.gst_rate, 18), v_sheet,
              coalesce(v_req, nullif(ln->>'costing_request_id', '')::uuid), nullif(btrim(ln->>'image_path'), ''))
      returning id into v_line;

      v_ssort := 0;
      for st in select * from jsonb_array_elements(coalesce(ln->'sets', '[]'::jsonb)) loop
        v_ssort := v_ssort + 1;
        insert into public.quote_line_material_sets (line_id, qty, sort, note)
        values (v_line, coalesce(nullif(st->>'qty', '')::numeric, v_qty), v_ssort, nullif(btrim(st->>'note'), ''))
        returning id into v_set;
        for ch in select key, value from jsonb_each_text(coalesce(st->'choices', '{}'::jsonb)) loop
          if nullif(ch.value, '') is not null then
            insert into public.quote_material_choices (set_id, slot_key, finish_option_id)
            values (v_set, ch.key, ch.value::uuid);
          end if;
        end loop;
      end loop;
    end loop;
  end if;

  perform public.os_quote_recalc(p_quote);
  select approval_status into v_status from public.quotes where id = p_quote;
  return v_status;
end;
$function$;

CREATE OR REPLACE FUNCTION public.os_quote_derive(p_quote uuid, p_type text DEFAULT NULL::text, p_line_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me uuid := auth.uid();
  q public.quotes;
  v_id uuid;
  ln public.quote_lines;
  v_line uuid;
  st public.quote_line_material_sets;
  v_set uuid;
  v_type text;
  v_code text;
  seg public.sales_segments;
begin
  select * into q from public.quotes where id = p_quote;
  if not found or not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id)
     or not public.os_has_permission('sales.quotes', 'create') then
    raise exception 'Quote not found';
  end if;
  v_type := coalesce(p_type, q.quote_type, 'primary');
  if v_type not in ('selection', 'primary') then raise exception 'Unknown quote type'; end if;
  select code into v_code from public.brands where id = q.brand_id;
  select * into seg from public.sales_segments where code = coalesce(q.segment_code, 'showroom');

  insert into public.quotes (number, lead_id, contact_id, salesperson_id, brand_id, segment_code, quote_type, state,
                             quote_date, valid_until, price_includes_gst, advance_pct, cover_page, show_gst, show_total,
                             show_unit_discounted, show_discount_total, site_city, notes, parent_quote_id, revision,
                             approved_discount_pct, created_by)
  values (public.next_document_number('quote', coalesce(v_code, 'MS')), q.lead_id, q.contact_id, q.salesperson_id,
          q.brand_id, q.segment_code, v_type, 'draft', current_date, current_date + coalesce(seg.quote_validity_days, 15),
          q.price_includes_gst, q.advance_pct, q.cover_page, q.show_gst, case when v_type = 'selection' then false else true end,
          q.show_unit_discounted, q.show_discount_total, q.site_city, q.notes, q.id,
          case when v_type = q.quote_type then q.revision + 1 else 0 end,
          -- an approval carries over only to an unchanged revision of the same type
          case when v_type = q.quote_type and q.approval_status = 'approved' then q.approved_discount_pct end, me)
  returning id into v_id;

  for ln in select * from public.quote_lines where quote_id = p_quote
            and (p_line_ids is null or id = any (p_line_ids) or line_kind <> 'product') order by sort loop
    insert into public.quote_lines (quote_id, sort, line_kind, product_id, brand_id, description, qty, unit_mrp,
                                    discount_pct, amount, dims, placement, customisation_required, customisation_note,
                                    option_group, mrp_overridden, gst_rate, image_path)
    values (v_id, ln.sort, ln.line_kind, ln.product_id, ln.brand_id, ln.description, ln.qty, ln.unit_mrp, ln.discount_pct,
            ln.amount, ln.dims, ln.placement, ln.customisation_required, ln.customisation_note,
            case when v_type = 'primary' then null else ln.option_group end, ln.mrp_overridden, ln.gst_rate, ln.image_path)
    returning id into v_line;
    for st in select * from public.quote_line_material_sets where line_id = ln.id order by sort loop
      insert into public.quote_line_material_sets (line_id, qty, sort, note) values (v_line, st.qty, st.sort, st.note)
      returning id into v_set;
      insert into public.quote_material_choices (set_id, slot_key, finish_option_id)
      select v_set, slot_key, finish_option_id from public.quote_material_choices where set_id = st.id;
    end loop;
  end loop;

  -- Drop section headings left with nothing under them is not needed; totals and approval are recomputed
  perform public.os_quote_recalc(v_id);
  return v_id;
end;
$function$;

insert into supabase_migrations.schema_migrations (version, name) values ('20270121100000', 'sales_needs');

-- ═════ 20270121110000_import_owner_map.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270121110000') then raise exception 'Step already run: 20270121110000_import_owner_map.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Imported Odoo enquiries and quotes carry the salesperson's name only. This matches each Odoo name to a person
-- in the app (their SalaryBox profile), so imported enquiries land in the right person's pipeline.
-- Super Admin only; additive; re-runnable (only fills owners that are still empty unless p_overwrite).

create or replace view public.import_owner_names as
select n.name, n.leads, n.open_leads, n.quotes,
  (select p.id from public.profiles p where lower(btrim(p.full_name)) = lower(btrim(n.name)) limit 1) as suggested_id
from (
  select coalesce(l.legacy_owner_name, q.name) as name, coalesce(l.leads, 0) as leads, coalesce(l.open_leads, 0) as open_leads, coalesce(q.quotes, 0) as quotes
  from (select legacy_owner_name, count(*) as leads, count(*) filter (where public.os_lead_is_open(stage_code)) as open_leads
        from public.leads where legacy_owner_name is not null and owner_id is null group by 1) l
  full join (select legacy_salesperson_name as name, count(*) as quotes from public.quotes
             where legacy_salesperson_name is not null and salesperson_id is null group by 1) q on q.name = l.legacy_owner_name
) n
where public.is_super_admin(auth.uid());

create or replace function public.os_import_map_owners(p_map jsonb, p_overwrite boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; nl int := 0; nq int := 0; c int;
begin
  if not public.is_super_admin(auth.uid()) then raise exception 'Only the Super Admin can do this' using errcode = '42501'; end if;
  for r in select key as name, nullif(value #>> '{}', '')::uuid as pid from jsonb_each(p_map) loop
    continue when r.pid is null;
    if not exists (select 1 from public.profiles where id = r.pid) then raise exception 'Unknown person for %', r.name; end if;
    update public.leads set owner_id = r.pid
    where legacy_owner_name = r.name and (owner_id is null or p_overwrite);
    get diagnostics c = row_count; nl := nl + c;
    update public.quotes set salesperson_id = r.pid
    where legacy_salesperson_name = r.name and (salesperson_id is null or p_overwrite);
    get diagnostics c = row_count; nq := nq + c;
  end loop;
  return jsonb_build_object('leads', nl, 'quotes', nq);
end;
$$;
grant select on public.import_owner_names to authenticated;
grant execute on function public.os_import_map_owners(jsonb, boolean) to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270121110000', 'import_owner_map');

-- ═════ 20270121120000_incentive_words.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270121120000') then raise exception 'Step already run: 20270121120000_incentive_words.sql is on live. Stop and tell Claude.'; end if; end $guard$;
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

insert into supabase_migrations.schema_migrations (version, name) values ('20270121120000', 'incentive_words');

-- ═════ 20270121130000_partner_incentive_words.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270121130000') then raise exception 'Step already run: 20270121130000_partner_incentive_words.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Franchise partners also earn "incentives", not commission (GM, 22 Dec 2026). Only the message people read changes.

CREATE OR REPLACE FUNCTION public.os_partner_terms(p_partner uuid, p jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b jsonb;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD change discounts, credit and incentives' using errcode = '42501'; end if;
  if not exists (select 1 from public.partner_profiles where contact_id = p_partner) then raise exception 'Partner not found'; end if;
  update public.partner_profiles set
    credit_days = coalesce(nullif(p->>'credit_days', '')::int, credit_days),
    credit_limit = coalesce(nullif(p->>'credit_limit', '')::numeric, credit_limit),
    royalty_pct = case when p ? 'royalty_pct' then nullif(p->>'royalty_pct', '')::numeric else royalty_pct end,
    lead_commission_pct = case when p ? 'lead_commission_pct' then nullif(p->>'lead_commission_pct', '')::numeric else lead_commission_pct end,
    territory_commission_pct = case when p ? 'territory_commission_pct' then nullif(p->>'territory_commission_pct', '')::numeric else territory_commission_pct end,
    architect_fee_pct = case when p ? 'architect_fee_pct' then nullif(p->>'architect_fee_pct', '')::numeric else architect_fee_pct end,
    updated_at = now()
  where contact_id = p_partner;
  for b in select * from jsonb_array_elements(coalesce(p->'brands', '[]')) loop
    if (b->>'discount_pct')::numeric not between 0 and 80 then raise exception 'A discount must be between 0 and 80%%'; end if;
    insert into public.partner_brands (partner_id, brand_id, discount_pct, monthly_target, active)
    values (p_partner, (b->>'brand_id')::uuid, (b->>'discount_pct')::numeric, nullif(b->>'monthly_target', '')::numeric, coalesce((b->>'active')::boolean, true))
    on conflict (partner_id, brand_id) do update set discount_pct = excluded.discount_pct, monthly_target = excluded.monthly_target, active = excluded.active;
  end loop;
end;
$function$;

insert into supabase_migrations.schema_migrations (version, name) values ('20270121130000', 'partner_incentive_words');

-- ═════ 20270121140000_contacts_projects.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270121140000') then raise exception 'Step already run: 20270121140000_contacts_projects.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Contacts and projects (GM, 23 Dec 2026):
--   * GSTIN on companies (checked for the right shape)
--   * the site supervisor's name and number on an enquiry or a project
--   * a second and third person to contact at a company or an architect's / designer's firm
--   * an existing client linked to the architect or designer who referred them
--   * projects: a PMC, builder, developer or company runs several sites at once; each enquiry can belong to one
-- Additive only. Writes go through the functions below.

create or replace function public.os_gstin_ok(g text) returns boolean language sql immutable as $$
  select nullif(btrim(coalesce(g, '')), '') is null or upper(btrim(g)) ~ '^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$';
$$;

alter table public.leads add column if not exists site_supervisor_name text;
alter table public.leads add column if not exists site_supervisor_phone text;
alter table public.leads add column if not exists project_id uuid;
alter table public.quotes add column if not exists project_id uuid;
alter table public.orders add column if not exists project_id uuid;

-- More people to contact at a company or firm
create table if not exists public.contact_people (
  id uuid primary key default gen_random_uuid(),
  contact_id uuid not null references public.contacts(id) on delete cascade,
  name text not null,
  role text,
  phone text,
  email text,
  sort int not null default 0,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now()
);
create index if not exists contact_people_contact on public.contact_people (contact_id, sort);
alter table public.contact_people enable row level security;

-- Projects run by a PMC, builder, developer, company or architect
create table if not exists public.client_projects (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  contact_id uuid not null references public.contacts(id),
  end_client_id uuid references public.contacts(id) on delete set null,
  city text,
  site_address text,
  site_supervisor_name text,
  site_supervisor_phone text,
  status text not null default 'active' check (status in ('active', 'on_hold', 'done')),
  notes text,
  owner_id uuid references public.profiles(id) on delete set null,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists client_projects_contact on public.client_projects (contact_id);
alter table public.client_projects enable row level security;

do $$ begin
  alter table public.leads add constraint leads_project_fk foreign key (project_id) references public.client_projects(id) on delete set null;
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.quotes add constraint quotes_project_fk foreign key (project_id) references public.client_projects(id) on delete set null;
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.orders add constraint orders_project_fk foreign key (project_id) references public.client_projects(id) on delete set null;
exception when duplicate_object then null; end $$;
create index if not exists leads_project on public.leads (project_id) where project_id is not null;

-- Quotes and orders carry the enquiry's project
create or replace function public.os_quote_project_default()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.project_id is null and new.lead_id is not null then
    select project_id into new.project_id from public.leads where id = new.lead_id;
  end if;
  return new;
end;
$$;
drop trigger if exists quotes_project_default on public.quotes;
create trigger quotes_project_default before insert on public.quotes for each row execute function public.os_quote_project_default();

create or replace function public.os_order_project_default()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.project_id is null then
    select coalesce(q.project_id, l.project_id) into new.project_id
    from public.quotes q left join public.leads l on l.id = q.lead_id where q.id = new.quote_id;
  end if;
  return new;
end;
$$;
drop trigger if exists orders_project_default on public.orders;
create trigger orders_project_default before insert on public.orders for each row execute function public.os_order_project_default();

create or replace function public.os_lead_project_sync()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.quotes set project_id = new.project_id
  where lead_id = new.id and (project_id is null or project_id = old.project_id);
  update public.orders o set project_id = new.project_id
  from public.quotes q
  where q.id = o.quote_id and q.lead_id = new.id and (o.project_id is null or o.project_id = old.project_id);
  return new;
end;
$$;
drop trigger if exists leads_project_sync on public.leads;
create trigger leads_project_sync after update of project_id on public.leads
  for each row when (new.project_id is distinct from old.project_id) execute function public.os_lead_project_sync();

-- Who may change a contact's details: its owner, their manager, the Sales Head, GM or MD, or anyone who may edit an
-- enquiry for that contact.
create or replace function public.os_contact_can_edit(p_contact uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.os_sales_staff() and (
    public.os_is_top_exec() or public.os_my_role_code() = 'sales_head'
    or exists (select 1 from public.contacts c where c.id = p_contact
               and (c.owner_id = auth.uid() or (c.owner_id is not null and public.os_is_manager_of(auth.uid(), c.owner_id))
                    or (c.owner_id is null and public.os_is_collaborator_kind(c.kind))))
    or exists (select 1 from public.leads l where l.contact_id = p_contact and l.deleted_at is null
               and public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id)));
$$;

-- GSTIN and company tick
create or replace function public.os_contact_details_save(p_contact uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare v_gst text := upper(nullif(btrim(p->>'gstin'), ''));
begin
  if not public.os_contact_can_edit(p_contact) then raise exception 'You cannot change this contact' using errcode = '42501'; end if;
  if not public.os_gstin_ok(v_gst) then raise exception 'The GSTIN should look like 27AATCM4621P1ZP (15 letters and numbers)'; end if;
  update public.contacts set
    gstin = case when p ? 'gstin' then v_gst else gstin end,
    is_company = case when p ? 'is_company' then coalesce((p->>'is_company')::boolean, is_company) else is_company end,
    updated_at = now()
  where id = p_contact;
end;
$$;

-- The other people to contact (replaces the list; up to 5)
create or replace function public.os_contact_people_save(p_contact uuid, p_people jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare r jsonb; i int := 0;
begin
  if not public.os_contact_can_edit(p_contact) then raise exception 'You cannot change this contact' using errcode = '42501'; end if;
  if jsonb_typeof(coalesce(p_people, '[]')) <> 'array' then raise exception 'Bad list'; end if;
  if jsonb_array_length(coalesce(p_people, '[]')) > 5 then raise exception 'Up to 5 people'; end if;
  delete from public.contact_people where contact_id = p_contact;
  for r in select * from jsonb_array_elements(coalesce(p_people, '[]')) loop
    continue when nullif(btrim(r->>'name'), '') is null;
    i := i + 1;
    insert into public.contact_people (contact_id, name, role, phone, email, sort)
    values (p_contact, btrim(r->>'name'), nullif(btrim(r->>'role'), ''), nullif(btrim(r->>'phone'), ''), nullif(btrim(r->>'email'), ''), i);
  end loop;
end;
$$;

-- Link an existing client to the architect / designer / PMC who referred them. Their open enquiries without a
-- collaborator get it too (and from there their quotes and orders).
create or replace function public.os_contact_link_collaborator(p_client uuid, p_collaborator uuid)
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not public.os_contact_can_edit(p_client) then raise exception 'You cannot change this client' using errcode = '42501'; end if;
  if p_collaborator is not null and not exists (select 1 from public.contacts where id = p_collaborator and public.os_is_collaborator_kind(kind)) then
    raise exception 'Choose an architect, interior designer, PMC, builder, purchase manager or developer';
  end if;
  if p_client = p_collaborator then raise exception 'A contact cannot refer themselves'; end if;
  update public.contacts set collaborator_id = p_collaborator, updated_at = now() where id = p_client;
  if p_collaborator is null then return 0; end if;
  update public.leads set architect_contact_id = p_collaborator
  where contact_id = p_client and architect_contact_id is null and deleted_at is null and public.os_lead_is_open(stage_code);
  get diagnostics n = row_count;
  return n;
end;
$$;

-- Projects
create or replace function public.os_project_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_name text := nullif(btrim(p->>'name'), ''); pr public.client_projects;
  v_contact uuid := nullif(p->>'contact_id', '')::uuid;
begin
  if not public.os_sales_staff() then raise exception 'Only the sales team keeps projects' using errcode = '42501'; end if;
  if v_name is null then raise exception 'Enter the project name'; end if;
  if coalesce(p->>'status', 'active') not in ('active', 'on_hold', 'done') then raise exception 'Unknown status'; end if;
  if v_id is null then
    if v_contact is null or not exists (select 1 from public.contacts where id = v_contact) then raise exception 'Choose who runs this project'; end if;
    insert into public.client_projects (name, contact_id, end_client_id, city, site_address, site_supervisor_name, site_supervisor_phone,
                                        status, notes, owner_id)
    values (v_name, v_contact, nullif(p->>'end_client_id', '')::uuid, nullif(btrim(p->>'city'), ''), nullif(btrim(p->>'site_address'), ''),
            nullif(btrim(p->>'site_supervisor_name'), ''), nullif(btrim(p->>'site_supervisor_phone'), ''),
            coalesce(nullif(p->>'status', ''), 'active'), nullif(btrim(p->>'notes'), ''), coalesce(nullif(p->>'owner_id', '')::uuid, auth.uid()))
    returning id into v_id;
    return v_id;
  end if;
  select * into pr from public.client_projects where id = v_id for update;
  if not found then raise exception 'Project not found'; end if;
  if pr.owner_id is distinct from auth.uid() and not public.os_is_top_exec() and public.os_my_role_code() <> 'sales_head'
     and not (pr.owner_id is not null and public.os_is_manager_of(auth.uid(), pr.owner_id))
     and not public.os_contact_can_edit(pr.contact_id) then
    raise exception 'Only the project''s owner or their manager can change it' using errcode = '42501';
  end if;
  update public.client_projects set
    name = v_name,
    end_client_id = case when p ? 'end_client_id' then nullif(p->>'end_client_id', '')::uuid else end_client_id end,
    city = case when p ? 'city' then nullif(btrim(p->>'city'), '') else city end,
    site_address = case when p ? 'site_address' then nullif(btrim(p->>'site_address'), '') else site_address end,
    site_supervisor_name = case when p ? 'site_supervisor_name' then nullif(btrim(p->>'site_supervisor_name'), '') else site_supervisor_name end,
    site_supervisor_phone = case when p ? 'site_supervisor_phone' and coalesce(p->>'site_supervisor_phone', '') !~ '•'
                                 then nullif(btrim(p->>'site_supervisor_phone'), '') else site_supervisor_phone end,
    status = coalesce(nullif(p->>'status', ''), status),
    notes = case when p ? 'notes' then nullif(btrim(p->>'notes'), '') else notes end,
    owner_id = case when p ? 'owner_id' then coalesce(nullif(p->>'owner_id', '')::uuid, owner_id) else owner_id end,
    updated_at = now()
  where id = v_id;
  return v_id;
end;
$$;

-- An enquiry's site supervisor and project
create or replace function public.os_lead_site_save(p_lead uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare l public.leads;
begin
  select * into l from public.leads where id = p_lead for update;
  if not found or l.deleted_at is not null then raise exception 'Enquiry not found'; end if;
  if not public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id) then
    raise exception 'You do not have permission to change this enquiry' using errcode = '42501';
  end if;
  if nullif(p->>'project_id', '') is not null and not exists (select 1 from public.client_projects where id = (p->>'project_id')::uuid) then
    raise exception 'Project not found';
  end if;
  update public.leads set
    site_supervisor_name = case when p ? 'site_supervisor_name' then nullif(btrim(p->>'site_supervisor_name'), '') else site_supervisor_name end,
    site_supervisor_phone = case when p ? 'site_supervisor_phone' and coalesce(p->>'site_supervisor_phone', '') !~ '•'
                                 then nullif(btrim(p->>'site_supervisor_phone'), '') else site_supervisor_phone end,
    project_id = case when p ? 'project_id' then nullif(p->>'project_id', '')::uuid else project_id end
  where id = p_lead;
end;
$$;

-- Read views (phones masked for anyone who may not see them)
create or replace view public.contact_extra_list as
select c.id, c.gstin, c.is_company, c.kind, c.collaborator_id, cc.name as collaborator_name, cc.salutation as collaborator_salutation,
       public.os_contact_can_edit(c.id) as can_edit
from public.contacts c left join public.contacts cc on cc.id = c.collaborator_id
where public.os_sales_staff();

create or replace view public.contact_people_list as
select p.id, p.contact_id, p.name, p.role, p.sort,
       case when public.os_contact_can_edit(p.contact_id) then p.phone else public.os_mask_phone(p.phone) end as phone,
       case when public.os_contact_can_edit(p.contact_id) then p.email else public.os_mask_email(p.email) end as email
from public.contact_people p
where public.os_sales_staff();

create or replace view public.client_project_list as
with l as (
  select project_id, count(*) as enquiries, count(*) filter (where public.os_lead_is_open(stage_code)) as open_enquiries,
         coalesce(sum(expected_value) filter (where public.os_lead_is_open(stage_code)), 0) as open_value
  from public.leads where project_id is not null and deleted_at is null group by 1
), o as (
  select project_id, count(*) as orders, coalesce(sum(amount_total), 0) as order_value
  from public.orders where project_id is not null and status <> 'cancelled' group by 1
)
select pr.id, pr.name, pr.contact_id, c.name as contact_name, c.salutation as contact_salutation, c.kind as contact_kind,
       pr.end_client_id, ec.name as end_client_name, pr.city, pr.site_address, pr.status, pr.notes,
       pr.site_supervisor_name,
       case when pr.owner_id = auth.uid() or public.os_contact_can_edit(pr.contact_id) or public.os_phone_visible(pr.owner_id)
            then pr.site_supervisor_phone else public.os_mask_phone(pr.site_supervisor_phone) end as site_supervisor_phone,
       pr.owner_id, op.full_name as owner_name, pr.created_at, pr.updated_at,
       coalesce(l.enquiries, 0) as enquiries, coalesce(l.open_enquiries, 0) as open_enquiries, coalesce(l.open_value, 0) as open_value,
       coalesce(o.orders, 0) as orders, coalesce(o.order_value, 0) as order_value
from public.client_projects pr
join public.contacts c on c.id = pr.contact_id
left join public.contacts ec on ec.id = pr.end_client_id
left join public.profiles op on op.id = pr.owner_id
left join l on l.project_id = pr.id
left join o on o.project_id = pr.id
where public.os_sales_staff();

create or replace view public.lead_site_list as
select l.id as lead_id, l.project_id, pr.name as project_name, pr.contact_id as project_contact_id, l.site_supervisor_name,
       case when public.os_phone_visible(l.owner_id) then l.site_supervisor_phone else public.os_mask_phone(l.site_supervisor_phone) end as site_supervisor_phone
from public.leads l
join public.sales_lead_list s on s.id = l.id
left join public.client_projects pr on pr.id = l.project_id;

revoke all on function public.os_contact_can_edit(uuid), public.os_contact_details_save(uuid, jsonb), public.os_contact_people_save(uuid, jsonb),
  public.os_contact_link_collaborator(uuid, uuid), public.os_project_save(jsonb), public.os_lead_site_save(uuid, jsonb) from public, anon;
grant execute on function public.os_gstin_ok(text), public.os_contact_can_edit(uuid), public.os_contact_details_save(uuid, jsonb),
  public.os_contact_people_save(uuid, jsonb), public.os_contact_link_collaborator(uuid, uuid), public.os_project_save(jsonb),
  public.os_lead_site_save(uuid, jsonb) to authenticated;
grant select on public.contact_extra_list, public.contact_people_list, public.client_project_list, public.lead_site_list to authenticated;

-- A costing request can name the client and the order it is for (GM, 23 Dec 2026)
alter table public.costing_requests add column if not exists contact_id uuid references public.contacts(id) on delete set null;
alter table public.costing_requests add column if not exists order_id uuid references public.orders(id) on delete set null;
create index if not exists costing_requests_order on public.costing_requests (order_id) where order_id is not null;

create or replace function public.os_costing_request_link(p_request uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare r public.costing_requests; v_lead uuid := nullif(p->>'lead_id', '')::uuid; v_order uuid := nullif(p->>'order_id', '')::uuid;
  v_contact uuid := nullif(p->>'contact_id', '')::uuid; l public.leads; o record;
begin
  select * into r from public.costing_requests where id = p_request for update;
  if not found or not public.os_costing_request_visible(p_request) then raise exception 'Request not found'; end if;
  if not (r.requested_by = auth.uid() or public.os_costing_handler()
          or public.os_can_act_owned('sales.quotes', 'edit', r.requested_by, r.brand_id)) then
    raise exception 'You cannot change this request' using errcode = '42501';
  end if;
  if v_order is not null then
    select ord.id, ord.contact_id, q.lead_id into o from public.orders ord left join public.quotes q on q.id = ord.quote_id where ord.id = v_order;
    if not found or not public.os_order_visible(v_order) then raise exception 'Order not found'; end if;
    v_lead := coalesce(v_lead, o.lead_id); v_contact := coalesce(v_contact, o.contact_id);
  end if;
  if v_lead is not null then
    select * into l from public.leads where id = v_lead and deleted_at is null;
    if not found or not public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id) then raise exception 'Enquiry not found'; end if;
    v_contact := coalesce(v_contact, l.contact_id);
  end if;
  update public.costing_requests set
    lead_id = case when p ? 'lead_id' or v_order is not null then v_lead else lead_id end,
    order_id = case when p ? 'order_id' then v_order else order_id end,
    contact_id = case when p ? 'contact_id' or p ? 'lead_id' or p ? 'order_id' then v_contact else contact_id end,
    updated_at = now(), updated_by = auth.uid()
  where id = p_request;
  perform public.os_costing_event(p_request, 'comment',
    'Linked to ' || coalesce((select number from public.orders where id = v_order), (select name from public.contacts where id = v_contact), 'no client'));
end;
$$;

create or replace view public.costing_request_link_list as
select r.id, r.contact_id, c.name as client_name, r.order_id, o.number as order_number, r.lead_id
from public.costing_requests r
left join public.contacts c on c.id = coalesce(r.contact_id, (select contact_id from public.leads where id = r.lead_id))
left join public.orders o on o.id = r.order_id
where public.os_costing_request_visible(r.id);

revoke all on function public.os_costing_request_link(uuid, jsonb) from public, anon;
grant execute on function public.os_costing_request_link(uuid, jsonb) to authenticated;
grant select on public.costing_request_link_list to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270121140000', 'contacts_projects');

-- ═════ 20270122100000_easy_day.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270122100000') then raise exception 'Step already run: 20270122100000_easy_day.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Making the day easier for staff (GM, 23 Dec 2026): phone search, smart nudges, tomorrow's plan, team at a glance,
-- pictures on the factory tablet, thank-you wall and celebrations, a reader for visiting cards and bills.
-- Additive only. SalaryBox tables are read, never written.

-- 1. Find anything by a phone number (customer, collaborator, enquiry, order, service ticket). Matches the last digits;
--    returns only what the person may already open. The number itself is never returned.
create or replace function public.os_find_by_phone(p_digits text)
returns table (kind text, id uuid, title text, sub text, href text)
language plpgsql stable security definer set search_path = public as $$
declare d text := right(regexp_replace(coalesce(p_digits, ''), '\D', '', 'g'), 10);
begin
  if auth.uid() is null or length(d) < 6 then return; end if;
  return query
  with c as (
    select ct.id, ct.name, ct.kind from public.contacts ct
    where regexp_replace(coalesce(ct.phone, ''), '\D', '', 'g') like '%' || d
    union
    select ct.id, ct.name, ct.kind from public.contact_people p join public.contacts ct on ct.id = p.contact_id
    where regexp_replace(coalesce(p.phone, ''), '\D', '', 'g') like '%' || d
    limit 50
  )
  select 'enquiry'::text, l.id, coalesce(c.name, l.title), l.title || coalesce(' · ' || l.city, ''), '/sales/leads/' || l.id
  from c join public.leads l on l.contact_id = c.id
  where l.deleted_at is null and public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id)
  union all
  select 'collaborator', c.id, c.name, initcap(replace(c.kind, '_', ' ')), '/sales/collaborators/' || c.id
  from c where public.os_is_collaborator_kind(c.kind) and public.os_sales_staff()
  union all
  select 'order', o.id, coalesce(c.name, o.number), 'Order ' || coalesce(o.number, ''), '/orders/' || o.id
  from c join public.orders o on o.contact_id = c.id
  where o.status <> 'cancelled' and public.os_order_visible(o.id)
  union all
  select 'enquiry', l.id, l.title, 'Site supervisor on this enquiry', '/sales/leads/' || l.id
  from public.leads l
  where regexp_replace(coalesce(l.site_supervisor_phone, ''), '\D', '', 'g') like '%' || d
    and l.deleted_at is null and public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id)
  limit 30;
end;
$$;

-- 2. Smart nudges for a salesperson: customers looking at what we sent, quiet collaborators, quotes not opened.
create or replace view public.sales_nudge_list as
with mine as (select auth.uid() as me)
select 'viewing'::text as kind, l.id as ref_id, '/sales/leads/' || l.id as href,
       coalesce(c.name, l.title) || ' opened what you sent ' || count(v.id) || ' times today' as title,
       'Good moment to call' as sub, max(v.at) as at, 1 as rank
from public.share_links s
join public.share_views v on v.link_id = s.id and v.at >= date_trunc('day', now())
join public.leads l on l.id = s.lead_id
left join public.contacts c on c.id = l.contact_id
where l.owner_id = (select me from mine) and l.deleted_at is null and public.os_lead_is_open(l.stage_code)
group by l.id, c.name, l.title
having count(v.id) >= 2
union all
select 'quiet_collaborator', c.id, '/sales/collaborators/' || c.id,
       coalesce(c.salutation || ' ', '') || c.name || case when max(l.created_at) is null then ' has not sent a client yet'
         else ' has not sent a client in ' || (current_date - max(l.created_at)::date) || ' days' end,
       'A call or a visit keeps you in mind', coalesce(max(l.created_at), c.created_at), 3
from public.contacts c
left join public.leads l on l.architect_contact_id = c.id and l.deleted_at is null
where c.owner_id = (select me from mine) and public.os_is_collaborator_kind(c.kind) and not c.archived
group by c.id
having coalesce(max(l.created_at), c.created_at) < now() - interval '45 days'
union all
select 'quote_unopened', q.id, '/sales/quotes/' || q.id,
       'Quote ' || q.number || ' for ' || coalesce(c.name, 'a customer') || ' sent ' || (current_date - q.sent_at::date) || ' days ago, not opened',
       'Check they received it', q.sent_at, 2
from public.quotes q
left join public.contacts c on c.id = q.contact_id
where q.salesperson_id = (select me from mine) and q.state = 'sent' and q.sent_at < now() - interval '2 days'
  and q.sent_at > now() - interval '20 days'
  and not exists (select 1 from public.share_links s where s.ref_id = q.id and s.views > 0);

-- 3. Tomorrow's plan for a salesperson: follow-ups, visits, collaborator meetings, with the address for a route.
create or replace function public.os_my_plan(p_day date default current_date + 1)
returns table (kind text, at timestamptz, title text, sub text, address text, href text)
language sql stable security definer set search_path = public as $$
  select 'followup', l.next_followup_at, coalesce(c.name, l.title), l.title,
         nullif(concat_ws(', ', nullif(c.street, ''), coalesce(l.city, c.city), nullif(c.pincode, '')), ''), '/sales/leads/' || l.id
  from public.leads l left join public.contacts c on c.id = l.contact_id
  where l.owner_id = auth.uid() and l.deleted_at is null and public.os_lead_is_open(l.stage_code)
    and (l.next_followup_at at time zone 'Asia/Kolkata')::date = p_day
  union all
  select 'visit', b.starts_at, coalesce(c.name, l.title, 'Visit'), initcap(replace(b.kind, '_', ' ')), b.address,
         case when b.lead_id is not null then '/sales/leads/' || b.lead_id else '/sales/visits' end
  from public.visit_bookings b left join public.leads l on l.id = b.lead_id left join public.contacts c on c.id = l.contact_id
  where b.person_id = auth.uid() and b.status not in ('cancelled', 'done') and (b.starts_at at time zone 'Asia/Kolkata')::date = p_day
  union all
  select 'meet', null, coalesce(c.salutation || ' ', '') || c.name, 'Collaborator meeting due', nullif(concat_ws(', ', nullif(c.street, ''), c.city), ''),
         '/sales/collaborators/' || c.id
  from public.contacts c
  where c.owner_id = auth.uid() and public.os_is_collaborator_kind(c.kind) and not c.archived and c.next_meet_on = p_day
  order by 2 nulls last, 1;
$$;

-- The 7 pm note for tomorrow (run by the evening job)
create or replace function public.os_evening_plan_sweep()
returns int language plpgsql security definer set search_path = public as $$
declare r record; n int := 0; v_day date := (now() at time zone 'Asia/Kolkata')::date + 1;
begin
  for r in
    with x as (
      select l.owner_id as who, count(*) as f, 0 as v, 0 as m from public.leads l
      where l.deleted_at is null and public.os_lead_is_open(l.stage_code) and (l.next_followup_at at time zone 'Asia/Kolkata')::date = v_day
        and l.owner_id is not null group by 1
      union all
      select b.person_id, 0, count(*), 0 from public.visit_bookings b
      where b.status not in ('cancelled', 'done') and (b.starts_at at time zone 'Asia/Kolkata')::date = v_day group by 1
      union all
      select c.owner_id, 0, 0, count(*) from public.contacts c
      where public.os_is_collaborator_kind(c.kind) and not c.archived and c.next_meet_on = v_day and c.owner_id is not null group by 1
    )
    select who, sum(f) as f, sum(v) as v, sum(m) as m from x group by who
  loop
    perform public.os_notify('sales.tomorrow_plan', 'Tomorrow: ' ||
      concat_ws(', ', case when r.f > 0 then r.f || ' follow-up' || case when r.f > 1 then 's' else '' end end,
                      case when r.v > 0 then r.v || ' visit' || case when r.v > 1 then 's' else '' end end,
                      case when r.m > 0 then r.m || ' collaborator meeting' || case when r.m > 1 then 's' else '' end end),
      'Open your plan for the route and the numbers', '/sales/tomorrow', r.who, 'person', r.who);
    n := n + 1;
  end loop;
  return n;
end;
$$;
insert into public.notification_events (key, module_code, name, description, default_channels, urgent)
values ('sales.tomorrow_plan', 'sales.leads', 'Tomorrow''s plan', 'Tomorrow''s follow-ups, visits and meetings, at 7 pm', '{in_app,push}', false)
on conflict (key) do nothing;

-- 4. Team at a glance: for a manager, the people who report to them (GM, MD and Super Admin see everyone).
create or replace view public.team_today_list as
with ppl as (
  select p.id, p.full_name, p.job_title, p.department, p.branch
  from public.profiles p
  where coalesce(p.is_active, true) and p.date_of_leaving is null and p.id <> auth.uid()
    and (public.os_is_manager_of(auth.uid(), p.id) or public.os_is_top_exec() or public.is_super_admin(auth.uid()))
), att as (
  select a.user_id, min(a.timestamp) filter (where a.type ilike 'in%') as first_in, max(a.timestamp) filter (where a.type ilike 'out%') as last_out
  from public.attendance a
  where a.timestamp >= (date_trunc('day', now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata')
    and a.user_id in (select id from ppl)
  group by 1
)
select p.id, p.full_name, p.job_title, p.department, p.branch,
       (att.first_in at time zone 'Asia/Kolkata')::time as in_at,
       (att.last_out at time zone 'Asia/Kolkata')::time as out_at,
       exists (select 1 from public.leave_requests r where r.user_id = p.id and r.status ilike 'approved'
               and current_date between r.start_date and r.end_date) as on_leave,
       (select count(*) from public.order_tasks t where t.assigned_to = p.id and t.status = 'open') as open_tasks,
       (select count(*) from public.order_tasks t where t.assigned_to = p.id and t.status = 'open' and t.due_at < now()) as late_tasks,
       (select count(*) from public.leads l where l.owner_id = p.id and l.deleted_at is null and public.os_lead_is_open(l.stage_code)
          and l.next_followup_at < now()) as late_followups,
       (select count(*) from public.job_cards j where j.assigned_to = p.id and j.status in ('ready', 'in_progress')) as job_cards
from ppl p left join att on att.user_id = p.id;

-- 5. Pictures for the factory tablet: the product picture and the chosen finishes of each job card's order line.
create or replace function public.os_card_pictures(p_cards uuid[])
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_object_agg(c.id, jsonb_build_object(
    'image', coalesce(ol.image_path, pr.image_path),
    'image_bucket', case when ol.image_path is not null then 'os-files' else 'os-catalogue' end,
    'swatches', (select coalesce(jsonb_agg(jsonb_build_object('slot', mc.slot_key, 'name', fo.name, 'code', fo.code, 'image', fo.image_path)
                                           order by ms.sort, mc.slot_key), '[]')
                 from public.quote_line_material_sets ms
                 join public.quote_material_choices mc on mc.set_id = ms.id
                 join public.finish_options fo on fo.id = mc.finish_option_id
                 where ms.line_id = ol.quote_line_id))), '{}')
  from public.job_cards c
  join public.order_lines ol on ol.id = c.order_line_id
  left join public.products pr on pr.id = ol.product_id
  where c.id = any(p_cards);
$$;
revoke all on function public.os_card_pictures(uuid[]) from public, anon, authenticated;

-- 6. Thank-you wall and celebrations
create table if not exists public.staff_thanks (
  id uuid primary key default gen_random_uuid(),
  from_id uuid not null references public.profiles(id) on delete cascade default auth.uid(),
  to_id uuid not null references public.profiles(id) on delete cascade,
  message text not null check (length(btrim(message)) between 3 and 400),
  value text,
  created_at timestamptz not null default now()
);
create index if not exists staff_thanks_to on public.staff_thanks (to_id, created_at desc);
alter table public.staff_thanks enable row level security;

create table if not exists public.staff_thanks_cheers (
  thanks_id uuid not null references public.staff_thanks(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade default auth.uid(),
  created_at timestamptz not null default now(),
  primary key (thanks_id, user_id)
);
alter table public.staff_thanks_cheers enable row level security;

-- Birthdays are opt-in: a person adds their own (day and month only shown to others), or HR adds it.
create table if not exists public.staff_birthdays (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  birth_date date not null,
  show_to_team boolean not null default true,
  updated_at timestamptz not null default now()
);
alter table public.staff_birthdays enable row level security;

create or replace function public.os_is_staff() returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles p where p.id = auth.uid() and coalesce(p.is_active, true) and p.date_of_leaving is null)
     and coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') = 'staff';
$$;

create or replace function public.os_thanks_send(p_to uuid, p_message text, p_value text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v uuid; v_from text;
begin
  if not public.os_is_staff() then raise exception 'Only staff can send thanks' using errcode = '42501'; end if;
  if p_to = auth.uid() then raise exception 'Thank someone else'; end if;
  if not exists (select 1 from public.profiles where id = p_to and coalesce(is_active, true) and date_of_leaving is null) then raise exception 'Pick a colleague'; end if;
  if (select count(*) from public.staff_thanks where from_id = auth.uid() and created_at > now() - interval '1 day') >= 10 then
    raise exception 'That is 10 thank-yous today. Save some for tomorrow.';
  end if;
  insert into public.staff_thanks (to_id, message, value) values (p_to, btrim(p_message), nullif(btrim(p_value), '')) returning id into v;
  select full_name into v_from from public.profiles where id = auth.uid();
  perform public.os_notify('staff.thanks', coalesce(v_from, 'A colleague') || ' thanked you', left(btrim(p_message), 140), '/me/team', p_to, 'staff_thanks', v);
  return v;
end;
$$;
create or replace function public.os_thanks_cheer(p_id uuid, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_is_staff() then raise exception 'Only staff' using errcode = '42501'; end if;
  if p_on then insert into public.staff_thanks_cheers (thanks_id) values (p_id) on conflict do nothing;
  else delete from public.staff_thanks_cheers where thanks_id = p_id and user_id = auth.uid(); end if;
end;
$$;
create or replace function public.os_birthday_save(p_date date, p_show boolean, p_user uuid default null)
returns void language plpgsql security definer set search_path = public as $$
declare v_user uuid := coalesce(p_user, auth.uid());
begin
  if v_user <> auth.uid() and not (public.os_has_permission('hr.recruitment', 'edit') or public.is_super_admin(auth.uid())) then
    raise exception 'Only HR can set someone else''s birthday' using errcode = '42501';
  end if;
  if p_date is null then delete from public.staff_birthdays where user_id = v_user; return; end if;
  if p_date > current_date - interval '15 years' or p_date < date '1940-01-01' then raise exception 'Check the date'; end if;
  insert into public.staff_birthdays (user_id, birth_date, show_to_team) values (v_user, p_date, coalesce(p_show, true))
  on conflict (user_id) do update set birth_date = excluded.birth_date, show_to_team = excluded.show_to_team, updated_at = now();
end;
$$;
insert into public.notification_events (key, module_code, name, description, default_channels, urgent)
values ('staff.thanks', 'hr.self', 'Thank-you from a colleague', 'A colleague thanked you', '{in_app,push}', false)
on conflict (key) do nothing;

create or replace view public.staff_thanks_list as
select t.id, t.from_id, f.full_name as from_name, t.to_id, tp.full_name as to_name, tp.department as to_department,
       t.message, t.value, t.created_at,
       (select count(*) from public.staff_thanks_cheers c where c.thanks_id = t.id) as cheers,
       exists (select 1 from public.staff_thanks_cheers c where c.thanks_id = t.id and c.user_id = auth.uid()) as cheered
from public.staff_thanks t
join public.profiles f on f.id = t.from_id
join public.profiles tp on tp.id = t.to_id
where public.os_is_staff() and t.created_at > now() - interval '120 days';

-- Birthdays (day and month only, opted in) and work anniversaries, each person's next date
create or replace view public.staff_celebration_list as
with d as (select (now() at time zone 'Asia/Kolkata')::date as today)
select p.id as user_id, p.full_name, p.department, 'birthday'::text as kind,
       make_date(extract(year from d.today)::int + case when to_char(b.birth_date, 'MMDD') < to_char(d.today, 'MMDD') then 1 else 0 end,
                 extract(month from b.birth_date)::int,
                 least(extract(day from b.birth_date)::int, case when extract(month from b.birth_date) = 2 then 28 else 31 end)) as on_day,
       null::int as years
from public.staff_birthdays b join public.profiles p on p.id = b.user_id, d
where public.os_is_staff() and b.show_to_team and coalesce(p.is_active, true) and p.date_of_leaving is null
union all
select p.id, p.full_name, p.department, 'work_anniversary',
       make_date(extract(year from d.today)::int + case when to_char(p.joining_date, 'MMDD') < to_char(d.today, 'MMDD') then 1 else 0 end,
                 extract(month from p.joining_date)::int,
                 least(extract(day from p.joining_date)::int, case when extract(month from p.joining_date) = 2 then 28 else 31 end)),
       (extract(year from d.today)::int + case when to_char(p.joining_date, 'MMDD') < to_char(d.today, 'MMDD') then 1 else 0 end
         - extract(year from p.joining_date)::int)
from public.profiles p, d
where public.os_is_staff() and p.joining_date is not null and p.joining_date < d.today - 300
  and coalesce(p.is_active, true) and p.date_of_leaving is null;

create or replace view public.my_birthday as
select b.birth_date, b.show_to_team from public.staff_birthdays b where b.user_id = auth.uid();

-- 7. Reading a visiting card or a bill with AI: a daily limit per person, logged.
create table if not exists public.ai_read_log (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references public.profiles(id) on delete set null,
  kind text not null,
  ok boolean not null,
  model text,
  error text,
  created_at timestamptz not null default now()
);
alter table public.ai_read_log enable row level security;

-- 8. Help videos per screen (a link the Super Admin pastes; shown on that screen's help)
insert into public.os_settings (key, value)
values ('help.videos', '{}'::jsonb)
on conflict (key) do nothing;

revoke all on function public.os_find_by_phone(text), public.os_my_plan(date), public.os_thanks_send(uuid, text, text),
  public.os_thanks_cheer(uuid, boolean), public.os_birthday_save(date, boolean, uuid), public.os_is_staff() from public, anon;
grant execute on function public.os_find_by_phone(text), public.os_my_plan(date), public.os_thanks_send(uuid, text, text),
  public.os_thanks_cheer(uuid, boolean), public.os_birthday_save(date, boolean, uuid), public.os_is_staff() to authenticated;
revoke all on function public.os_evening_plan_sweep() from public, anon, authenticated;
grant select on public.sales_nudge_list, public.team_today_list, public.staff_thanks_list, public.staff_celebration_list, public.my_birthday to authenticated;

-- 9. Undo: a task marked done or skipped by mistake can be reopened by the same person within 10 minutes.
create or replace function public.os_task_undo(p_task uuid)
returns void language plpgsql security definer set search_path = public as $$
declare t public.order_tasks;
begin
  select * into t from public.order_tasks where id = p_task for update;
  if not found then raise exception 'Task not found'; end if;
  if t.status not in ('done', 'skipped') or t.done_by is distinct from auth.uid() or t.done_at < now() - interval '10 minutes' then
    raise exception 'This can only be undone by you, within 10 minutes';
  end if;
  update public.order_tasks set status = 'open', done_by = null, done_at = null where id = p_task;
  perform public.os_order_event(t.order_id, 'note', 'Task reopened: ' || t.title);
end;
$$;
revoke all on function public.os_task_undo(uuid) from public, anon;
grant execute on function public.os_task_undo(uuid) to authenticated;

-- 10. Quote in a minute: copy any past quote I can see onto another enquiry. Lines, material choices and pictures
-- come across; catalogue items take today's MRP unless the price was set by hand; discounts are checked again as usual.
create or replace function public.os_quote_copy_to(p_quote uuid, p_lead uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  q public.quotes;
  v_id uuid;
  ln public.quote_lines;
  v_line uuid;
  st public.quote_line_material_sets;
  v_set uuid;
begin
  select * into q from public.quotes where id = p_quote;
  if not found or not public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id) then
    raise exception 'Quote not found';
  end if;
  v_id := public.os_quote_create(p_lead, case when q.quote_type in ('selection', 'primary') then q.quote_type else 'primary' end, q.brand_id);
  update public.quotes set show_gst = q.show_gst, show_unit_discounted = q.show_unit_discounted,
         show_discount_total = q.show_discount_total, notes = q.notes
   where id = v_id;
  for ln in select * from public.quote_lines where quote_id = p_quote order by sort loop
    insert into public.quote_lines (quote_id, sort, line_kind, product_id, brand_id, description, qty, unit_mrp,
                                    discount_pct, amount, dims, placement, customisation_required, customisation_note,
                                    option_group, mrp_overridden, gst_rate, image_path)
    values (v_id, ln.sort, ln.line_kind, ln.product_id, ln.brand_id, ln.description, ln.qty,
            case when ln.product_id is not null and not coalesce(ln.mrp_overridden, false)
                 then coalesce((select p.mrp from public.products p where p.id = ln.product_id and not p.archived), ln.unit_mrp)
                 else ln.unit_mrp end,
            ln.discount_pct, ln.amount, ln.dims, ln.placement, ln.customisation_required, ln.customisation_note,
            ln.option_group, ln.mrp_overridden, ln.gst_rate, ln.image_path)
    returning id into v_line;
    for st in select * from public.quote_line_material_sets where line_id = ln.id order by sort loop
      insert into public.quote_line_material_sets (line_id, qty, sort, note) values (v_line, st.qty, st.sort, st.note)
      returning id into v_set;
      insert into public.quote_material_choices (set_id, slot_key, finish_option_id)
      select v_set, slot_key, finish_option_id from public.quote_material_choices where set_id = st.id;
    end loop;
  end loop;
  perform public.os_quote_recalc(v_id);
  insert into public.lead_activities (lead_id, kind, body, meta, created_by)
  values (p_lead, 'note', 'Quote copied from ' || coalesce(q.number, 'an earlier quote'), jsonb_build_object('quote_id', v_id, 'from', p_quote), auth.uid());
  return v_id;
end;
$$;
revoke all on function public.os_quote_copy_to(uuid, uuid) from public, anon;
grant execute on function public.os_quote_copy_to(uuid, uuid) to authenticated;

-- 11. My payslips: only my own entry from each locked payroll month (SalaryBox payroll is read, never written)
create or replace function public.os_my_payslips()
returns table (month_year text, payroll jsonb)
language sql stable security definer set search_path = public as $$
  select r.month_year, e -> 'payroll'
  from public.payroll_runs r
  cross join lateral jsonb_array_elements(case when jsonb_typeof(r.data) = 'array' then r.data else '[]'::jsonb end) e
  where r.is_locked and e ->> 'id' = auth.uid()::text
  order by r.month_year desc
  limit 24;
$$;
revoke all on function public.os_my_payslips() from public, anon;
grant execute on function public.os_my_payslips() to authenticated;

-- 12. Colleagues to thank: names, department and job title only, for staff who are signed in
create or replace view public.staff_directory with (security_barrier) as
select p.id, p.full_name, p.department, p.job_title
from public.profiles p
where public.os_is_staff()
  and coalesce(p.is_active, true) and p.date_of_leaving is null
  and coalesce((select ua.user_type from public.user_access ua where ua.user_id = p.id), 'staff') = 'staff';
revoke all on public.staff_directory from public, anon;
grant select on public.staff_directory to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270122100000', 'easy_day');

-- ═════ 20270123100000_os_own_alerts.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270123100000') then raise exception 'Step already run: 20270123100000_os_own_alerts.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Keep the SalaryBox app exactly as it is (GM, 23 Dec 2026: "the salarybox app should not be affected till I say so").
-- Minimal Stroke OS alerts no longer go into SalaryBox's alert list (the bell staff see in SalaryBox). They live in the
-- OS's own list (notification_outbox, in-app rows) and show in the OS bell. The GM can later switch on
-- notify.salarybox_bell to also copy them into SalaryBox. Only OS objects change here.

insert into public.os_settings (key, value, description)
values ('notify.salarybox_bell', 'false'::jsonb, 'Also show Minimal Stroke OS alerts in the SalaryBox app bell')
on conflict (key) do nothing;

alter table public.notification_outbox add column if not exists read_at timestamptz;

create or replace function public.os_notify(
  p_event text, p_title text, p_body text default null, p_link text default null,
  p_owner uuid default null, p_entity_type text default null, p_entity_id uuid default null,
  p_only_rule uuid default null)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  ev public.notification_events;
  rule public.notification_rules;
  uid uuid;
  ch text;
  st record;
  prefs public.notification_prefs;
  n int := 0;
  seen text[] := '{}';
begin
  select * into ev from public.notification_events where key = p_event;
  if not found then
    raise exception 'Unknown notification event %', p_event using errcode = '22023';
  end if;
  for rule in select * from public.notification_rules
              where event_key = p_event and is_active and (p_only_rule is null or id = p_only_rule)
  loop
    for uid in select * from public.os_notify_recipients(rule, p_owner)
    loop
      select * into prefs from public.notification_prefs where user_id = uid;
      foreach ch in array rule.channels
      loop
        continue when (uid::text || ch) = any (seen);           -- one alert per person per channel
        seen := seen || (uid::text || ch);
        if ch = 'in_app' then
          -- SalaryBox's own bell stays as it is unless the GM switches this on (notify.salarybox_bell).
          if coalesce((select (value)::text = 'true' from public.os_settings where key = 'notify.salarybox_bell'), false) then
            insert into public.notifications (user_id, title, message, type)
            values (uid, p_title, coalesce(p_body, ''), case when ev.urgent then 'Urgent' else 'Info' end);
          end if;
          insert into public.notification_outbox (event_key, user_id, channel, title, body, link, entity_type,
                                                  entity_id, urgent, status, sent_at)
          values (p_event, uid, 'in_app', p_title, p_body, p_link, p_entity_type, p_entity_id, ev.urgent, 'sent', now());
        else
          if (ch = 'push' and prefs.push_enabled is false) or (ch = 'email' and prefs.email_enabled is false) then
            continue;
          end if;
          select * into st from public.os_notify_send_time(uid, ev.urgent, now() + make_interval(mins => rule.delay_minutes));
          insert into public.notification_outbox (event_key, user_id, channel, title, body, link, entity_type,
                                                  entity_id, urgent, digest, scheduled_for)
          values (p_event, uid, ch, p_title, p_body, p_link, p_entity_type, p_entity_id, ev.urgent,
                  st.is_digest, st.send_at);
        end if;
        n := n + 1;
      end loop;
    end loop;
  end loop;
  return n;
end;
$$;


revoke all on function public.os_notify(text, text, text, text, uuid, text, uuid, uuid) from public, anon, authenticated;
grant execute on function public.os_notify(text, text, text, text, uuid, text, uuid, uuid) to service_role;

-- The OS bell: my in-app alerts, newest first.
create or replace view public.my_alerts with (security_invoker = true) as
  select id, event_key, title, body, link, urgent, created_at, read_at
  from public.notification_outbox
  where user_id = auth.uid() and channel = 'in_app'
  order by created_at desc
  limit 100;
grant select on public.my_alerts to authenticated;

create or replace function public.os_alerts_read(p_ids bigint[] default null)
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  update public.notification_outbox set read_at = now()
   where user_id = auth.uid() and channel = 'in_app' and read_at is null
     and (p_ids is null or id = any (p_ids));
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.os_alerts_read(bigint[]) from public, anon;
grant execute on function public.os_alerts_read(bigint[]) to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270123100000', 'os_own_alerts');

-- ═════ 20270123110000_never_block_salarybox.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270123110000') then raise exception 'Step already run: 20270123110000_never_block_salarybox.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- SalaryBox must keep working exactly as today (GM, 23 Dec 2026). If SalaryBox deletes a person or a branch, a
-- Minimal Stroke OS record that names them must never stop it: the OS record stays (history kept) and the name is
-- cleared. Only OS tables change here.
alter table public.stock_locations drop constraint if exists stock_locations_branch_id_fkey;
alter table public.stock_locations add constraint stock_locations_branch_id_fkey
  foreign key (branch_id) references public.branches(id) on delete set null;

alter table public.job_time_logs alter column worker_id drop not null;
alter table public.job_time_logs drop constraint if exists job_time_logs_worker_id_fkey;
alter table public.job_time_logs add constraint job_time_logs_worker_id_fkey
  foreign key (worker_id) references public.profiles(id) on delete set null;

alter table public.material_requests drop constraint if exists material_requests_requested_by_fkey;
alter table public.material_requests add constraint material_requests_requested_by_fkey
  foreign key (requested_by) references public.profiles(id) on delete set null;

alter table public.production_problems drop constraint if exists production_problems_reported_by_fkey;
alter table public.production_problems add constraint production_problems_reported_by_fkey
  foreign key (reported_by) references public.profiles(id) on delete set null;

alter table public.interviews alter column interviewer_id drop not null;
alter table public.interviews drop constraint if exists interviews_interviewer_id_fkey;
alter table public.interviews add constraint interviews_interviewer_id_fkey
  foreign key (interviewer_id) references public.profiles(id) on delete set null;

insert into supabase_migrations.schema_migrations (version, name) values ('20270123110000', 'never_block_salarybox');

-- ═════ 20270123120000_import_finish.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270123120000') then raise exception 'Step already run: 20270123120000_import_finish.sql is on live. Stop and tell Claude.'; end if; end $guard$;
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

insert into supabase_migrations.schema_migrations (version, name) values ('20270123120000', 'import_finish');

commit;
select 'Step 10 of 10 done' as result;
