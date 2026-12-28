-- Costing materials the way the cost accountant's sheet has them: six material groups in the sheet's column order
-- (aluminium, mild steel, stainless steel, wicker, rope, fabric). Each group has named grades (e.g. Fabric: Agora
-- ₹1,350/m), each grade one rate in the rate master, so a rate change updates every costing that uses it and shows the
-- effect. A one-off rate typed on a line ("own rate") becomes a hidden one-off grade with that rate, so copies, size
-- pricing and history keep working unchanged. Store / factory items stay in cost_materials but are not costing grades.
alter table public.cost_materials
  add column if not exists cost_group text,
  add column if not exists is_one_off boolean not null default false;
do $c$ begin
  if not exists (select 1 from pg_constraint where conname = 'cost_materials_cost_group_check') then
    alter table public.cost_materials add constraint cost_materials_cost_group_check
      check (cost_group is null or cost_group in ('al', 'ms', 'ss', 'wicker', 'rope', 'fabric'));
  end if;
end $c$;
create index if not exists cost_materials_group on public.cost_materials (cost_group) where cost_group is not null;

-- the material list for the editor gains the group and whether it is a one-off rate (columns added at the end)
create or replace view public.cost_material_list as
select m.id, m.code, m.name, m.kind, m.unit, m.wastage_pct,
       public.os_material_wastage(m.id, null) as wastage_used, m.finish_option_id, fo.name as finish_option_name,
       m.is_active, m.notes, public.os_material_rate(m.id) as rate,
       (select r.effective_from from public.cost_rates r where r.material_id = m.id and r.status = 'approved'
          and r.effective_from <= current_date order by r.effective_from desc limit 1) as rate_from,
       (select count(*) from public.cost_rates r where r.material_id = m.id and r.status = 'proposed') as proposed,
       (select count(distinct l.sheet_id) from public.cost_sheet_lines l join public.cost_sheets s on s.id = l.sheet_id
          where l.material_id = m.id and s.status <> 'superseded') as sheet_count,
       m.cost_group, m.is_one_off
from public.cost_materials m
left join public.finish_options fo on fo.id = m.finish_option_id
where public.os_costing_viewer();

create or replace function public.os_cost_group_info(p_group text, out kind text, out unit text, out label text, out wastage numeric)
language sql immutable as $$
  select g.kind, g.unit, g.label, g.wastage from (values
    ('al', 'metal', 'kg', 'Aluminium', 10::numeric), ('ms', 'metal', 'kg', 'Mild steel', 10), ('ss', 'metal', 'kg', 'Stainless steel', 10),
    ('wicker', 'weave', 'kg', 'Wicker', 10), ('rope', 'weave', 'kg', 'Rope', 10), ('fabric', 'fabric', 'm', 'Fabric', 0)
  ) g(code, kind, unit, label, wastage) where g.code = p_group;
$$;

-- A one-off rate typed on a cost line: reuse the one-off grade of that group and rate, or make it. Costing only.
create or replace function public.os_cost_own_rate(p_group text, p_rate numeric)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; g record; v_rate numeric := round(p_rate, 2); v_code text;
begin
  if not public.os_costing_editor() then raise exception 'Only Costing can do this' using errcode = '42501'; end if;
  select * into g from public.os_cost_group_info(p_group);
  if g.kind is null then raise exception 'Unknown material group'; end if;
  if v_rate is null or v_rate < 0 then raise exception 'Type a rate'; end if;
  select m.id into v_id from public.cost_materials m
  where m.cost_group = p_group and m.is_one_off and public.os_size_rate(m.id) = v_rate limit 1;
  if v_id is not null then return v_id; end if;
  v_code := 'OWN-' || upper(p_group) || '-' || replace(v_rate::text, '.', '_');
  insert into public.cost_materials (code, name, kind, unit, wastage_pct, cost_group, is_one_off, notes, updated_by)
  values (v_code, g.label || ' · own rate ₹' || rtrim(to_char(v_rate, 'FM99,99,999.99'), '.') || '/' || g.unit, g.kind, g.unit, g.wastage,
          p_group, true, 'A one-off rate typed on a cost line.', auth.uid())
  on conflict (code) do update set is_active = true
  returning id into v_id;
  if not exists (select 1 from public.cost_rates where material_id = v_id and status = 'approved') then
    insert into public.cost_rates (material_id, rate, effective_from, status, note, proposed_by, decided_by, decided_at, decision_note, applied_at)
    values (v_id, v_rate, current_date, 'approved', 'Own rate typed on a cost line', auth.uid(), auth.uid(), now(), 'One-off rate', now());
  end if;
  return v_id;
end;
$$;

-- A new named grade (e.g. "Agora" fabric at ₹1,350/m). Its rate goes to the GM / MD for approval like any rate change.
create or replace function public.os_cost_grade_add(p_group text, p_name text, p_rate numeric)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; g record;
begin
  if not public.os_costing_editor() then raise exception 'Only Costing can do this' using errcode = '42501'; end if;
  select * into g from public.os_cost_group_info(p_group);
  if g.kind is null then raise exception 'Unknown material group'; end if;
  if nullif(btrim(p_name), '') is null then raise exception 'Give the grade a name'; end if;
  insert into public.cost_materials (code, name, kind, unit, wastage_pct, cost_group, notes, updated_by)
  values ('GR-' || upper(p_group) || '-' || upper(substr(md5(random()::text), 1, 5)), g.label || ' · ' || btrim(p_name), g.kind, g.unit,
          g.wastage, p_group, 'Costing grade', auth.uid())
  returning id into v_id;
  perform public.os_rate_propose(v_id, p_rate, null, 'New grade');
  return v_id;
end;
$$;

revoke all on function public.os_cost_own_rate(text, numeric), public.os_cost_grade_add(text, text, numeric) from public, anon;
grant execute on function public.os_cost_own_rate(text, numeric), public.os_cost_grade_add(text, text, numeric) to authenticated;
grant execute on function public.os_cost_group_info(text) to authenticated;
