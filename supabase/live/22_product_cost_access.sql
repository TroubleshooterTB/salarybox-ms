-- Step 22: who sees cost on product pages. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270124200000') then raise exception 'Step already run: 20270124200000_product_cost_access.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Who sees cost on product pages (GM request, 24 Dec 2026): only the GM, MD, sales people, Operations, the Cost
-- Accountant, the Sr. Accountant, product designers and the Factory Manager. A separate "Product cost" switch, so it
-- can be ticked or unticked per role and per person in Admin Studio. The Costing area itself is unchanged (Production
-- Engineer and Purchase Manager keep it for their work, but no longer see cost on product pages).

insert into public.os_modules (code, department_code, name, description, sort)
select 'product_cost', department_code, 'Product cost', 'See cost and margin on product pages', sort + 1
from public.os_modules where code = 'costing'
on conflict (code) do nothing;

insert into public.role_template_permissions (role_template_id, module_code, action, scope)
select r.id, 'product_cost', 'view', 'all'
from public.role_templates r
where r.code in ('gm', 'md', 'sales_head', 'bdm', 'field_sales', 'store_manager', 'asst_store_manager', 'om',
                 'cost_accountant', 'accountant', 'design_lead', 'product_designer', 'jr_designer', 'factory_manager')
on conflict do nothing;

-- Cost sheets of one product, for people with "Product cost". Read through the product page only.
create or replace view public.product_cost_list as
select s.id, s.product_id, s.name, s.version, s.status, s.unit_cost, s.suggested_mrp,
       public.os_margin_at(coalesce(p.mrp, s.approved_mrp, s.suggested_mrp), s.unit_cost) as margin_at_mrp,
       s.approved_at, s.updated_at
from public.cost_sheets s
join public.products p on p.id = s.product_id
where coalesce(public.os_has_permission('product_cost', 'view'), false);
revoke all on public.product_cost_list from anon, public;
grant select on public.product_cost_list to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270124200000', 'product_cost_access');
commit;
select 'Step 22 done: product cost limited to the chosen roles' as result;
