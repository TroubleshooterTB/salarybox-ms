-- Step 31: quote speed round 1 (colour combos, sizes made before, customer's past prices, usual items). Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270128100000') then raise exception 'Step already run: 20270128100000_quote_speed1.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Quote speed, round 1: ready colour combos, size memory (sizes made before, and a Costing price for that size),
-- price memory for repeat customers, and each salesperson's own usual items first.
-- Additive only. No SalaryBox table is touched.

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Ready colour combos: a named set of finish choices (slot → finish option) applied to a quote item in one tap
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.finish_combos (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) between 2 and 80),
  brand_id uuid references public.brands(id) on delete set null,
  choices jsonb not null default '{}'::jsonb,         -- {"powder_coat": "<finish id>", "base_fabric_1": "<finish id>", …}
  note text,
  shared boolean not null default true,                -- false: only the person who saved it sees it
  active boolean not null default true,
  use_count int not null default 0,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.finish_combos enable row level security;
create index if not exists finish_combos_brand on public.finish_combos (brand_id) where active;

create or replace function public.os_finish_combo_list(p_brand uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.os_has_permission('sales.quotes', 'view') then raise exception 'You cannot see quotes.'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', c.id, 'name', c.name, 'brand_id', c.brand_id, 'note', c.note, 'shared', c.shared, 'mine', c.created_by = auth.uid(),
      'by', p.full_name, 'use_count', c.use_count, 'choices', c.choices,
      'finishes', (select coalesce(jsonb_agg(jsonb_build_object('slot', e.key, 'id', f.id, 'name', f.name, 'code', f.code,
                     'family_code', f.family_code, 'maker', f.maker, 'image_path', f.image_path, 'active', f.is_active and not f.is_discontinued)), '[]'::jsonb)
                   from jsonb_each_text(c.choices) e join public.finish_options f on f.id = e.value::uuid))
      order by (c.created_by = auth.uid()) desc, c.use_count desc, c.name)
    from public.finish_combos c left join public.profiles p on p.id = c.created_by
    where c.active and (c.shared or c.created_by = auth.uid())
      and (p_brand is null or c.brand_id is null or c.brand_id = p_brand)), '[]'::jsonb);
end $$;

create or replace function public.os_finish_combo_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_choices jsonb := coalesce(p->'choices', '{}'::jsonb);
begin
  if not public.os_has_permission('sales.quotes', 'edit') then raise exception 'You cannot edit quotes.'; end if;
  if coalesce(trim(p->>'name'), '') = '' then raise exception 'Give the combo a name.'; end if;
  if jsonb_typeof(v_choices) <> 'object' or (select count(*) from jsonb_object_keys(v_choices)) = 0 then raise exception 'Pick at least one finish first.'; end if;
  if exists (select 1 from jsonb_each_text(v_choices) e where not exists (select 1 from public.finish_options f where f.id::text = e.value)) then
    raise exception 'A finish in this combo does not exist.'; end if;
  insert into public.finish_combos (name, brand_id, choices, note, shared, created_by)
  values (trim(p->>'name'), nullif(p->>'brand_id', '')::uuid, v_choices, nullif(trim(p->>'note'), ''), coalesce((p->>'shared')::boolean, true), auth.uid())
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.os_finish_combo_used(p_id uuid)
returns void language sql security definer set search_path = public as $$
  update public.finish_combos set use_count = use_count + 1 where id = p_id and public.os_has_permission('sales.quotes', 'edit');
$$;

-- Remove: the person who saved it, or a Sales Head / GM / MD (approvers)
create or replace function public.os_finish_combo_remove(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.finish_combos set active = false
  where id = p_id and (created_by = auth.uid() or public.os_has_permission('sales.quotes', 'approve') or public.os_is_top_exec());
  if not found then raise exception 'Only the person who saved it or the Sales Head can remove this combo.'; end if;
end $$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Size memory: sizes this product was quoted in before, how often, and the latest approved Costing price
--    for that size (within a year). No customer details are returned.
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_product_size_memory(p_product uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.os_has_permission('sales.quotes', 'view') then raise exception 'You cannot see quotes.'; end if;
  return coalesce((
    with l as (
      select ql.dims - 'why' as d, ql.cost_sheet_id, ql.costing_request_id, ql.unit_mrp, q.quote_date, q.state
      from public.quote_lines ql join public.quotes q on q.id = ql.quote_id
      where ql.product_id = p_product and ql.line_kind = 'product' and coalesce(q.archived, false) = false
        and q.state <> 'cancelled' and ql.dims is not null and (ql.dims - 'why') <> '{}'::jsonb
    ), g as (
      select d, count(*) as times, max(quote_date) as last_date, bool_or(state = 'confirmed') as ordered from l group by d
    )
    select jsonb_agg(jsonb_build_object('dims', g.d, 'times', g.times, 'last_date', g.last_date, 'ordered', g.ordered,
      'costing', (select jsonb_build_object('cost_sheet_id', cs.id, 'costing_request_id', l2.costing_request_id,
                     'mrp', coalesce(cs.approved_mrp, l2.unit_mrp), 'approved_at', cs.approved_at, 'sheet', cs.name)
                  from l l2 join public.cost_sheets cs on cs.id = l2.cost_sheet_id
                  where l2.d = g.d and cs.status = 'approved' and coalesce(cs.approved_at, cs.updated_at) > now() - interval '365 days'
                  order by cs.approved_at desc nulls last limit 1))
      order by g.times desc, g.last_date desc)
    from (select * from g order by times desc, last_date desc limit 8) g), '[]'::jsonb);
end $$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Quote memory: the salesperson's usual items, and what this customer was quoted before (price and discount)
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_quote_memory(p_quote uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare q public.quotes;
begin
  select * into q from public.quotes where id = p_quote;
  if q.id is null or not public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id) then raise exception 'You cannot see this quote.'; end if;
  return jsonb_build_object(
    'mine', coalesce((
      select jsonb_agg(x.product_id order by x.n desc) from (
        select ql.product_id, count(*) n from public.quote_lines ql join public.quotes q2 on q2.id = ql.quote_id
        where q2.salesperson_id = auth.uid() and ql.product_id is not null and q2.created_at > now() - interval '180 days'
        group by ql.product_id order by count(*) desc limit 40) x), '[]'::jsonb),
    'customer', case when q.contact_id is null then '[]'::jsonb else coalesce((
      select jsonb_agg(jsonb_build_object('product_id', x.product_id, 'name', x.name, 'unit_mrp', x.unit_mrp, 'discount_pct', x.discount_pct,
               'number', x.number, 'state', x.state, 'quote_date', x.quote_date, 'quote_id', x.quote_id) order by x.quote_date desc)
      from (
        select distinct on (ql.product_id) ql.product_id, coalesce(p.name, ql.description) as name, ql.unit_mrp, ql.discount_pct,
               coalesce(q2.number, q2.legacy_number) as number, q2.state, q2.quote_date, q2.id as quote_id
        from public.quote_lines ql join public.quotes q2 on q2.id = ql.quote_id left join public.products p on p.id = ql.product_id
        where q2.contact_id = q.contact_id and q2.id <> q.id and ql.line_kind = 'product' and ql.product_id is not null
          and q2.state <> 'cancelled' and coalesce(q2.archived, false) = false
        order by ql.product_id, (q2.state = 'confirmed') desc, q2.quote_date desc) x), '[]'::jsonb) end,
    'customer_quotes', case when q.contact_id is null then 0 else
      (select count(*) from public.quotes q3 where q3.contact_id = q.contact_id and q3.id <> q.id and q3.state <> 'cancelled') end,
    'customer_orders', case when q.contact_id is null then 0 else
      (select count(*) from public.quotes q3 where q3.contact_id = q.contact_id and q3.id <> q.id and q3.state = 'confirmed') end);
end $$;

revoke all on function public.os_finish_combo_list(uuid) from public, anon;
revoke all on function public.os_finish_combo_save(jsonb) from public, anon;
revoke all on function public.os_finish_combo_used(uuid) from public, anon;
revoke all on function public.os_finish_combo_remove(uuid) from public, anon;
revoke all on function public.os_product_size_memory(uuid) from public, anon;
revoke all on function public.os_quote_memory(uuid) from public, anon;
grant execute on function public.os_finish_combo_list(uuid) to authenticated;
grant execute on function public.os_finish_combo_save(jsonb) to authenticated;
grant execute on function public.os_finish_combo_used(uuid) to authenticated;
grant execute on function public.os_finish_combo_remove(uuid) to authenticated;
grant execute on function public.os_product_size_memory(uuid) to authenticated;
grant execute on function public.os_quote_memory(uuid) to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270128100000', 'quote_speed1');
commit;
select 'Step 31 done: quote speed round 1 is on' as result;
