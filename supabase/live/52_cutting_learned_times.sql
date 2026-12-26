-- Step 52: aluminium cutting plan and learned standard times. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270215100000') then raise exception 'Step already run: 20270215100000_cutting_learned_times.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Aluminium cutting plan and learned standard times (GM, Phase 5, 26 Dec 2026).
--
-- Cutting plan
--  * Each profile (aluminium / MS / SS pipe, patti, angle…) has a bar length (default 6 m) and, optionally, kg per metre.
--  * Each product has a cut list: which profile, which part, cut length in mm, pieces per product. A custom order line
--    can have its own cut list, which is used instead of the product's.
--  * The Production Engineer or a supervisor picks the orders to cut. The system lays every piece onto bars, longest
--    first, into the bar that leaves the least over (saw cut 3 mm per piece, 20 mm trimmed off each new bar), using
--    kept offcuts before new bars. It shows bars needed per profile, the cuts on each bar, waste % and kg to issue.
--  * When the cutting is done, used offcuts are marked used and pieces left over of 300 mm or more are kept as offcuts
--    for the next plan; shorter ones count as scrap.
-- Learned standard times
--  * From the floor's start/finish times, the usual minutes per piece (the middle value, so one odd job does not skew
--    it) for each work centre and product type over the last 180 days. Where at least 5 jobs are recorded and it is
--    more than 15% away from the set time, it is suggested; the Factory Manager or Production Engineer applies it.
--  * Where no time is set by hand, the daily plan uses the learned time. A note on the 1st of the month lists suggestions.
-- Additive; nothing in SalaryBox changes.

insert into public.os_settings (key, value, description) values
  ('cutting.bar_length_mm', '6000', 'Length of a new profile bar in mm, unless set on the profile'),
  ('cutting.kerf_mm', '3', 'Saw cut width in mm, lost on every cut'),
  ('cutting.end_trim_mm', '20', 'Trimmed off each new bar before cutting, in mm'),
  ('cutting.min_offcut_mm', '300', 'Leftover pieces this long or longer are kept as offcuts'),
  ('production.learn_min_jobs', '5', 'Recorded jobs needed before a learned time is suggested or used'),
  ('production.learn_change_pct', '15', 'Suggest a learned time when it differs from the set time by more than this %')
on conflict (key) do nothing;
insert into public.number_series (code, name, format, per_brand) values ('cut_plan', 'Cutting plan', 'CUT/{FY}/{SEQ}', false)
on conflict (code) do nothing;
insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('production.time_suggestions', 'production', 'Standard times to review', 'On the 1st: work centres whose learned time differs from the set time', false, 80)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values ('production.time_suggestions', 'role', 'factory_manager', '{in_app}'),
             ('production.time_suggestions', 'role', 'production_engineer', '{in_app}')) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

alter table public.cost_materials add column if not exists bar_length_mm int check (bar_length_mm is null or bar_length_mm between 100 and 20000);
alter table public.cost_materials add column if not exists kg_per_m numeric(10,4) check (kg_per_m is null or kg_per_m > 0);

create or replace function public.os_cut_editor()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (coalesce(public.os_bom_editor(), false) or coalesce(public.os_floor_approver(), false));
$$;
create or replace function public.os_cut_runner()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (coalesce(public.os_cut_editor(), false) or coalesce(public.os_floor_runner(), false));
$$;

create table if not exists public.cut_list_lines (
  id uuid primary key default gen_random_uuid(),
  product_id uuid references public.products(id) on delete cascade,
  order_line_id uuid references public.order_lines(id) on delete cascade,
  material_id uuid not null references public.cost_materials(id),
  part text not null,
  length_mm numeric(8,1) not null check (length_mm > 0 and length_mm <= 20000),
  qty_per_piece int not null default 1 check (qty_per_piece between 1 and 500),
  angle text,
  note text,
  sort int not null default 100,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  check ((product_id is null) <> (order_line_id is null))
);
create index if not exists cut_list_lines_p on public.cut_list_lines (product_id);
create index if not exists cut_list_lines_l on public.cut_list_lines (order_line_id);

create table if not exists public.cut_plans (
  id uuid primary key default gen_random_uuid(),
  number text not null unique,
  status text not null default 'draft' check (status in ('draft', 'cut', 'cancelled')),
  order_ids uuid[] not null default '{}',
  settings jsonb not null default '{}',
  issues jsonb not null default '[]',
  note text,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  cut_by uuid references public.profiles(id) on delete set null,
  cut_at timestamptz,
  cancelled_at timestamptz
);
create table if not exists public.cut_offcuts (
  id uuid primary key default gen_random_uuid(),
  material_id uuid not null references public.cost_materials(id),
  length_mm numeric(8,1) not null check (length_mm > 0),
  status text not null default 'available' check (status in ('available', 'used', 'scrapped')),
  from_plan_id uuid references public.cut_plans(id) on delete set null,
  reserved_plan_id uuid references public.cut_plans(id) on delete set null,
  used_plan_id uuid references public.cut_plans(id) on delete set null,
  place text,
  note text,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now()
);
create index if not exists cut_offcuts_m on public.cut_offcuts (material_id, status);
create table if not exists public.cut_plan_bars (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.cut_plans(id) on delete cascade,
  material_id uuid not null references public.cost_materials(id),
  bar_no int not null,
  source text not null check (source in ('new', 'offcut')),
  offcut_id uuid references public.cut_offcuts(id) on delete set null,
  length_mm numeric(8,1) not null,
  used_mm numeric(10,1) not null default 0,
  leftover_mm numeric(8,1) not null default 0,
  keep_leftover boolean not null default false
);
create table if not exists public.cut_plan_pieces (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.cut_plans(id) on delete cascade,
  bar_id uuid references public.cut_plan_bars(id) on delete cascade,
  material_id uuid not null references public.cost_materials(id),
  order_id uuid references public.orders(id) on delete set null,
  order_line_id uuid references public.order_lines(id) on delete set null,
  part text not null,
  length_mm numeric(8,1) not null,
  seq int not null default 0,
  too_long boolean not null default false
);
create index if not exists cut_plan_pieces_p on public.cut_plan_pieces (plan_id, bar_id);
alter table public.cut_list_lines enable row level security;
alter table public.cut_plans enable row level security;
alter table public.cut_offcuts enable row level security;
alter table public.cut_plan_bars enable row level security;
alter table public.cut_plan_pieces enable row level security;
revoke all on public.cut_list_lines, public.cut_plans, public.cut_offcuts, public.cut_plan_bars, public.cut_plan_pieces from anon, authenticated;

-- Profiles: the metal stock items (pipes, patti, angles…) with their bar length and kg per metre
create or replace function public.os_cut_profiles()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.os_floor_viewer() then raise exception 'Only the factory team sees this' using errcode = '42501'; end if;
  return jsonb_build_object('can_edit', public.os_cut_editor(), 'can_run', public.os_cut_runner(),
    'bar_length_mm', public.os_setting_num('cutting.bar_length_mm', 6000), 'kerf_mm', public.os_setting_num('cutting.kerf_mm', 3),
    'end_trim_mm', public.os_setting_num('cutting.end_trim_mm', 20), 'min_offcut_mm', public.os_setting_num('cutting.min_offcut_mm', 300),
    'profiles', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'code', m.code, 'name', m.name, 'unit', m.unit, 'bar_length_mm', m.bar_length_mm, 'kg_per_m', m.kg_per_m,
        'offcuts', (select count(*) from public.cut_offcuts o where o.material_id = m.id and o.status = 'available'),
        'in_cut_lists', (select count(*) from public.cut_list_lines l where l.material_id = m.id)) order by m.name)
      from public.cost_materials m where m.is_active and m.kind = 'metal'), '[]'));
end;
$$;

create or replace function public.os_cut_profile_save(p_material uuid, p_bar_length_mm int, p_kg_per_m numeric)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_cut_editor() then raise exception 'Only the Production Engineer or Factory Manager sets profile details' using errcode = '42501'; end if;
  update public.cost_materials set bar_length_mm = p_bar_length_mm, kg_per_m = p_kg_per_m, updated_at = now(), updated_by = auth.uid()
  where id = p_material and kind = 'metal';
  if not found then raise exception 'Profile not found'; end if;
end;
$$;

-- Cut list of a product, or of one order line (its own list replaces the product's)
create or replace function public.os_cut_list_get(p_product uuid, p_order_line uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.os_floor_viewer() and not public.os_cut_editor() then raise exception 'Only the factory team sees cut lists' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'material_id', l.material_id, 'material', m.name, 'part', l.part, 'length_mm', l.length_mm,
      'qty_per_piece', l.qty_per_piece, 'angle', l.angle, 'note', l.note, 'sort', l.sort) order by l.sort, l.length_mm desc)
    from public.cut_list_lines l join public.cost_materials m on m.id = l.material_id
    where (p_order_line is not null and l.order_line_id = p_order_line) or (p_order_line is null and l.product_id = p_product)), '[]');
end;
$$;

-- Replace the whole cut list of a product or an order line. p_lines: [{material_id, part, length_mm, qty_per_piece, angle, note}]
create or replace function public.os_cut_list_save(p_product uuid, p_order_line uuid, p_lines jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare r jsonb; n int := 0;
begin
  if not public.os_cut_editor() then raise exception 'Only the Production Engineer or Factory Manager edits cut lists' using errcode = '42501'; end if;
  if (p_product is null) = (p_order_line is null) then raise exception 'Pick a product or one order line'; end if;
  if jsonb_typeof(coalesce(p_lines, '[]')) <> 'array' then raise exception 'Bad cut list'; end if;
  delete from public.cut_list_lines where (p_product is not null and product_id = p_product) or (p_order_line is not null and order_line_id = p_order_line);
  for r in select x from jsonb_array_elements(coalesce(p_lines, '[]')) x loop
    if coalesce(public.os_num(r->>'length_mm'), 0) <= 0 then continue; end if;
    if not exists (select 1 from public.cost_materials where id = (r->>'material_id')::uuid and kind = 'metal') then raise exception 'Pick the profile for every cut'; end if;
    insert into public.cut_list_lines (product_id, order_line_id, material_id, part, length_mm, qty_per_piece, angle, note, sort)
    values (p_product, p_order_line, (r->>'material_id')::uuid, coalesce(nullif(btrim(r->>'part'), ''), 'Piece'), public.os_num(r->>'length_mm'),
            greatest(1, coalesce(public.os_num(r->>'qty_per_piece')::int, 1)), nullif(btrim(r->>'angle'), ''), nullif(btrim(r->>'note'), ''), n * 10);
    n := n + 1;
  end loop;
  return n;
end;
$$;

-- Open orders that can be cut, with whether their lines have cut lists
create or replace function public.os_cut_orders()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.os_floor_viewer() then raise exception 'Only the factory team sees this' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(x order by x->>'deliver_by' nulls last, x->>'number') from (
    select jsonb_build_object('order_id', o.id, 'number', o.number,
      'mo', (select string_agg(f.number, ', ' order by f.number) from public.factory_orders f where f.order_id = o.id and f.status <> 'cancelled'),
      'client', coalesce((select f.client_name from public.factory_orders f where f.order_id = o.id and f.client_name is not null limit 1), c.name),
      'deliver_by', (select min(f.deliver_by) from public.factory_orders f where f.order_id = o.id and f.status = 'open'),
      'lines', count(ol.id),
      'with_cut_list', count(ol.id) filter (where exists (select 1 from public.cut_list_lines l where l.order_line_id = ol.id or (l.product_id = ol.product_id and l.order_line_id is null))),
      'in_plan', exists (select 1 from public.cut_plans p where p.status <> 'cancelled' and o.id = any (p.order_ids))) x
    from public.orders o
    left join public.contacts c on c.id = o.contact_id
    join public.order_lines ol on ol.order_id = o.id and ol.line_kind = 'product' and coalesce(ol.qty, 0) > 0
    where o.status not in ('cancelled', 'delivered', 'installed', 'closed')
      and (exists (select 1 from public.factory_orders f where f.order_id = o.id and f.status = 'open') or not coalesce(o.imported, false))
    group by o.id, o.number, c.name) s), '[]');
end;
$$;

-- Lay the pieces of these orders onto bars (best fit, longest first, offcuts first)
create or replace function public.os_cut_plan_make(p_orders uuid[], p_note text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_plan uuid; v_kerf numeric := public.os_setting_num('cutting.kerf_mm', 3); v_trim numeric := public.os_setting_num('cutting.end_trim_mm', 20);
        v_bar_default numeric := public.os_setting_num('cutting.bar_length_mm', 6000); v_min_off numeric := public.os_setting_num('cutting.min_offcut_mm', 300);
        v_issues jsonb := '[]'; m record; pc record; b record; v_bar_len numeric; v_no int; v_seq int; v_bar uuid;
begin
  if not public.os_cut_runner() then raise exception 'Only the Production Engineer, Factory Manager or a supervisor makes cutting plans' using errcode = '42501'; end if;
  if coalesce(array_length(p_orders, 1), 0) = 0 then raise exception 'Pick at least one order'; end if;
  insert into public.cut_plans (number, order_ids, settings, note)
  values (public.next_document_number('cut_plan', null, public.os_today()), p_orders,
          jsonb_build_object('kerf_mm', v_kerf, 'end_trim_mm', v_trim, 'bar_length_mm', v_bar_default, 'min_offcut_mm', v_min_off), nullif(btrim(p_note), ''))
  returning id into v_plan;

  -- every piece to cut
  create temp table _pc on commit drop as
  select l.material_id, ol.order_id, ol.id as order_line_id, l.part || case when l.angle is not null then ' (' || l.angle || ')' else '' end as part, l.length_mm
  from public.order_lines ol
  cross join lateral (
    select x.* from public.cut_list_lines x where x.order_line_id = ol.id
    union all
    select x.* from public.cut_list_lines x where x.product_id = ol.product_id and x.order_line_id is null
      and not exists (select 1 from public.cut_list_lines y where y.order_line_id = ol.id)
  ) l
  cross join lateral generate_series(1, (ceil(ol.qty)::int * l.qty_per_piece)) g
  where ol.order_id = any (p_orders) and ol.line_kind = 'product' and coalesce(ol.qty, 0) > 0;

  select coalesce(jsonb_agg(jsonb_build_object('order', o.number, 'line', left(coalesce(ol.description, p.name, ''), 80), 'issue', 'No cut list for this item')), '[]')
  into v_issues
  from public.order_lines ol join public.orders o on o.id = ol.order_id left join public.products p on p.id = ol.product_id
  where ol.order_id = any (p_orders) and ol.line_kind = 'product' and coalesce(ol.qty, 0) > 0
    and not exists (select 1 from public.cut_list_lines l where l.order_line_id = ol.id or (l.product_id = ol.product_id and l.order_line_id is null));

  create temp table _bars (id uuid, remaining numeric, is_offcut boolean, used boolean) on commit drop;
  for m in select distinct _pc.material_id, cm.bar_length_mm from _pc join public.cost_materials cm on cm.id = _pc.material_id loop
    v_bar_len := coalesce(m.bar_length_mm, v_bar_default);
    v_no := 0; v_seq := 0;
    truncate _bars;
    -- kept offcuts of this profile, free for this plan
    for b in select o.id, o.length_mm from public.cut_offcuts o
             where o.material_id = m.material_id and o.status = 'available' and o.reserved_plan_id is null order by o.length_mm loop
      v_no := v_no + 1;
      insert into public.cut_plan_bars (plan_id, material_id, bar_no, source, offcut_id, length_mm) values (v_plan, m.material_id, v_no, 'offcut', b.id, b.length_mm)
      returning id into v_bar;
      insert into _bars values (v_bar, b.length_mm, true, false);
    end loop;
    for pc in select * from _pc where _pc.material_id = m.material_id order by length_mm desc loop
      v_seq := v_seq + 1;
      if pc.length_mm + v_kerf > v_bar_len - v_trim then
        insert into public.cut_plan_pieces (plan_id, material_id, order_id, order_line_id, part, length_mm, seq, too_long)
        values (v_plan, m.material_id, pc.order_id, pc.order_line_id, pc.part, pc.length_mm, v_seq, true);
        continue;
      end if;
      select id into v_bar from _bars where remaining >= pc.length_mm + v_kerf order by remaining, is_offcut desc limit 1;
      if v_bar is null then
        v_no := v_no + 1;
        insert into public.cut_plan_bars (plan_id, material_id, bar_no, source, length_mm) values (v_plan, m.material_id, v_no, 'new', v_bar_len)
        returning id into v_bar;
        insert into _bars values (v_bar, v_bar_len - v_trim, false, false);
      end if;
      update _bars set remaining = remaining - pc.length_mm - v_kerf, used = true where id = v_bar;
      insert into public.cut_plan_pieces (plan_id, bar_id, material_id, order_id, order_line_id, part, length_mm, seq)
      values (v_plan, v_bar, m.material_id, pc.order_id, pc.order_line_id, pc.part, pc.length_mm, v_seq);
      v_bar := null;
    end loop;
    -- offcuts not needed stay free
    delete from public.cut_plan_bars x using _bars t where x.id = t.id and t.is_offcut and not t.used;
    update public.cut_plan_bars x set used_mm = s.used, leftover_mm = greatest(t.remaining, 0), keep_leftover = t.remaining >= v_min_off
    from _bars t, lateral (select coalesce(sum(p.length_mm), 0) as used from public.cut_plan_pieces p where p.bar_id = t.id) s
    where x.id = t.id;
    -- renumber: new bars first, then offcuts
    update public.cut_plan_bars x set bar_no = r.n
    from (select id, row_number() over (order by source, length_mm desc, bar_no) as n from public.cut_plan_bars where plan_id = v_plan and material_id = m.material_id) r
    where x.id = r.id;
  end loop;

  update public.cut_offcuts o set reserved_plan_id = v_plan from public.cut_plan_bars pb where pb.plan_id = v_plan and pb.offcut_id = o.id;
  select v_issues || coalesce((select jsonb_agg(jsonb_build_object('order', o.number, 'line', p.part, 'issue', format('%s mm is longer than one bar', p.length_mm)))
                               from public.cut_plan_pieces p left join public.orders o on o.id = p.order_id where p.plan_id = v_plan and p.too_long), '[]')
  into v_issues;
  update public.cut_plans set issues = v_issues where id = v_plan;
  if not exists (select 1 from public.cut_plan_pieces where plan_id = v_plan) then
    raise exception 'None of these orders has a cut list yet. Add cut lists to the products first.';
  end if;
  return v_plan;
end;
$$;

create or replace function public.os_cut_plan_get(p_plan uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare pl public.cut_plans;
begin
  if not public.os_floor_viewer() then raise exception 'Only the factory team sees cutting plans' using errcode = '42501'; end if;
  select * into pl from public.cut_plans where id = p_plan;
  if pl.id is null then raise exception 'Cutting plan not found'; end if;
  return jsonb_build_object('id', pl.id, 'number', pl.number, 'status', pl.status, 'note', pl.note, 'settings', pl.settings, 'issues', pl.issues,
    'created_at', pl.created_at, 'created_by', (select full_name from public.profiles where id = pl.created_by), 'cut_at', pl.cut_at,
    'can_run', public.os_cut_runner(),
    'orders', coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'number', o.number, 'client', c.name) order by o.number)
                        from public.orders o left join public.contacts c on c.id = o.contact_id where o.id = any (pl.order_ids)), '[]'),
    'profiles', coalesce((select jsonb_agg(jsonb_build_object('material_id', m.id, 'name', m.name, 'kg_per_m', m.kg_per_m,
        'new_bars', (select count(*) from public.cut_plan_bars b where b.plan_id = pl.id and b.material_id = m.id and b.source = 'new'),
        'offcuts_used', (select count(*) from public.cut_plan_bars b where b.plan_id = pl.id and b.material_id = m.id and b.source = 'offcut'),
        'bar_mm', (select coalesce(sum(b.length_mm), 0) from public.cut_plan_bars b where b.plan_id = pl.id and b.material_id = m.id),
        'cut_mm', (select coalesce(sum(p.length_mm), 0) from public.cut_plan_pieces p where p.plan_id = pl.id and p.material_id = m.id and not p.too_long),
        'kept_mm', (select coalesce(sum(b.leftover_mm), 0) from public.cut_plan_bars b where b.plan_id = pl.id and b.material_id = m.id and b.keep_leftover),
        'new_bar_length_mm', coalesce(m.bar_length_mm, (pl.settings->>'bar_length_mm')::numeric),
        'bars', (select jsonb_agg(jsonb_build_object('id', b.id, 'no', b.bar_no, 'source', b.source, 'length_mm', b.length_mm, 'used_mm', b.used_mm,
                   'leftover_mm', b.leftover_mm, 'keep', b.keep_leftover,
                   'pieces', (select jsonb_agg(jsonb_build_object('part', p.part, 'length_mm', p.length_mm, 'order', o.number) order by p.length_mm desc)
                              from public.cut_plan_pieces p left join public.orders o on o.id = p.order_id where p.bar_id = b.id)) order by b.bar_no)
                 from public.cut_plan_bars b where b.plan_id = pl.id and b.material_id = m.id))
      order by m.name)
      from public.cost_materials m where m.id in (select material_id from public.cut_plan_pieces where plan_id = pl.id)), '[]'));
end;
$$;

create or replace function public.os_cut_plans()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.os_floor_viewer() then raise exception 'Only the factory team sees cutting plans' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'number', p.number, 'status', p.status, 'created_at', p.created_at, 'cut_at', p.cut_at,
      'orders', (select string_agg(o.number, ', ' order by o.number) from public.orders o where o.id = any (p.order_ids)),
      'new_bars', (select count(*) from public.cut_plan_bars b where b.plan_id = p.id and b.source = 'new'),
      'waste_pct', (select round(100 * (1 - sum(x.cut) / nullif(sum(x.bar) - sum(x.kept), 0)), 1) from (
          select b.length_mm as bar, case when b.keep_leftover then b.leftover_mm else 0 end as kept,
                 (select coalesce(sum(pp.length_mm), 0) from public.cut_plan_pieces pp where pp.bar_id = b.id) as cut
          from public.cut_plan_bars b where b.plan_id = p.id) x),
      'issues', jsonb_array_length(p.issues)) order by p.created_at desc)
    from public.cut_plans p where p.created_at > now() - interval '180 days'), '[]');
end;
$$;

create or replace function public.os_cut_plan_done(p_plan uuid)
returns int language plpgsql security definer set search_path = public as $$
declare pl public.cut_plans; n int;
begin
  if not public.os_cut_runner() then raise exception 'Only the Production Engineer, Factory Manager or a supervisor marks cutting done' using errcode = '42501'; end if;
  select * into pl from public.cut_plans where id = p_plan for update;
  if pl.status <> 'draft' then raise exception 'This plan is already %', case when pl.status = 'cut' then 'marked as cut' else 'cancelled' end; end if;
  update public.cut_offcuts o set status = 'used', used_plan_id = pl.id, reserved_plan_id = null
  from public.cut_plan_bars b where b.plan_id = pl.id and b.offcut_id = o.id;
  insert into public.cut_offcuts (material_id, length_mm, from_plan_id, note)
  select b.material_id, b.leftover_mm, pl.id, 'Left from ' || pl.number || ' bar ' || b.bar_no from public.cut_plan_bars b where b.plan_id = pl.id and b.keep_leftover;
  get diagnostics n = row_count;
  update public.cut_plans set status = 'cut', cut_at = now(), cut_by = auth.uid() where id = pl.id;
  return n;
end;
$$;

create or replace function public.os_cut_plan_cancel(p_plan uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_cut_runner() then raise exception 'Only the Production Engineer, Factory Manager or a supervisor cancels cutting plans' using errcode = '42501'; end if;
  update public.cut_plans set status = 'cancelled', cancelled_at = now() where id = p_plan and status = 'draft';
  if not found then raise exception 'Only a plan not yet cut can be cancelled'; end if;
  update public.cut_offcuts set reserved_plan_id = null where reserved_plan_id = p_plan;
end;
$$;

-- Offcuts kept on the rack: list, add by hand, scrap
create or replace function public.os_cut_offcuts(p_material uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.os_floor_viewer() then raise exception 'Only the factory team sees this' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'material_id', o.material_id, 'material', m.name, 'length_mm', o.length_mm, 'place', o.place, 'note', o.note,
      'created_at', o.created_at, 'reserved', (select number from public.cut_plans where id = o.reserved_plan_id)) order by m.name, o.length_mm desc)
    from public.cut_offcuts o join public.cost_materials m on m.id = o.material_id
    where o.status = 'available' and (p_material is null or o.material_id = p_material)), '[]');
end;
$$;
create or replace function public.os_cut_offcut_save(p_material uuid, p_length_mm numeric, p_qty int default 1, p_place text default null)
returns int language plpgsql security definer set search_path = public as $$
begin
  if not public.os_cut_runner() then raise exception 'Only the factory team adds offcuts' using errcode = '42501'; end if;
  if coalesce(p_length_mm, 0) <= 0 then raise exception 'Enter the length in mm'; end if;
  if not exists (select 1 from public.cost_materials where id = p_material and kind = 'metal') then raise exception 'Pick the profile'; end if;
  insert into public.cut_offcuts (material_id, length_mm, place, note)
  select p_material, p_length_mm, nullif(btrim(p_place), ''), 'Added by hand' from generate_series(1, greatest(1, least(coalesce(p_qty, 1), 100)));
  return greatest(1, least(coalesce(p_qty, 1), 100));
end;
$$;
create or replace function public.os_cut_offcut_scrap(p_offcut uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_cut_runner() then raise exception 'Only the factory team scraps offcuts' using errcode = '42501'; end if;
  update public.cut_offcuts set status = 'scrapped' where id = p_offcut and status = 'available' and reserved_plan_id is null;
  if not found then raise exception 'This offcut is in a cutting plan or already gone'; end if;
end;
$$;

-- ── Learned standard times ─────────────────────────────────────────────────────────────────────────────
-- Minutes per piece of each recorded job (time logs of one job card added up), last N days
create or replace function public.os_job_rates(p_days int default 180)
returns table (work_centre_id uuid, category_id uuid, job_card_id uuid, rate numeric)
language sql stable security definer set search_path = public as $$
  select c.work_centre_id, p.category_id, c.id, sum(t.minutes) / sum(t.pieces)
  from public.job_time_logs t
  join public.job_cards c on c.id = t.job_card_id and c.kind = 'make'
  left join public.order_lines ol on ol.id = c.order_line_id
  left join public.products p on p.id = ol.product_id
  where t.ended_at > now() - make_interval(days => p_days) and coalesce(t.pieces, 0) > 0 and coalesce(t.minutes, 0) > 0
  group by c.work_centre_id, p.category_id, c.id
  having sum(t.pieces) > 0;
$$;
revoke all on function public.os_job_rates(int) from public, anon, authenticated;

-- Standard minutes per piece: set for the product type, set for the work centre, learned for the product type,
-- learned for the work centre, setting. Learned = middle value of the last 180 days' jobs, when there are enough.
create or replace function public.os_minutes_per_piece(p_centre uuid, p_category uuid)
returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(
    (select minutes_per_piece from public.work_centre_times where work_centre_id = p_centre and category_id = p_category),
    (select minutes_per_piece from public.work_centre_times where work_centre_id = p_centre and category_id is null),
    (select round(percentile_cont(0.5) within group (order by r.rate)::numeric, 1) from public.os_job_rates(180) r
     where r.work_centre_id = p_centre and p_category is not null and r.category_id = p_category
     having count(*) >= public.os_setting_num('production.learn_min_jobs', 5)),
    (select round(percentile_cont(0.5) within group (order by r.rate)::numeric, 1) from public.os_job_rates(180) r
     where r.work_centre_id = p_centre having count(*) >= public.os_setting_num('production.learn_min_jobs', 5)),
    public.os_setting_num('production.default_minutes_per_piece', 120));
$$;

create or replace function public.os_learned_times(p_days int default 180)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_min int := public.os_setting_num('production.learn_min_jobs', 5)::int; v_pct numeric := public.os_setting_num('production.learn_change_pct', 15);
begin
  if not public.os_floor_viewer() then raise exception 'Only the factory team sees standard times' using errcode = '42501'; end if;
  return jsonb_build_object('days', p_days, 'min_jobs', v_min, 'change_pct', v_pct,
    'can_edit', coalesce(public.os_floor_approver(), false) or coalesce(public.os_bom_editor(), false),
    'rows', coalesce((select jsonb_agg(x order by x->>'centre', x->>'category' nulls first) from (
      select jsonb_build_object('centre_id', w.id, 'centre', w.name, 'category_id', g.category_id,
        'category', case when g.category_id is null then null else (select name from public.product_categories where id = g.category_id) end,
        'jobs', g.jobs, 'learned', g.med, 'low', g.p25, 'high', g.p75,
        'set', (select minutes_per_piece from public.work_centre_times t where t.work_centre_id = w.id and t.category_id is not distinct from g.category_id),
        'in_use', public.os_minutes_per_piece(w.id, g.category_id),
        'suggest', g.jobs >= v_min and (
          (select minutes_per_piece from public.work_centre_times t where t.work_centre_id = w.id and t.category_id is not distinct from g.category_id) is null
          or abs(g.med - (select minutes_per_piece from public.work_centre_times t where t.work_centre_id = w.id and t.category_id is not distinct from g.category_id))
             > v_pct / 100 * (select minutes_per_piece from public.work_centre_times t where t.work_centre_id = w.id and t.category_id is not distinct from g.category_id))) as x
      from (
        select r.work_centre_id, r.category_id, count(*) as jobs,
               round(percentile_cont(0.5) within group (order by r.rate)::numeric, 1) as med,
               round(percentile_cont(0.25) within group (order by r.rate)::numeric, 1) as p25,
               round(percentile_cont(0.75) within group (order by r.rate)::numeric, 1) as p75
        from public.os_job_rates(greatest(30, least(coalesce(p_days, 180), 730))) r
        group by grouping sets ((r.work_centre_id), (r.work_centre_id, r.category_id))
        having not (grouping(r.category_id) = 0 and r.category_id is null)
      ) g join public.work_centres w on w.id = g.work_centre_id) s), '[]'),
    'centres', coalesce((select jsonb_agg(jsonb_build_object('id', w.id, 'name', w.name,
        'set', (select minutes_per_piece from public.work_centre_times t where t.work_centre_id = w.id and t.category_id is null)) order by w.sort, w.name)
      from public.work_centres w where w.is_active and w.default_mode = 'in_house'), '[]'));
end;
$$;

-- On the 1st: tell the Factory Manager and Production Engineer how many times to review
create or replace function public.os_learned_time_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_n int; v_min int := public.os_setting_num('production.learn_min_jobs', 5)::int; v_pct numeric := public.os_setting_num('production.learn_change_pct', 15);
begin
  if extract(day from public.os_today()) <> 1 then return jsonb_build_object('skipped', 'not the 1st'); end if;
  if exists (select 1 from public.notification_outbox o where o.event_key = 'production.time_suggestions' and o.created_at > now() - interval '20 hours') then
    return jsonb_build_object('skipped', 'already sent today');
  end if;
  select count(*) into v_n from (
    select r.work_centre_id, r.category_id, percentile_cont(0.5) within group (order by r.rate) as med
    from public.os_job_rates(180) r group by r.work_centre_id, r.category_id having count(*) >= v_min) g
  left join public.work_centre_times t on t.work_centre_id = g.work_centre_id and t.category_id is not distinct from g.category_id
  where t.id is null or abs(g.med - t.minutes_per_piece) > v_pct / 100 * t.minutes_per_piece;
  if v_n > 0 then
    perform public.os_notify('production.time_suggestions', format('%s standard time%s to review', v_n, case when v_n = 1 then '' else 's' end),
      'The floor''s recorded times differ from the set times. Review and apply them so the daily plan and promised dates stay right.', '/production/times');
  end if;
  return jsonb_build_object('suggestions', v_n);
end;
$$;

revoke all on function public.os_cut_editor(), public.os_cut_runner(), public.os_cut_profiles(), public.os_cut_profile_save(uuid, int, numeric),
  public.os_cut_list_get(uuid, uuid), public.os_cut_list_save(uuid, uuid, jsonb), public.os_cut_orders(), public.os_cut_plan_make(uuid[], text),
  public.os_cut_plan_get(uuid), public.os_cut_plans(), public.os_cut_plan_done(uuid), public.os_cut_plan_cancel(uuid), public.os_cut_offcuts(uuid),
  public.os_cut_offcut_save(uuid, numeric, int, text), public.os_cut_offcut_scrap(uuid), public.os_learned_times(int), public.os_learned_time_sweep() from public, anon;
revoke all on function public.os_learned_time_sweep() from authenticated;
grant execute on function public.os_cut_editor(), public.os_cut_runner(), public.os_cut_profiles(), public.os_cut_profile_save(uuid, int, numeric),
  public.os_cut_list_get(uuid, uuid), public.os_cut_list_save(uuid, uuid, jsonb), public.os_cut_orders(), public.os_cut_plan_make(uuid[], text),
  public.os_cut_plan_get(uuid), public.os_cut_plans(), public.os_cut_plan_done(uuid), public.os_cut_plan_cancel(uuid), public.os_cut_offcuts(uuid),
  public.os_cut_offcut_save(uuid, numeric, int, text), public.os_cut_offcut_scrap(uuid), public.os_learned_times(int) to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270215100000', 'cutting_learned_times');
commit;
-- What it found (counts only)
select (select count(*) from public.cost_materials where kind = 'metal' and is_active) as metal_profiles, (select count(*) from public.factory_orders where status = 'open') as open_factory_orders, (select count(*) from public.job_time_logs) as floor_time_records;
