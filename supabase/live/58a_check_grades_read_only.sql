-- Step 58a (read only, changes nothing): how many costing grades each sheet column has on live.
select cost_group as column_on_sheet,
       count(*) filter (where is_active and not is_one_off) as grades_in_use,
       count(*) filter (where is_active and is_one_off)     as one_off_rates,
       count(*) filter (where not is_active)                as switched_off
from public.cost_materials
where cost_group is not null
group by cost_group
order by cost_group;
