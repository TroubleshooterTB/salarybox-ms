-- Step 55: Super Admin delete (only records nothing else uses) and a one-click presentation from a quotation. Run once.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270218100000') then raise exception 'Step already run: 20270218100000_admin_delete_and_quote_presentation.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- 1. Super Admin delete: remove a record only when nothing else uses it.
--    Parts that belong to the record (the database deletes them with it, e.g. a quote's lines) go with it.
--    Any other record that points at it, or at one of its parts, blocks the delete and is named in plain words.
--    A full copy of what was deleted goes into the audit trail with the reason. SalaryBox records are never offered.
-- 2. One-click presentation from a quotation: its sections become areas, its options A/B/C, its items with their
--    sizes and finishes. Opens in the presentation editor, ready for "Show on TV".

-- ── 1. Super Admin delete ───────────────────────────────────────────────────────────────────────────────────────
create or replace function public.os_admin_delete_kinds()
returns table (kind text, tbl text, label text) language sql immutable as $$
  values ('lead', 'leads', 'enquiry'), ('contact', 'contacts', 'contact'), ('quote', 'quotes', 'quotation'),
         ('product', 'products', 'product'), ('presentation', 'presentations', 'presentation'),
         ('costing_request', 'costing_requests', 'costing request'), ('cost_sheet', 'cost_sheets', 'cost sheet'),
         ('purchase_order', 'purchase_orders', 'purchase order'), ('service_ticket', 'service_tickets', 'service ticket'),
         ('npd_idea', 'npd_ideas', 'new product idea');
$$;

-- Plain name for a table that blocks a delete
create or replace function public.os_admin_table_label(p_tbl text)
returns text language sql immutable as $$
  select coalesce((select label from (values
    ('orders', 'orders'), ('order_lines', 'order items'), ('quotes', 'quotations'), ('quote_lines', 'quote items'),
    ('leads', 'enquiries'), ('contacts', 'contacts'), ('costing_requests', 'costing requests'), ('cost_sheets', 'cost sheets'),
    ('presentations', 'presentations'), ('presentation_items', 'presentation items'), ('purchase_orders', 'purchase orders'),
    ('purchase_order_lines', 'purchase order items'), ('goods_receipts', 'deliveries received'), ('vendor_bills', 'vendor bills'),
    ('vendor_payments', 'vendor payments'), ('service_tickets', 'service tickets'), ('service_invoices', 'repair invoices'),
    ('partner_profiles', 'partner records'), ('partner_order_lines', 'partner orders'), ('partner_quotes', 'partner quotes'),
    ('partner_quote_lines', 'partner quotes'), ('inbox_items', 'inbox messages'), ('share_links', 'shared links'),
    ('order_boms', 'materials lists'), ('npd_ideas', 'new product ideas'), ('product_price_changes', 'price changes'),
    ('invoices', 'invoices'), ('stock_lots', 'stock batches'), ('job_work_challans', 'job work orders'),
    ('bundle_items', 'product sets'), ('project_enquiries', 'project enquiries'), ('odoo_archive', 'Odoo archive entries')
  ) v(t, label) where t = p_tbl), replace(p_tbl, '_', ' '));
$$;

-- What uses the rows of p_tbl matching p_where (written with the alias p), looking through its own parts.
-- Returns [{what, count}] of the records that block a delete.
create or replace function public.os_admin_blockers(p_tbl text, p_where text, p_depth int default 0)
returns jsonb language plpgsql stable security definer set search_path = public, pg_catalog as $$
declare fk record; n bigint; v jsonb := '[]'; v_child_where text;
begin
  if p_depth > 4 then return v; end if;
  for fk in
    select c.conrelid::regclass::text as child, c.confdeltype::text as del,
           (select string_agg(format('p.%I', a.attname), ', ' order by k.i) from unnest(c.conkey) with ordinality k(n, i)
              join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k.n) as child_cols,
           (select string_agg(format('p.%I', a.attname), ', ' order by k.i) from unnest(c.confkey) with ordinality k(n, i)
              join pg_attribute a on a.attrelid = c.confrelid and a.attnum = k.n) as parent_cols
    from pg_constraint c
    where c.contype = 'f' and c.confrelid = format('public.%I', p_tbl)::regclass and c.conrelid <> c.confrelid
  loop
    v_child_where := format('(%s) in (select %s from public.%I p where %s)', fk.child_cols, fk.parent_cols, p_tbl, p_where);
    if fk.del = 'c' and fk.child not in ('partner_profiles') then
      v := v || public.os_admin_blockers(fk.child, v_child_where, p_depth + 1);   -- a part: goes with it unless used elsewhere
    else
      execute format('select count(*) from public.%s p where %s', fk.child, v_child_where) into n;
      if n > 0 then v := v || jsonb_build_array(jsonb_build_object('what', public.os_admin_table_label(fk.child), 'count', n)); end if;
    end if;
  end loop;
  return v;
end;
$$;

create or replace function public.os_admin_delete_check(p_kind text, p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public, pg_catalog as $$
declare k record; v_exists boolean; v_block jsonb; v_sum jsonb;
begin
  if auth.uid() is null or not public.is_super_admin(auth.uid()) then raise exception 'Only the Super Admin can delete records' using errcode = '42501'; end if;
  select * into k from public.os_admin_delete_kinds() where kind = p_kind;
  if not found then raise exception 'This kind of record cannot be deleted here'; end if;
  execute format('select exists (select 1 from public.%I where id = $1)', k.tbl) into v_exists using p_id;
  if not v_exists then raise exception 'Already deleted'; end if;
  v_block := public.os_admin_blockers(k.tbl, format('p.id = %L', p_id));
  select coalesce(jsonb_agg(jsonb_build_object('what', what, 'count', total) order by what), '[]') into v_sum
  from (select b->>'what' as what, sum((b->>'count')::bigint) as total from jsonb_array_elements(v_block) b group by 1) s;
  return jsonb_build_object('label', k.label, 'can_delete', jsonb_array_length(v_sum) = 0, 'blockers', v_sum);
end;
$$;

create or replace function public.os_admin_delete(p_kind text, p_id uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare k record; v_check jsonb; v_row jsonb;
begin
  if auth.uid() is null or not public.is_super_admin(auth.uid()) then raise exception 'Only the Super Admin can delete records' using errcode = '42501'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'Write why it is deleted'; end if;
  v_check := public.os_admin_delete_check(p_kind, p_id);
  if not (v_check->>'can_delete')::boolean then
    raise exception 'This % is still used: %', v_check->>'label',
      (select string_agg((b->>'count') || ' ' || (b->>'what'), ', ') from jsonb_array_elements(v_check->'blockers') b);
  end if;
  select * into k from public.os_admin_delete_kinds() where kind = p_kind;
  execute format('select to_jsonb(x) from public.%I x where id = $1', k.tbl) into v_row using p_id;
  perform set_config('os.audit_reason', 'Deleted by Super Admin: ' || btrim(p_reason), true);
  insert into public.os_audit_log (actor, table_name, record_id, action, old_values, reason)
  values (auth.uid(), k.tbl, p_id::text, 'DELETE', v_row, 'Deleted by Super Admin: ' || btrim(p_reason));
  -- files and links attached to it by id (not tied by the database) go too
  delete from public.attachments where entity_id = p_id;
  execute format('delete from public.%I where id = $1', k.tbl) using p_id;
  return jsonb_build_object('deleted', k.label);
end;
$$;

revoke all on function public.os_admin_delete_kinds(), public.os_admin_table_label(text), public.os_admin_blockers(text, text, int),
  public.os_admin_delete_check(text, uuid), public.os_admin_delete(text, uuid, text) from public, anon;
grant execute on function public.os_admin_delete_check(text, uuid), public.os_admin_delete(text, uuid, text) to authenticated;

-- ── 2. Presentation from a quotation ────────────────────────────────────────────────────────────────────────────
create or replace function public.os_pres_from_quote(p_quote uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare q public.quotes; v_pres uuid; v_area uuid; v_opt uuid; ln record; v_area_name text := null; v_sort int := 0;
        v_opts jsonb := '{}'; v_label text; v_isort int := 0;
begin
  select * into q from public.quotes where id = p_quote;
  if not found then raise exception 'Quotation not found'; end if;
  if q.lead_id is null then raise exception 'This quotation has no enquiry'; end if;
  v_pres := public.os_pres_create(q.lead_id, null);       -- checks the person may make one for this enquiry
  update public.presentations
     set selection_quote_id = case when q.quote_type = 'selection' then q.id end,
         primary_quote_id = case when q.quote_type <> 'selection' or q.quote_type is null then q.id end,
         subtitle = concat_ws(' · ', nullif(subtitle, ''), q.number)
   where id = v_pres;
  for ln in select * from public.quote_lines where quote_id = p_quote order by sort, created_at loop
    if ln.line_kind = 'section' then
      v_area_name := coalesce(nullif(btrim(ln.description), ''), 'Area'); v_area := null; continue;
    end if;
    if ln.line_kind <> 'product' then continue; end if;
    if v_area is null then
      v_sort := v_sort + 1;
      insert into public.presentation_areas (presentation_id, sort, name, color)
      values (v_pres, v_sort, coalesce(v_area_name, 'Your selection'),
              (array['#e8452c', '#2f6f5e', '#3b5b92', '#b07d2b', '#7a4b8c', '#4a7f9c'])[1 + (v_sort - 1) % 6])
      returning id into v_area;
      v_opts := '{}';
    end if;
    v_label := coalesce(nullif(regexp_replace(coalesce(ln.option_group, ''), '^\s*Option\s+', '', 'i'), ''), 'A');
    if v_opts ? v_label then
      v_opt := (v_opts->>v_label)::uuid;
    else
      insert into public.presentation_options (area_id, label, sort, name)
      values (v_area, v_label, (select count(*) from jsonb_object_keys(v_opts)), null)
      returning id into v_opt;
      v_opts := v_opts || jsonb_build_object(v_label, v_opt);
    end if;
    v_isort := v_isort + 1;
    insert into public.presentation_items (option_id, sort, product_id, description, qty, unit_mrp, dims, choices, note)
    values (v_opt, v_isort, ln.product_id, ln.description, coalesce(nullif(ln.qty, 0), 1), ln.unit_mrp, coalesce(ln.dims, '{}'),
            coalesce((select jsonb_object_agg(c.slot_key, c.finish_option_id)
                        from public.quote_material_choices c
                       where c.set_id = (select s.id from public.quote_line_material_sets s where s.line_id = ln.id order by s.sort, s.created_at limit 1)), '{}'),
            ln.placement);
  end loop;
  if v_sort = 0 then raise exception 'Add items to the quotation first'; end if;
  return v_pres;
end;
$$;
revoke all on function public.os_pres_from_quote(uuid) from public, anon;
grant execute on function public.os_pres_from_quote(uuid) to authenticated;
insert into supabase_migrations.schema_migrations (version, name) values ('20270218100000', 'admin_delete_and_quote_presentation');
commit;
select (select count(*) from pg_proc where proname in ('os_admin_delete_check','os_admin_delete','os_pres_from_quote')) as new_functions, (select value->>'active' from public.os_settings where key = 'demo.session') as presentation_mode_on;
