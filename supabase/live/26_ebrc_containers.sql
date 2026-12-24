-- Step 26: e-BRC tracker and container planner. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270125120000') then raise exception 'Step already run: 20270125120000_ebrc_containers.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- e-BRC tracker and container planner (GM request, 24 Dec 2026; plan: Phase 6b "not built" items).
--
-- 1. e-BRC: for each issued export invoice, Accounts records the money the bank realised (foreign amount, rate, rupees,
--    the bank's reference, optionally linked to the order payment already recorded) and the e-BRC number and date
--    from the DGFT portal. Each invoice shows what is still to come and the date it must be in by (shipping bill
--    date, else invoice date, + 9 months by default). Reminders: due within 30 days, and e-BRC still missing 30 days
--    after the money came.
-- 2. Container planner: export orders not yet shipped, with their volume (packed boxes, else the packing spec, else
--    the product sizes + 15% for packing) and weight; containers (20 ft, 40 ft, 40 ft high cube) planned per port,
--    filled by hand or with "Suggest orders"; when a container sails, its number, seal, vessel and date go onto every
--    order in it.

insert into public.os_settings (key, value, description) values
  ('export.realisation_days', '270', 'Days from the shipping bill (or invoice) by which export money must be received (FEMA: 9 months)'),
  ('export.containers', '{"20ft": {"name": "20 ft", "cbm": 28, "kg": 21000}, "40ft": {"name": "40 ft", "cbm": 58, "kg": 26000}, "40hc": {"name": "40 ft high cube", "cbm": 68, "kg": 26000}}',
   'Usable volume (m³) and weight (kg) per container size for the container planner')
on conflict (key) do nothing;

alter table public.export_details add column if not exists realisation_alerted_at timestamptz;
alter table public.export_details add column if not exists ebrc_alerted_at timestamptz;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. e-BRC
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.export_realisations (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.invoices(id),
  order_id uuid not null references public.orders(id),
  payment_id uuid references public.order_payments(id),
  received_on date not null,
  currency text not null,
  foreign_amount numeric(14, 2) not null check (foreign_amount > 0),
  fx_rate numeric(12, 4),
  inr_amount numeric(14, 2),
  bank_ref text,                         -- the bank's remittance / FIRC reference
  ebrc_no text,
  ebrc_date date,
  note text,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists export_realisations_invoice on public.export_realisations (invoice_id);
alter table public.export_realisations enable row level security;
revoke all on public.export_realisations from anon, authenticated, public;

create or replace function public.os_export_realisation_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare i public.invoices; v_id uuid := nullif(p->>'id', '')::uuid; v_pay public.order_payments; v_amt numeric; v_rate numeric; v_inr numeric;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can record export money' using errcode = '42501'; end if;
  select * into i from public.invoices where id = (p->>'invoice_id')::uuid;
  if i.id is null or i.kind <> 'export_invoice' or i.status <> 'issued' then raise exception 'Choose an issued export invoice'; end if;
  v_amt := nullif(p->>'foreign_amount', '')::numeric;
  if coalesce(v_amt, 0) <= 0 then raise exception 'Enter the amount received in %', coalesce(i.currency, 'the invoice currency'); end if;
  if nullif(p->>'received_on', '') is null then raise exception 'Enter the date the bank credited it'; end if;
  if nullif(p->>'payment_id', '') is not null then
    select * into v_pay from public.order_payments where id = (p->>'payment_id')::uuid and order_id = i.order_id;
    if v_pay.id is null then raise exception 'That payment is not on this order'; end if;
  end if;
  v_inr := coalesce(nullif(p->>'inr_amount', '')::numeric, v_pay.amount);
  v_rate := coalesce(nullif(p->>'fx_rate', '')::numeric, case when v_inr is not null then round(v_inr / v_amt, 4) end);
  if nullif(p->>'ebrc_no', '') is not null and nullif(p->>'ebrc_date', '') is null then raise exception 'Add the e-BRC date'; end if;
  if v_id is null then
    insert into public.export_realisations (invoice_id, order_id, payment_id, received_on, currency, foreign_amount, fx_rate, inr_amount, bank_ref, ebrc_no, ebrc_date, note)
    values (i.id, i.order_id, v_pay.id, (p->>'received_on')::date, coalesce(i.currency, 'USD'), v_amt, v_rate, v_inr,
            nullif(btrim(p->>'bank_ref'), ''), nullif(btrim(p->>'ebrc_no'), ''), nullif(p->>'ebrc_date', '')::date, nullif(btrim(p->>'note'), ''))
    returning id into v_id;
    perform public.os_order_event(i.order_id, 'export', 'Export money received: ' || coalesce(i.currency, '') || ' ' || v_amt);
  else
    update public.export_realisations set payment_id = v_pay.id, received_on = (p->>'received_on')::date, foreign_amount = v_amt,
      fx_rate = v_rate, inr_amount = v_inr, bank_ref = nullif(btrim(p->>'bank_ref'), ''), ebrc_no = nullif(btrim(p->>'ebrc_no'), ''),
      ebrc_date = nullif(p->>'ebrc_date', '')::date, note = nullif(btrim(p->>'note'), ''), updated_at = now()
    where id = v_id and invoice_id = i.id;
    if not found then raise exception 'Entry not found'; end if;
  end if;
  return v_id;
end;
$$;

create or replace function public.os_export_realisation_delete(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can change export money' using errcode = '42501'; end if;
  delete from public.export_realisations where id = p_id;
end;
$$;

create or replace view public.export_ebrc_list as
select i.id as invoice_id, i.number as invoice_number, i.invoice_date, i.order_id, coalesce(o.number, o.legacy_number) as order_number,
       d.buyer_name, d.buyer_country, coalesce(i.currency, d.currency) as currency, i.foreign_total, i.total as inr_total,
       d.shipping_bill_no, d.shipping_bill_date,
       (coalesce(d.shipping_bill_date, i.invoice_date) + public.os_setting_num('export.realisation_days', 270)::int) as due_on,
       coalesce(r.received, 0) as received, greatest(coalesce(i.foreign_total, 0) - coalesce(r.received, 0), 0) as outstanding,
       coalesce(r.inr, 0) as received_inr, coalesce(r.entries, 0) as entries, coalesce(r.ebrc_missing, 0) as ebrc_missing,
       r.last_received_on,
       case
         when coalesce(r.received, 0) >= coalesce(i.foreign_total, 0) - 0.5 and coalesce(r.ebrc_missing, 0) = 0 then 'done'
         when coalesce(r.received, 0) >= coalesce(i.foreign_total, 0) - 0.5 then 'ebrc_pending'
         when coalesce(d.shipping_bill_date, i.invoice_date) + public.os_setting_num('export.realisation_days', 270)::int < public.os_today() then 'overdue'
         when coalesce(r.received, 0) > 0 then 'part'
         else 'waiting' end as status,
       (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'received_on', x.received_on, 'foreign_amount', x.foreign_amount,
                 'fx_rate', x.fx_rate, 'inr_amount', x.inr_amount, 'bank_ref', x.bank_ref, 'ebrc_no', x.ebrc_no, 'ebrc_date', x.ebrc_date,
                 'payment_id', x.payment_id, 'note', x.note) order by x.received_on), '[]')
        from public.export_realisations x where x.invoice_id = i.id) as entries_list,
       (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'amount', p.amount, 'received_on', p.received_on, 'reference', p.reference,
                 'voucher', p.voucher_number) order by p.received_on), '[]')
        from public.order_payments p where p.order_id = i.order_id and p.status = 'verified' and p.mode <> 'cash'
          and not exists (select 1 from public.export_realisations x where x.payment_id = p.id)) as payments_free
from public.invoices i
join public.orders o on o.id = i.order_id
join public.export_details d on d.order_id = i.order_id
left join lateral (select sum(foreign_amount) as received, sum(inr_amount) as inr, count(*) as entries,
                          count(*) filter (where ebrc_no is null) as ebrc_missing, max(received_on) as last_received_on
                   from public.export_realisations where invoice_id = i.id) r on true
where i.kind = 'export_invoice' and i.status = 'issued' and auth.uid() is not null
  and (public.os_is_top_exec() or coalesce(public.os_has_permission('accounts', 'view'), false));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Container planner
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.export_containers (
  id uuid primary key default gen_random_uuid(),
  label text not null,
  size text not null check (size in ('20ft', '40ft', '40hc')),
  port_of_loading text,
  port_of_discharge text,
  planned_on date,
  status text not null default 'planned' check (status in ('planned', 'stuffed', 'sailed', 'cancelled')),
  container_no text, seal_no text, vessel text, sailed_on date,
  note text,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.export_container_orders (
  container_id uuid not null references public.export_containers(id) on delete cascade,
  order_id uuid not null references public.orders(id),
  added_at timestamptz not null default now(),
  primary key (container_id, order_id)
);
alter table public.export_containers enable row level security;
alter table public.export_container_orders enable row level security;
revoke all on public.export_containers, public.export_container_orders from anon, authenticated, public;

create or replace function public.os_container_staff()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_dispatch_staff() or public.os_is_ops_manager() or public.os_accounts_staff());
$$;

-- Volume and weight of an order: packed boxes if any, else packing specs, else product sizes (+15% for packing).
create or replace function public.os_order_volume(p_order uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  with b as (
    select count(*) as n, sum(coalesce(l_cm * w_cm * h_cm, 0)) / 1e6 as cbm, sum(kg) as kg, count(*) filter (where kg is null) as kg_missing
    from public.order_boxes where order_id = p_order
  ), l as (
    select ol.qty, ps.boxes, coalesce(nullif(ol.dims, '{}'::jsonb), p.dims) as dims
    from public.order_lines ol left join public.products p on p.id = ol.product_id
    left join public.packing_specs ps on ps.product_id = ol.product_id
    where ol.order_id = p_order and ol.line_kind = 'product' and coalesce(ol.qty, 0) > 0
      and coalesce(p.product_type, '') <> 'service' and coalesce(p.name, ol.description, '') !~* '(deliver|install|transport|freight)'
  ), e as (
    select
      sum(l.qty * case when jsonb_array_length(coalesce(l.boxes, '[]')) > 0
            then (select sum(coalesce((x->>'l')::numeric * (x->>'w')::numeric * (x->>'h')::numeric, 0)) / 1e6 from jsonb_array_elements(l.boxes) x)
            else coalesce((l.dims->>'l')::numeric * coalesce((l.dims->>'w')::numeric, (l.dims->>'d')::numeric) * (l.dims->>'h')::numeric / 1e9 * 1.15, 0) end) as cbm,
      sum(l.qty * (select sum((x->>'kg')::numeric) from jsonb_array_elements(coalesce(l.boxes, '[]')) x)) as kg,
      count(*) filter (where jsonb_array_length(coalesce(l.boxes, '[]')) = 0 and (l.dims->>'l') is null) as no_size,
      count(*) as lines
    from l
  )
  select case when b.n > 0 then
      jsonb_build_object('source', 'boxes', 'cbm', round(b.cbm::numeric, 2), 'kg', round(coalesce(b.kg, 0)::numeric), 'kg_known', b.kg_missing = 0, 'boxes', b.n)
    else jsonb_build_object('source', 'estimate', 'cbm', round(coalesce(e.cbm, 0)::numeric, 2), 'kg', round(coalesce(e.kg, 0)::numeric),
      'kg_known', false, 'no_size', coalesce(e.no_size, 0), 'lines', coalesce(e.lines, 0)) end
  from b, e;
$$;

create or replace function public.os_container_board()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v jsonb;
begin
  if not (public.os_container_staff() or public.os_dispatch_viewer()) then raise exception 'You cannot see the container plan' using errcode = '42501'; end if;
  with eo as (
    select o.id, coalesce(o.number, o.legacy_number) as number, o.status, d.buyer_name, d.buyer_country, d.port_of_loading, d.port_of_discharge, d.incoterm, d.mode,
      coalesce(o.forecast_date, o.promised_date) as ready_by, o.ready_at, public.os_order_volume(o.id) as vol,
      (select c.container_id from public.export_container_orders c join public.export_containers k on k.id = c.container_id
        where c.order_id = o.id and k.status <> 'cancelled' limit 1) as container_id
    from public.export_details d join public.orders o on o.id = d.order_id
    where o.status not in ('cancelled', 'delivered', 'closed') and d.shipped_on is null
      and coalesce(d.mode, 'sea') ilike '%sea%'
  )
  select jsonb_build_object(
    'sizes', (select value from public.os_settings where key = 'export.containers'),
    'can_edit', public.os_container_staff(),
    'orders', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'number', number, 'status', status, 'buyer', buyer_name,
        'country', buyer_country, 'pol', port_of_loading, 'pod', port_of_discharge, 'incoterm', incoterm, 'ready_by', ready_by,
        'ready', ready_at is not null, 'vol', vol, 'container_id', container_id) order by ready_by nulls last, number) from eo), '[]'),
    'containers', coalesce((select jsonb_agg(jsonb_build_object('id', k.id, 'label', k.label, 'size', k.size, 'pol', k.port_of_loading,
        'pod', k.port_of_discharge, 'planned_on', k.planned_on, 'status', k.status, 'container_no', k.container_no, 'seal_no', k.seal_no,
        'vessel', k.vessel, 'sailed_on', k.sailed_on, 'note', k.note,
        'orders', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'number', coalesce(o.number, o.legacy_number), 'buyer', d.buyer_name, 'vol', public.os_order_volume(o.id))
                   order by o.number), '[]') from public.export_container_orders c join public.orders o on o.id = c.order_id
                   left join public.export_details d on d.order_id = o.id where c.container_id = k.id))
        order by k.status = 'sailed', k.planned_on nulls last, k.created_at)
      from public.export_containers k where k.status <> 'cancelled' and (k.status <> 'sailed' or k.sailed_on > public.os_today() - 60)), '[]'))
  into v;
  return v;
end;
$$;

create or replace function public.os_container_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; k public.export_containers; v_label text;
begin
  if not public.os_container_staff() then raise exception 'You cannot plan containers' using errcode = '42501'; end if;
  if coalesce(p->>'size', '') not in ('20ft', '40ft', '40hc') then raise exception 'Choose the container size'; end if;
  if v_id is null then
    v_label := coalesce(nullif(btrim(p->>'label'), ''),
      'Container ' || to_char(public.os_today(), 'YYMM') || '-' || ((select count(*) from public.export_containers where created_at >= date_trunc('month', now())) + 1));
    insert into public.export_containers (label, size, port_of_loading, port_of_discharge, planned_on, note)
    values (v_label, p->>'size', nullif(btrim(p->>'pol'), ''), nullif(btrim(p->>'pod'), ''), nullif(p->>'planned_on', '')::date, nullif(btrim(p->>'note'), ''))
    returning id into v_id;
  else
    select * into k from public.export_containers where id = v_id for update;
    if k.id is null then raise exception 'Container not found'; end if;
    if k.status = 'sailed' then raise exception 'This container has sailed'; end if;
    update public.export_containers set label = coalesce(nullif(btrim(p->>'label'), ''), label), size = p->>'size',
      port_of_loading = nullif(btrim(p->>'pol'), ''), port_of_discharge = nullif(btrim(p->>'pod'), ''),
      planned_on = nullif(p->>'planned_on', '')::date, note = nullif(btrim(p->>'note'), ''),
      status = case when p->>'status' in ('planned', 'stuffed', 'cancelled') then p->>'status' else status end, updated_at = now()
    where id = v_id;
    if p->>'status' = 'cancelled' then delete from public.export_container_orders where container_id = v_id; end if;
  end if;
  return v_id;
end;
$$;

create or replace function public.os_container_assign(p_container uuid, p_order uuid, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
declare k public.export_containers;
begin
  if not public.os_container_staff() then raise exception 'You cannot plan containers' using errcode = '42501'; end if;
  select * into k from public.export_containers where id = p_container;
  if k.id is null or k.status in ('sailed', 'cancelled') then raise exception 'This container can no longer change'; end if;
  if not p_on then delete from public.export_container_orders where container_id = p_container and order_id = p_order; return; end if;
  if not exists (select 1 from public.export_details where order_id = p_order) then raise exception 'This is not an export order'; end if;
  delete from public.export_container_orders c using public.export_containers x
    where c.container_id = x.id and c.order_id = p_order and x.status in ('planned', 'stuffed') and x.id <> p_container;
  insert into public.export_container_orders (container_id, order_id) values (p_container, p_order) on conflict do nothing;
end;
$$;

-- Fill a planned container with unplanned orders for the same port, earliest ready first, until it is full.
create or replace function public.os_container_suggest(p_container uuid)
returns int language plpgsql security definer set search_path = public as $$
declare k public.export_containers; cap numeric; used numeric; r record; n int := 0; v numeric;
begin
  if not public.os_container_staff() then raise exception 'You cannot plan containers' using errcode = '42501'; end if;
  select * into k from public.export_containers where id = p_container;
  if k.id is null or k.status <> 'planned' then raise exception 'Only a planned container can be filled'; end if;
  cap := ((select value from public.os_settings where key = 'export.containers') -> k.size ->> 'cbm')::numeric;
  select coalesce(sum((public.os_order_volume(order_id)->>'cbm')::numeric), 0) into used from public.export_container_orders where container_id = k.id;
  for r in select o.id from public.export_details d join public.orders o on o.id = d.order_id
           where o.status not in ('cancelled', 'delivered', 'closed') and d.shipped_on is null and coalesce(d.mode, 'sea') ilike '%sea%'
             and (k.port_of_discharge is null or d.port_of_discharge ilike k.port_of_discharge)
             and not exists (select 1 from public.export_container_orders c join public.export_containers x on x.id = c.container_id
                             where c.order_id = o.id and x.status <> 'cancelled')
           order by coalesce(o.forecast_date, o.promised_date) nulls last, o.number loop
    v := (public.os_order_volume(r.id)->>'cbm')::numeric;
    if v > 0 and used + v <= cap then
      insert into public.export_container_orders (container_id, order_id) values (k.id, r.id);
      used := used + v; n := n + 1;
    end if;
  end loop;
  return n;
end;
$$;

-- Sailed: the container's references go onto every order in it.
create or replace function public.os_container_sail(p_container uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare k public.export_containers; r record;
begin
  if not public.os_container_staff() then raise exception 'You cannot plan containers' using errcode = '42501'; end if;
  select * into k from public.export_containers where id = p_container for update;
  if k.id is null or k.status in ('sailed', 'cancelled') then raise exception 'This container can no longer change'; end if;
  if nullif(btrim(p->>'container_no'), '') is null then raise exception 'Enter the container number'; end if;
  if nullif(p->>'sailed_on', '') is null then raise exception 'Enter the date it sailed'; end if;
  if not exists (select 1 from public.export_container_orders where container_id = k.id) then raise exception 'No orders in this container'; end if;
  update public.export_containers set status = 'sailed', container_no = upper(btrim(p->>'container_no')), seal_no = nullif(btrim(p->>'seal_no'), ''),
    vessel = nullif(btrim(p->>'vessel'), ''), sailed_on = (p->>'sailed_on')::date, updated_at = now() where id = k.id;
  for r in select order_id from public.export_container_orders where container_id = k.id loop
    update public.export_details set container_no = upper(btrim(p->>'container_no')), seal_no = coalesce(nullif(btrim(p->>'seal_no'), ''), seal_no),
      vessel = coalesce(nullif(btrim(p->>'vessel'), ''), vessel), shipped_on = (p->>'sailed_on')::date, updated_at = now(), updated_by = auth.uid()
    where order_id = r.order_id;
    perform public.os_order_event(r.order_id, 'export', 'Sailed in container ' || upper(btrim(p->>'container_no')) || coalesce(' on ' || nullif(btrim(p->>'vessel'), ''), ''));
  end loop;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Reminders (redefined from Phase 6b: two more checks at the end)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_export_sweep()
returns int language plpgsql security definer set search_path = public as $$
declare
  r record;
  n int := 0;
begin
  for r in select d.order_id, o.number, o.salesperson_id, i.number as inv_no, d.buyer_name
           from public.export_details d join public.orders o on o.id = d.order_id
           join public.invoices i on i.order_id = o.id and i.kind = 'export_invoice' and i.status = 'issued'
           where d.lut and d.shipping_bill_no is null and d.sb_alerted_at is null
             and i.invoice_date <= public.os_today() - public.os_setting_num('export.shipping_bill_days', 60)::int loop
    perform public.os_notify('export.shipping_bill_missing', 'Shipping bill missing for ' || r.inv_no,
      r.buyer_name || ' · ' || coalesce(r.number, '') || '. Goods exported under LUT must leave within 3 months of the invoice.',
      '/orders/' || r.order_id || '/export', r.salesperson_id, 'order', r.order_id);
    update public.export_details set sb_alerted_at = now() where order_id = r.order_id;
    n := n + 1;
  end loop;
  for r in select d.order_id, o.number, o.salesperson_id, i.number as inv_no, d.buyer_name
           from public.export_details d join public.orders o on o.id = d.order_id
           join public.invoices i on i.order_id = o.id and i.kind = 'export_invoice' and i.status = 'issued'
           where d.payment_alerted_at is null
             and i.invoice_date <= public.os_today() - public.os_setting_num('export.payment_days', 270)::int
             and (public.os_order_due(o.id)->>'balance')::numeric > 1 loop
    perform public.os_notify('export.payment_due', 'Export payment pending on ' || r.inv_no,
      r.buyer_name || ' · ' || coalesce(r.number, '') || '. Export proceeds must be received within the time allowed by the bank.',
      '/orders/' || r.order_id || '/export', r.salesperson_id, 'order', r.order_id);
    update public.export_details set payment_alerted_at = now() where order_id = r.order_id;
    n := n + 1;
  end loop;
  -- Money not fully realised within 30 days of the due date.
  for r in select e.order_id, e.invoice_number, e.buyer_name, e.due_on, e.outstanding, e.currency
           from public.export_ebrc_list e join public.export_details d on d.order_id = e.order_id
           where e.status in ('waiting', 'part', 'overdue') and e.due_on <= public.os_today() + 30 and d.realisation_alerted_at is null loop
    perform public.os_notify('export.realisation_due', 'Export money due by ' || to_char(r.due_on, 'DD Mon YYYY') || ': ' || r.invoice_number,
      r.buyer_name || ' · ' || r.currency || ' ' || r.outstanding || ' still to come. After the due date the bank needs an extension.',
      '/accounts/exports/ebrc', null, 'order', r.order_id);
    update public.export_details set realisation_alerted_at = now() where order_id = r.order_id;
    n := n + 1;
  end loop;
  -- e-BRC still missing 30 days after the money came.
  for r in select e.order_id, e.invoice_number, e.buyer_name
           from public.export_ebrc_list e join public.export_details d on d.order_id = e.order_id
           where e.ebrc_missing > 0 and e.last_received_on <= public.os_today() - 30 and d.ebrc_alerted_at is null loop
    perform public.os_notify('export.ebrc_missing', 'e-BRC missing for ' || r.invoice_number,
      r.buyer_name || '. Download it from the DGFT portal and add the number.', '/accounts/exports/ebrc', null, 'order', r.order_id);
    update public.export_details set ebrc_alerted_at = now() where order_id = r.order_id;
    n := n + 1;
  end loop;
  return n;
end;
$$;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('export.realisation_due', 'accounts', 'Export money due soon', 'Money for an export invoice is due within 30 days and not fully received', true, 203),
  ('export.ebrc_missing', 'accounts', 'e-BRC missing', 'Export money was received but the e-BRC number is not recorded', false, 204)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.e, r.t, r.v, r.c::text[]
from (values ('export.realisation_due', 'role', 'accountant', '{in_app,push}'), ('export.realisation_due', 'role', 'gm', '{in_app}'),
             ('export.ebrc_missing', 'role', 'accountant', '{in_app,push}')) as r(e, t, v, c)
where not exists (select 1 from public.notification_rules x where x.event_key = r.e and x.audience_type = r.t and x.audience_value is not distinct from r.v);

revoke all on public.export_ebrc_list from anon, public;
grant select on public.export_ebrc_list to authenticated;
revoke all on function public.os_export_realisation_save(jsonb), public.os_export_realisation_delete(uuid), public.os_container_staff(),
  public.os_order_volume(uuid), public.os_container_board(), public.os_container_save(jsonb), public.os_container_assign(uuid, uuid, boolean),
  public.os_container_suggest(uuid), public.os_container_sail(uuid, jsonb) from public, anon;
grant execute on function public.os_export_realisation_save(jsonb), public.os_export_realisation_delete(uuid), public.os_container_staff(),
  public.os_order_volume(uuid), public.os_container_board(), public.os_container_save(jsonb), public.os_container_assign(uuid, uuid, boolean),
  public.os_container_suggest(uuid), public.os_container_sail(uuid, jsonb) to authenticated;
revoke all on function public.os_export_sweep() from public, anon, authenticated;
grant execute on function public.os_export_sweep() to service_role;

insert into supabase_migrations.schema_migrations (version, name) values ('20270125120000', 'ebrc_containers');
commit;
select 'Step 26 done: e-BRC tracker and container planner are on' as result;
