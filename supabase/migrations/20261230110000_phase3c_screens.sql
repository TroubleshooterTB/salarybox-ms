-- Phase 3c screens: partners to pick when adding a partner's showroom as a stock place (names only).
create or replace view public.partner_pick_list as
select c.id, c.name, c.city
from public.contacts c
where c.kind = 'partner' and coalesce(c.archived, false) = false and public.os_stock_approver();
revoke all on public.partner_pick_list from anon, public;
grant select on public.partner_pick_list to authenticated;
