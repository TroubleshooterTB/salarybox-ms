-- Step 40: discount limit per brand (Urban Jula: everyone in sales up to 40% for end customers without approval). Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270205100000') then raise exception 'Step already run: 20270205100000_brand_discount_limits.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Discount limit per brand (GM, 25 Dec 2026): for Urban Jula products everyone in sales can give up to 40% off MRP to
-- end customers without asking anyone. A quote line gets the highest of: the person's own limit, this brand limit,
-- a running offer, a quantity break, or the partner's discount. The brand comes from the quote line, else the
-- product, else its series or collection. The margin floor check still applies as before.


create table if not exists public.sales_brand_discount_limits (
  brand_id uuid primary key references public.brands(id) on delete cascade,
  max_pct numeric(5,2) not null check (max_pct between 0 and 100),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
insert into public.sales_brand_discount_limits (brand_id, max_pct)
select id, 40 from public.brands where code = 'UJ'
on conflict (brand_id) do nothing;

alter table public.sales_brand_discount_limits enable row level security;
revoke all on public.sales_brand_discount_limits from anon;
grant select, insert, update, delete on public.sales_brand_discount_limits to authenticated;
drop policy if exists "Read: signed-in staff" on public.sales_brand_discount_limits;
create policy "Read: signed-in staff" on public.sales_brand_discount_limits for select to authenticated using (true);
drop policy if exists "Change: settings editors" on public.sales_brand_discount_limits;
create policy "Change: settings editors" on public.sales_brand_discount_limits for all to authenticated
  using (public.os_has_permission('studio.settings', 'edit')) with check (public.os_has_permission('studio.settings', 'edit'));
drop trigger if exists os_audit on public.sales_brand_discount_limits;
create trigger os_audit after insert or update or delete on public.sales_brand_discount_limits
  for each row execute function public.os_audit_trigger('brand_id');

create or replace function public.os_line_free_discount(p_person uuid, p_product uuid, p_brand uuid, p_qty numeric, p_on date, p_partner uuid default null)
returns numeric language sql stable security definer set search_path = public as $$
  with pr as (select p.category_id, coalesce(p_brand, p.brand_id, s.brand_id, c.brand_id, cs.brand_id) as brand_id
              from public.products p left join public.brand_series s on s.id = p.series_id
              left join public.collections c on c.id = p.collection_id left join public.brand_series cs on cs.id = c.series_id
              where p.id = p_product)
  select greatest(
    public.os_discount_limit(p_person),
    coalesce((select b.max_pct from public.sales_brand_discount_limits b
              where b.brand_id = coalesce((select brand_id from pr), p_brand)), 0),
    coalesce((select max(c.discount_pct) from public.sales_campaigns c left join pr on true
              where c.status = 'approved' and p_on between c.starts_on and c.ends_on
                and (cardinality(c.brand_ids) = 0 or coalesce(pr.brand_id, p_brand) = any (c.brand_ids))
                and (cardinality(c.category_ids) = 0 or pr.category_id = any (c.category_ids))
                and (cardinality(c.product_ids) = 0 or p_product = any (c.product_ids))), 0),
    coalesce((select max(v.discount_pct) from public.volume_breaks v left join pr on true
              where v.active and coalesce(p_qty, 0) >= v.min_qty
                and (v.product_id is null or v.product_id = p_product)
                and (v.category_id is null or v.category_id = pr.category_id)
                and (v.brand_id is null or v.brand_id = coalesce(pr.brand_id, p_brand))
                and (v.product_id is not null or v.category_id is not null or v.brand_id is not null)), 0),
    coalesce((select pb.discount_pct from public.partner_brands pb join public.partner_profiles pp on pp.contact_id = pb.partner_id
              where p_partner is not null and pb.partner_id = p_partner and pb.active and pp.status = 'active'
                and pb.brand_id = coalesce((select brand_id from pr), p_brand)), 0));
$$;



insert into supabase_migrations.schema_migrations (version, name) values ('20270205100000', 'brand_discount_limits');
commit;
select 'Step 40 done: Urban Jula up to 40% for everyone' as result;
