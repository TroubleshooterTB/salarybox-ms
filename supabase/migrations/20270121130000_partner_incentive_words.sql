-- Franchise partners also earn "incentives", not commission (GM, 22 Dec 2026). Only the message people read changes.

CREATE OR REPLACE FUNCTION public.os_partner_terms(p_partner uuid, p jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b jsonb;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD change discounts, credit and incentives' using errcode = '42501'; end if;
  if not exists (select 1 from public.partner_profiles where contact_id = p_partner) then raise exception 'Partner not found'; end if;
  update public.partner_profiles set
    credit_days = coalesce(nullif(p->>'credit_days', '')::int, credit_days),
    credit_limit = coalesce(nullif(p->>'credit_limit', '')::numeric, credit_limit),
    royalty_pct = case when p ? 'royalty_pct' then nullif(p->>'royalty_pct', '')::numeric else royalty_pct end,
    lead_commission_pct = case when p ? 'lead_commission_pct' then nullif(p->>'lead_commission_pct', '')::numeric else lead_commission_pct end,
    territory_commission_pct = case when p ? 'territory_commission_pct' then nullif(p->>'territory_commission_pct', '')::numeric else territory_commission_pct end,
    architect_fee_pct = case when p ? 'architect_fee_pct' then nullif(p->>'architect_fee_pct', '')::numeric else architect_fee_pct end,
    updated_at = now()
  where contact_id = p_partner;
  for b in select * from jsonb_array_elements(coalesce(p->'brands', '[]')) loop
    if (b->>'discount_pct')::numeric not between 0 and 80 then raise exception 'A discount must be between 0 and 80%%'; end if;
    insert into public.partner_brands (partner_id, brand_id, discount_pct, monthly_target, active)
    values (p_partner, (b->>'brand_id')::uuid, (b->>'discount_pct')::numeric, nullif(b->>'monthly_target', '')::numeric, coalesce((b->>'active')::boolean, true))
    on conflict (partner_id, brand_id) do update set discount_pct = excluded.discount_pct, monthly_target = excluded.monthly_target, active = excluded.active;
  end loop;
end;
$function$;
