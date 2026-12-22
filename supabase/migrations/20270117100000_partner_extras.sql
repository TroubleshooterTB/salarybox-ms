-- Partner extras from the question round (22 Dec 2026):
-- 1. A brand's sample set (fabric, rope and coat swatches, catalogues) is added by itself, at its own price with no
--    discount, to a new partner's first order.
-- 2. Partner requests: training, marketing kit, account questions, complaints and display pieces, each to the right
--    person with a reply time. Display pieces are approved by the Sales Head; for a partner the approval drafts the order.
-- 3. Partner stock: pieces arrive in their stock when our delivery to their store is done; they mark pieces sold; the
--    portal suggests what to reorder from the last 90 days of sales.
-- Additive only.

-- 1. Sample sets ----------------------------------------------------------------------------------------------------
create table if not exists public.brand_sample_sets (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid not null references public.brands(id),
  product_id uuid not null unique references public.products(id) on delete cascade,
  contents text,
  active boolean not null default true,
  updated_at timestamptz not null default now()
);
alter table public.brand_sample_sets enable row level security;
revoke all on public.brand_sample_sets from anon, authenticated;

-- p: {id?, brand_id, name, price, contents, active}
create or replace function public.os_sample_set_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare s public.brand_sample_sets; v_prod uuid;
begin
  if not public.os_network_staff() then raise exception 'Only the network team sets sample sets' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Give the sample set a name'; end if;
  if nullif(p->>'price', '') is null then raise exception 'Give the price'; end if;
  if nullif(p->>'id', '') is not null then select * into s from public.brand_sample_sets where id = (p->>'id')::uuid; end if;
  if s.id is null then
    insert into public.products (name, brand_id, mrp, price_includes_gst, gst_rate, hsn_code, is_catalogue, archived, source, description)
    values ('Sample set · ' || btrim(p->>'name'), (p->>'brand_id')::uuid, (p->>'price')::numeric, true, 18, '9403', false, false, 'manual', p->>'contents')
    returning id into v_prod;
    insert into public.brand_sample_sets (brand_id, product_id, contents, active)
    values ((p->>'brand_id')::uuid, v_prod, nullif(btrim(p->>'contents'), ''), coalesce((p->>'active')::boolean, true)) returning * into s;
  else
    update public.products set name = 'Sample set · ' || btrim(p->>'name'), mrp = (p->>'price')::numeric, description = p->>'contents' where id = s.product_id;
    update public.brand_sample_sets set contents = nullif(btrim(p->>'contents'), ''), active = coalesce((p->>'active')::boolean, active), updated_at = now()
    where id = s.id returning * into s;
  end if;
  return s.id;
end;
$$;

create or replace view public.sample_set_list as
select s.id, s.brand_id, b.name as brand_name, s.product_id, replace(p.name, 'Sample set · ', '') as name, p.mrp as price, s.contents, s.active
from public.brand_sample_sets s join public.products p on p.id = s.product_id join public.brands b on b.id = s.brand_id
where public.os_network_viewer();
revoke all on public.sample_set_list from anon, public;
grant select on public.sample_set_list to authenticated;

-- When a partner sends its first order, add one sample set per brand on that order (if the brand has one).
create or replace function public.os_trg_partner_first_order_samples()
returns trigger language plpgsql security definer set search_path = public as $$
declare r record; v_add numeric := 0; v_sort int;
begin
  if old.number is not null or new.number is null then return new; end if;
  if exists (select 1 from public.partner_orders o where o.partner_id = new.partner_id and o.id <> new.id and o.number is not null
             and o.status not in ('cancelled', 'declined')) then return new; end if;
  select coalesce(max(sort), 0) into v_sort from public.partner_order_lines where partner_order_id = new.id;
  for r in select distinct on (s.brand_id) s.product_id, p.name, p.mrp
           from public.brand_sample_sets s join public.products p on p.id = s.product_id
           where s.active and s.brand_id in (
             select pr.brand_id from public.partner_order_lines l join public.products pr on pr.id = l.product_id where l.partner_order_id = new.id
             union select pb.brand_id from public.partner_brands pb where pb.partner_id = new.partner_id and pb.active)
             and not exists (select 1 from public.partner_order_lines l where l.partner_order_id = new.id and l.product_id = s.product_id)
           order by s.brand_id, s.updated_at desc loop
    v_sort := v_sort + 1;
    insert into public.partner_order_lines (partner_order_id, sort, product_id, description, qty, unit_mrp, discount_pct, amount, finish_note)
    values (new.id, v_sort, r.product_id, r.name, 1, r.mrp, 0, r.mrp, 'Added to your first order');
    v_add := v_add + r.mrp;
  end loop;
  if v_add > 0 then
    new.total_mrp := coalesce(new.total_mrp, 0) + v_add;
    new.total := coalesce(new.total, 0) + v_add;
  end if;
  return new;
end;
$$;
drop trigger if exists os_partner_first_order_samples on public.partner_orders;
create trigger os_partner_first_order_samples before update of number on public.partner_orders
  for each row execute function public.os_trg_partner_first_order_samples();

-- Sample sets never take the partner's discount, even if the order is priced again.
create or replace function public.os_trg_partner_line_sample_price()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.product_id is not null and exists (select 1 from public.brand_sample_sets where product_id = new.product_id) then
    new.discount_pct := 0;
    new.amount := round(new.qty * coalesce(new.unit_mrp, 0), 2);
  end if;
  return new;
end;
$$;
drop trigger if exists os_partner_line_sample_price on public.partner_order_lines;
create trigger os_partner_line_sample_price before insert or update on public.partner_order_lines
  for each row execute function public.os_trg_partner_line_sample_price();

-- 2. Partner requests ---------------------------------------------------------------------------------------------
insert into public.number_series (code, name, format, per_brand) values ('partner_request', 'Partner request', 'PRQ/{FY}/{SEQ}', false)
on conflict (code) do nothing;
insert into public.os_settings (key, value, description) values
  ('partner.request_routes', '{"training": {"role": "sales_head", "hours": 48}, "marketing_kit": {"role": "digital_marketer", "hours": 48}, "display": {"role": "sales_head", "hours": 48}, "account": {"role": "accountant", "hours": 24}, "complaint": {"role": "sales_head", "hours": 24}, "other": {"role": "sales_head", "hours": 24}}',
   'Who answers each kind of partner request, and within how many hours')
on conflict (key) do nothing;

create table if not exists public.partner_requests (
  id uuid primary key default gen_random_uuid(),
  number text unique,
  partner_id uuid references public.partner_profiles(contact_id) on delete cascade,
  showroom_id uuid references public.showrooms(id) on delete cascade,
  kind text not null check (kind in ('training', 'marketing_kit', 'display', 'account', 'complaint', 'other')),
  subject text not null,
  body text,
  items jsonb not null default '[]',              -- display pieces: [{product_id, qty, note}]
  status text not null default 'open' check (status in ('open', 'in_progress', 'approved', 'done', 'declined')),
  owner_role text,
  owner_id uuid references public.profiles(id) on delete set null,
  due_at timestamptz,
  answer text,
  partner_order_id uuid references public.partner_orders(id) on delete set null,
  escalated_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  answered_by uuid references public.profiles(id) on delete set null,
  answered_at timestamptz,
  check (partner_id is not null or showroom_id is not null)
);
create index if not exists partner_requests_open on public.partner_requests (status, due_at);
alter table public.partner_requests enable row level security;
revoke all on public.partner_requests from anon, authenticated;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('partner.request_new', 'partners', 'Partner request', 'A partner or showroom asks for something', false, 330),
  ('partner.request_answered', 'partners', 'Your request was answered', 'We replied to your request', false, 331),
  ('partner.request_late', 'partners', 'Partner request past its time', 'A partner request was not answered in time', false, 332)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select 'partner.request_late', 'role', 'gm', '{in_app,push}'
where not exists (select 1 from public.notification_rules where event_key = 'partner.request_late');

-- p: {kind, subject, body, items, showroom_id?}
create or replace function public.os_partner_request_new(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_partner uuid := public.os_my_partner(); v_show uuid := nullif(p->>'showroom_id', '')::uuid; v_route jsonb; v_id uuid; v_no text; v_owner uuid;
begin
  if v_partner is null and v_show is null then raise exception 'Only partners and our showrooms raise these requests' using errcode = '42501'; end if;
  if v_partner is null and not public.os_network_viewer() and not coalesce(public.os_has_permission('sales.leads', 'create'), false) then
    raise exception 'Only showroom staff raise requests for a showroom' using errcode = '42501';
  end if;
  if coalesce(p->>'kind', '') not in ('training', 'marketing_kit', 'display', 'account', 'complaint', 'other') then raise exception 'Pick what the request is about'; end if;
  if nullif(btrim(p->>'subject'), '') is null then raise exception 'Write a short subject'; end if;
  if p->>'kind' = 'display' and jsonb_array_length(coalesce(p->'items', '[]')) = 0 then raise exception 'Pick the display pieces'; end if;
  if v_partner is not null and (select user_type from public.user_access where user_id = auth.uid()) = 'partner_staff' and p->>'kind' in ('display', 'account') then
    raise exception 'Only the owner asks for display pieces or account matters' using errcode = '42501';
  end if;
  v_route := coalesce((select value->(p->>'kind') from public.os_settings where key = 'partner.request_routes'), '{"role": "sales_head", "hours": 24}');
  select ua.user_id into v_owner from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
  where rt.code = v_route->>'role' and ua.is_active order by ua.user_id limit 1;
  v_no := public.next_document_number('partner_request');
  insert into public.partner_requests (number, partner_id, showroom_id, kind, subject, body, items, owner_role, owner_id, due_at, created_by)
  values (v_no, v_partner, case when v_partner is null then v_show end, p->>'kind', btrim(p->>'subject'), nullif(btrim(p->>'body'), ''),
          coalesce(p->'items', '[]'), v_route->>'role', v_owner, now() + make_interval(hours => coalesce((v_route->>'hours')::int, 24)), auth.uid())
  returning id into v_id;
  perform public.os_notify('partner.request_new', 'Request ' || v_no || ' · ' || btrim(p->>'subject'),
    coalesce((select name from public.contacts where id = v_partner), (select name from public.showrooms where id = v_show), ''),
    '/network/requests', v_owner, 'partner_request', v_id);
  return v_id;
end;
$$;

-- p: {status: in_progress|approved|done|declined, answer}. Approving a partner's display request drafts its order.
create or replace function public.os_partner_request_answer(p_id uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare r public.partner_requests; v_status text := p->>'status'; v_po uuid; x jsonb; i int := 0;
begin
  select * into r from public.partner_requests where id = p_id for update;
  if r.id is null then raise exception 'Request not found'; end if;
  if not coalesce(public.os_network_staff() or r.owner_id = auth.uid() or public.os_my_role_code() = r.owner_role or public.os_is_top_exec(), false) then
    raise exception 'This request is for someone else' using errcode = '42501';
  end if;
  if r.status in ('done', 'declined') then raise exception 'This request is closed'; end if;
  if v_status not in ('in_progress', 'approved', 'done', 'declined') then raise exception 'Unknown status'; end if;
  if v_status = 'approved' and r.kind <> 'display' then raise exception 'Only display requests are approved'; end if;
  if v_status = 'approved' and not coalesce(public.os_my_role_code() = 'sales_head' or public.os_is_top_exec(), false) then
    raise exception 'The Sales Head approves display pieces' using errcode = '42501';
  end if;
  if v_status in ('done', 'declined') and nullif(btrim(p->>'answer'), '') is null then raise exception 'Write the answer'; end if;
  if v_status = 'approved' and r.partner_id is not null then
    insert into public.partner_orders (partner_id, note, created_by) values (r.partner_id, 'Display pieces · request ' || r.number, auth.uid()) returning id into v_po;
    for x in select * from jsonb_array_elements(r.items) loop
      i := i + 1;
      insert into public.partner_order_lines (partner_order_id, sort, product_id, description, qty, finish_note)
      values (v_po, i, (x->>'product_id')::uuid, coalesce((select name from public.products where id = (x->>'product_id')::uuid), 'Display piece'),
              greatest(coalesce((x->>'qty')::numeric, 1), 1), nullif(x->>'note', ''));
    end loop;
  end if;
  update public.partner_requests set status = v_status, answer = coalesce(nullif(btrim(p->>'answer'), ''), answer),
    answered_by = auth.uid(), answered_at = now(), partner_order_id = coalesce(v_po, partner_order_id)
  where id = p_id;
  perform public.os_notify('partner.request_answered', 'Request ' || r.number || ': ' || case v_status when 'approved' then 'approved'
    when 'declined' then 'declined' when 'done' then 'answered' else 'being worked on' end,
    coalesce(nullif(btrim(p->>'answer'), ''), case when v_po is not null then 'Your display order is ready to send from Orders.' end),
    case when r.partner_id is not null then '/p/requests' else '/network/requests' end, r.created_by, 'partner_request', p_id);
end;
$$;

create or replace function public.os_partner_request_sweep()
returns int language plpgsql security definer set search_path = public as $$
declare r record; n int := 0;
begin
  for r in select * from public.partner_requests where status in ('open', 'in_progress') and due_at < now() and escalated_at is null loop
    perform public.os_notify('partner.request_late', 'Request ' || r.number || ' not answered in time', r.subject, '/network/requests', null, 'partner_request', r.id);
    update public.partner_requests set escalated_at = now() where id = r.id;
    n := n + 1;
  end loop;
  return n;
end;
$$;

create or replace view public.partner_request_list as
select r.id, r.number, r.partner_id, c.name as partner_name, r.showroom_id, s.name as showroom_name, r.kind, r.subject, r.body, r.items,
       (select coalesce(jsonb_agg(jsonb_build_object('product_id', p.id, 'name', p.name, 'code', p.code, 'qty', x->>'qty', 'note', x->>'note')), '[]')
        from jsonb_array_elements(r.items) x left join public.products p on p.id = (x->>'product_id')::uuid) as item_list,
       r.status, r.owner_role, o.full_name as owner_name, r.due_at, (r.status in ('open', 'in_progress') and r.due_at < now()) as late,
       r.answer, r.answered_at, a.full_name as answered_by_name, r.partner_order_id, po.number as partner_order_number,
       r.created_at, cb.full_name as created_by_name,
       coalesce(public.os_network_staff() or r.owner_id = auth.uid() or public.os_my_role_code() = r.owner_role or public.os_is_top_exec(), false) as can_answer,
       coalesce(public.os_my_role_code() = 'sales_head' or public.os_is_top_exec(), false) as can_approve
from public.partner_requests r
left join public.contacts c on c.id = r.partner_id
left join public.showrooms s on s.id = r.showroom_id
left join public.profiles o on o.id = r.owner_id
left join public.profiles a on a.id = r.answered_by
left join public.profiles cb on cb.id = r.created_by
left join public.partner_orders po on po.id = r.partner_order_id
where (r.partner_id is not null and r.partner_id = public.os_my_partner())
   or public.os_network_viewer() or r.owner_id = auth.uid() or public.os_my_role_code() = r.owner_role or public.os_is_top_exec()
   or (r.showroom_id is not null and r.created_by = auth.uid());
revoke all on public.partner_request_list from anon, public;
grant select on public.partner_request_list to authenticated;

-- 3. Partner stock and sales ----------------------------------------------------------------------------------------
create table if not exists public.partner_stock_moves (
  id uuid primary key default gen_random_uuid(),
  partner_id uuid not null references public.partner_profiles(contact_id) on delete cascade,
  product_id uuid not null references public.products(id),
  qty numeric(10,2) not null,                 -- + received, − sold or written off
  kind text not null check (kind in ('received', 'sold', 'adjust')),
  order_id uuid references public.orders(id) on delete set null,
  customer_name text,
  note text,
  moved_on date not null default current_date,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists partner_stock_moves_p on public.partner_stock_moves (partner_id, product_id);
create unique index if not exists partner_stock_moves_recv on public.partner_stock_moves (order_id, product_id) where kind = 'received';
alter table public.partner_stock_moves enable row level security;
revoke all on public.partner_stock_moves from anon, authenticated;

-- Delivered to the partner's own store: the pieces join its stock (sample sets are not stock).
create or replace function public.os_trg_order_partner_stock()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.delivered_at is not null and old.delivered_at is null and new.partner_id is not null
     and exists (select 1 from public.partner_orders po where po.order_id = new.id and po.deliver_to = 'store') then
    insert into public.partner_stock_moves (partner_id, product_id, qty, kind, order_id, note)
    select new.partner_id, l.product_id, sum(l.qty), 'received', new.id, 'Delivered on order ' || new.number
    from public.order_lines l
    where l.order_id = new.id and l.product_id is not null and l.line_kind = 'product'
      and not exists (select 1 from public.brand_sample_sets s where s.product_id = l.product_id)
    group by l.product_id
    on conflict do nothing;
  end if;
  return new;
end;
$$;
drop trigger if exists os_order_partner_stock on public.orders;
create trigger os_order_partner_stock after update of delivered_at on public.orders for each row execute function public.os_trg_order_partner_stock();

-- p: {product_id, qty, kind: sold|adjust, customer_name, note, moved_on}
create or replace function public.os_partner_stock_move(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare v_partner uuid := public.os_my_partner(); v_have numeric; v_qty numeric := (p->>'qty')::numeric;
begin
  if v_partner is null then raise exception 'Only partners record their own sales' using errcode = '42501'; end if;
  if coalesce(p->>'kind', 'sold') not in ('sold', 'adjust') then raise exception 'Unknown entry'; end if;
  if coalesce(v_qty, 0) <= 0 then raise exception 'Give a quantity'; end if;
  select coalesce(sum(qty), 0) into v_have from public.partner_stock_moves where partner_id = v_partner and product_id = (p->>'product_id')::uuid;
  if v_qty > v_have then raise exception 'You have only % of this in stock', v_have; end if;
  if p->>'kind' = 'adjust' and nullif(btrim(p->>'note'), '') is null then raise exception 'Say why (damaged, display, …)'; end if;
  insert into public.partner_stock_moves (partner_id, product_id, qty, kind, customer_name, note, moved_on, created_by)
  values (v_partner, (p->>'product_id')::uuid, -v_qty, coalesce(p->>'kind', 'sold'), nullif(btrim(p->>'customer_name'), ''),
          nullif(btrim(p->>'note'), ''), coalesce(nullif(p->>'moved_on', '')::date, public.os_today()), auth.uid());
end;
$$;

-- On hand, sold in the last 90 days and a reorder hint (one month of sales, less what is on hand).
create or replace view public.partner_stock_list as
select m.partner_id, c.name as partner_name, m.product_id, p.name as product_name, p.code as product_code, p.image_path, p.mrp,
       sum(m.qty) as on_hand,
       -sum(case when m.kind = 'sold' and m.moved_on >= current_date - 90 then m.qty else 0 end) as sold_90,
       greatest(ceil(-sum(case when m.kind = 'sold' and m.moved_on >= current_date - 90 then m.qty else 0 end) / 3.0) - sum(m.qty), 0) as reorder_hint,
       max(m.moved_on) filter (where m.kind = 'sold') as last_sold
from public.partner_stock_moves m join public.products p on p.id = m.product_id join public.contacts c on c.id = m.partner_id
where m.partner_id = public.os_my_partner() or public.os_network_viewer()
group by m.partner_id, c.name, m.product_id, p.name, p.code, p.image_path, p.mrp;
revoke all on public.partner_stock_list from anon, public;
grant select on public.partner_stock_list to authenticated;

create or replace view public.partner_stock_move_list as
select m.id, m.partner_id, m.product_id, p.name as product_name, m.qty, m.kind, m.customer_name, m.note, m.moved_on, o.number as order_number
from public.partner_stock_moves m join public.products p on p.id = m.product_id left join public.orders o on o.id = m.order_id
where m.partner_id = public.os_my_partner() or public.os_network_viewer();
revoke all on public.partner_stock_move_list from anon, public;
grant select on public.partner_stock_move_list to authenticated;

do $$
declare f text;
begin
  foreach f in array array['os_sample_set_save(jsonb)', 'os_partner_request_new(jsonb)', 'os_partner_request_answer(uuid, jsonb)',
    'os_partner_stock_move(jsonb)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
revoke all on function public.os_partner_request_sweep() from public, anon, authenticated;
grant execute on function public.os_partner_request_sweep() to service_role;

-- 4. Fix: someone with no role at all could start the commission run (the role check came out empty, not "no").
create or replace function public.os_commission_run(p_month date)
returns int language plpgsql security definer set search_path = public as $$
declare m date := date_trunc('month', p_month)::date; r record; v_coll numeric; v_ach numeric; v_rate numeric; n int := 0; v_detail jsonb; v_role text;
  v_cash numeric := case when coalesce((select value from public.os_settings where key = 'commission.count_cash'), 'true'::jsonb) = 'false'::jsonb then 0
                         else public.os_setting_num('commission.cash_share_pct', 100) / 100 end;
begin
  if auth.uid() is not null and not public.os_is_top_exec() and coalesce(public.os_my_role_code(), '') not in ('hr_manager', 'accountant') then
    raise exception 'Only the GM, MD, HR or Accounts work out commission' using errcode = '42501';
  end if;
  for r in select user_id, sum(amount) as target from public.sales_targets where month = m and user_id is not null group by user_id loop
    if exists (select 1 from public.commission_statements where user_id = r.user_id and month = m and status <> 'to_approve') then continue; end if;
    select coalesce(sum(case when pm.mode = 'cash' then pm.amount * v_cash else pm.amount end), 0),
           coalesce(jsonb_agg(jsonb_build_object('order', o.number, 'received_on', pm.received_on, 'mode', pm.mode, 'amount', pm.amount,
             'counted', case when pm.mode = 'cash' then round(pm.amount * v_cash, 2) else pm.amount end) order by pm.received_on), '[]')
      into v_coll, v_detail
    from public.order_payments pm join public.orders o on o.id = pm.order_id
    where o.salesperson_id = r.user_id and pm.status = 'verified' and pm.received_on >= m and pm.received_on < m + interval '1 month';
    v_ach := case when r.target > 0 then round(v_coll / r.target * 100, 2) else 0 end;
    v_role := public.os_my_role_code(r.user_id);
    select rate_pct into v_rate from public.commission_slabs s
    where s.active and (s.role_code is null or s.role_code = v_role) and v_ach >= s.from_pct and (s.to_pct is null or v_ach < s.to_pct)
    order by (s.role_code is not null) desc, s.from_pct desc limit 1;
    insert into public.commission_statements (user_id, month, target, collected, achievement_pct, rate_pct, amount, detail)
    values (r.user_id, m, r.target, v_coll, v_ach, coalesce(v_rate, 0), round(v_coll * coalesce(v_rate, 0) / 100, 0), v_detail)
    on conflict (user_id, month) do update set target = excluded.target, collected = excluded.collected, achievement_pct = excluded.achievement_pct,
      rate_pct = excluded.rate_pct, amount = excluded.amount, detail = excluded.detail;
    n := n + 1;
  end loop;
  if n > 0 then
    perform public.os_notify('sales.commission_ready', 'Commission for ' || to_char(m, 'Mon YYYY') || ' is ready', n || ' people. Check and approve.', '/sales/commission', null, 'commission', null);
  end if;
  return n;
end;
$$;
