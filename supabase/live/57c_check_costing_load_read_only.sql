-- Step 57c: READ ONLY. Shows how much of the costing sheet load (57b) is on live. Changes nothing.
select
  (select count(*) from public.cost_sheets where legacy_ref like 'GS1!%') as costings_loaded,
  (select count(*) from public.cost_sheets where legacy_ref like 'GS1!%' and status = 'approved') as approved,
  (select count(*) from public.cost_sheet_lines l join public.cost_sheets s on s.id = l.sheet_id where s.legacy_ref like 'GS1!%') as lines,
  (select count(*) from public.cost_materials where code like 'GR-%') as grades,
  (select count(*) from public.cost_materials where code like 'OWN-%') as one_off_rates,
  (select count(*) from public.cost_rates where legacy_ref like 'GS1:%') as rates,
  (select count(*) from public.cost_materials where code like 'XL-%' and is_active) as old_list_still_active,
  (select count(*) from public.cost_sheets where source = 'excel' and status = 'superseded') as old_superseded,
  (select count(*) from public.cost_sheets s where s.legacy_ref like 'GS1!%' and coalesce(s.total_cost, 0) = 0) as not_worked_out,
  (select min(created_at)::text || ' to ' || max(created_at)::text from public.cost_sheets where legacy_ref like 'GS1!%') as loaded_when;
