-- Set the brand Urban Jula on every swing product (GM, 25 Dec 2026), so the Urban Jula 40% discount applies to them.
-- A swing = "swing", "jhula" or "jula" in the product name or its category.
-- Left out: stands (unless the name says "swing with stand"), cushions, covers, chains, hooks and spares.
-- Safe to run again. The first table lists every product changed and its old brand.
begin;
create temp table uj_swings on commit drop as
select p.id, p.name, coalesce(b.name, '(none)') as old_brand, coalesce(c.name, '') as category
from public.products p
left join public.brands b on b.id = p.brand_id
left join public.product_categories c on c.id = p.category_id
where (p.name ~* '(swing|jhula|jula)' or coalesce(c.name, '') ~* '(swing|jhula|jula)')
  and p.name !~* '\m(cushion|cushions|cover|covers|chain|chains|hook|hooks|spare|spares)\M'
  and not (p.name ~* '\mstand\M' and p.name !~* 'swing\s+with\s+stand')
  and coalesce(c.name, '') !~* '\mstand\M'
  and p.brand_id is distinct from (select id from public.brands where code = 'UJ');
update public.products p set brand_id = (select id from public.brands where code = 'UJ'), updated_at = now()
where p.id in (select id from uj_swings);
select name as product, old_brand, category from uj_swings order by old_brand, name;
commit;
select count(*) as swings_now_urban_jula from public.products where brand_id = (select id from public.brands where code = 'UJ');
