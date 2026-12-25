-- File 43a: a costing request for every active product still priced at ₹1 or less, assigned to Nikhil Yenigure (Cost Accountant)
-- (GM, 25 Dec 2026). Services and charges are left out. The most used products come first; due dates are spread at 10 a day so
-- the queue does not all fall overdue at once. A product that already has an open costing request is skipped. Safe to run again.
with todo as (
  select p.id, p.name, p.brand_id, p.dims,
         row_number() over (order by coalesce(p.use_count, 0) desc, p.name) as rn
  from public.products p
  left join public.product_categories c on c.id = p.category_id
  where p.status = 'active' and coalesce(p.mrp, 0) <= 1 and coalesce(c.name, '') <> 'Services and charges'
    and not exists (select 1 from public.costing_requests r where r.base_product_id = p.id
                    and r.status not in ('cancelled', 'costed', 'approved'))
), ins as (
  insert into public.costing_requests (number, title, brand_id, base_product_id, dims, qty, notes, requested_by, assigned_to, due_at, updated_by)
  select public.next_document_number('costing_request'), 'Price for ' || t.name,
         coalesce(t.brand_id, (select id from public.brands where code = 'MS')), t.id, coalesce(t.dims, '{}'), 1,
         'This catalogue product is priced at ₹1 (no real price). Work out the cost and MRP, then set the product''s price. '
           || 'Quotes cannot be sent with this product until it has a real price.',
         (select id from public.profiles where full_name = 'TUSHAR BANSODE' limit 1),
         'a84635e0-6dd2-49d9-b7e9-418557e6180c'::uuid,
         date_trunc('day', now()) + make_interval(days => 1 + ((t.rn - 1) / 10)::int, hours => 18),
         (select id from public.profiles where full_name = 'TUSHAR BANSODE' limit 1)
  from todo t order by t.rn
  returning id, number
), ev as (
  insert into public.costing_request_events (request_id, kind, body, created_by)
  select id, 'created', 'Added by the GM: product priced at ₹1.', (select id from public.profiles where full_name = 'TUSHAR BANSODE' limit 1)
  from ins returning request_id
)
select count(*) as costing_requests_added, min(ins.number) as first_number, max(ins.number) as last_number
from ev join ins on ins.id = ev.request_id;

-- One alert to Nikhil for the batch (only when this run added requests)
select public.os_notify('costing.request_new', 'Costing requests · ' || count(*) || ' products priced at ₹1',
  'Products with no real price. Most used first, 10 due a day.', '/costing', 'a84635e0-6dd2-49d9-b7e9-418557e6180c'::uuid)
from public.costing_requests
where title like 'Price for %' and created_at > now() - interval '2 minutes'
having count(*) > 0;
