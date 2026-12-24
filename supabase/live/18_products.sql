-- Step 18: the Products area (GM request, 24 Dec 2026).
-- Adds the product approval flow, extra photos, price proposals and product history. Existing products keep their
-- data; 614 catalogue products become 'in the catalogue', one-off quote items 'retired'. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270124160000') then raise exception 'Step already run: 20270124160000_products.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Products area (GM request, 24 Dec 2026): one place to add, edit and look after every product.
-- Design and Marketing add and edit; a new product and every price change wait for the GM or MD.
-- Products change only through the functions below (no direct writes), so nobody can skip the approval.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. A product's life: draft → waiting for approval → in the catalogue → retired
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.products add column if not exists status text not null default 'active'
  check (status in ('draft', 'to_approve', 'active', 'retired'));
update public.products set status = 'retired' where archived and status = 'active';
alter table public.products add column if not exists proposed_mrp numeric(12,2) check (proposed_mrp is null or proposed_mrp > 0);
alter table public.products add column if not exists spec_text text;          -- default spec printed on quotes
alter table public.products add column if not exists lead_days int check (lead_days is null or lead_days between 0 and 365);
alter table public.products add column if not exists created_by uuid references public.profiles(id) on delete set null;
alter table public.products add column if not exists submitted_by uuid references public.profiles(id) on delete set null;
alter table public.products add column if not exists submitted_at timestamptz;
alter table public.products add column if not exists decided_by uuid references public.profiles(id) on delete set null;
alter table public.products add column if not exists decided_at timestamptz;
alter table public.products add column if not exists decision_note text;
create index if not exists products_status on public.products (status) where status in ('draft', 'to_approve');

-- More than one photo per product; the first is the main photo (products.image_path)
create table if not exists public.product_photos (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  path text not null,
  caption text,
  sort int not null default 0,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists product_photos_product on public.product_photos (product_id, sort);

-- What happened to a product, in plain words
create table if not exists public.product_events (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  kind text not null,
  note text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists product_events_product on public.product_events (product_id, created_at desc);

alter table public.product_photos enable row level security;
alter table public.product_events enable row level security;
revoke all on public.product_photos, public.product_events from anon, authenticated;
grant select on public.product_photos, public.product_events to authenticated;
drop policy if exists "Read: catalogue viewers" on public.product_photos;
create policy "Read: catalogue viewers" on public.product_photos for select to authenticated
  using (public.os_has_permission('catalogue', 'view'));
drop policy if exists "Read: catalogue viewers" on public.product_events;
create policy "Read: catalogue viewers" on public.product_events for select to authenticated
  using (public.os_has_permission('catalogue', 'view'));

-- Products, collections and categories change only through the functions below
do $$
declare t text;
begin
  foreach t in array array['products', 'collections', 'product_categories']
  loop
    execute format('drop policy if exists "Change: catalogue editors" on public.%I', t);
    execute format('revoke insert, update, delete on public.%I from authenticated', t);
  end loop;
end $$;

drop trigger if exists os_audit on public.products;
create trigger os_audit after insert or update or delete on public.products
  for each row execute function public.os_audit_trigger();

-- Price changes: Design, Marketing or Costing may propose; the GM or MD decides
alter table public.product_price_changes drop constraint if exists product_price_changes_status_check;
alter table public.product_price_changes add constraint product_price_changes_status_check
  check (status in ('proposed', 'scheduled', 'applied', 'cancelled', 'declined'));

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('catalogue.product_to_approve', 'catalogue', 'New product to approve', 'A new product is waiting for the GM or MD', false, 60),
  ('catalogue.product_decided', 'catalogue', 'Product approved or sent back', 'The GM or MD decided on a product you sent', false, 61),
  ('catalogue.price_to_approve', 'catalogue', 'Price change to approve', 'A new MRP is waiting for the GM or MD', false, 62),
  ('catalogue.price_decided', 'catalogue', 'Price change decided', 'The GM or MD decided on a price you proposed', false, 63)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.e, r.t, r.v, r.c::text[]
from (values
  ('catalogue.product_to_approve', 'role', 'gm', '{in_app,push}'),
  ('catalogue.price_to_approve', 'role', 'gm', '{in_app,push}'),
  ('catalogue.product_decided', 'owner', null, '{in_app,push}'),
  ('catalogue.price_decided', 'owner', null, '{in_app,push}')
) r(e, t, v, c)
where not exists (select 1 from public.notification_rules n where n.event_key = r.e and n.audience_type = r.t);

-- The Products area opens with its own switch (off until the GM turns it on)
insert into public.os_feature_flags (key, name, description) values
  ('module_products', 'Products', 'Product list, product pages, new products and GM approval')
on conflict (key) do nothing;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Who may do what
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_product_editor()
returns boolean language sql stable security definer set search_path = public
as $$ select coalesce(public.os_has_permission('catalogue', 'edit'), false) or public.os_is_top_exec(); $$;

create or replace function public.os_product_event(p_product uuid, p_kind text, p_note text)
returns void language sql security definer set search_path = public
as $$ insert into public.product_events (product_id, kind, note, created_by) values (p_product, p_kind, p_note, auth.uid()); $$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Add and edit
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_product_save(p_id uuid, p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  pr public.products;
  v_id uuid := p_id;
  v_code text;
  v_changed text[] := '{}';
  k text;
begin
  if not public.os_product_editor() then raise exception 'Only Design or Marketing add and change products' using errcode = '42501'; end if;
  if p ? 'name' and nullif(btrim(p->>'name'), '') is null then raise exception 'Give the product a name'; end if;
  if p ? 'code' and nullif(btrim(p->>'code'), '') is not null then
    v_code := upper(regexp_replace(btrim(p->>'code'), '\s+', '-', 'g'));
    if exists (select 1 from public.products where code = v_code and id is distinct from p_id) then
      raise exception 'Code % is already used by another product', v_code;
    end if;
  end if;

  if p_id is null then
    if nullif(btrim(p->>'name'), '') is null then raise exception 'Give the product a name'; end if;
    insert into public.products (name, code, status, is_catalogue, source, product_type, created_by, updated_by)
    values (btrim(p->>'name'), v_code, 'draft', false, 'manual', coalesce(nullif(p->>'product_type', ''), 'made'), auth.uid(), auth.uid())
    returning id into v_id;
    perform public.os_product_event(v_id, 'created', 'Started as a draft');
  end if;
  select * into pr from public.products where id = v_id for update;
  if not found then raise exception 'Product not found'; end if;
  if p ? 'mrp' and pr.status = 'active' then raise exception 'Change the price with "Propose a new MRP"; the GM approves it'; end if;

  update public.products set
    name = case when p ? 'name' then btrim(p->>'name') else name end,
    code = case when p ? 'code' then v_code else code end,
    description = case when p ? 'description' then nullif(btrim(p->>'description'), '') else description end,
    spec_text = case when p ? 'spec_text' then nullif(btrim(p->>'spec_text'), '') else spec_text end,
    brand_id = case when p ? 'brand_id' then nullif(p->>'brand_id', '')::uuid else brand_id end,
    series_id = case when p ? 'series_id' then nullif(p->>'series_id', '')::uuid else series_id end,
    collection_id = case when p ? 'collection_id' then nullif(p->>'collection_id', '')::uuid else collection_id end,
    category_id = case when p ? 'category_id' then nullif(p->>'category_id', '')::uuid else category_id end,
    product_type = case when p ? 'product_type' then coalesce(nullif(p->>'product_type', ''), 'made') else product_type end,
    hsn_code = case when p ? 'hsn_code' then nullif(btrim(p->>'hsn_code'), '') else hsn_code end,
    gst_rate = case when p ? 'gst_rate' then coalesce(nullif(p->>'gst_rate', '')::numeric, 18) else gst_rate end,
    price_includes_gst = case when p ? 'price_includes_gst' then coalesce((p->>'price_includes_gst')::boolean, true) else price_includes_gst end,
    dims = case when p ? 'dims' then coalesce(p->'dims', '{}') else dims end,
    lead_days = case when p ? 'lead_days' then nullif(p->>'lead_days', '')::int else lead_days end,
    proposed_mrp = case when p ? 'mrp' then nullif(p->>'mrp', '')::numeric else proposed_mrp end,
    updated_by = auth.uid(), updated_at = now()
  where id = v_id;

  if p_id is not null then
    foreach k in array array['name', 'code', 'description', 'spec_text', 'brand_id', 'series_id', 'collection_id', 'category_id',
                             'product_type', 'hsn_code', 'gst_rate', 'dims', 'lead_days', 'mrp'] loop
      if p ? k then v_changed := v_changed || replace(replace(replace(k, '_id', ''), 'spec_text', 'quote spec'), '_', ' '); end if;
    end loop;
    if cardinality(v_changed) > 0 then perform public.os_product_event(v_id, 'edited', 'Changed ' || array_to_string(v_changed, ', ')); end if;
  end if;
  return v_id;
end;
$$;

-- Photos in order; the first becomes the main photo shown everywhere
create or replace function public.os_product_photos_save(p_id uuid, p_photos jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare v_first text;
begin
  if not public.os_product_editor() then raise exception 'Only Design or Marketing change product photos' using errcode = '42501'; end if;
  if not exists (select 1 from public.products where id = p_id) then raise exception 'Product not found'; end if;
  delete from public.product_photos where product_id = p_id;
  insert into public.product_photos (product_id, path, caption, sort, created_by)
  select p_id, x->>'path', nullif(btrim(x->>'caption'), ''), (o - 1)::int, auth.uid()
  from jsonb_array_elements(coalesce(p_photos, '[]')) with ordinality t(x, o)
  where nullif(x->>'path', '') is not null;
  select path into v_first from public.product_photos where product_id = p_id order by sort limit 1;
  update public.products set image_path = v_first, updated_by = auth.uid(), updated_at = now() where id = p_id;
  perform public.os_product_event(p_id, 'photos', jsonb_array_length(coalesce(p_photos, '[]')) || ' photo(s)');
end;
$$;

-- Which finish choices the product takes (fabric, rope, powder coat…)
create or replace function public.os_product_slots_save(p_id uuid, p_keys text[])
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_product_editor() then raise exception 'Only Design or Marketing change products' using errcode = '42501'; end if;
  delete from public.product_material_slots where product_id = p_id;
  insert into public.product_material_slots (product_id, slot_key)
  select p_id, k from unnest(coalesce(p_keys, '{}')) k where exists (select 1 from public.material_slots m where m.key = k)
  on conflict do nothing;
  perform public.os_product_event(p_id, 'materials', 'Finish choices updated');
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Approval
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_product_submit(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare pr public.products;
begin
  if not public.os_product_editor() then raise exception 'Only Design or Marketing send products for approval' using errcode = '42501'; end if;
  select * into pr from public.products where id = p_id for update;
  if not found then raise exception 'Product not found'; end if;
  if pr.status <> 'draft' then raise exception 'Only a draft can be sent for approval'; end if;
  if pr.brand_id is null then raise exception 'Choose the brand first'; end if;
  if pr.category_id is null then raise exception 'Choose the category first'; end if;
  if pr.image_path is null then raise exception 'Add at least one photo first'; end if;
  if coalesce(pr.proposed_mrp, pr.mrp) is null then raise exception 'Enter the MRP first'; end if;
  if pr.code is null then
    update public.products set code = public.os_product_code_suggest(pr.brand_id, pr.name) where id = p_id;
  end if;
  update public.products set status = 'to_approve', submitted_by = auth.uid(), submitted_at = now(), decision_note = null
  where id = p_id;
  perform public.os_product_event(p_id, 'submitted', 'Sent to the GM for approval');
  perform public.os_notify('catalogue.product_to_approve', 'New product to approve · ' || pr.name,
    'MRP ₹' || coalesce(pr.proposed_mrp, pr.mrp)::text, '/products/' || p_id, null, 'product', p_id);
end;
$$;

create or replace function public.os_product_decide(p_id uuid, p_approve boolean, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare pr public.products;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD approve new products' using errcode = '42501'; end if;
  select * into pr from public.products where id = p_id for update;
  if not found then raise exception 'Product not found'; end if;
  if pr.status <> 'to_approve' then raise exception 'This product is not waiting for approval'; end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Say what to change'; end if;
  if p_approve then
    update public.products set status = 'active', is_catalogue = true, archived = false,
      mrp = coalesce(proposed_mrp, mrp), proposed_mrp = null,
      decided_by = auth.uid(), decided_at = now(), decision_note = nullif(btrim(p_note), '')
    where id = p_id;
    insert into public.product_price_changes (product_id, old_mrp, new_mrp, effective_on, status, note, created_by, applied_at, updated_by)
    values (p_id, null, coalesce(pr.proposed_mrp, pr.mrp), current_date, 'applied', 'First price, approved with the product',
            coalesce(pr.submitted_by, auth.uid()), now(), auth.uid());
    perform public.os_product_event(p_id, 'approved', coalesce('Approved · ' || nullif(btrim(p_note), ''), 'Approved; now in the catalogue'));
  else
    update public.products set status = 'draft', decided_by = auth.uid(), decided_at = now(), decision_note = btrim(p_note)
    where id = p_id;
    perform public.os_product_event(p_id, 'returned', 'Sent back: ' || btrim(p_note));
  end if;
  perform public.os_notify('catalogue.product_decided',
    case when p_approve then 'Product approved · ' else 'Product sent back · ' end || pr.name,
    coalesce(nullif(btrim(p_note), ''), case when p_approve then 'It is now in the catalogue' end),
    '/products/' || p_id, pr.submitted_by, 'product', p_id);
end;
$$;

create or replace function public.os_product_retire(p_id uuid, p_retire boolean, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare pr public.products;
begin
  select * into pr from public.products where id = p_id for update;
  if not found then raise exception 'Product not found'; end if;
  if p_retire then
    if not public.os_product_editor() then raise exception 'Only Design or Marketing retire products' using errcode = '42501'; end if;
    if nullif(btrim(p_note), '') is null then raise exception 'Say why it is retired'; end if;
    update public.products set status = 'retired', archived = true where id = p_id;
    perform public.os_product_event(p_id, 'retired', btrim(p_note));
  else
    if not public.os_is_top_exec() then raise exception 'Only the GM or MD bring a product back' using errcode = '42501'; end if;
    update public.products set status = case when is_catalogue then 'active' else 'draft' end, archived = false where id = p_id;
    perform public.os_product_event(p_id, 'restored', coalesce(nullif(btrim(p_note), ''), 'Back in the catalogue'));
  end if;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Price changes: propose, then the GM or MD decides (the GM's own change goes straight on)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_price_change_propose(p_product uuid, p_new_mrp numeric, p_effective date default null,
                                                        p_note text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  pr public.products;
  v_id uuid;
  v_on date := coalesce(p_effective, current_date + public.os_cset('costing.price_change_days', 7)::int);
begin
  if public.os_is_top_exec() then return public.os_price_change_schedule(p_product, p_new_mrp, v_on, null, p_note); end if;
  if not (public.os_product_editor() or coalesce(public.os_has_permission('costing', 'edit'), false)) then
    raise exception 'Only Design, Marketing or Costing propose prices' using errcode = '42501';
  end if;
  select * into pr from public.products where id = p_product;
  if not found then raise exception 'Product not found'; end if;
  if pr.status <> 'active' then raise exception 'Set the price on the draft; the GM approves it with the product'; end if;
  if p_new_mrp is null or p_new_mrp <= 0 then raise exception 'Enter the new MRP'; end if;
  if nullif(btrim(p_note), '') is null then raise exception 'Say why the price should change'; end if;
  update public.product_price_changes set status = 'cancelled', cancelled_by = auth.uid()
  where product_id = p_product and status = 'proposed';
  insert into public.product_price_changes (product_id, old_mrp, new_mrp, effective_on, status, note, created_by, updated_by)
  values (p_product, pr.mrp, round(p_new_mrp, 0), greatest(v_on, current_date), 'proposed', btrim(p_note), auth.uid(), auth.uid())
  returning id into v_id;
  perform public.os_product_event(p_product, 'price_proposed',
    coalesce('₹' || pr.mrp::text, 'no MRP') || ' → ₹' || round(p_new_mrp, 0) || ' · ' || btrim(p_note));
  perform public.os_notify('catalogue.price_to_approve', 'New MRP to approve · ' || pr.name,
    coalesce('₹' || pr.mrp::text, 'no MRP') || ' → ₹' || round(p_new_mrp, 0), '/products/' || p_product, null, 'product', p_product);
  return v_id;
end;
$$;

create or replace function public.os_price_change_decide(p_id uuid, p_approve boolean, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  c public.product_price_changes;
  pr public.products;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD change MRPs' using errcode = '42501'; end if;
  select * into c from public.product_price_changes where id = p_id for update;
  if not found or c.status <> 'proposed' then raise exception 'This price change is no longer waiting'; end if;
  select * into pr from public.products where id = c.product_id;
  if p_approve then
    update public.product_price_changes set status = 'cancelled', cancelled_by = auth.uid()
    where product_id = c.product_id and status = 'scheduled';
    update public.product_price_changes set status = 'scheduled', old_mrp = pr.mrp,
      effective_on = greatest(c.effective_on, current_date), cancelled_by = auth.uid(), updated_by = auth.uid(),
      note = coalesce(c.note, '') || coalesce(' · ' || nullif(btrim(p_note), ''), '')
    where id = p_id;
    if greatest(c.effective_on, current_date) <= current_date then
      update public.products set mrp = c.new_mrp where id = c.product_id;
      update public.product_price_changes set status = 'applied', applied_at = now() where id = p_id;
    end if;
    perform public.os_product_event(c.product_id, 'price_approved', '₹' || c.new_mrp || ' from ' || to_char(greatest(c.effective_on, current_date), 'DD Mon YYYY'));
  else
    if nullif(btrim(p_note), '') is null then raise exception 'Say why'; end if;
    update public.product_price_changes set status = 'declined', cancelled_by = auth.uid(), note = coalesce(note || ' · ', '') || 'Declined: ' || btrim(p_note)
    where id = p_id;
    perform public.os_product_event(c.product_id, 'price_declined', btrim(p_note));
  end if;
  perform public.os_notify('catalogue.price_decided',
    case when p_approve then 'New MRP approved · ' else 'New MRP declined · ' end || pr.name,
    '₹' || c.new_mrp || coalesce(' · ' || nullif(btrim(p_note), ''), ''), '/products/' || c.product_id, c.created_by, 'product', c.product_id);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Collections and categories
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_collection_save(p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_product_editor() then raise exception 'Only Design or Marketing change collections' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Give the collection a name'; end if;
  if v_id is null then
    insert into public.collections (brand_id, series_id, code, name, tagline, sort, updated_by)
    values ((p->>'brand_id')::uuid, nullif(p->>'series_id', '')::uuid,
            upper(left(regexp_replace(coalesce(nullif(p->>'code', ''), p->>'name'), '[^A-Za-z0-9]', '', 'g'), 10)),
            btrim(p->>'name'), nullif(btrim(p->>'tagline'), ''), coalesce(nullif(p->>'sort', '')::int, 100), auth.uid())
    returning id into v_id;
  else
    update public.collections set name = btrim(p->>'name'), series_id = nullif(p->>'series_id', '')::uuid,
      tagline = nullif(btrim(p->>'tagline'), ''), is_active = coalesce((p->>'is_active')::boolean, is_active),
      updated_by = auth.uid(), updated_at = now()
    where id = v_id;
  end if;
  return v_id;
end;
$$;

create or replace function public.os_category_save(p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_product_editor() then raise exception 'Only Design or Marketing change categories' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Give the category a name'; end if;
  if v_id is null then
    insert into public.product_categories (name, full_name, parent_id, hsn_code, gst_rate, updated_by)
    values (btrim(p->>'name'), btrim(p->>'name'), nullif(p->>'parent_id', '')::uuid, nullif(btrim(p->>'hsn_code'), ''),
            nullif(p->>'gst_rate', '')::numeric, auth.uid())
    returning id into v_id;
  else
    update public.product_categories set name = btrim(p->>'name'), full_name = btrim(p->>'name'),
      hsn_code = nullif(btrim(p->>'hsn_code'), ''), gst_rate = nullif(p->>'gst_rate', '')::numeric,
      is_active = coalesce((p->>'is_active')::boolean, is_active), updated_by = auth.uid(), updated_at = now()
    where id = v_id;
  end if;
  return v_id;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. What the Products area reads
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace view public.product_list as
select p.id, p.code, p.legacy_code, p.name, p.description, p.spec_text, p.status, p.is_catalogue, p.archived,
       p.product_type, p.mrp, p.proposed_mrp, p.price_includes_gst, p.gst_rate, p.hsn_code, p.dims, p.image_path, p.lead_days,
       p.brand_id, b.code as brand_code, b.name as brand_name,
       p.series_id, coalesce(s.display_name, s.name) as series_name,
       p.collection_id, c.name as collection_name,
       p.category_id, coalesce(pc.full_name, pc.name) as category_name,
       p.source, p.created_at, p.updated_at, p.submitted_at, p.decided_at, p.decision_note,
       cp.full_name as created_by_name, sp.full_name as submitted_by_name,
       coalesce(ph.n, 0)::int + case when p.image_path is not null and coalesce(ph.n, 0) = 0 then 1 else 0 end as photos,
       coalesce(q.n, 0)::int as quote_lines, coalesce(o.n, 0)::int as order_lines,
       coalesce(o.qty_year, 0)::numeric as sold_last_year, o.last_ordered,
       pcx.new_mrp as pending_mrp, pcx.effective_on as pending_from, pcx.status as pending_status, pcx.id as pending_id,
       (p.category_id is null or p.collection_id is null or p.code is null or p.image_path is null) as needs_tidy
from public.products p
left join public.brands b on b.id = p.brand_id
left join public.brand_series s on s.id = p.series_id
left join public.collections c on c.id = p.collection_id
left join public.product_categories pc on pc.id = p.category_id
left join public.profiles cp on cp.id = p.created_by
left join public.profiles sp on sp.id = p.submitted_by
left join (select product_id, count(*) n from public.product_photos group by product_id) ph on ph.product_id = p.id
left join (select product_id, count(*) n from public.quote_lines where product_id is not null group by product_id) q on q.product_id = p.id
left join (select l.product_id, count(*) n,
                  sum(l.qty) filter (where o.created_at > now() - interval '1 year') as qty_year,
                  max(o.created_at)::date as last_ordered
           from public.order_lines l join public.orders o on o.id = l.order_id and o.status <> 'cancelled'
           where l.product_id is not null group by l.product_id) o on o.product_id = p.id
left join lateral (select x.id, x.new_mrp, x.effective_on, x.status from public.product_price_changes x
                   where x.product_id = p.id and x.status in ('proposed', 'scheduled') order by x.created_at desc limit 1) pcx on true
where public.os_has_permission('catalogue', 'view');
revoke all on public.product_list from anon, public;
grant select on public.product_list to authenticated;

-- Price history of one product (who proposed, who approved, when it applied)
create or replace view public.product_price_history as
select x.id, x.product_id, x.old_mrp, x.new_mrp, x.effective_on, x.status, x.note, x.created_at, x.applied_at,
       cp.full_name as proposed_by_name, dp.full_name as decided_by_name
from public.product_price_changes x
left join public.profiles cp on cp.id = x.created_by
left join public.profiles dp on dp.id = x.cancelled_by
where public.os_has_permission('catalogue', 'view');
revoke all on public.product_price_history from anon, public;
grant select on public.product_price_history to authenticated;

create or replace view public.product_event_list as
select e.id, e.product_id, e.kind, e.note, e.created_at, pf.full_name as by_name
from public.product_events e left join public.profiles pf on pf.id = e.created_by
where public.os_has_permission('catalogue', 'view');
revoke all on public.product_event_list from anon, public;
grant select on public.product_event_list to authenticated;

-- The making steps a product would follow (its route template)
create or replace function public.os_product_route(p_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  with pr as (select p.*, lower(p.name) as txt from public.products p where p.id = p_id),
  t as (
    select t.* from public.route_templates t, pr
    where t.is_active
      and (t.product_type is null or t.product_type = pr.product_type)
      and (t.category_id is null or t.category_id = pr.category_id)
      and (t.brand_id is null or t.brand_id = pr.brand_id)
      and (cardinality(t.keywords) = 0 or exists (select 1 from unnest(t.keywords) k where pr.txt like '%' || lower(k) || '%'))
    order by (t.category_id is not null) desc, (cardinality(t.keywords) > 0) desc, (t.brand_id is not null) desc, t.is_default, t.priority
    limit 1)
  select case when not public.os_has_permission('catalogue', 'view') then null else
    (select jsonb_build_object('template', t.name, 'steps',
       coalesce((select jsonb_agg(jsonb_build_object('name', w.name, 'mode', coalesce(s.mode, w.default_mode), 'days', s.std_days)
                                  order by w.sort, w.name)
                 from public.route_template_steps s join public.work_centres w on w.id = s.work_centre_id where s.template_id = t.id), '[]'))
     from t) end;
$$;

revoke all on function public.os_product_editor(), public.os_product_save(uuid, jsonb), public.os_product_photos_save(uuid, jsonb),
  public.os_product_slots_save(uuid, text[]), public.os_product_submit(uuid), public.os_product_decide(uuid, boolean, text),
  public.os_product_retire(uuid, boolean, text), public.os_price_change_propose(uuid, numeric, date, text),
  public.os_price_change_decide(uuid, boolean, text), public.os_collection_save(jsonb), public.os_category_save(jsonb),
  public.os_product_route(uuid) from public, anon;
grant execute on function public.os_product_editor(), public.os_product_save(uuid, jsonb), public.os_product_photos_save(uuid, jsonb),
  public.os_product_slots_save(uuid, text[]), public.os_product_submit(uuid), public.os_product_decide(uuid, boolean, text),
  public.os_product_retire(uuid, boolean, text), public.os_price_change_propose(uuid, numeric, date, text),
  public.os_price_change_decide(uuid, boolean, text), public.os_collection_save(jsonb), public.os_category_save(jsonb),
  public.os_product_route(uuid) to authenticated;
revoke all on function public.os_product_event(uuid, text, text) from public, anon, authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270124160000', 'products');
commit;
select 'Step 18 done: the Products area is ready' as result;
