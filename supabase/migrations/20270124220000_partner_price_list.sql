-- Printable price list for partners (GM request, 24 Dec 2026): every catalogue product of the partner's brands, no
-- limit, with category and collection for grouping, the MRP, the partner's own net price (owners only, never their
-- staff) and any MRP change already scheduled, with the net price it will have, so the printed list gives notice.
begin;

create or replace function public.os_partner_price_list(p_brand uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_p uuid := public.os_my_partner(); v_owner boolean := public.os_partner_owner();
begin
  if v_p is null then raise exception 'Only partner logins see this list' using errcode = '42501'; end if;
  return jsonb_build_object(
    'partner', (select name from public.contacts where id = v_p),
    'owner', v_owner,
    'items', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', p.id, 'code', coalesce(p.code, p.legacy_code), 'name', p.name, 'brand', b.name, 'brand_id', p.brand_id,
        'category', coalesce(pc.full_name, pc.name), 'collection', c.name, 'dims', p.dims, 'image_path', p.image_path,
        'spec', p.spec_text, 'mrp', p.mrp,
        'net', case when v_owner then round(p.mrp * (1 - pb.discount_pct / 100), 2) end,
        'next_mrp', x.new_mrp, 'next_from', x.effective_on,
        'next_net', case when v_owner and x.new_mrp is not null then round(x.new_mrp * (1 - pb.discount_pct / 100), 2) end)
        order by b.name, coalesce(pc.full_name, pc.name) nulls last, p.name), '[]')
      from public.products p
      join public.partner_brands pb on pb.brand_id = p.brand_id and pb.partner_id = v_p and pb.active
      left join public.brands b on b.id = p.brand_id
      left join public.product_categories pc on pc.id = p.category_id
      left join public.collections c on c.id = p.collection_id
      left join lateral (select z.new_mrp, z.effective_on from public.product_price_changes z
                         where z.product_id = p.id and z.status = 'scheduled' order by z.effective_on limit 1) x on true
      where p.is_catalogue and not p.archived and p.mrp > 0 and (p_brand is null or p.brand_id = p_brand)));
end;
$$;
revoke all on function public.os_partner_price_list(uuid) from public, anon;
grant execute on function public.os_partner_price_list(uuid) to authenticated;

commit;
