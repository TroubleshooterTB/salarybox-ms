-- Step 58: Costing helpers: read a photo of the working paper, second check against past costings, closest products. Nothing here changes any costing.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270222100000') then raise exception 'Step already run: Step 58 is on live already. Nothing was changed.'; end if;
if not exists (select 1 from supabase_migrations.schema_migrations where version = '20270221100000') then raise exception 'Run Step 57 first. Nothing was changed.'; end if; end $guard$;
-- Costing helpers (GM, 28 Dec 2026): three aids for the Cost Accountant. None of them sets a cost by itself.
--   1. Read his working paper: a photo of his handwritten sum is read by the AI (server route) and shown beside his
--      lines; he chooses to use the figures. os_cost_paper_context gives the route his grades and cost heads.
--   2. Second check: before he confirms, a costing is compared with the approved costings of the same type
--      (os_cost_sheet_check): parts most of them have that this one lacks, parts few of them have, and amounts far
--      from the usual. Plain arithmetic on his own past costings, no AI.
--   3. Closest products: approved costings ranked by type and shared words (os_cost_closest), for items the file reader
--      found no similar product for.
-- Additive. No SalaryBox table is touched.

insert into public.os_settings (key, value, description) values
  ('costing.paper_read_daily', '30', 'Costing: how many working-paper photos one person can have read by the AI in a day')
on conflict (key) do nothing;

-- ── 1. What the paper reader needs: material groups with their grades, and the cost heads ──
create or replace function public.os_cost_paper_context(p_sheet uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.os_costing_editor() then raise exception 'Only Costing can do this' using errcode = '42501'; end if;
  if not exists (select 1 from public.cost_sheets where id = p_sheet) then raise exception 'Costing not found'; end if;
  return jsonb_build_object(
    'limit', coalesce((select (value #>> '{}')::int from public.os_settings where key = 'costing.paper_read_daily'), 30),
    'groups', (select jsonb_agg(jsonb_build_object('code', g.code, 'label', i.label, 'unit', i.unit,
                 'grades', (select coalesce(jsonb_agg(jsonb_build_object('name', m.name, 'rate', public.os_material_rate(m.id)) order by m.name), '[]')
                            from public.cost_materials m where m.cost_group = g.code and not m.is_one_off and m.is_active)) order by g.n)
               from (values ('al', 1), ('ms', 2), ('ss', 3), ('wicker', 4), ('rope', 5), ('fabric', 6)) g(code, n)
               cross join lateral public.os_cost_group_info(g.code) i),
    'heads', (select coalesce(jsonb_agg(jsonb_build_object('code', h.code, 'name', h.name) order by h.sort), '[]')
              from public.cost_heads h where h.is_active));
end;
$$;

-- ── 2. Second check against past costings of the same type ──
-- Each costing is reduced to parts: a material group (kg or m before waste) or a cost head (₹). A part "is there"
-- when above zero. Peers: approved costings of the same type, other than this one and its own versions.
create or replace function public.os_cost_sheet_check(p_sheet uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  s record; v_type text; v_n int; out jsonb := '[]'; r record; v_med numeric; v_tot numeric; v_peers uuid[]; v_mine text[]; v_alt text[]; v_alt_peers int;
  fmt_part text;
begin
  if not public.os_costing_viewer() then raise exception 'Only Costing can see this' using errcode = '42501'; end if;
  select * into s from public.cost_sheets where id = p_sheet;
  if not found then raise exception 'Costing not found'; end if;
  v_type := lower(btrim(coalesce(s.type_label, '')));
  if v_type = '' then
    return jsonb_build_array(jsonb_build_object('level', 'info', 'text', 'Give this costing a type (e.g. Dining chair) to compare it with past costings.'));
  end if;

  select coalesce(array_agg(cs.id), '{}') into v_peers from public.cost_sheets cs
  where cs.status = 'approved' and lower(btrim(coalesce(cs.type_label, ''))) = v_type and cs.id <> s.id
    and coalesce(cs.family_id, cs.id) <> coalesce(s.family_id, s.id);
  v_n := coalesce(array_length(v_peers, 1), 0);
  if v_n < 4 then
    return jsonb_build_array(jsonb_build_object('level', 'info', 'text',
      format('Only %s past approved costing(s) of type "%s", too few to compare.', v_n, s.type_label)));
  end if;

  select coalesce(array_agg(distinct coalesce(m.cost_group, '')), '{}') into v_mine
  from public.cost_sheet_lines l join public.cost_materials m on m.id = l.material_id
  where l.sheet_id = s.id and l.line_type = 'material' and l.qty > 0 and m.cost_group is not null;

  for r in
    with parts as (
      select l.sheet_id, coalesce(m.cost_group, 'm:' || m.id::text) as part, 'q' as kind, sum(l.qty) as v
      from public.cost_sheet_lines l join public.cost_materials m on m.id = l.material_id
      where l.line_type = 'material' and m.cost_group is not null and (l.sheet_id = s.id or l.sheet_id = any(v_peers))
      group by 1, 2
      union all
      select l.sheet_id, l.head_code, 'a', sum(l.amount)
      from public.cost_sheet_lines l
      where l.line_type = 'fixed' and (l.sheet_id = s.id or l.sheet_id = any(v_peers))
      group by 1, 2
    ), named as (
      select p.part, max(p.kind) as kind,
             coalesce((select i.label from public.os_cost_group_info(p.part) i), (select h.name from public.cost_heads h where h.code = p.part), p.part) as label,
             coalesce((select i.unit from public.os_cost_group_info(p.part) i), '₹') as unit,
             count(*) filter (where p.sheet_id <> s.id and p.v > 0) as n_have,
             max(p.v) filter (where p.sheet_id = s.id) as mine,
             (percentile_cont(0.5) within group (order by p.v) filter (where p.sheet_id <> s.id and p.v > 0))::numeric as med
      from parts p group by p.part
    )
    select * from named order by n_have desc
  loop
    -- wicker and rope are one choice (the weave), aluminium and MS are one choice (the frame)
    v_alt := case when r.part in ('wicker', 'rope') then array['wicker', 'rope'] when r.part in ('al', 'ms') then array['al', 'ms'] end;
    if v_alt is not null then
      select count(distinct l.sheet_id) into v_alt_peers
      from public.cost_sheet_lines l join public.cost_materials m on m.id = l.material_id
      where l.sheet_id = any(v_peers) and l.line_type = 'material' and l.qty > 0 and m.cost_group = any(v_alt);
      -- has the other choice: not "missing"; peers mostly use the same kind of part: not "rare"
      if coalesce(r.mine, 0) = 0 and v_mine && v_alt then continue; end if;
      if coalesce(r.mine, 0) > 0 and r.n_have <= floor(v_n * 0.1) and v_alt_peers >= ceil(v_n * 0.6) then continue; end if;
    end if;
    fmt_part := case when r.kind = 'q' then to_char(r.mine, 'FM999990.###') || ' ' || r.unit else '₹' || to_char(round(r.mine), 'FM99,99,99,990') end;
    if coalesce(r.mine, 0) = 0 and r.n_have >= greatest(3, ceil(v_n * 0.6)) then
      out := out || jsonb_build_object('level', 'warn', 'part', r.part, 'text',
        format('%s of %s past %s costings have %s; this one has none.', r.n_have, v_n, lower(s.type_label), lower(r.label)));
    elsif coalesce(r.mine, 0) > 0 and r.n_have <= floor(v_n * 0.1) then
      out := out || jsonb_build_object('level', 'info', 'part', r.part, 'text',
        format('Only %s of %s past %s costings have %s. Check it belongs here.', r.n_have, v_n, lower(s.type_label), lower(r.label)));
    elsif coalesce(r.mine, 0) > 0 and r.n_have >= 3 and r.med > 0 and (r.mine / r.med > 2.5 or r.mine / r.med < 0.4) then
      out := out || jsonb_build_object('level', 'warn', 'part', r.part, 'text',
        format('%s: %s is %s the usual (%s, the middle of %s past costings). Fine if the size or design differs; check it.',
          r.label, fmt_part,
          case when r.mine / r.med > 1 then round(r.mine / r.med, 1) || '×' else round(r.mine / r.med * 100) || '% of' end,
          case when r.kind = 'q' then to_char(r.med, 'FM999990.###') || ' ' || r.unit else '₹' || to_char(round(r.med), 'FM99,99,99,990') end,
          r.n_have));
    end if;
  end loop;

  select (percentile_cont(0.5) within group (order by cs.total_cost))::numeric into v_med
  from public.cost_sheets cs where cs.id = any(v_peers) and cs.total_cost > 0;
  v_tot := s.total_cost;
  if v_med > 0 and v_tot > 0 and (v_tot / v_med > 2 or v_tot / v_med < 0.5) then
    out := out || jsonb_build_object('level', 'info', 'part', 'total', 'text',
      format('TOTAL ₹%s is %s the middle of %s past %s costings (₹%s).', to_char(round(v_tot), 'FM99,99,99,990'),
        case when v_tot / v_med > 1 then round(v_tot / v_med, 1) || '×' else round(v_tot / v_med * 100) || '% of' end,
        v_n, lower(s.type_label), to_char(round(v_med), 'FM99,99,99,990')));
  end if;
  if out = '[]'::jsonb then
    out := jsonb_build_array(jsonb_build_object('level', 'ok', 'text',
      format('In line with %s past %s costings: same parts, amounts in the usual range.', v_n, lower(s.type_label))));
  end if;
  return out;
end;
$$;

-- ── 3. Closest approved costings ──
drop function if exists public.os_cost_closest(text, text, uuid, int);
-- p_name: the item's own name (counts most, above all in the costing's type); p_more: its materials (count a little).
create or replace function public.os_cost_closest(p_name text, p_more text default null, p_exclude uuid default null, p_limit int default 6)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_strong text[]; v_weak text[];
  v_stop text[] := array['the', 'and', 'with', 'for', 'size', 'seater', 'one', 'two', 'three', 'dia', 'mm', 'make', 'new', 'similar',
                         'alu', 'aluminium', 'aluminum', 'top', 'base', 'frame', 'finish', 'colour', 'color', 'as', 'per', 'drawing'];
begin
  if not public.os_costing_viewer() then raise exception 'Only Costing can see this' using errcode = '42501'; end if;
  select coalesce(array_agg(distinct w), '{}') into v_strong from regexp_split_to_table(lower(coalesce(p_name, '')), '[^a-z0-9]+') w
  where length(w) >= 3 and w <> all(v_stop);
  -- the names the costing sheet uses for the same things
  v_strong := v_strong
    || case when 'coffee' = any(v_strong) or 'center' = any(v_strong) then array['centre'] else '{}' end
    || case when 'armchair' = any(v_strong) or 'armchairs' = any(v_strong) then array['chair'] else '{}' end
    || case when 'sofa' = any(v_strong) then array['seater'] else '{}' end;
  select coalesce(array_agg(distinct w), '{}') into v_weak from regexp_split_to_table(lower(coalesce(p_more, '')), '[^a-z0-9]+') w
  where length(w) >= 4 and w <> all(v_stop) and w <> all(v_strong);
  return (
    select coalesce(jsonb_agg(jsonb_build_object('sheet_id', t.id, 'name', t.name, 'type_label', t.type_label, 'size_label', t.size_label,
             'unit_cost', t.total_cost, 'score', t.score) order by t.score desc, t.name), '[]')
    from (
      select cs.id, cs.name, cs.type_label, cs.size_label, cs.total_cost,
             (select count(*) * 4 from unnest(v_strong) w where lower(coalesce(cs.type_label, '')) ~ ('\m' || w))::int
             + (select count(*) * 2 from unnest(v_strong) w where lower(cs.name) ~ ('\m' || w))::int
             + (select count(*) from unnest(v_weak) w where lower(cs.name || ' ' || coalesce(cs.type_label, '')) ~ ('\m' || w))::int as score
      from public.cost_sheets cs
      where cs.status = 'approved' and (p_exclude is null or cs.id <> p_exclude)
      order by score desc, cs.name
      limit greatest(1, least(p_limit, 20))
    ) t where t.score >= 4);
end;
$$;

revoke all on function public.os_cost_paper_context(uuid), public.os_cost_sheet_check(uuid), public.os_cost_closest(text, text, uuid, int) from public, anon;
grant execute on function public.os_cost_paper_context(uuid), public.os_cost_sheet_check(uuid), public.os_cost_closest(text, text, uuid, int) to authenticated;
insert into supabase_migrations.schema_migrations (version, name) values ('20270222100000', 'costing_helpers');
commit;
select (select count(*) from pg_proc where proname in ('os_cost_paper_context','os_cost_sheet_check','os_cost_closest')) as new_functions, (select count(*) from public.cost_sheets where status = 'approved' and legacy_ref like 'GS1!%') as costings_to_compare;
