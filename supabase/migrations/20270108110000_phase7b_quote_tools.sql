-- Phase 7b follow-up: what the quote page shows for offers: the partner a quote is made for, the sets added,
-- the active partners to choose from (with their discount for the quote's brand) and the sets of that brand.
create or replace function public.os_quote_tools(p_quote uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare q public.quotes;
begin
  select * into q from public.quotes where id = p_quote;
  if q.id is null or not public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id) then raise exception 'Quote not found'; end if;
  return jsonb_build_object(
    'partner_id', q.partner_id,
    'partner_name', (select name from public.contacts where id = q.partner_id),
    'bundle_note', q.bundle_note,
    'partners', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'city', c.city, 'discount_pct', pb.discount_pct) order by c.name), '[]')
                 from public.partner_profiles pp join public.contacts c on c.id = pp.contact_id
                 join public.partner_brands pb on pb.partner_id = pp.contact_id and pb.active and pb.brand_id = q.brand_id
                 where pp.status = 'active' and pp.partner_type <> 'architect'),
    'sets', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'bundle_price', b.bundle_price,
                 'items', (select count(*) from public.bundle_items bi where bi.bundle_id = b.id)) order by b.name), '[]')
             from public.bundles b where b.active and (b.brand_id is null or b.brand_id = q.brand_id)));
end;
$$;
revoke all on function public.os_quote_tools(uuid) from public, anon;
grant execute on function public.os_quote_tools(uuid) to authenticated;
