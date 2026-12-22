-- Phase 8c: connections to outside services, all idle until their keys are saved on the server.
-- Razorpay payment links (a paid link records and verifies the payment by itself), Shiprocket / Porter bookings and
-- tracking, Google Calendar invites for interviews and customer visits, and company mailboxes read into the ERP.
-- Keys live only in the server's settings (never in the database or the code). Additive only.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Connection status (what the Connections page shows), settings, alerts
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.integration_status (
  key text primary key,                  -- razorpay, shiprocket, porter, google_calendar, mailbox:<code>
  enabled boolean not null default false,
  last_ok_at timestamptz,
  last_error text,
  last_error_at timestamptz,
  updated_at timestamptz not null default now()
);
alter table public.integration_status enable row level security;
revoke all on public.integration_status from anon, authenticated;
insert into public.integration_status (key) values ('razorpay'), ('shiprocket'), ('porter'), ('google_calendar') on conflict do nothing;

insert into public.os_settings (key, value, description) values
  ('razorpay.link_days', '15', 'Days a Razorpay payment link stays open'),
  ('shiprocket.pickup_location', '"Chakan Factory"', 'Pickup location name exactly as saved in Shiprocket'),
  ('calendar.id', '"primary"', 'Google Calendar the invites are made on (an id, or primary for the connected account)'),
  ('calendar.visit_kinds', '["site_visit", "home_consult", "measurement"]', 'Visit kinds that get a calendar invite')
on conflict (key) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('pay.received', 'sales.orders', 'Paid online', 'A customer paid through a Razorpay link; the payment is recorded and verified', false, 190),
  ('ship.carrier_update', 'dispatch', 'Carrier update', 'Shiprocket or Porter reported a delivery, a return or a problem', false, 191),
  ('connection.failed', 'studio.settings', 'Connection failing', 'An outside service (Razorpay, shipping, calendar, mailbox) keeps failing', true, 192)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('pay.received', 'owner', null, '{in_app,push}'), ('pay.received', 'role', 'accountant', '{in_app}'),
  ('ship.carrier_update', 'role', 'logistics_manager', '{in_app,push}'), ('ship.carrier_update', 'owner', null, '{in_app}'),
  ('connection.failed', 'role', 'gm', '{in_app,email}'), ('connection.failed', 'role', 'developer', '{in_app}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

-- Service: record each call's outcome; the third failure in a row within a day alerts the GM once.
create or replace function public.os_integration_mark(p_key text, p_ok boolean, p_error text default null)
returns void language plpgsql security definer set search_path = public as $$
declare s public.integration_status;
begin
  insert into public.integration_status (key, enabled) values (p_key, true) on conflict (key) do nothing;
  select * into s from public.integration_status where key = p_key for update;
  if p_ok then
    update public.integration_status set enabled = true, last_ok_at = now(), updated_at = now() where key = p_key;
  else
    update public.integration_status set last_error = left(p_error, 500), last_error_at = now(), updated_at = now() where key = p_key;
    if coalesce(s.last_ok_at, 'epoch') < now() - interval '1 day' and s.last_error_at > now() - interval '1 day'
       and not exists (select 1 from public.notification_outbox where event_key = 'connection.failed' and entity_type = 'integration'
                       and title like '%' || p_key || '%' and created_at > now() - interval '1 day') then
      perform public.os_notify('connection.failed', 'Connection failing: ' || p_key, left(p_error, 140), '/studio/connections', null, 'integration', null);
    end if;
  end if;
end;
$$;

create or replace view public.integration_status_list as
select s.* from public.integration_status s
where public.os_has_permission('studio.settings', 'view') or public.os_is_top_exec();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Razorpay payment links
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.payment_links (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  kind text not null check (kind in ('advance', 'balance', 'other')),
  amount numeric(14,2) not null check (amount >= 1),
  status text not null default 'requested' check (status in ('requested', 'created', 'paid', 'cancelled', 'expired', 'failed')),
  rzp_link_id text unique,
  short_url text,
  expires_at timestamptz,
  rzp_payment_id text unique,
  payment_id uuid references public.order_payments(id) on delete set null,
  paid_amount numeric(14,2),
  paid_at timestamptz,
  error text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists payment_links_order on public.payment_links (order_id, created_at desc);
alter table public.payment_links enable row level security;
revoke all on public.payment_links from anon, authenticated;

-- Staff ask for a link (sales side of the order, or Accounts). Returns what the server needs to create it at Razorpay.
create or replace function public.os_paylink_request(p_order uuid, p_kind text, p_amount numeric default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare o public.orders; c public.contacts; v_due jsonb; v_amt numeric; v_id uuid; v_left numeric;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'Order not found'; end if;
  if not (public.os_order_sales_side(o.salesperson_id, o.brand_id) or public.os_has_permission('accounts', 'edit')) then
    raise exception 'Only the salesperson or Accounts can send a payment link' using errcode = '42501';
  end if;
  if o.status = 'cancelled' then raise exception 'This order is cancelled'; end if;
  if p_kind not in ('advance', 'balance', 'other') then raise exception 'Pick advance or balance'; end if;
  v_due := public.os_order_due(o.id);
  v_left := greatest(coalesce((v_due->>'balance')::numeric, 0) - coalesce(o.paid_pending, 0), 0);
  v_amt := round(coalesce(p_amount, case when p_kind = 'advance' then greatest(o.advance_due - o.paid_verified - coalesce(o.paid_pending, 0), 0) else v_left end), 0);
  if v_amt < 1 then raise exception 'Nothing left to collect on this order'; end if;
  if v_amt > v_left + 1 then raise exception 'That is more than the ₹% still to collect', to_char(v_left, 'FM99,99,99,990'); end if;
  update public.payment_links set status = 'cancelled' where order_id = o.id and status = 'requested';
  insert into public.payment_links (order_id, kind, amount, created_by) values (o.id, p_kind, v_amt, auth.uid()) returning id into v_id;
  select * into c from public.contacts where id = o.contact_id;
  return jsonb_build_object('id', v_id, 'amount', v_amt, 'order_number', coalesce(o.number, o.legacy_number),
    'customer', coalesce(c.name, o.site_contact_name), 'phone', coalesce(o.site_contact_phone, c.phone), 'email', c.email,
    'brand', (select name from public.brands where id = o.brand_id),
    'expire_days', coalesce(public.os_setting_num('razorpay.link_days', 15), 15));
end;
$$;

create or replace function public.os_paylink_created(p_id uuid, p_rzp_id text, p_url text, p_expires timestamptz, p_error text default null)
returns void language plpgsql security definer set search_path = public as $$
declare l public.payment_links;
begin
  update public.payment_links set status = case when p_error is null then 'created' else 'failed' end,
    rzp_link_id = p_rzp_id, short_url = p_url, expires_at = p_expires, error = left(p_error, 300)
  where id = p_id and status = 'requested' returning * into l;
  if l.id is not null and p_error is null then
    perform public.os_order_event(l.order_id, 'payment', 'Payment link sent for ₹' || to_char(l.amount, 'FM99,99,99,990'));
  end if;
end;
$$;

-- Razorpay says paid (webhook, after its signature is checked). Records the payment as verified, once.
create or replace function public.os_paylink_paid(p_rzp_link text, p_rzp_payment text, p_amount_paise bigint, p_method text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare l public.payment_links; o public.orders; v_pay uuid; v_amt numeric := round(p_amount_paise / 100.0, 2);
begin
  select * into l from public.payment_links where rzp_link_id = p_rzp_link for update;
  if l.id is null then return jsonb_build_object('ok', false, 'reason', 'unknown link'); end if;
  if l.status = 'paid' or exists (select 1 from public.payment_links where rzp_payment_id = p_rzp_payment) then
    return jsonb_build_object('ok', true, 'duplicate', true);
  end if;
  select * into o from public.orders where id = l.order_id for update;
  insert into public.order_payments (order_id, kind, mode, amount, received_on, reference, note, status, voucher_number, verified_at, decision_note)
  values (o.id, l.kind, 'razorpay', v_amt, public.os_today(), p_rzp_payment, 'Paid online' || coalesce(' by ' || p_method, ''), 'verified',
          public.next_document_number('receipt_voucher', null, public.os_today()), now(), 'Confirmed by Razorpay')
  returning id into v_pay;
  update public.payment_links set status = 'paid', rzp_payment_id = p_rzp_payment, payment_id = v_pay, paid_amount = v_amt, paid_at = now() where id = l.id;
  perform public.os_order_event(o.id, 'payment_verified', '₹' || to_char(v_amt, 'FM99,99,99,990') || ' paid online (Razorpay ' || p_rzp_payment || ')',
    jsonb_build_object('payment_id', v_pay));
  perform public.os_order_refresh(o.id);
  perform public.os_notify('pay.received', 'Paid online · ' || coalesce(o.number, 'order') || ' · ₹' || to_char(v_amt, 'FM99,99,99,990'),
    'Recorded and verified automatically.', '/orders/' || o.id, o.salesperson_id, 'order', o.id);
  return jsonb_build_object('ok', true, 'payment_id', v_pay);
end;
$$;

create or replace function public.os_paylink_closed(p_rzp_link text, p_status text)
returns void language sql security definer set search_path = public as $$
  update public.payment_links set status = case when p_status in ('cancelled', 'expired') then p_status else 'failed' end
  where rzp_link_id = p_rzp_link and status in ('created', 'requested');
$$;

-- Staff cancel an open link (the server also cancels it at Razorpay).
create or replace function public.os_paylink_cancel(p_id uuid)
returns text language plpgsql security definer set search_path = public as $$
declare l public.payment_links; o public.orders;
begin
  select * into l from public.payment_links where id = p_id;
  select * into o from public.orders where id = l.order_id;
  if l.id is null then raise exception 'Not found'; end if;
  if not (public.os_order_sales_side(o.salesperson_id, o.brand_id) or public.os_has_permission('accounts', 'edit')) then raise exception 'Not yours' using errcode = '42501'; end if;
  if l.status not in ('created', 'requested') then raise exception 'This link is not open'; end if;
  update public.payment_links set status = 'cancelled' where id = p_id;
  return l.rzp_link_id;
end;
$$;

create or replace view public.payment_link_list as
select l.id, l.order_id, o.number as order_number, l.kind, l.amount, l.status, l.short_url, l.expires_at, l.rzp_payment_id, l.paid_amount, l.paid_at,
       l.error, l.created_at, p.full_name as created_by_name
from public.payment_links l join public.orders o on o.id = l.order_id left join public.profiles p on p.id = l.created_by
where public.os_order_sales_side(o.salesperson_id, o.brand_id) or public.os_has_permission('accounts', 'view') or public.os_is_top_exec();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Shiprocket / Porter
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.shipments add column if not exists provider_order_id text;
alter table public.shipments add column if not exists awb text;
alter table public.shipments add column if not exists tracking_url text;
alter table public.shipments add column if not exists tracking_status text;
alter table public.shipments add column if not exists tracking_events jsonb not null default '[]';
alter table public.shipments add column if not exists last_tracked_at timestamptz;
create index if not exists shipments_awb on public.shipments (awb) where awb is not null;
create index if not exists shipments_provider_order on public.shipments (provider_order_id) where provider_order_id is not null;

-- What a carrier booking needs: where from, where to, who receives, the boxes and the value. Dispatch only.
create or replace function public.os_ship_payload(p_order uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare o public.orders; c public.contacts; v_gate jsonb; inv public.invoices;
begin
  if not public.os_dispatch_staff() then raise exception 'Only dispatch can book vehicles' using errcode = '42501'; end if;
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'Order not found'; end if;
  v_gate := public.os_dispatch_gate(o.id);
  if not (v_gate->>'ok')::boolean then
    raise exception 'Cannot leave yet: %', (select string_agg(x, ', ') from jsonb_array_elements_text(v_gate->'reasons') x);
  end if;
  if not exists (select 1 from public.order_boxes where order_id = o.id and shipment_id is null and status = 'packed') then
    raise exception 'Every box is already on a shipment';
  end if;
  if nullif(o.site_pincode, '') is null or nullif(o.site_address, '') is null then raise exception 'Fill in the site address and PIN code first'; end if;
  select * into c from public.contacts where id = o.contact_id;
  select * into inv from public.invoices where order_id = o.id and status = 'issued' order by issued_at desc limit 1;
  return jsonb_build_object(
    'order_number', coalesce(o.number, o.legacy_number), 'invoice_number', inv.number, 'invoice_date', inv.invoice_date,
    'value', coalesce(inv.total, o.amount_total),
    'name', coalesce(o.site_contact_name, c.name), 'phone', regexp_replace(coalesce(o.site_contact_phone, c.phone, ''), '\D', '', 'g'),
    'email', c.email, 'address', o.site_address, 'city', coalesce(o.site_city, c.city), 'state', c.state, 'pincode', o.site_pincode,
    'pickup_location', (select value #>> '{}' from public.os_settings where key = 'shiprocket.pickup_location'),
    'pickup', (select value from public.os_settings where key = 'company.profile'),
    'boxes', (select coalesce(jsonb_agg(jsonb_build_object('code', code, 'label', label, 'l', l_cm, 'w', w_cm, 'h', h_cm, 'kg', kg) order by seq), '[]')
              from public.order_boxes where order_id = o.id and shipment_id is null and status = 'packed'));
end;
$$;

-- Service: after a carrier booking succeeded and the shipment row exists, keep the carrier's ids and tracking link.
create or replace function public.os_ship_provider_set(p_shipment uuid, p_provider_order text, p_awb text, p_url text)
returns void language sql security definer set search_path = public as $$
  update public.shipments set provider_order_id = coalesce(nullif(p_provider_order, ''), provider_order_id),
    awb = coalesce(nullif(p_awb, ''), awb), tracking_url = coalesce(nullif(p_url, ''), tracking_url),
    ref = coalesce(ref, nullif(p_awb, ''), nullif(p_provider_order, ''))
  where id = p_shipment;
$$;

-- Service: a tracking update from the carrier (webhook or a tracking check). Delivered, returned or a problem tells
-- the logistics manager; the delivery proof is still recorded by our own team.
create or replace function public.os_ship_tracking(p_key text, p_status text, p_event jsonb default null, p_url text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s public.shipments; o public.orders; v text := lower(coalesce(p_status, ''));
begin
  select * into s from public.shipments where awb = p_key or provider_order_id = p_key order by booked_at desc limit 1 for update;
  if s.id is null then return jsonb_build_object('ok', false, 'reason', 'unknown shipment'); end if;
  if s.tracking_status is not distinct from p_status and p_event is null then return jsonb_build_object('ok', true, 'same', true); end if;
  update public.shipments set tracking_status = p_status, tracking_url = coalesce(nullif(p_url, ''), tracking_url), last_tracked_at = now(),
    tracking_events = case when p_event is null then tracking_events else (tracking_events || jsonb_build_array(p_event)) end
  where id = s.id;
  select * into o from public.orders where id = s.order_id;
  if v ~ 'deliver|rto|return|lost|damag|undeliver|cancel|fail' and s.tracking_status is distinct from p_status then
    perform public.os_order_event(o.id, 'shipment', initcap(replace(s.mode, '_', ' ')) || ' says: ' || p_status);
    perform public.os_notify('ship.carrier_update', coalesce(o.number, 'Order') || ': ' || p_status,
      case when v ~ 'deliver' and v !~ 'undeliver' then 'Record the delivery proof to close it.' else 'Check with the carrier.' end,
      '/dispatch', o.salesperson_id, 'order', o.id);
  end if;
  return jsonb_build_object('ok', true, 'shipment_id', s.id);
end;
$$;

-- The shipment list gains the carrier's tracking (columns added at the end, so the view can be replaced in place).
create or replace view public.shipment_list as
select s.id, s.order_id, o.number as order_number, c.name as contact_name, o.site_city, o.site_address, s.mode, s.carrier, s.ref,
       s.vehicle, s.driver_name, s.driver_phone,
       case when public.os_order_money_viewer(o.id) or public.os_dispatch_staff() then s.freight end as freight,
       s.insured, s.status, s.booked_at, bb.full_name as booked_by_name, s.loaded_at, s.delivered_at, s.received_by_name, s.delivery_note,
       (select count(*) from public.order_boxes b where b.shipment_id = s.id) as boxes,
       (select count(*) from public.order_boxes b where b.shipment_id = s.id and b.status <> 'packed') as boxes_loaded,
       s.awb, s.tracking_url, s.tracking_status, s.last_tracked_at
from public.shipments s
join public.orders o on o.id = s.order_id
left join public.contacts c on c.id = o.contact_id
left join public.profiles bb on bb.id = s.booked_by
where public.os_dispatch_viewer() or public.os_order_money_viewer(o.id);

-- Shipments the daily run should ask the carrier about.
create or replace view public.ship_track_queue as
select s.id, s.mode, s.awb, s.provider_order_id, s.tracking_status, s.last_tracked_at
from public.shipments s
where s.mode in ('shiprocket', 'porter') and s.status in ('booked', 'loaded') and (s.awb is not null or s.provider_order_id is not null)
  and s.booked_at > now() - interval '60 days';

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Google Calendar invites
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.calendar_events (
  id uuid primary key default gen_random_uuid(),
  entity_type text not null check (entity_type in ('interview', 'visit')),
  entity_id uuid not null,
  google_event_id text,
  needs_sync boolean not null default true,
  cancelled boolean not null default false,
  attempts int not null default 0,
  last_error text,
  synced_at timestamptz,
  created_at timestamptz not null default now(),
  unique (entity_type, entity_id)
);
alter table public.calendar_events enable row level security;
revoke all on public.calendar_events from anon, authenticated;

create or replace function public.os_calendar_mark()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_type text := tg_argv[0]; v_cancel boolean;
begin
  if v_type = 'visit' then
    if not (new.kind = any (coalesce((select array_agg(x) from jsonb_array_elements_text((select value from public.os_settings where key = 'calendar.visit_kinds')) x), '{}'))) then return new; end if;
    if tg_op = 'UPDATE' and new.starts_at = old.starts_at and new.ends_at = old.ends_at and new.status = old.status and new.person_id = old.person_id and new.address is not distinct from old.address then return new; end if;
    v_cancel := new.status in ('cancelled');
  else
    if tg_op = 'UPDATE' and new.at = old.at and new.interviewer_id = old.interviewer_id and new.mode = old.mode and new.result = old.result then return new; end if;
    v_cancel := new.result = 'no_show';
  end if;
  insert into public.calendar_events (entity_type, entity_id, cancelled) values (v_type, new.id, v_cancel)
  on conflict (entity_type, entity_id) do update set needs_sync = true, cancelled = excluded.cancelled, attempts = 0;
  return new;
end;
$$;
drop trigger if exists calendar_mark on public.interviews;
create trigger calendar_mark after insert or update on public.interviews for each row execute function public.os_calendar_mark('interview');
drop trigger if exists calendar_mark on public.visit_bookings;
create trigger calendar_mark after insert or update on public.visit_bookings for each row execute function public.os_calendar_mark('visit');

-- Service: the invites to create, change or cancel, with everything the event needs (no customer phone numbers).
create or replace function public.os_calendar_pending(p_limit int default 50)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x), '[]') from (
    select e.id, e.entity_type, e.google_event_id, e.cancelled,
      case e.entity_type
        when 'interview' then (select jsonb_build_object(
            'title', 'Interview: ' || c.name || coalesce(' · ' || jo.title, '') || ' (round ' || i.round || ')',
            'start', i.at, 'end', i.at + interval '45 minutes',
            'location', case i.mode when 'in_person' then 'Office' when 'phone' then 'Phone call' else 'Video call' end,
            'description', 'Candidate: ' || c.name || coalesce(E'\nRole: ' || jo.title, '') || E'\nRecord the result in Minimal Stroke OS → HR → Hiring.',
            'attendees', (select jsonb_agg(u.email) from auth.users u where u.id in (i.interviewer_id, i.created_by) and u.email is not null))
          from public.interviews i join public.candidates c on c.id = i.candidate_id left join public.job_openings jo on jo.id = c.opening_id where i.id = e.entity_id)
        else (select jsonb_build_object(
            'title', initcap(replace(v.kind, '_', ' ')) || ': ' || coalesce(ct.name, l.title, 'Customer'),
            'start', v.starts_at, 'end', v.ends_at, 'location', v.address,
            'description', coalesce('Enquiry: ' || l.title, '') || E'\nOpen the lead in Minimal Stroke OS → Sales.',
            'attendees', (select jsonb_agg(u.email) from auth.users u where u.id = v.person_id and u.email is not null))
          from public.visit_bookings v left join public.leads l on l.id = v.lead_id left join public.contacts ct on ct.id = l.contact_id where v.id = e.entity_id)
      end as event
    from public.calendar_events e
    where e.needs_sync and e.attempts < 5 and not (e.cancelled and e.google_event_id is null)
    order by e.created_at limit p_limit) x;
$$;

create or replace function public.os_calendar_done(p_id uuid, p_event_id text, p_ok boolean, p_error text default null)
returns void language sql security definer set search_path = public as $$
  update public.calendar_events set
    google_event_id = coalesce(nullif(p_event_id, ''), google_event_id),
    needs_sync = case when p_ok then false else needs_sync end,
    attempts = case when p_ok then 0 else attempts + 1 end,
    last_error = case when p_ok then null else left(p_error, 300) end,
    synced_at = case when p_ok then now() else synced_at end
  where id = p_id;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Mailboxes
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.mailboxes (
  code text primary key check (code ~ '^[a-z0-9_]+$'),
  name text not null,
  kind text not null check (kind in ('sales', 'purchase', 'accounts', 'partners')),
  address text not null,
  provider text not null check (provider in ('gmail', 'imap')),
  imap_host text, imap_port int default 993, username text,
  secret_env text not null check (secret_env ~ '^[A-Z0-9_]+$'),   -- name of the server setting holding the app password or Google sign-in token
  channel_code text references public.inbox_channels(code),        -- sales mailboxes feed this inbox channel
  enabled boolean not null default false,
  cursor text,                                                     -- last message read (Gmail history id / IMAP UID)
  last_ok_at timestamptz, last_error text,
  updated_at timestamptz not null default now()
);
create table if not exists public.mail_items (
  id uuid primary key default gen_random_uuid(),
  mailbox_code text not null references public.mailboxes(code) on delete cascade,
  message_id text not null,
  from_name text, from_email text, subject text, body text, received_at timestamptz,
  attachments jsonb not null default '[]',      -- names and sizes only
  status text not null default 'new' check (status in ('new', 'done', 'ignored')),
  link_note text,                               -- e.g. "Attached to PO/26-27/0041"
  handled_by uuid references public.profiles(id) on delete set null, handled_at timestamptz,
  created_at timestamptz not null default now(),
  unique (mailbox_code, message_id)
);
alter table public.mailboxes enable row level security;
alter table public.mail_items enable row level security;
revoke all on public.mailboxes, public.mail_items from anon, authenticated;

create or replace function public.os_mailbox_save(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.os_has_permission('studio.settings', 'edit') or public.is_super_admin(auth.uid())) then raise exception 'Only the Super Admin sets up mailboxes' using errcode = '42501'; end if;
  if coalesce(p->>'code', '') !~ '^[a-z0-9_]+$' then raise exception 'Give it a short code: small letters, numbers, _'; end if;
  if nullif(btrim(p->>'address'), '') is null or position('@' in p->>'address') = 0 then raise exception 'Enter the email address'; end if;
  if coalesce(p->>'provider', '') = 'imap' and nullif(btrim(p->>'imap_host'), '') is null then raise exception 'Enter the mail server (for GoDaddy: imap.secureserver.net)'; end if;
  if p->>'kind' = 'sales' and nullif(p->>'channel_code', '') is null then raise exception 'Pick the inbox channel sales emails go to'; end if;
  insert into public.mailboxes (code, name, kind, address, provider, imap_host, imap_port, username, secret_env, channel_code, enabled)
  values (p->>'code', coalesce(nullif(btrim(p->>'name'), ''), p->>'address'), p->>'kind', lower(btrim(p->>'address')), p->>'provider',
    nullif(btrim(p->>'imap_host'), ''), coalesce(nullif(p->>'imap_port', '')::int, 993), nullif(btrim(p->>'username'), ''),
    coalesce(nullif(upper(btrim(p->>'secret_env')), ''), 'MAILBOX_' || upper(p->>'code') || '_SECRET'), nullif(p->>'channel_code', ''),
    coalesce((p->>'enabled')::boolean, false))
  on conflict (code) do update set name = excluded.name, kind = excluded.kind, address = excluded.address, provider = excluded.provider,
    imap_host = excluded.imap_host, imap_port = excluded.imap_port, username = excluded.username, secret_env = excluded.secret_env,
    channel_code = excluded.channel_code, enabled = excluded.enabled, updated_at = now();
end;
$$;

create or replace function public.os_mailbox_cursor(p_code text, p_cursor text, p_ok boolean, p_error text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.mailboxes set cursor = coalesce(p_cursor, cursor), last_ok_at = case when p_ok then now() else last_ok_at end,
    last_error = case when p_ok then null else left(p_error, 300) end where code = p_code;
  perform public.os_integration_mark('mailbox:' || p_code, p_ok, p_error);
end;
$$;

-- Service: one email read from a mailbox. Sales mail becomes an inbox item (and a lead by the usual rules);
-- purchase, accounts and partner mail waits in that team's email list.
create or replace function public.os_mail_receive(p_code text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.mailboxes; v_id uuid;
begin
  select * into m from public.mailboxes where code = p_code;
  if m.code is null or not m.enabled then return jsonb_build_object('ok', false, 'reason', 'mailbox off'); end if;
  if lower(coalesce(p->>'from_email', '')) = m.address then return jsonb_build_object('ok', true, 'skipped', 'own'); end if;
  if m.kind = 'sales' and m.channel_code is not null then
    return public.os_inbox_receive(m.channel_code, jsonb_build_object(
      'external_id', 'mail:' || (p->>'message_id'), 'thread_key', nullif(p->>'thread_key', ''),
      'name', p->>'from_name', 'email', p->>'from_email', 'subject', p->>'subject', 'body', p->>'body', 'received_at', p->>'received_at'), true);
  end if;
  insert into public.mail_items (mailbox_code, message_id, from_name, from_email, subject, body, received_at, attachments)
  values (m.code, p->>'message_id', left(p->>'from_name', 200), lower(left(p->>'from_email', 200)), left(p->>'subject', 500),
          left(p->>'body', 20000), coalesce(nullif(p->>'received_at', '')::timestamptz, now()), coalesce(p->'attachments', '[]'))
  on conflict (mailbox_code, message_id) do nothing returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;

create or replace function public.os_mail_can(p_kind text)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or public.os_has_permission(case p_kind when 'purchase' then 'purchase' when 'accounts' then 'accounts'
    when 'partners' then 'partners' else 'sales.inbox' end, 'view'));
$$;

create or replace function public.os_mail_item_done(p_id uuid, p_status text, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare v_kind text;
begin
  select m.kind into v_kind from public.mail_items i join public.mailboxes m on m.code = i.mailbox_code where i.id = p_id;
  if v_kind is null then raise exception 'Not found'; end if;
  if not public.os_mail_can(v_kind) then raise exception 'Not your team''s mailbox' using errcode = '42501'; end if;
  if p_status not in ('done', 'ignored', 'new') then raise exception 'Unknown status'; end if;
  update public.mail_items set status = p_status, link_note = coalesce(nullif(btrim(p_note), ''), link_note),
    handled_by = case when p_status = 'new' then null else auth.uid() end, handled_at = case when p_status = 'new' then null else now() end
  where id = p_id;
end;
$$;

create or replace view public.mail_item_list as
select i.id, i.mailbox_code, m.name as mailbox_name, m.kind, i.from_name, i.from_email, i.subject, i.body, i.received_at, i.attachments,
       i.status, i.link_note, h.full_name as handled_by_name, i.handled_at
from public.mail_items i join public.mailboxes m on m.code = i.mailbox_code left join public.profiles h on h.id = i.handled_by
where public.os_mail_can(m.kind);

create or replace view public.mailbox_list as
select code, name, kind, address, provider, imap_host, imap_port, username, secret_env, channel_code, enabled, last_ok_at, last_error,
       (select count(*) from public.mail_items i where i.mailbox_code = m.code and i.status = 'new') as waiting
from public.mailboxes m
where public.os_has_permission('studio.settings', 'view') or public.is_super_admin(auth.uid());

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$
declare f text;
begin
  foreach f in array array['os_paylink_request(uuid, text, numeric)', 'os_paylink_cancel(uuid)', 'os_ship_payload(uuid)',
    'os_mailbox_save(jsonb)', 'os_mail_can(text)', 'os_mail_item_done(uuid, text, text)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
  foreach f in array array['os_integration_mark(text, boolean, text)', 'os_paylink_created(uuid, text, text, timestamptz, text)',
    'os_paylink_paid(text, text, bigint, text)', 'os_paylink_closed(text, text)', 'os_ship_provider_set(uuid, text, text, text)',
    'os_ship_tracking(text, text, jsonb, text)', 'os_calendar_pending(int)', 'os_calendar_done(uuid, text, boolean, text)',
    'os_mailbox_cursor(text, text, boolean, text)', 'os_mail_receive(text, jsonb)', 'os_calendar_mark()'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;
revoke all on public.integration_status_list, public.payment_link_list, public.mail_item_list, public.mailbox_list, public.ship_track_queue from public, anon;
grant select on public.integration_status_list, public.payment_link_list, public.mail_item_list, public.mailbox_list to authenticated;
grant select on public.ship_track_queue to service_role;
