-- Step 57: Costing questions go to Nikhil first (he answers, or sends to the designer or client); costing grades (named rates per material in his sheet's order, own rate for one-offs).
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version in ('20270220100000','20270221100000')) then raise exception 'Step already run: Step 57 is on live already. Nothing was changed.'; end if;
if not exists (select 1 from supabase_migrations.schema_migrations where version = '20270219100000') then raise exception 'Run Step 56 first. Nothing was changed.'; end if; end $guard$;
-- Questions go to Costing first: the cost accountant answers what they already know (from the meeting, a call with
-- the client, an email, or their own judgement) and sends the rest on to the designer or the client, each with their
-- own printed list. Questions already answered or sent on are kept when the files are read again.
alter table public.costing_project_questions
  add column if not exists route text not null default 'costing',
  add column if not exists routed_at timestamptz,
  add column if not exists answer_from text,
  add column if not exists answered_by uuid references public.profiles(id);
do $c$ begin
  if not exists (select 1 from pg_constraint where conname = 'costing_project_questions_route_check') then
    alter table public.costing_project_questions add constraint costing_project_questions_route_check check (route in ('costing', 'designer', 'client'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'costing_project_questions_answer_from_check') then
    alter table public.costing_project_questions add constraint costing_project_questions_answer_from_check
      check (answer_from is null or answer_from in ('meeting', 'client_call', 'email', 'own', 'designer', 'client'));
  end if;
end $c$;
-- questions already answered before this step: keep them, record as answered by Costing
update public.costing_project_questions set answer_from = 'own' where status = 'answered' and answer_from is null;

create or replace function public.os_cproj_item_checks(i public.costing_project_items, p public.costing_projects)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  f jsonb := public.os_cproj_item_figures(i, p); c jsonb := '[]'; v_gap numeric; v_scaled numeric; iss text; n int := 0;
  v_max numeric := public.os_cset('costing.size_max_change_pct', 40);
begin
  if i.supply = 'exclude' then return '[]'; end if;
  if coalesce(i.qty, 0) <= 0 then c := c || jsonb_build_object('code', 'qty', 'level', 'block', 'text', 'No quantity'); end if;
  if i.supply = 'buy_in' then
    if i.buy_cost is null then c := c || jsonb_build_object('code', 'buy_cost', 'level', 'block', 'text', 'Enter the buying cost per piece'); end if;
  else
    if i.sheet_id is null then
      c := c || jsonb_build_object('code', 'sheet', 'level', 'block', 'text', 'Start the costing: pick a similar product or start blank');
    else
      if coalesce((f->>'lines')::int, 0) = 0 then c := c || jsonb_build_object('code', 'lines', 'level', 'block', 'text', 'The cost sheet has no lines'); end if;
      if coalesce((f->>'missing_rates')::int, 0) > 0 then
        c := c || jsonb_build_object('code', 'rates', 'level', 'block', 'text', (f->>'missing_rates') || ' material(s) have no approved rate');
      end if;
      if i.scale is not null then
        if coalesce((i.scale->>'base_dims_known')::boolean, true) = false then
          c := c || jsonb_build_object('code', 'base_size', 'level', 'warn', 'text', 'The similar product has no size on record, so nothing was scaled. Check every weight.');
        elsif (i.scale->>'change_pct')::numeric > v_max then
          c := c || jsonb_build_object('code', 'far_size', 'level', 'warn', 'text',
            'Size is ' || round((i.scale->>'change_pct')::numeric) || '% away from the similar product. Scaled figures are less reliable.');
        end if;
        v_scaled := (i.scale->>'scaled_unit_cost')::numeric;
        if v_scaled > 0 and (f->>'unit_cost')::numeric > 0 then
          v_gap := abs((f->>'unit_cost')::numeric - v_scaled) / v_scaled * 100;
          if v_gap > public.os_cset('costing.project_cost_gap_pct', 30) then
            c := c || jsonb_build_object('code', 'cost_gap', 'level', 'warn', 'text',
              'Cost is ' || round(v_gap) || '% ' || case when (f->>'unit_cost')::numeric > v_scaled then 'above' else 'below' end
              || ' the scaled similar product (₹' || to_char(v_scaled, 'FM99,99,99,999') || ')');
          end if;
        end if;
      end if;
    end if;
  end if;
  if public.os_size_clean(i.dims) = '{}'::jsonb and i.supply = 'make' then
    c := c || jsonb_build_object('code', 'no_size', 'level', 'warn', 'text', 'No size on the item');
  end if;
  if i.qty_schedule is not null and i.qty_spec is not null and i.qty_schedule <> i.qty_spec then
    c := c || jsonb_build_object('code', 'qty_conflict', 'level', 'warn', 'text',
      'Item list says ' || i.qty_schedule || ', its page says ' || i.qty_spec || '. Costing ' || i.qty || '.');
  end if;
  if (f->>'margin_pct')::numeric < (f->>'floor_pct')::numeric then
    c := c || jsonb_build_object('code', 'margin', 'level', 'warn', 'text',
      'Margin ' || (f->>'margin_pct') || '% is under the ' || (f->>'floor_pct') || '% floor (GM will need to approve)');
  end if;
  for iss in select jsonb_array_elements_text(coalesce(i.issues, '[]')) loop
    n := n + 1;
    c := c || jsonb_build_object('code', 'reader_' || n, 'level', 'warn', 'text', iss);
  end loop;
  if exists (select 1 from public.costing_project_questions q where q.project_id = i.project_id and q.status = 'open' and q.priority = 'high'
             and i.item_code is not null and q.item_codes ilike '%' || i.item_code || '%') then
    c := c || jsonb_build_object('code', 'question', 'level', 'warn', 'text',
      (select case q.route when 'designer' then 'A high-priority question sent to the designer is still waiting for this item'
                           when 'client' then 'A high-priority question sent to the client is still waiting for this item'
                           else 'A high-priority question is still open for this item: answer it if you know, or send it on' end
       from public.costing_project_questions q where q.project_id = i.project_id and q.status = 'open' and q.priority = 'high'
         and q.item_codes ilike '%' || i.item_code || '%'
       order by case q.route when 'costing' then 0 else 1 end limit 1));
  end if;
  return c;
end;
$$;

create or replace function public.os_cproj_items_load(p_project uuid, p_items jsonb, p_summary jsonb, p_questions jsonb, p_model text default null)
returns int language plpgsql security definer set search_path = public as $$
declare
  p public.costing_projects; it jsonb; v_key text; v_id uuid; v_sort int := 0; n int := 0; v_seen text[] := '{}'; c jsonb; v_cands jsonb;
  v_grp text; v_supply text;
begin
  p := public.os_cproj_open(p_project);
  for it in select * from jsonb_array_elements(coalesce(p_items, '[]')) loop
    v_sort := v_sort + 10;
    v_key := lower(coalesce(nullif(btrim(it->>'item_code'), ''), btrim(it->>'name')));
    if v_key is null or v_key = any(v_seen) then continue; end if;
    v_seen := v_seen || v_key;
    v_grp := case when it->>'group' in ('seating', 'table', 'casegood', 'cushion', 'lighting', 'accessory', 'rug') then it->>'group' else 'other' end;
    v_supply := case when it->>'supply' in ('make', 'buy_in', 'exclude') then it->>'supply' else 'make' end;
    -- only sheets that exist and are approved
    select coalesce(jsonb_agg(x), '[]') into v_cands from jsonb_array_elements(coalesce(it->'candidates', '[]')) x
    where exists (select 1 from public.cost_sheets s where s.id::text = x->>'sheet_id' and s.status = 'approved');
    select id into v_id from public.costing_project_items
    where project_id = p_project and lower(coalesce(item_code, name)) = v_key limit 1;
    if v_id is null then
      insert into public.costing_project_items (project_id, sort, item_code, name, grp, location, qty, unit, qty_schedule, qty_spec,
        dims, dims_text, materials, finish, notes, pages, supply, candidates, base_sheet_id, issues, ai)
      values (p_project, v_sort, nullif(btrim(it->>'item_code'), ''), coalesce(nullif(btrim(it->>'name'), ''), 'Item'), v_grp,
        nullif(btrim(it->>'location'), ''),
        coalesce(public.os_num(it->>'qty_schedule'), public.os_num(it->>'qty_spec'), 1), nullif(btrim(it->>'unit'), ''),
        public.os_num(it->>'qty_schedule'), public.os_num(it->>'qty_spec'),
        public.os_size_clean(coalesce(it->'dims', '{}')), nullif(btrim(it->>'dims_text'), ''), nullif(btrim(it->>'materials'), ''),
        nullif(btrim(it->>'finish'), ''), nullif(btrim(it->>'notes'), ''), nullif(btrim(it->>'pages'), ''), v_supply,
        v_cands, (v_cands->0->>'sheet_id')::uuid, coalesce(it->'issues', '[]'), it)
      returning id into v_id;
    else
      update public.costing_project_items set sort = v_sort, location = coalesce(nullif(btrim(it->>'location'), ''), location),
        qty_schedule = public.os_num(it->>'qty_schedule'), qty_spec = public.os_num(it->>'qty_spec'),
        dims_text = coalesce(nullif(btrim(it->>'dims_text'), ''), dims_text), materials = coalesce(nullif(btrim(it->>'materials'), ''), materials),
        finish = coalesce(nullif(btrim(it->>'finish'), ''), finish), notes = coalesce(nullif(btrim(it->>'notes'), ''), notes),
        pages = coalesce(nullif(btrim(it->>'pages'), ''), pages), candidates = case when sheet_id is null then v_cands else candidates end,
        base_sheet_id = case when sheet_id is null then coalesce((v_cands->0->>'sheet_id')::uuid, base_sheet_id) else base_sheet_id end,
        issues = coalesce(it->'issues', '[]'), ai = it,
        status = case when status = 'confirmed' then 'to_check' else status end, updated_at = now()
      where id = v_id;
    end if;
    n := n + 1;
  end loop;
  -- items the new reading did not find
  update public.costing_project_items set issues = issues || to_jsonb('Not found in the latest reading of the files. Keep or exclude it.'::text),
    status = case when status = 'confirmed' then 'to_check' else status end
  where project_id = p_project and not (lower(coalesce(item_code, name)) = any(v_seen))
    and not issues ? 'Not found in the latest reading of the files. Keep or exclude it.';

  -- questions not yet looked at are replaced; ones already answered or sent on are kept, and not asked twice
  delete from public.costing_project_questions where project_id = p_project and source = 'reader' and status = 'open' and route = 'costing';
  v_sort := 0;
  for c in select * from jsonb_array_elements(coalesce(p_questions, '[]')) loop
    v_sort := v_sort + 10;
    if nullif(btrim(c->>'question'), '') is null then continue; end if;
    if exists (select 1 from public.costing_project_questions q where q.project_id = p_project
               and lower(btrim(q.question)) = lower(btrim(c->>'question'))) then continue; end if;
    insert into public.costing_project_questions (project_id, sort, item_codes, question, why, assumption, priority, source)
    values (p_project, v_sort, nullif(btrim(c->>'item_codes'), ''), btrim(c->>'question'), nullif(btrim(c->>'why'), ''),
      nullif(btrim(c->>'assumption'), ''), case when c->>'priority' in ('high', 'medium', 'low') then c->>'priority' else 'medium' end, 'reader');
  end loop;

  update public.costing_projects set summary = coalesce(p_summary, '{}'), read_status = 'done', read_error = null, read_at = now(),
    read_model = p_model,
    client = coalesce(client, nullif(btrim(p_summary #>> '{project,client}'), '')),
    designer = coalesce(designer, nullif(btrim(p_summary #>> '{project,designer}'), '')),
    city = coalesce(city, nullif(btrim(p_summary #>> '{project,city}'), '')),
    revision = coalesce(nullif(btrim(p_summary #>> '{project,revision}'), ''), revision)
  where id = p_project;
  perform public.os_cproj_event(p_project, null, 'read', n || ' items read from the files');
  return n;
end;
$$;

create or replace function public.os_cproj_question_save(p_id uuid, p_project uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := p_id; v_proj uuid := p_project;
begin
  if not public.os_costing_editor() then raise exception 'Only Costing can do this' using errcode = '42501'; end if;
  if v_id is not null then select project_id into v_proj from public.costing_project_questions where id = v_id; end if;
  if v_proj is null or not exists (select 1 from public.costing_projects where id = v_proj and status <> 'cancelled') then
    raise exception 'Costing project not found';
  end if;
  if v_id is null then
    if nullif(btrim(p->>'question'), '') is null then raise exception 'Write the question'; end if;
    insert into public.costing_project_questions (project_id, sort, item_codes, question, why, assumption, priority, source, route, routed_at)
    values (v_proj, coalesce((select max(sort) from public.costing_project_questions where project_id = v_proj), 0) + 10,
      nullif(btrim(p->>'item_codes'), ''), btrim(p->>'question'), nullif(btrim(p->>'why'), ''), nullif(btrim(p->>'assumption'), ''),
      case when p->>'priority' in ('high', 'medium', 'low') then p->>'priority' else 'medium' end, 'manual',
      case when p->>'route' in ('designer', 'client') then p->>'route' else 'costing' end,
      case when p->>'route' in ('designer', 'client') then now() end)
    returning id into v_id;
  else
    update public.costing_project_questions set
      item_codes = case when p ? 'item_codes' then nullif(btrim(p->>'item_codes'), '') else item_codes end,
      question = coalesce(nullif(btrim(p->>'question'), ''), question),
      why = case when p ? 'why' then nullif(btrim(p->>'why'), '') else why end,
      assumption = case when p ? 'assumption' then nullif(btrim(p->>'assumption'), '') else assumption end,
      priority = case when p->>'priority' in ('high', 'medium', 'low') then p->>'priority' else priority end,
      status = case when p->>'status' in ('open', 'answered', 'dropped') then p->>'status' else status end,
      route = case when p->>'route' in ('costing', 'designer', 'client') then p->>'route' else route end,
      routed_at = case when p->>'route' in ('designer', 'client') and p->>'route' is distinct from route then now()
                       when p->>'route' = 'costing' then null else routed_at end,
      answer_from = case when p->>'status' = 'answered' then
                      case when p->>'answer_from' in ('meeting', 'client_call', 'email', 'own', 'designer', 'client') then p->>'answer_from'
                           when route = 'designer' then 'designer' when route = 'client' then 'client' else 'own' end
                    when p->>'status' = 'open' then null else answer_from end,
      answered_by = case when p->>'status' = 'answered' then auth.uid() when p->>'status' = 'open' then null else answered_by end,
      answer = case when p ? 'answer' then nullif(btrim(p->>'answer'), '') else answer end,
      answered_at = case when p->>'status' = 'answered' then now() when p->>'status' = 'open' then null else answered_at end
    where id = v_id;
    if p->>'status' = 'answered' then
      perform public.os_cproj_event(v_proj, null, 'answered', left((select question from public.costing_project_questions where id = v_id), 120)
        || coalesce(' → ' || nullif(btrim(p->>'answer'), ''), '')
        || ' (' || (select case answer_from when 'meeting' then 'from the meeting' when 'client_call' then 'from a call with the client'
                      when 'email' then 'from an email' when 'designer' then 'designer''s reply' when 'client' then 'client''s reply'
                      else 'own judgement' end from public.costing_project_questions where id = v_id) || ')');
    elsif p->>'route' in ('designer', 'client') then
      perform public.os_cproj_event(v_proj, null, 'question_sent', 'Sent to the ' || (p->>'route') || ': '
        || left((select question from public.costing_project_questions where id = v_id), 120));
    end if;
  end if;
  return v_id;
end;
$$;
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
insert into supabase_migrations.schema_migrations (version, name) values ('20270220100000', 'costing_question_routing'), ('20270221100000', 'costing_sheet_grades');
commit;
select (select count(*) from information_schema.columns where table_schema='public' and table_name='costing_project_questions' and column_name in ('route','answer_from')) as question_columns, (select count(*) from information_schema.columns where table_schema='public' and table_name='cost_materials' and column_name in ('cost_group','is_one_off')) as grade_columns, (select count(*) from pg_proc where proname in ('os_cost_own_rate','os_cost_grade_add','os_cost_group_info')) as grade_functions;
