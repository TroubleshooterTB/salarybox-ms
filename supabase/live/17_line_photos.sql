-- Step 17: product photos on the dispatch, after-sales and partner order screens (GM request, 23 Dec 2026).
-- Adds one read-only lookup; no data is changed. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270124150000') then raise exception 'Step already run: 20270124150000_line_photos.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Product names and photos for the lists that show orders outside Sales: dispatch, after-sales and partner orders.
-- Returns only what a product looks like (line text, product name, photo paths): no prices, no customer details.
-- Each row is returned only when the caller can already see that order, ticket or partner order on its own screen.
create or replace function public.os_line_photos(p_orders uuid[] default '{}', p_tickets uuid[] default '{}',
                                                 p_partner_orders uuid[] default '{}')
returns table (ref_id uuid, sort int, description text, product_name text, own_path text, catalogue_path text)
language sql
stable
security definer
set search_path = public
as $$
  -- customer orders: the sales side, dispatch, accounts and the installation team on the job
  select o.id, l.sort, l.description, p.name, l.image_path, p.image_path
  from public.orders o
  join public.order_lines l on l.order_id = o.id and l.line_kind = 'product'
  left join public.products p on p.id = l.product_id
  where auth.uid() is not null and o.id = any (coalesce(p_orders, '{}'))
    and (public.os_order_visible(o.id) or public.os_dispatch_viewer() or public.os_order_money_viewer(o.id)
         or public.os_install_planner()
         or exists (select 1 from public.installations i where i.order_id = o.id and public.os_install_member(i.team_id)))
  union all
  -- after-sales tickets: the ticket's own item, or every item of its order when no item was picked
  select t.id, l.sort, l.description, p.name, l.image_path, p.image_path
  from public.service_tickets t
  join public.order_lines l on l.order_id = t.order_id and l.line_kind = 'product'
                           and (t.order_line_id is null or l.id = t.order_line_id)
  left join public.products p on p.id = l.product_id
  where auth.uid() is not null and t.id = any (coalesce(p_tickets, '{}')) and public.os_service_visible(t.id)
  union all
  -- partner orders: the partner's own logins and our network team
  select po.id, l.sort, l.description, p.name, null::text, p.image_path
  from public.partner_orders po
  join public.partner_order_lines l on l.partner_order_id = po.id
  left join public.products p on p.id = l.product_id
  where auth.uid() is not null and po.id = any (coalesce(p_partner_orders, '{}'))
    and (po.partner_id = public.os_my_partner() or public.os_network_viewer())
$$;
revoke all on function public.os_line_photos(uuid[], uuid[], uuid[]) from anon, public;
grant execute on function public.os_line_photos(uuid[], uuid[], uuid[]) to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270124150000', 'line_photos');
commit;
select 'Step 17 done: dispatch, after-sales and partner orders show product photos' as result;
