-- Step 59: fix two buttons that stopped with an error (costing project "Send to Sales" with items left out; changing a job work order's vendor). Changes no data.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270223100000') then raise exception 'Step already run: Step 59 is on live already. Nothing was changed.'; end if;
if not exists (select 1 from supabase_migrations.schema_migrations where version = '20270222100000') then raise exception 'Run Step 58 first. Nothing was changed.'; end if; end $guard$;

CREATE OR REPLACE FUNCTION public.os_cproj_send(p_project uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare p public.costing_projects; i record; n int := 0;
begin
  if not public.os_costing_editor() then raise exception 'Only Costing can do this' using errcode = '42501'; end if;
  select * into p from public.costing_projects where id = p_project for update;
  if p.status <> 'approved' then raise exception 'Only an approved project can be sent'; end if;
  if p.enquiry_id is not null then
    for i in select * from public.costing_project_items where project_id = p_project and supply <> 'exclude' and item_code is not null loop
      update public.project_enquiry_items set unit_mrp = i.unit_mrp, price_status = 'manual',
        price_message = 'Priced by Costing in ' || p.number, updated_at = now()
      where enquiry_id = p.enquiry_id and lower(item_code) = lower(i.item_code);
      if found then n := n + 1; end if;
    end loop;
    update public.project_enquiry_items e set include = false, price_message = 'Left out by Costing in ' || p.number, updated_at = now()
    from public.costing_project_items ci
    where ci.project_id = p_project and ci.supply = 'exclude' and e.enquiry_id = p.enquiry_id and lower(e.item_code) = lower(ci.item_code);
  end if;
  update public.costing_projects set status = 'sent', sent_at = now() where id = p_project;
  perform public.os_cproj_event(p_project, null, 'sent', case when p.enquiry_id is not null then n || ' prices sent to the Sales enquiry' else 'Marked as sent to Sales' end);
  return n;
end;
$function$;

CREATE OR REPLACE FUNCTION public.os_jobwork_challan_save(p_challan uuid, p jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c public.job_work_challans;
  x jsonb;
  l public.job_work_challan_lines;
  m public.cost_materials;
  v_rate_changed boolean := false;
  v_qty numeric;
begin
  if not (public.os_stock_handler() or public.os_purchase_editor()) then
    raise exception 'Only stores or purchase can change challans' using errcode = '42501';
  end if;
  select * into c from public.job_work_challans where id = p_challan for update;
  if not found then raise exception 'Challan not found'; end if;
  if c.status not in ('draft', 'to_approve', 'approved') then raise exception 'This challan has gone; it can no longer change'; end if;
  if p ? 'vendor_id' and nullif(p->>'vendor_id', '')::uuid is distinct from c.vendor_id then
    if not public.os_purchase_editor() then raise exception 'Only purchase can change the vendor' using errcode = '42501'; end if;
    update public.job_work_challans set vendor_id = (p->>'vendor_id')::uuid where id = p_challan;
    update public.job_work_challan_lines jl set agreed_rate = vp.rate, rate = coalesce(vp.rate, jl.rate)
    from public.vendor_processes vp
    where jl.challan_id = p_challan and jl.kind = 'pieces' and vp.vendor_id = (p->>'vendor_id')::uuid and vp.work_centre_id = c.work_centre_id;
    update public.job_work_challan_lines set agreed_rate = null
    where challan_id = p_challan and kind = 'pieces'
      and not exists (select 1 from public.vendor_processes vp where vp.vendor_id = (p->>'vendor_id')::uuid and vp.work_centre_id = c.work_centre_id);
    v_rate_changed := true;
  end if;
  update public.job_work_challans set
    due_back = case when p ? 'due_back' then coalesce(nullif(p->>'due_back', '')::date, due_back) else due_back end,
    transport = case when p ? 'transport' then nullif(btrim(p->>'transport'), '') else transport end,
    notes = case when p ? 'notes' then nullif(btrim(p->>'notes'), '') else notes end
  where id = p_challan;
  for x in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
    if nullif(x->>'id', '') is not null then
      select * into l from public.job_work_challan_lines where id = (x->>'id')::uuid and challan_id = p_challan for update;
      if not found then raise exception 'That line is not on this challan'; end if;
      if (x->>'remove')::boolean is true then
        if l.need_id is not null then update public.job_work_needs set status = 'open' where id = l.need_id; end if;
        delete from public.job_work_challan_lines where id = l.id;
        continue;
      end if;
      if x ? 'rate' and public.os_purchase_rates_viewer() and nullif(x->>'rate', '')::numeric is distinct from l.rate then
        update public.job_work_challan_lines set rate = nullif(x->>'rate', '')::numeric where id = l.id;
        v_rate_changed := true;
      end if;
      if x ? 'value' and public.os_purchase_rates_viewer() then
        update public.job_work_challan_lines set value = greatest(coalesce(nullif(x->>'value', '')::numeric, 0), 0) where id = l.id;
      end if;
      if x ? 'qty' then
        v_qty := nullif(x->>'qty', '')::numeric;
        if coalesce(v_qty, 0) <= 0 then raise exception 'Quantity must be more than zero'; end if;
        update public.job_work_challan_lines set qty = v_qty where id = l.id;
      end if;
      if x ? 'note' then update public.job_work_challan_lines set note = nullif(btrim(x->>'note'), '') where id = l.id; end if;
    elsif nullif(x->>'item_id', '') is not null then
      -- Material we supply to the vendor
      select * into m from public.cost_materials where id = (x->>'item_id')::uuid;
      if not found or not m.is_stocked then raise exception 'Pick a stock item'; end if;
      v_qty := nullif(x->>'qty', '')::numeric;
      if coalesce(v_qty, 0) <= 0 then raise exception 'Enter how much material goes'; end if;
      if m.track_lots and nullif(x->>'lot_id', '') is null then raise exception 'Pick the batch (shade) of %', m.name; end if;
      insert into public.job_work_challan_lines (challan_id, sort, kind, order_id, item_id, lot_id, description, qty, unit, value, hsn)
      values (p_challan, coalesce((select max(sort) from public.job_work_challan_lines where challan_id = p_challan), 0) + 10,
              'material', nullif(x->>'order_id', '')::uuid, m.id, nullif(x->>'lot_id', '')::uuid,
              m.name || coalesce(' · ' || (select coalesce(f.name, sl.lot_no) from public.stock_lots sl
                                            left join public.finish_options f on f.id = sl.finish_option_id
                                            where sl.id = nullif(x->>'lot_id', '')::uuid), ''),
              v_qty, m.unit, round(v_qty * coalesce((select avg_cost from public.stock_item_costs where item_id = m.id), 0), 2), m.hsn);
    end if;
  end loop;
  if not exists (select 1 from public.job_work_challan_lines where challan_id = p_challan) then
    raise exception 'A challan needs at least one line';
  end if;
  perform public.os_jobwork_refresh(p_challan);
  if v_rate_changed and c.status = 'approved' then
    update public.job_work_challans set status = 'draft', approved_at = null, approved_by = null where id = p_challan;
  end if;
end;
$function$;

insert into supabase_migrations.schema_migrations (version, name) values ('20270223100000', 'fix_ambiguous_names');
commit;

select 'Step 59 done' as result,
       (select count(*) from pg_proc where proname in ('os_cproj_send', 'os_jobwork_challan_save')) as functions_updated;
