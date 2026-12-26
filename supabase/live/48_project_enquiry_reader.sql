-- Step 48: project enquiry reader (BOQ and specification read by the AI, priced at each item's size). Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270211100000') then raise exception 'Step already run: 20270211100000_project_enquiry_reader.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Project enquiry reader (GM, 26 Dec 2026).
--
-- Hotels, cafés and architects send a BOQ (item list) and a spec book (FF&E specification) with tens of items. Only the MD
-- and one senior person could read them and price them. This lets any salesperson:
--  1. Make a project enquiry and attach the client's files (BOQ Excel, spec PDF, finishes PDF).
--  2. Press "Read the files": the AI reads every item (code, name, where, quantity, size, finish, materials) and the general
--     requirements, and suggests our closest catalogue product for each.
--  3. Each item is priced at its own size by the size pricing of Step 46 (catalogue price × cost difference). Items that
--     cannot be priced that way are marked "needs Costing"; lights, pots, rugs and the like are marked "buy in".
--  4. The salesperson checks the list, changes the product or quantity where needed, and makes one quote from it. Items
--     still without a price go to Costing in one go, each with the client's item code, size and finish.
-- Salespeople see prices only, never costs. Additive. No SalaryBox table is touched.

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.attachment_entity_types (entity_type, module_code, table_name) values ('project_enquiry', 'sales.quotes', null)
on conflict (entity_type) do nothing;

insert into public.os_settings (key, value, description) values
  ('sales.enquiry_reader_daily', '10', 'How many times one person may have the AI read project enquiry files in a day')
on conflict (key) do nothing;

create table if not exists public.project_enquiries (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  client_name text,
  city text,
  segment_code text not null default 'hospitality',
  brand_id uuid references public.brands(id),
  collaborator_id uuid references public.contacts(id) on delete set null,
  lead_id uuid references public.leads(id) on delete set null,
  quote_id uuid references public.quotes(id) on delete set null,
  owner_id uuid references public.profiles(id) on delete set null default auth.uid(),
  status text not null default 'new' check (status in ('new', 'review', 'quote_made', 'cancelled')),
  summary jsonb not null default '{}',
  notes text,
  read_at timestamptz,
  read_model text,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.project_enquiries enable row level security;
revoke all on public.project_enquiries from anon, authenticated;

create table if not exists public.project_enquiry_items (
  id uuid primary key default gen_random_uuid(),
  enquiry_id uuid not null references public.project_enquiries(id) on delete cascade,
  sort int not null default 0,
  item_code text,
  name text not null,
  location text,
  qty numeric(12,2) not null default 1,
  unit text,
  dims jsonb not null default '{}',
  dims_text text,
  finish text,
  materials text,
  notes text,
  kind text not null default 'make' check (kind in ('make', 'buy_in', 'joinery', 'custom')),
  page text,
  product_id uuid references public.products(id) on delete set null,
  match_note text,
  price_status text not null default 'no_match'
    check (price_status in ('same', 'ok', 'estimate', 'needs_costing', 'no_match', 'buy_in', 'manual')),
  price_message text,
  unit_mrp numeric(14,2),
  change_pct numeric(8,1),
  include boolean not null default true,
  checked boolean not null default false,
  costing_request_id uuid references public.costing_requests(id) on delete set null,
  updated_at timestamptz not null default now()
);
create index if not exists project_enquiry_items_enq on public.project_enquiry_items (enquiry_id, sort);
alter table public.project_enquiry_items enable row level security;
revoke all on public.project_enquiry_items from anon, authenticated;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_penq_can(e public.project_enquiries, p_edit boolean default false)
returns boolean language sql stable security definer set search_path = public as $$
  select public.os_sales_staff() and (
    e.owner_id = auth.uid() or e.created_by = auth.uid() or public.os_is_top_exec() or public.os_my_role_code() = 'sales_head'
    or (e.owner_id is not null and public.os_is_manager_of(auth.uid(), e.owner_id))
    or (not p_edit and public.os_permission_scope('sales.quotes', 'view') = 'all'));
$$;

create or replace view public.project_enquiry_list as
select e.id, e.title, e.client_name, e.city, e.segment_code, e.brand_id, e.collaborator_id, c.name as collaborator_name,
       e.lead_id, e.quote_id, q.number as quote_number, e.owner_id, p.full_name as owner_name, e.status, e.summary, e.notes,
       e.read_at, e.created_at, e.updated_at,
       (select count(*) from public.project_enquiry_items i where i.enquiry_id = e.id) as items,
       (select coalesce(sum(i.qty), 0) from public.project_enquiry_items i where i.enquiry_id = e.id) as pieces,
       (select count(*) from public.project_enquiry_items i where i.enquiry_id = e.id and i.include and i.price_status in ('same', 'ok', 'manual')) as priced,
       (select coalesce(sum(i.qty * i.unit_mrp), 0) from public.project_enquiry_items i where i.enquiry_id = e.id and i.include and i.unit_mrp is not null) as value,
       public.os_penq_can(e, true) as can_edit
from public.project_enquiries e
left join public.contacts c on c.id = e.collaborator_id
left join public.quotes q on q.id = e.quote_id
left join public.profiles p on p.id = e.owner_id
where public.os_penq_can(e, false);

create or replace view public.project_enquiry_item_list as
select i.*, pr.name as product_name, pr.code as product_code, pr.image_path as product_image, pr.dims as product_dims, pr.mrp as catalogue_mrp,
       cr.number as costing_number, cr.status as costing_status
from public.project_enquiry_items i
join public.project_enquiries e on e.id = i.enquiry_id
left join public.products pr on pr.id = i.product_id
left join public.costing_requests cr on cr.id = i.costing_request_id
where public.os_penq_can(e, false);

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_penq_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; e public.project_enquiries;
begin
  if not public.os_sales_staff() then raise exception 'Only the sales team makes project enquiries' using errcode = '42501'; end if;
  if nullif(btrim(p->>'title'), '') is null then raise exception 'Name the project, e.g. "Marjan Café, Mumbai"'; end if;
  if coalesce(nullif(p->>'segment_code', ''), 'hospitality') not in (select code from public.sales_segments) then raise exception 'Unknown segment'; end if;
  if v_id is null then
    insert into public.project_enquiries (title, client_name, city, segment_code, brand_id, collaborator_id, lead_id, notes)
    values (btrim(p->>'title'), nullif(btrim(p->>'client_name'), ''), nullif(btrim(p->>'city'), ''), coalesce(nullif(p->>'segment_code', ''), 'hospitality'),
            coalesce(nullif(p->>'brand_id', '')::uuid, (select id from public.brands where code = 'MS')), nullif(p->>'collaborator_id', '')::uuid,
            nullif(p->>'lead_id', '')::uuid, nullif(btrim(p->>'notes'), ''))
    returning id into v_id;
    return v_id;
  end if;
  select * into e from public.project_enquiries where id = v_id for update;
  if e.id is null or not public.os_penq_can(e, true) then raise exception 'Only the owner or their manager can change this' using errcode = '42501'; end if;
  update public.project_enquiries set
    title = btrim(p->>'title'),
    client_name = case when p ? 'client_name' then nullif(btrim(p->>'client_name'), '') else client_name end,
    city = case when p ? 'city' then nullif(btrim(p->>'city'), '') else city end,
    segment_code = coalesce(nullif(p->>'segment_code', ''), segment_code),
    collaborator_id = case when p ? 'collaborator_id' then nullif(p->>'collaborator_id', '')::uuid else collaborator_id end,
    notes = case when p ? 'notes' then nullif(btrim(p->>'notes'), '') else notes end,
    status = case when p->>'status' = 'cancelled' then 'cancelled' else status end,
    updated_at = now()
  where id = v_id;
  return v_id;
end;
$$;

-- Price one item at its size (internal)
create or replace function public.os_penq_price(p_item uuid)
returns void language plpgsql security definer set search_path = public as $$
declare i public.project_enquiry_items; q jsonb; v_dims jsonb;
begin
  select * into i from public.project_enquiry_items where id = p_item for update;
  if i.id is null or i.price_status = 'manual' then return; end if;
  if i.kind = 'buy_in' and i.product_id is null then
    update public.project_enquiry_items set price_status = 'buy_in', unit_mrp = null, price_message = 'Not our product. Buy in or leave out.', change_pct = null, updated_at = now() where id = p_item;
    return;
  end if;
  if i.product_id is null then
    update public.project_enquiry_items set price_status = 'no_match', unit_mrp = null, change_pct = null,
      price_message = 'No close product. Pick one, or send to Costing.', updated_at = now() where id = p_item;
    return;
  end if;
  v_dims := public.os_size_clean(i.dims);
  if v_dims = '{}' then v_dims := public.os_size_clean((select dims from public.products where id = i.product_id)); end if;
  q := public.os_size_quote(i.product_id, v_dims);
  update public.project_enquiry_items set
    price_status = case q->>'status' when 'same' then 'same' when 'ok' then 'ok' when 'estimate' then 'estimate' else 'needs_costing' end,
    unit_mrp = case when q->>'status' in ('same', 'ok', 'estimate') then nullif(q->>'mrp', '')::numeric end,
    change_pct = nullif(q->>'change_pct', '')::numeric,
    price_message = case q->>'status' when 'same' then 'Catalogue size and price'
                      when 'ok' then 'Priced at this size from the cost sheet'
                      when 'estimate' then 'Estimate: Costing has not checked the size rules of this product yet'
                      else coalesce(q->>'message', 'Too different from the catalogue size. Send to Costing.') end,
    updated_at = now()
  where id = p_item;
end;
$$;

-- What the AI read: replaces the item list (before a quote is made) and prices every item
create or replace function public.os_penq_items_load(p_id uuid, p_items jsonb, p_summary jsonb, p_model text default null)
returns int language plpgsql security definer set search_path = public as $$
declare e public.project_enquiries; it jsonb; v_sort int := 0; v_item uuid; v_prod uuid; n int := 0; v_kind text;
begin
  select * into e from public.project_enquiries where id = p_id for update;
  if e.id is null or not public.os_penq_can(e, true) then raise exception 'Only the owner or their manager can do this' using errcode = '42501'; end if;
  if e.status in ('quote_made', 'cancelled') then raise exception 'The quote is already made from this enquiry'; end if;
  if jsonb_typeof(p_items) <> 'array' then raise exception 'No items read'; end if;
  delete from public.project_enquiry_items where enquiry_id = p_id;
  for it in select x from jsonb_array_elements(p_items) x loop
    v_sort := v_sort + 10;
    v_prod := null;
    if nullif(it->>'product_code', '') is not null then
      select id into v_prod from public.products where (code = it->>'product_code' or id::text = it->>'product_code') and is_catalogue and not archived limit 1;
    end if;
    v_kind := case when it->>'kind' in ('make', 'buy_in', 'joinery', 'custom') then it->>'kind' else 'make' end;
    insert into public.project_enquiry_items (enquiry_id, sort, item_code, name, location, qty, unit, dims, dims_text, finish, materials, notes,
                                              kind, page, product_id, match_note, include)
    values (p_id, v_sort, nullif(btrim(it->>'item_code'), ''), coalesce(nullif(btrim(it->>'name'), ''), 'Item'), nullif(btrim(it->>'location'), ''),
            greatest(coalesce(public.os_num(it->>'qty'), 1), 0.01), nullif(btrim(it->>'unit'), ''), public.os_size_clean(coalesce(it->'dims', '{}')),
            nullif(btrim(it->>'dims_text'), ''), nullif(btrim(it->>'finish'), ''), nullif(btrim(it->>'materials'), ''), nullif(btrim(it->>'notes'), ''),
            v_kind, nullif(btrim(it->>'page'), ''), v_prod, nullif(btrim(it->>'match_note'), ''), v_kind <> 'buy_in')
    returning id into v_item;
    perform public.os_penq_price(v_item);
    n := n + 1;
  end loop;
  update public.project_enquiries set summary = coalesce(p_summary, '{}'), status = 'review', read_at = now(), read_model = p_model, updated_at = now()
  where id = p_id;
  return n;
end;
$$;

create or replace function public.os_penq_item_save(p_item uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare i public.project_enquiry_items; e public.project_enquiries; v_reprice boolean := false;
begin
  select * into i from public.project_enquiry_items where id = p_item for update;
  select * into e from public.project_enquiries where id = i.enquiry_id;
  if e.id is null or not public.os_penq_can(e, true) then raise exception 'Only the owner or their manager can do this' using errcode = '42501'; end if;
  if e.status in ('quote_made', 'cancelled') then raise exception 'The quote is already made; change it on the quote'; end if;
  if p ? 'kind' and p->>'kind' not in ('make', 'buy_in', 'joinery', 'custom') then raise exception 'Unknown kind'; end if;
  if p ? 'product_id' and nullif(p->>'product_id', '') is not null
     and not exists (select 1 from public.products where id = (p->>'product_id')::uuid and is_catalogue and not archived) then
    raise exception 'Pick a catalogue product';
  end if;
  if p ? 'unit_mrp' and nullif(p->>'unit_mrp', '') is not null and public.os_num(p->>'unit_mrp') <= 0 then raise exception 'Enter a price above zero'; end if;
  v_reprice := (p ? 'product_id') or (p ? 'dims') or (p ? 'kind') or (p ? 'unit_mrp' and nullif(p->>'unit_mrp', '') is null);
  update public.project_enquiry_items set
    name = coalesce(nullif(btrim(p->>'name'), ''), name),
    qty = case when p ? 'qty' then greatest(coalesce(public.os_num(p->>'qty'), qty), 0.01) else qty end,
    dims = case when p ? 'dims' then public.os_size_clean(p->'dims') else dims end,
    finish = case when p ? 'finish' then nullif(btrim(p->>'finish'), '') else finish end,
    notes = case when p ? 'notes' then nullif(btrim(p->>'notes'), '') else notes end,
    kind = coalesce(nullif(p->>'kind', ''), kind),
    product_id = case when p ? 'product_id' then nullif(p->>'product_id', '')::uuid else product_id end,
    include = case when p ? 'include' then (p->>'include')::boolean else include end,
    checked = case when p ? 'checked' then (p->>'checked')::boolean else checked end,
    price_status = case when p ? 'unit_mrp' and nullif(p->>'unit_mrp', '') is not null then 'manual'
                        when v_reprice then 'no_match' else price_status end,
    unit_mrp = case when p ? 'unit_mrp' and nullif(p->>'unit_mrp', '') is not null then public.os_num(p->>'unit_mrp') else unit_mrp end,
    price_message = case when p ? 'unit_mrp' and nullif(p->>'unit_mrp', '') is not null
                         then 'Price typed by ' || coalesce((select full_name from public.profiles where id = auth.uid()), 'sales') else price_message end,
    updated_at = now()
  where id = p_item;
  if v_reprice and not (p ? 'unit_mrp' and nullif(p->>'unit_mrp', '') is not null) then perform public.os_penq_price(p_item); end if;
end;
$$;

-- The enquiry gets a lead (made from the client name the first time)
create or replace function public.os_penq_lead(p_id uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare e public.project_enquiries; v_contact uuid; v_lead uuid;
begin
  select * into e from public.project_enquiries where id = p_id for update;
  if e.lead_id is not null then return e.lead_id; end if;
  insert into public.contacts (kind, is_company, name, city, lead_source)
  values ('customer', true, coalesce(e.client_name, e.title), e.city, case when e.collaborator_id is not null then 'architect' else 'other' end)
  returning id into v_contact;
  insert into public.leads (title, contact_id, owner_id, brand_id, segment_code, source_code, stage_code, kind, city, expected_value,
                            next_followup_at, created_by, architect_contact_id)
  values (e.title, v_contact, coalesce(e.owner_id, auth.uid()), e.brand_id, e.segment_code,
          case when e.collaborator_id is not null then 'architect' else 'other' end, 'qualified', 'lead', e.city,
          (select nullif(sum(qty * unit_mrp), 0) from public.project_enquiry_items where enquiry_id = p_id and include and unit_mrp is not null),
          now() + interval '1 day', auth.uid(), e.collaborator_id)
  returning id into v_lead;
  update public.project_enquiries set lead_id = v_lead, updated_at = now() where id = p_id;
  return v_lead;
end;
$$;

-- Send every included item without a firm price to Costing, one request per item
create or replace function public.os_penq_ask_costing(p_id uuid)
returns int language plpgsql security definer set search_path = public as $$
declare e public.project_enquiries; i record; v_lead uuid; v_cr uuid; n int := 0;
begin
  select * into e from public.project_enquiries where id = p_id;
  if e.id is null or not public.os_penq_can(e, true) then raise exception 'Only the owner or their manager can do this' using errcode = '42501'; end if;
  v_lead := public.os_penq_lead(p_id);
  for i in select x.*, pr.name as product_name from public.project_enquiry_items x left join public.products pr on pr.id = x.product_id
           where x.enquiry_id = p_id and x.include and x.costing_request_id is null
             and x.price_status in ('estimate', 'needs_costing', 'no_match') order by x.sort loop
    v_cr := public.os_costing_request_create(jsonb_build_object(
      'title', concat_ws(' · ', i.item_code, i.name), 'lead_id', v_lead, 'quote_id', e.quote_id, 'brand_id', e.brand_id,
      'base_product_id', i.product_id, 'similar_to', i.product_name, 'dims', i.dims, 'qty', i.qty,
      'notes', concat_ws(E'\n', 'From project enquiry ' || e.title, nullif('Size: ' || coalesce(i.dims_text, ''), 'Size: '),
                         nullif('Finish: ' || coalesce(i.finish, ''), 'Finish: '), nullif('Materials: ' || coalesce(i.materials, ''), 'Materials: '),
                         i.notes, nullif('Spec page ' || coalesce(i.page, ''), 'Spec page '))));
    update public.project_enquiry_items set costing_request_id = v_cr, updated_at = now() where id = i.id;
    n := n + 1;
  end loop;
  return n;
end;
$$;

-- One quote from the checked list. Lines priced at a new size get their own cost sheet (as "Use this price" does).
create or replace function public.os_penq_make_quote(p_id uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare e public.project_enquiries; i record; v_lead uuid; v_q uuid; v_sort int := 0; u jsonb; v_sheet uuid; v_dims jsonb; v_note text;
begin
  select * into e from public.project_enquiries where id = p_id for update;
  if e.id is null or not public.os_penq_can(e, true) then raise exception 'Only the owner or their manager can do this' using errcode = '42501'; end if;
  if e.status = 'quote_made' and e.quote_id is not null then return e.quote_id; end if;
  if e.status <> 'review' then raise exception 'Read the files first'; end if;
  if not exists (select 1 from public.project_enquiry_items where enquiry_id = p_id and include) then raise exception 'Tick at least one item to quote'; end if;
  v_lead := public.os_penq_lead(p_id);
  v_q := public.os_quote_create(v_lead, 'primary', e.brand_id);
  for i in select x.*, pr.name as product_name, pr.brand_id as product_brand, pr.gst_rate as product_gst, pr.dims as product_dims
           from public.project_enquiry_items x left join public.products pr on pr.id = x.product_id
           where x.enquiry_id = p_id and x.include order by x.sort loop
    v_sort := v_sort + 10;
    v_sheet := null;
    v_dims := case when i.dims = '{}' then coalesce(i.product_dims, '{}') else i.dims end;
    if i.price_status = 'ok' then
      u := public.os_size_use(i.product_id, i.dims);
      v_sheet := nullif(u->>'sheet_id', '')::uuid;
    end if;
    if i.product_id is not null and i.dims <> '{}' and i.price_status <> 'same' then
      v_dims := v_dims || jsonb_build_object('why', 'Size from the client''s specification' || coalesce(' (' || i.item_code || ')', ''));
    end if;
    v_note := nullif(concat_ws('. ', i.item_code, nullif(i.finish, ''), nullif(i.materials, ''),
                case when i.price_status in ('estimate', 'needs_costing', 'no_match') then 'Price to be confirmed by Costing' end), '');
    insert into public.quote_lines (quote_id, sort, line_kind, product_id, brand_id, description, qty, unit_mrp, discount_pct, amount, dims,
                                    placement, customisation_required, customisation_note, gst_rate, cost_sheet_id, costing_request_id, mrp_overridden)
    values (v_q, v_sort, 'product', i.product_id, coalesce(i.product_brand, e.brand_id),
            coalesce(i.product_name, i.name) || case when i.product_name is not null and i.product_name <> i.name then ' (' || i.name || ')' else '' end,
            i.qty, i.unit_mrp, 0, case when i.unit_mrp is null then null else round(i.qty * i.unit_mrp, 0) end, v_dims, i.location,
            v_note is not null, v_note, coalesce(i.product_gst, 18), v_sheet, i.costing_request_id, i.price_status = 'manual');
  end loop;
  perform public.os_quote_recalc(v_q);
  update public.costing_requests set quote_id = v_q where id in (select costing_request_id from public.project_enquiry_items where enquiry_id = p_id) and quote_id is null;
  update public.project_enquiries set quote_id = v_q, status = 'quote_made', updated_at = now() where id = p_id;
  insert into public.lead_activities (lead_id, kind, body, created_by)
  values (v_lead, 'note', 'Quote made from the project enquiry "' || e.title || '" (' || (select count(*) from public.project_enquiry_items where enquiry_id = p_id and include) || ' items)', auth.uid());
  return v_q;
end;
$$;

-- For the AI reader (server, signed in as the person): the catalogue to match against and today's use
create or replace function public.os_penq_reader_context(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare e public.project_enquiries;
begin
  select * into e from public.project_enquiries where id = p_id;
  if e.id is null or not public.os_penq_can(e, true) then raise exception 'Only the owner or their manager can do this' using errcode = '42501'; end if;
  return jsonb_build_object(
    'limit', public.os_setting_num('sales.enquiry_reader_daily', 10),
    'catalogue', coalesce((select jsonb_agg(jsonb_build_object('ref', coalesce(p.code, p.id::text), 'name', p.name, 'category', pc.name, 'dims', p.dims) order by p.use_count desc nulls last)
      from (select * from public.products where is_catalogue and not archived order by use_count desc nulls last limit 900) p
      left join public.product_categories pc on pc.id = p.category_id), '[]'));
end;
$$;

revoke all on function public.os_penq_can(public.project_enquiries, boolean), public.os_penq_price(uuid), public.os_penq_lead(uuid) from public, anon, authenticated;
grant execute on function public.os_penq_can(public.project_enquiries, boolean) to authenticated;
revoke all on function public.os_penq_save(jsonb), public.os_penq_items_load(uuid, jsonb, jsonb, text), public.os_penq_item_save(uuid, jsonb),
  public.os_penq_ask_costing(uuid), public.os_penq_make_quote(uuid), public.os_penq_reader_context(uuid) from public, anon;
grant execute on function public.os_penq_save(jsonb), public.os_penq_items_load(uuid, jsonb, jsonb, text), public.os_penq_item_save(uuid, jsonb),
  public.os_penq_ask_costing(uuid), public.os_penq_make_quote(uuid), public.os_penq_reader_context(uuid) to authenticated;
grant select on public.project_enquiry_list, public.project_enquiry_item_list to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270211100000', 'project_enquiry_reader');
commit;
-- Catalogue products the reader can match against, and how many can be priced at a new size
select count(*) as catalogue_products, count(*) filter (where public.os_size_base_sheet(id) is not null) as with_cost_sheet from public.products where is_catalogue and not archived;
