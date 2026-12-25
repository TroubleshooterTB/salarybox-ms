-- Step 46: price a new size automatically from the cost sheet. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270209100000') then raise exception 'Step already run: 20270209100000_size_pricing.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Price a new size automatically (GM, 26 Dec 2026).
--
-- Most custom orders are a catalogue product in another size. Until now any size more than 10% away from the
-- catalogue had to wait for Costing. Now each cost line of a product's approved cost sheet says how it grows with the
-- size (with the length, the depth, the height, the length + depth, all three, the seat area, the back area, or not at
-- all) and how much of it grows. A new size then gets its own cost sheet and price at once:
--   new price = catalogue MRP × (cost-sheet price at the new size ÷ cost-sheet price at the catalogue size)
--               + a small premium for a custom size, rounded up to ₹100, never below a set share of the catalogue MRP.
-- Sensible defaults are filled for every line (frames grow with all sides, fabric and weave with the seat area,
-- hardware not at all). The Production Engineer or Cost Accountant checks a product's rules once; only then can sales
-- use the price on a quote. Before that, sales see an estimate and ask Costing as before. Sizes too far from the
-- catalogue (setting, 40%) still go to Costing. The new-size sheet becomes the line's cost sheet, so the order's
-- planned cost and materials list follow the new size. A quote line whose size changes after it was priced has to be
-- priced again before the quote can be sent. Salespeople never see costs, only the price.
-- Additive. No SalaryBox table is touched.

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings and columns
insert into public.os_settings (key, value, description) values
  ('costing.size_max_change_pct', '40', 'Automatic size pricing: sizes up to this % away from the catalogue are priced automatically; further ones go to Costing'),
  ('costing.size_premium_pct', '5', 'Automatic size pricing: extra % on the price of a size more than the size tolerance away from the catalogue'),
  ('costing.size_min_price_pct', '85', 'Automatic size pricing: a smaller size is never priced below this % of the catalogue MRP'),
  ('costing.size_reuse_days', '30', 'Automatic size pricing: the same size of the same product reuses its price for this many days')
on conflict (key) do nothing;

alter table public.cost_sheet_lines add column if not exists grows_with text;
alter table public.cost_sheet_lines add column if not exists grow_share numeric(5,2);
do $c$ begin
  alter table public.cost_sheet_lines add constraint cost_sheet_lines_grows_with_check
    check (grows_with is null or grows_with in ('none', 'l', 'w', 'h', 'lw', 'lwh', 'area_lw', 'area_lh'));
exception when duplicate_object then null; end $c$;
do $c$ begin
  alter table public.cost_sheet_lines add constraint cost_sheet_lines_grow_share_check check (grow_share is null or grow_share between 0 and 100);
exception when duplicate_object then null; end $c$;

alter table public.cost_sheets add column if not exists size_base_dims jsonb;           -- size the sheet is for (null: the product's catalogue size)
alter table public.cost_sheets add column if not exists size_checked_at timestamptz;
alter table public.cost_sheets add column if not exists size_checked_by uuid references public.profiles(id) on delete set null;
alter table public.cost_sheets add column if not exists size_parent_id uuid references public.cost_sheets(id) on delete set null;
alter table public.cost_sheets drop constraint if exists cost_sheets_source_check;
alter table public.cost_sheets add constraint cost_sheets_source_check check (source in ('excel', 'manual', 'request', 'size'));
create index if not exists cost_sheets_size_parent on public.cost_sheets (size_parent_id, created_at desc) where size_parent_id is not null;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Size helpers
-- Only the size keys, as numbers (mm)
create or replace function public.os_size_clean(d jsonb)
returns jsonb language sql immutable as $$
  select coalesce(jsonb_object_agg(k, v), '{}'::jsonb) from (
    select k, to_jsonb(public.os_num(d->>k)) as v from unnest(array['l', 'w', 'h', 'sh', 'bh', 'dia']) k
    where public.os_num(d->>k) is not null and public.os_num(d->>k) > 0) x;
$$;

create or replace function public.os_size_text(d jsonb)
returns text language sql immutable as $$
  select nullif(concat_ws(' × ',
    case when public.os_num(d->>'dia') > 0 then 'Dia ' || (d->>'dia') end,
    case when public.os_num(d->>'l') > 0 then 'L ' || (d->>'l') end, case when public.os_num(d->>'w') > 0 then 'D ' || (d->>'w') end,
    case when public.os_num(d->>'h') > 0 then 'H ' || (d->>'h') end, case when public.os_num(d->>'sh') > 0 then 'SH ' || (d->>'sh') end,
    case when public.os_num(d->>'bh') > 0 then 'BH ' || (d->>'bh') end), '') || ' mm';
$$;

-- Biggest change from the catalogue size, in % (0 when the same; null when there is nothing to compare)
create or replace function public.os_size_change_pct(p_new jsonb, p_cat jsonb)
returns numeric language sql immutable as $$
  select max(abs(public.os_num(p_new->>k) - public.os_num(p_cat->>k)) / public.os_num(p_cat->>k) * 100)
  from unnest(array['l', 'w', 'h', 'sh', 'bh', 'dia']) k
  where public.os_num(p_cat->>k) > 0 and public.os_num(p_new->>k) > 0;
$$;

-- How much one line grows: 1 = same. Length L (or diameter), depth D (or diameter), height H (or back height).
create or replace function public.os_size_measure(p_rule text, p_new jsonb, p_base jsonb)
returns numeric language plpgsql immutable as $$
declare
  bl numeric := coalesce(public.os_num(p_base->>'l'), public.os_num(p_base->>'dia'));
  bw numeric := coalesce(public.os_num(p_base->>'w'), public.os_num(p_base->>'dia'));
  bh numeric := coalesce(public.os_num(p_base->>'h'), public.os_num(p_base->>'bh'));
  nl numeric := coalesce(public.os_num(p_new->>'l'), public.os_num(p_new->>'dia'));
  nw numeric := coalesce(public.os_num(p_new->>'w'), public.os_num(p_new->>'dia'));
  nh numeric := coalesce(public.os_num(p_new->>'h'), public.os_num(p_new->>'bh'));
  rl numeric; rw numeric; rh numeric;
begin
  -- a side the new size leaves empty stays as it was
  if not coalesce(bl > 0, false) then bl := null; end if;
  if not coalesce(bw > 0, false) then bw := null; end if;
  if not coalesce(bh > 0, false) then bh := null; end if;
  nl := case when bl is null then null else coalesce(nullif(nl, 0), bl) end;
  nw := case when bw is null then null else coalesce(nullif(nw, 0), bw) end;
  nh := case when bh is null then null else coalesce(nullif(nh, 0), bh) end;
  rl := coalesce(nl / bl, 1); rw := coalesce(nw / bw, 1); rh := coalesce(nh / bh, 1);
  return case coalesce(p_rule, 'none')
    when 'l' then rl when 'w' then rw when 'h' then rh
    when 'lw' then case when coalesce(bl, 0) + coalesce(bw, 0) > 0 then (coalesce(nl, 0) + coalesce(nw, 0)) / (coalesce(bl, 0) + coalesce(bw, 0)) else 1 end
    when 'lwh' then case when coalesce(bl, 0) + coalesce(bw, 0) + coalesce(bh, 0) > 0
                         then (coalesce(nl, 0) + coalesce(nw, 0) + coalesce(nh, 0)) / (coalesce(bl, 0) + coalesce(bw, 0) + coalesce(bh, 0)) else 1 end
    when 'area_lw' then rl * rw
    when 'area_lh' then rl * rh
    else 1 end;
end;
$$;

-- The starting rule for a line nobody has set yet
create or replace function public.os_size_default_rule(p_line_type text, p_kind text, p_head text)
returns table (grows_with text, grow_share numeric) language sql immutable as $$
  select r[1], r[2]::numeric from (select case
    when p_line_type = 'material' then case p_kind
      when 'metal' then array['lwh', '85'] when 'weave' then array['area_lw', '80'] when 'fabric' then array['area_lw', '90']
      when 'bought' then array['none', '0'] else array['lwh', '50'] end
    else case p_head
      when 'cushion' then array['area_lw', '90'] when 'glass' then array['area_lw', '100'] when 'stone' then array['area_lw', '100']
      when 'powder_coating' then array['lwh', '90'] when 'paint' then array['lwh', '90']
      when 'polish' then array['area_lw', '80'] when 'wood_work' then array['area_lw', '80']
      when 'labour_fabrication' then array['lwh', '60'] when 'labour_weaving' then array['area_lw', '70'] when 'labour_special' then array['lwh', '30']
      else array['none', '0'] end end as r) x;
$$;

-- The product's sheet that sizes are worked out from: its latest approved standard sheet
create or replace function public.os_size_base_sheet(p_product uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select s.id from public.cost_sheets s where s.product_id = p_product and s.status = 'approved' and s.kind = 'standard'
  order by s.approved_at desc nulls last, s.version desc limit 1;
$$;

-- Rates and wastage for working out a size price on the server. Unlike os_material_rate these do not hide the
-- figures from non-Costing users, so they are never granted to anyone: only the functions below call them, and those
-- return a price to sales, never a cost.
create or replace function public.os_size_rate(p_material uuid)
returns numeric language sql stable security definer set search_path = public as $$
  select r.rate from public.cost_rates r
  where r.material_id = p_material and r.status = 'approved' and r.effective_from <= current_date
  order by r.effective_from desc, r.decided_at desc nulls last limit 1;
$$;
create or replace function public.os_size_wastage(p_material uuid, p_line_wastage numeric)
returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(p_line_wastage, m.wastage_pct,
                  (select (value ->> m.kind)::numeric from public.os_settings where key = 'costing.wastage_default'), 0)
  from public.cost_materials m where m.id = p_material;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Work out a sheet at another size (nothing saved). p_rules can try rules before saving them:
--    [{"id": <line id>, "grows_with": "...", "grow_share": n}]
create or replace function public.os_size_calc(p_sheet uuid, p_dims jsonb, p_rules jsonb default null, p_base jsonb default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  s public.cost_sheets; v_base jsonb; l record; d record; v_rule text; v_share numeric; v_f numeric; v_rate numeric; v_w numeric;
  v_lines jsonb := '[]'; m0 numeric := 0; m1 numeric := 0; f0 numeric := 0; f1 numeric := 0; o jsonb;
  v_fx numeric := public.os_cset('costing.factory_expense_pct', 8); v_tr numeric := public.os_cset('costing.transport_pct', 1.5);
  v_gst numeric := public.os_cset('costing.gst_pct', 18); v_round numeric := greatest(public.os_cset('costing.mrp_round', 100), 1);
  v_mult numeric; t0 numeric; t1 numeric; g0 numeric; g1 numeric; u0 numeric; u1 numeric; p0 numeric; p1 numeric;
begin
  select * into s from public.cost_sheets where id = p_sheet;
  if s.id is null then return null; end if;
  v_base := public.os_size_clean(coalesce(p_base, nullif(s.size_base_dims, '{}'::jsonb), (select dims from public.products where id = s.product_id)));
  for l in select cl.*, m.kind as m_kind, m.name as m_name, m.unit as m_unit, h.name as head_name
           from public.cost_sheet_lines cl left join public.cost_materials m on m.id = cl.material_id
           left join public.cost_heads h on h.code = cl.head_code
           where cl.sheet_id = p_sheet order by cl.sort, cl.id loop
    select * into d from public.os_size_default_rule(l.line_type, l.m_kind, l.head_code);
    o := (select x from jsonb_array_elements(coalesce(p_rules, '[]')) x where x->>'id' = l.id::text limit 1);
    v_rule := coalesce(nullif(o->>'grows_with', ''), l.grows_with, d.grows_with);
    v_share := coalesce(nullif(o->>'grow_share', '')::numeric, l.grow_share, d.grow_share);
    if v_rule = 'none' then v_share := 0; end if;
    v_f := 1 + v_share / 100 * (public.os_size_measure(v_rule, public.os_size_clean(p_dims), v_base) - 1);
    if l.line_type = 'material' then
      v_rate := coalesce(public.os_size_rate(l.material_id), 0);
      v_w := coalesce(public.os_size_wastage(l.material_id, l.wastage_pct), 0);
      m0 := m0 + round(l.qty * (1 + v_w / 100) * v_rate, 2);
      m1 := m1 + round(round(l.qty * v_f, 3) * (1 + v_w / 100) * v_rate, 2);
      v_lines := v_lines || jsonb_build_object('id', l.id, 'line_type', 'material', 'name', l.m_name, 'unit', l.m_unit, 'kind', l.m_kind,
        'grows_with', v_rule, 'grow_share', v_share, 'set', l.grows_with is not null, 'factor', round(v_f, 3),
        'qty', l.qty, 'new_qty', round(l.qty * v_f, 3), 'cost', round(l.qty * (1 + v_w / 100) * v_rate, 2),
        'new_cost', round(round(l.qty * v_f, 3) * (1 + v_w / 100) * v_rate, 2), 'note', l.note);
    else
      f0 := f0 + l.amount; f1 := f1 + round(l.amount * v_f, 2);
      v_lines := v_lines || jsonb_build_object('id', l.id, 'line_type', 'fixed', 'name', l.head_name, 'head_code', l.head_code,
        'grows_with', v_rule, 'grow_share', v_share, 'set', l.grows_with is not null, 'factor', round(v_f, 3),
        'cost', l.amount, 'new_cost', round(l.amount * v_f, 2), 'note', l.note);
    end if;
  end loop;
  v_mult := public.os_cost_multiplier(s.brand_id, s.category_id, s.price_group);
  t0 := m0 + f0; t1 := m1 + f1;
  g0 := t0 + round(t0 * v_fx / 100, 2); g1 := t1 + round(t1 * v_fx / 100, 2);
  u0 := g0 + round(t0 * v_tr / 100, 2); u1 := g1 + round(t1 * v_tr / 100, 2);
  p0 := round(g0 * v_mult + round(t0 * v_tr / 100, 2), 2); p1 := round(g1 * v_mult + round(t1 * v_tr / 100, 2), 2);
  return jsonb_build_object('lines', v_lines, 'base_dims', v_base, 'dims', public.os_size_clean(p_dims),
    'base_unit_cost', u0, 'unit_cost', u1, 'base_mrp', ceil(p0 * (1 + v_gst / 100) / v_round) * v_round,
    'sheet_mrp', ceil(p1 * (1 + v_gst / 100) / v_round) * v_round, 'base_price', p0, 'price', p1,
    'cost_ratio', case when p0 > 0 then round(p1 / p0, 4) end);
end;
$$;

-- The price for a product at a size, as sales may see it (no cost). Internal: also used by os_size_use.
create or replace function public.os_size_quote(p_product uuid, p_dims jsonb)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  pr public.products; v_sheet uuid; s public.cost_sheets; c jsonb; v_dims jsonb := public.os_size_clean(p_dims);
  v_change numeric; v_tol numeric := public.os_setting_num('sales.size_tolerance_pct', 10);
  v_max numeric := public.os_setting_num('costing.size_max_change_pct', 40); v_prem numeric := public.os_setting_num('costing.size_premium_pct', 5);
  v_minp numeric := public.os_setting_num('costing.size_min_price_pct', 85); v_round numeric := greatest(public.os_cset('costing.mrp_round', 100), 1);
  v_mrp numeric; v_status text; v_msg text;
begin
  select * into pr from public.products where id = p_product;
  if pr.id is null then return jsonb_build_object('status', 'no_rule', 'message', 'Product not found'); end if;
  v_sheet := public.os_size_base_sheet(p_product);
  select * into s from public.cost_sheets where id = v_sheet;
  v_change := public.os_size_change_pct(v_dims, coalesce(nullif(public.os_size_clean(pr.dims), '{}'::jsonb), s.size_base_dims));
  if v_dims = '{}'::jsonb or coalesce(v_change, 0) = 0 then
    return jsonb_build_object('status', 'same', 'mrp', pr.mrp, 'catalogue_mrp', pr.mrp, 'change_pct', 0);
  end if;
  if s.id is null or public.os_size_clean(coalesce(nullif(s.size_base_dims, '{}'::jsonb), pr.dims)) = '{}'::jsonb then
    return jsonb_build_object('status', 'no_rule', 'catalogue_mrp', pr.mrp, 'change_pct', round(v_change, 1),
      'message', 'This product has no approved cost sheet with a size yet, so Costing prices new sizes.');
  end if;
  c := public.os_size_calc(v_sheet, v_dims);
  if coalesce((c->>'base_price')::numeric, 0) <= 0 then
    return jsonb_build_object('status', 'no_rule', 'catalogue_mrp', pr.mrp, 'change_pct', round(v_change, 1),
      'message', 'The cost sheet of this product has no costs yet, so Costing prices new sizes.');
  end if;
  v_mrp := coalesce(nullif(pr.mrp, 0), (c->>'base_mrp')::numeric) * (c->>'cost_ratio')::numeric
           * (1 + case when v_change > v_tol then v_prem else 0 end / 100);
  if v_mrp < coalesce(pr.mrp, 0) * v_minp / 100 then v_mrp := pr.mrp * v_minp / 100; end if;
  v_mrp := ceil(v_mrp / v_round) * v_round;
  if v_change > v_max then
    v_status := 'too_far'; v_msg := 'More than ' || v_max || '% away from the catalogue: Costing prices this size.';
  elsif s.size_checked_at is null then
    v_status := 'estimate'; v_msg := 'Estimate only: the size rules of this product are not checked yet, so Costing confirms the price.';
  else
    v_status := 'ok'; v_msg := 'Priced from the cost sheet for this size.';
  end if;
  return jsonb_build_object('status', v_status, 'mrp', v_mrp, 'catalogue_mrp', pr.mrp, 'change_pct', round(v_change, 1),
    'limit_pct', v_max, 'checked', s.size_checked_at is not null, 'message', v_msg, 'size_text', public.os_size_text(v_dims),
    'sheet_id', v_sheet);
end;
$$;

create or replace function public.os_size_can_use()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (coalesce(public.os_has_permission('sales.quotes', 'edit'), false)
    or coalesce(public.os_has_permission('sales.quotes', 'create'), false) or public.os_costing_viewer());
$$;

-- For the quote builder: the price at this size (no cost)
create or replace function public.os_size_price(p_product uuid, p_dims jsonb)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v jsonb;
begin
  if not public.os_size_can_use() then raise exception 'Not allowed' using errcode = '42501'; end if;
  v := public.os_size_quote(p_product, p_dims);
  return v - 'sheet_id';
end;
$$;

-- Use the price: makes (or reuses) the cost sheet for this size; returns its id and the price for the quote line
create or replace function public.os_size_use(p_product uuid, p_dims jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  q jsonb; v_dims jsonb := public.os_size_clean(p_dims); s public.cost_sheets; pr public.products; v_id uuid; c jsonb;
  v_days int := public.os_setting_num('costing.size_reuse_days', 30)::int; v_claims text; v_sub text;
begin
  if not public.os_size_can_use() then raise exception 'Not allowed' using errcode = '42501'; end if;
  q := public.os_size_quote(p_product, v_dims);
  if q->>'status' = 'same' then return jsonb_build_object('sheet_id', null, 'mrp', q->'mrp'); end if;
  if q->>'status' <> 'ok' then raise exception '%', coalesce(q->>'message', 'This size cannot be priced automatically'); end if;
  select * into s from public.cost_sheets where id = (q->>'sheet_id')::uuid;
  select * into pr from public.products where id = p_product;
  -- the same size made recently from the same sheet, after its rules were last checked
  select x.id into v_id from public.cost_sheets x
  where x.size_parent_id = s.id and x.source = 'size' and x.status = 'approved' and x.dims = v_dims
    and x.created_at > now() - make_interval(days => v_days) and x.created_at > coalesce(s.size_checked_at, s.approved_at)
    and x.approved_mrp = (q->>'mrp')::numeric
  order by x.created_at desc limit 1;
  if v_id is not null then return jsonb_build_object('sheet_id', v_id, 'mrp', q->'mrp', 'reused', true); end if;

  c := public.os_size_calc(s.id, v_dims);
  insert into public.cost_sheets (kind, source, status, name, type_label, size_label, dims, product_id, brand_id, category_id,
                                  price_group, image_path, notes, size_parent_id, approved_at, created_by, updated_by)
  values ('custom', 'size', 'approved', coalesce(pr.name, s.name), s.type_label, public.os_size_text(v_dims), v_dims, p_product,
          s.brand_id, s.category_id, s.price_group, s.image_path,
          'Priced automatically for a new size from "' || s.name || '" (catalogue ' || coalesce(public.os_size_text(public.os_size_clean(pr.dims)), '') || ')',
          s.id, now(), auth.uid(), auth.uid())
  returning id into v_id;
  update public.cost_sheets set family_id = v_id where id = v_id;
  insert into public.cost_sheet_lines (sheet_id, sort, line_type, material_id, qty, wastage_pct, head_code, amount, note, grows_with, grow_share)
  select v_id, cl.sort, cl.line_type, cl.material_id,
         case when cl.line_type = 'material' then (x->>'new_qty')::numeric end, cl.wastage_pct, cl.head_code,
         case when cl.line_type = 'fixed' then (x->>'new_cost')::numeric end, cl.note, cl.grows_with, cl.grow_share
  from public.cost_sheet_lines cl
  join jsonb_array_elements(c->'lines') x on x->>'id' = cl.id::text
  where cl.sheet_id = s.id;
  -- the sheet's costs are worked out as the server (the salesperson cannot read rates); they stay hidden from sales
  v_claims := current_setting('request.jwt.claims', true); v_sub := current_setting('request.jwt.claim.sub', true);
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  perform public.os_cost_sheet_refresh(v_id);
  perform set_config('request.jwt.claims', coalesce(v_claims, ''), true); perform set_config('request.jwt.claim.sub', coalesce(v_sub, ''), true);
  update public.cost_sheets set approved_unit_cost = unit_cost, approved_mrp = (q->>'mrp')::numeric where id = v_id;
  return jsonb_build_object('sheet_id', v_id, 'mrp', q->'mrp', 'reused', false);
end;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Costing side: the rules of a product, try a size, save and check
create or replace function public.os_size_rule_view(p_sheet uuid, p_dims jsonb default null, p_rules jsonb default null, p_base jsonb default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s public.cost_sheets; pr public.products; v_try jsonb; c jsonb; base jsonb;
begin
  if not public.os_costing_viewer() then raise exception 'Only Costing sees cost sheets' using errcode = '42501'; end if;
  select * into s from public.cost_sheets where id = p_sheet;
  if s.id is null then raise exception 'Cost sheet not found'; end if;
  select * into pr from public.products where id = s.product_id;
  base := public.os_size_clean(coalesce(p_base, nullif(s.size_base_dims, '{}'::jsonb), pr.dims));
  -- default try: 20% longer
  v_try := coalesce(public.os_size_clean(p_dims), '{}'::jsonb);
  if v_try = '{}'::jsonb then
    v_try := (select coalesce(jsonb_object_agg(k, case when k in ('l', 'dia') then round((v::text)::numeric * 1.2) else (v::text)::numeric end), '{}')
              from jsonb_each(base) as e(k, v));
  end if;
  c := public.os_size_calc(p_sheet, v_try, p_rules, base);
  return jsonb_build_object('sheet', jsonb_build_object('id', s.id, 'name', s.name, 'type_label', s.type_label, 'size_label', s.size_label,
      'status', s.status, 'kind', s.kind, 'product_id', s.product_id, 'product_name', pr.name, 'product_code', pr.code,
      'catalogue_mrp', pr.mrp, 'catalogue_dims', public.os_size_clean(pr.dims), 'base_dims', base, 'own_base', s.size_base_dims is not null,
      'checked_at', s.size_checked_at, 'checked_by', (select full_name from public.profiles where id = s.size_checked_by)),
    'try', c, 'try_price', case when coalesce((c->>'base_price')::numeric, 0) > 0
      then ceil(coalesce(nullif(pr.mrp, 0), (c->>'base_mrp')::numeric) * (c->>'cost_ratio')::numeric / greatest(public.os_cset('costing.mrp_round', 100), 1))
           * greatest(public.os_cset('costing.mrp_round', 100), 1) end,
    'can_edit', public.os_costing_editor(),
    'settings', jsonb_build_object('max_change_pct', public.os_setting_num('costing.size_max_change_pct', 40),
      'premium_pct', public.os_setting_num('costing.size_premium_pct', 5), 'min_price_pct', public.os_setting_num('costing.size_min_price_pct', 85),
      'tolerance_pct', public.os_setting_num('sales.size_tolerance_pct', 10)));
end;
$$;

create or replace function public.os_size_rules_save(p_sheet uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare s public.cost_sheets; x jsonb; v_base jsonb;
begin
  if not public.os_costing_editor() then raise exception 'Only the Production Engineer, Cost Accountant, GM or MD set size rules' using errcode = '42501'; end if;
  select * into s from public.cost_sheets where id = p_sheet for update;
  if s.id is null or s.kind <> 'standard' then raise exception 'Size rules are set on a product''s standard cost sheet'; end if;
  for x in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
    if coalesce(x->>'grows_with', 'none') not in ('none', 'l', 'w', 'h', 'lw', 'lwh', 'area_lw', 'area_lh') then raise exception 'Unknown size rule'; end if;
    if coalesce(nullif(x->>'grow_share', '')::numeric, 0) not between 0 and 100 then raise exception 'The share that grows is between 0 and 100%%'; end if;
    update public.cost_sheet_lines set grows_with = coalesce(nullif(x->>'grows_with', ''), 'none'),
      grow_share = case when x->>'grows_with' = 'none' then 0 else coalesce(nullif(x->>'grow_share', '')::numeric, 100) end
    where id = (x->>'id')::uuid and sheet_id = p_sheet;
  end loop;
  if p ? 'base_dims' then
    v_base := public.os_size_clean(p->'base_dims');
    update public.cost_sheets set size_base_dims = nullif(v_base, '{}'::jsonb) where id = p_sheet;
  end if;
  if coalesce((p->>'checked')::boolean, false) then
    if public.os_size_clean(coalesce((select size_base_dims from public.cost_sheets where id = p_sheet),
                                     (select dims from public.products where id = s.product_id))) = '{}'::jsonb then
      raise exception 'Enter the size this cost sheet is for before marking the rules checked';
    end if;
    update public.cost_sheets set size_checked_at = now(), size_checked_by = auth.uid(), updated_at = now(), updated_by = auth.uid() where id = p_sheet;
  elsif p ? 'checked' then
    update public.cost_sheets set size_checked_at = null, size_checked_by = null, updated_at = now(), updated_by = auth.uid() where id = p_sheet;
  end if;
end;
$$;

-- Products that can be priced by size, for the Costing list
create or replace function public.os_size_rule_list()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v jsonb;
begin
  if not public.os_costing_viewer() then raise exception 'Only Costing sees cost sheets' using errcode = '42501'; end if;
  select coalesce(jsonb_agg(x order by (x->>'checked_at') is not null, x->>'product_name'), '[]') into v from (
    select jsonb_build_object('sheet_id', s.id, 'product_id', p.id, 'product_name', p.name, 'product_code', p.code, 'image_path', p.image_path,
      'sheet_name', s.name, 'type_label', s.type_label, 'catalogue_mrp', p.mrp,
      'base_dims', public.os_size_clean(coalesce(s.size_base_dims, p.dims)), 'checked_at', s.size_checked_at,
      'checked_by', (select full_name from public.profiles where id = s.size_checked_by),
      'lines', (select count(*) from public.cost_sheet_lines where sheet_id = s.id),
      'lines_set', (select count(*) from public.cost_sheet_lines where sheet_id = s.id and grows_with is not null),
      'sizes_made', (select count(*) from public.cost_sheets z where z.size_parent_id = s.id),
      'last_used', (select max(z.created_at) from public.cost_sheets z where z.size_parent_id = s.id)) as x
    from public.products p cross join lateral (select public.os_size_base_sheet(p.id) as sid) b
    join public.cost_sheets s on s.id = b.sid
    where coalesce(p.archived, false) = false
  ) t;
  return v;
end;
$$;

-- A new version of a sheet keeps its size rules
create or replace function public.os_cost_sheet_lines_copy(p_from uuid, p_to uuid)
returns void language sql security definer set search_path = public as $$
  insert into public.cost_sheet_lines (sheet_id, sort, line_type, material_id, qty, wastage_pct, head_code, amount, note, grows_with, grow_share)
  select p_to, sort, line_type, material_id, qty, wastage_pct, head_code, amount, note, grows_with, grow_share
  from public.cost_sheet_lines where sheet_id = p_from;
  update public.cost_sheets t set size_base_dims = coalesce(t.size_base_dims, f.size_base_dims),
    size_checked_at = coalesce(t.size_checked_at, f.size_checked_at), size_checked_by = coalesce(t.size_checked_by, f.size_checked_by)
  from public.cost_sheets f where f.id = p_from and t.id = p_to and t.kind = 'standard' and f.kind = 'standard' and t.product_id is not distinct from f.product_id;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Quote check: a size priced automatically must still be the size on the line (otherwise price it again)
create or replace function public.os_quote_size_price_issues(p_quote uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('level', 'stop', 'code', 'size_price_old', 'item', x.n,
    'text', 'Item ' || x.n || ' (' || x.nm || '): the price was worked out for ' || coalesce(x.priced, 'another size') ||
            '. The size has changed since, so press "Use this price" again.') order by x.n), '[]'::jsonb)
  from (
    select row_number() over (order by ql.sort, ql.id) as n, ql.dims, ql.cost_sheet_id, coalesce(pr.name, ql.description, 'item') as nm
    from public.quote_lines ql left join public.products pr on pr.id = ql.product_id
    where ql.quote_id = p_quote and ql.line_kind = 'product'
  ) l
  cross join lateral (select l.n, l.nm, public.os_size_text(s.dims) as priced from public.cost_sheets s
                      where s.id = l.cost_sheet_id and s.source = 'size' and s.dims <> public.os_size_clean(l.dims)) x;
$$;

do $w$
declare v_def text;
begin
  -- wrap the current check: keep it as it is and add the size-price check at the end
  if to_regprocedure('public.os_quote_check_base(uuid)') is null then
    select replace(pg_get_functiondef('public.os_quote_check(uuid)'::regprocedure), 'public.os_quote_check(', 'public.os_quote_check_base(') into v_def;
    execute v_def;
  end if;
end $w$;
create or replace function public.os_quote_check(p_quote uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select public.os_quote_check_base(p_quote) || public.os_quote_size_price_issues(p_quote);
$$;

revoke all on function public.os_size_clean(jsonb), public.os_size_text(jsonb), public.os_size_change_pct(jsonb, jsonb),
  public.os_size_measure(text, jsonb, jsonb), public.os_size_default_rule(text, text, text) from anon;
revoke all on function public.os_size_rate(uuid), public.os_size_wastage(uuid, numeric), public.os_size_base_sheet(uuid), public.os_size_calc(uuid, jsonb, jsonb, jsonb), public.os_size_quote(uuid, jsonb),
  public.os_quote_size_price_issues(uuid), public.os_quote_check_base(uuid) from public, anon, authenticated;
revoke all on function public.os_size_can_use(), public.os_size_price(uuid, jsonb), public.os_size_use(uuid, jsonb),
  public.os_size_rule_view(uuid, jsonb, jsonb, jsonb), public.os_size_rules_save(uuid, jsonb), public.os_size_rule_list() from public, anon;
grant execute on function public.os_size_price(uuid, jsonb), public.os_size_use(uuid, jsonb), public.os_size_rule_view(uuid, jsonb, jsonb, jsonb),
  public.os_size_rules_save(uuid, jsonb), public.os_size_rule_list() to authenticated;
grant execute on function public.os_quote_check(uuid) to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270209100000', 'size_pricing');
commit;
-- Products whose new sizes can now be priced (once their size rules are checked)
select count(*) as products_with_cost_sheet, count(*) filter (where p.dims <> '{}'::jsonb) as with_catalogue_size from public.products p join public.cost_sheets s on s.id = public.os_size_base_sheet(p.id);
