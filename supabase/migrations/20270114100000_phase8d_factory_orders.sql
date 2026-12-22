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
