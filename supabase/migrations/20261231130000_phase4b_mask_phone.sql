-- Phase 4b fix: the delay message list masks the customer's phone like every other list
-- (full number only for the order owner, their managers, Accounts and the Super Admin).
create or replace view public.order_delay_notice_list as
select n.id, n.order_id, o.number as order_number, c.name as contact_name,
       case when public.os_phone_visible(o.salesperson_id) then c.phone else public.os_mask_phone(c.phone) end as contact_phone_raw,
       o.salesperson_id, sp.full_name as salesperson_name, n.promised_date, n.forecast_date, n.reason, n.message, n.status,
       n.handled_at, hb.full_name as handled_by_name, n.handled_note, n.escalated_at, n.created_at,
       public.os_order_sales_side(o.salesperson_id, o.brand_id) as can_handle,
       public.os_phone_visible(o.salesperson_id) as phone_visible
from public.order_delay_notices n
join public.orders o on o.id = n.order_id
left join public.contacts c on c.id = o.contact_id
left join public.profiles sp on sp.id = o.salesperson_id
left join public.profiles hb on hb.id = n.handled_by
where public.os_can_see_owned('sales.orders', o.salesperson_id, o.brand_id) or public.os_order_sales_side(o.salesperson_id, o.brand_id)
   or public.os_promise_approver();
revoke all on public.order_delay_notice_list from anon, public;
grant select on public.order_delay_notice_list to authenticated;
