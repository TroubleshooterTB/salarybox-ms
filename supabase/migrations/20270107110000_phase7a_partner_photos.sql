-- Phase 7a follow-up: partner and architect logins can open the photos of catalogue products in their brands.
-- Staff keep the existing rule (catalogue access). Read only.
drop policy if exists "OS catalogue: partners open their brands' product photos" on storage.objects;
create policy "OS catalogue: partners open their brands' product photos" on storage.objects
  for select to authenticated
  using (bucket_id = 'os-catalogue' and public.os_my_partner() is not null and exists (
    select 1 from public.products p
    join public.partner_brands pb on pb.brand_id = p.brand_id and pb.partner_id = public.os_my_partner() and pb.active
    where p.image_path = storage.objects.name and p.is_catalogue and not p.archived));

-- Find an existing login by its email, to link it to a partner (network team only). Logins are not created here:
-- a new account also needs a row in the people list SalaryBox uses, which waits for a decision on keeping partners
-- out of attendance and payroll.
create or replace function public.os_partner_find_login(p_email text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r record;
begin
  if not public.os_network_staff() then raise exception 'Only the network team can link logins' using errcode = '42501'; end if;
  select u.id, p.full_name, ua.user_type into r from auth.users u join public.profiles p on p.id = u.id
    left join public.user_access ua on ua.user_id = u.id where lower(u.email) = lower(trim(p_email));
  if r.id is null then return null; end if;
  return jsonb_build_object('user_id', r.id, 'name', r.full_name, 'user_type', r.user_type);
end;
$$;
revoke all on function public.os_partner_find_login(text) from public, anon;
grant execute on function public.os_partner_find_login(text) to authenticated;

-- The partner owner's team (portal → Team): their logins and each staff member's discount limit.
create or replace function public.os_partner_team()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.os_partner_owner() then raise exception 'Only the partner owner manages the team' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('user_id', ua.user_id, 'name', p.full_name, 'type', ua.user_type, 'active', ua.is_active,
      'max_discount_pct', sl.max_discount_pct, 'me', ua.user_id = auth.uid()) order by ua.user_type, p.full_name), '[]')
    from public.user_access ua join public.profiles p on p.id = ua.user_id left join public.partner_staff_limits sl on sl.user_id = ua.user_id
    where ua.partner_id = public.os_my_partner());
end;
$$;
revoke all on function public.os_partner_team() from public, anon;
grant execute on function public.os_partner_team() to authenticated;

-- The architect on one order and their fee (sales side of the order, Accounts, network team), with the architects
-- who can be picked.
create or replace function public.os_order_architect(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null or not (public.os_order_sales_side(o.salesperson_id, o.brand_id) or public.os_accounts_viewer() or public.os_network_viewer()) then
    raise exception 'Order not found' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'architect_id', o.architect_contact_id, 'architect', (select name from public.contacts where id = o.architect_contact_id),
    'fee_pct', o.architect_fee_pct, 'fee_amount', o.architect_fee_amount,
    'fee', coalesce(o.architect_fee_amount, round(o.amount_untaxed * coalesce(o.architect_fee_pct, 0) / 100, 0)),
    'fee_due', exists (select 1 from public.partner_ledger where order_id = o.id and kind = 'architect_fee'),
    'choices', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'city', pp.city) order by c.name), '[]')
      from public.partner_profiles pp join public.contacts c on c.id = pp.contact_id where pp.partner_type = 'architect' and pp.status = 'active'));
end;
$$;
revoke all on function public.os_order_architect(uuid) from public, anon;
grant execute on function public.os_order_architect(uuid) to authenticated;
