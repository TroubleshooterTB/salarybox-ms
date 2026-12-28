-- File 56a (read only, changes nothing): what the costing material list on live holds, and whether the cost sheet workbook was loaded.
select 'materials from the costing sheet (XL-…)' as what, count(*) as how_many from public.cost_materials where code like 'XL-%'
union all select 'all other materials (store / factory items)', count(*) from public.cost_materials where code not like 'XL-%'
union all select 'cost sheets loaded from the Excel', count(*) from public.cost_sheets where source = 'excel'
union all select 'approved cost sheets (any source)', count(*) from public.cost_sheets where status = 'approved'
union all select 'materials with an approved rate', count(distinct material_id) from public.cost_rates where status = 'approved'
union all select 'cost heads (cushion, powder coating, labour …)', count(*) from public.cost_heads;
