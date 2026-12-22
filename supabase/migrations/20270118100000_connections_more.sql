-- Connections asked for in the question round (22 Dec 2026), all idle until their keys are saved on the server:
-- Shiprocket Cargo (part-truck freight) beside Shiprocket and Porter; Meta ad spend into campaign returns; Google reviews
-- in and replies out; customer emails (offers and monthly news) through the email service; Google Calendar invites on
-- each person's own calendar, connected from their My page. Additive only.

-- 1. Shiprocket Cargo ----------------------------------------------------------------------------------------------
alter table public.shipments drop constraint if exists shipments_mode_check;
alter table public.shipments add constraint shipments_mode_check
  check (mode in ('porter', 'shiprocket', 'shiprocket_cargo', 'transporter', 'own_pickup', 'customer_pickup'));
insert into public.integration_status (key) values ('shiprocket_cargo'), ('meta_ads'), ('google_reviews'), ('customer_email') on conflict do nothing;
insert into public.os_settings (key, value, description) values
  ('cargo.pickup_warehouse', '"Chakan Factory"', 'Pickup warehouse name exactly as saved in Shiprocket Cargo'),
  ('email.customer_daily_limit', '90', 'Customer emails sent per day at most (the free email plan allows 100 a day)'),
  ('nurture.template', '{"subject": "New from {brand}", "body": "Hello {name},\n\nHere is what is new at {brand} this month: new designs, finishes and offers for your home and garden.\n\nReply to this email or call us to see them in person.\n\nTeam {brand}"}',
   'The monthly email to customers who said yes to news. {name} and {brand} are filled in.')
on conflict (key) do nothing;

create or replace function public.os_shipment_book(p_order uuid, p_mode text, p_carrier text, p_ref text, p_vehicle text,
  p_driver text, p_driver_phone text, p_freight numeric, p_insured boolean)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  v_gate jsonb;
  v_id uuid;
begin
  if not public.os_dispatch_staff() then raise exception 'Only dispatch can book vehicles' using errcode = '42501'; end if;
  select * into o from public.orders where id = p_order for update;
  if o.id is null then raise exception 'Order not found'; end if;
  v_gate := public.os_dispatch_gate(o.id);
  if not (v_gate->>'ok')::boolean then
    raise exception 'Cannot leave yet: %', (select string_agg(x, ', ') from jsonb_array_elements_text(v_gate->'reasons') x);
  end if;
  if not exists (select 1 from public.order_boxes where order_id = o.id and shipment_id is null and status = 'packed') then
    raise exception 'Every box is already on a shipment';
  end if;
  if p_mode not in ('porter', 'shiprocket', 'shiprocket_cargo', 'transporter', 'own_pickup', 'customer_pickup') then raise exception 'Pick how it goes'; end if;
  if p_mode = 'transporter' and nullif(trim(p_carrier), '') is null then raise exception 'Name the transporter'; end if;
  insert into public.shipments (order_id, mode, carrier, ref, vehicle, driver_name, driver_phone, freight, insured, booked_by)
  values (o.id, p_mode, nullif(trim(p_carrier), ''), nullif(trim(p_ref), ''), nullif(upper(trim(p_vehicle)), ''),
          nullif(trim(p_driver), ''), nullif(trim(p_driver_phone), ''), p_freight, coalesce(p_insured, false), auth.uid())
  returning id into v_id;
  update public.order_boxes set shipment_id = v_id where order_id = o.id and shipment_id is null and status = 'packed';
  perform public.os_order_event(o.id, 'shipment', 'Vehicle booked: ' || replace(p_mode, '_', ' ')
    || coalesce(' · ' || nullif(trim(p_carrier), ''), '') || coalesce(' · ' || nullif(upper(trim(p_vehicle)), ''), ''));
  return v_id;
end;
$$;

create or replace view public.ship_track_queue as
select s.id, s.mode, s.awb, s.provider_order_id, s.tracking_status, s.last_tracked_at
from public.shipments s
where s.mode in ('shiprocket', 'shiprocket_cargo', 'porter') and s.status in ('booked', 'loaded') and (s.awb is not null or s.provider_order_id is not null)
  and s.booked_at > now() - interval '60 days';

-- 2. Meta ad spend --------------------------------------------------------------------------------------------------
alter table public.marketing_campaigns add column if not exists meta_campaign_id text;
create unique index if not exists marketing_campaigns_meta on public.marketing_campaigns (meta_campaign_id) where meta_campaign_id is not null;
create unique index if not exists marketing_spend_meta_day on public.marketing_spend (campaign_id, spent_on) where source = 'meta';

-- Service: daily spend per Meta campaign, rows [{campaign_id, campaign_name, date, spend}]. A Meta campaign is matched by its
-- id once linked, else by our campaign code appearing in its name (the first match links it). Unmatched names come back.
create or replace function public.os_meta_spend_import(p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare x jsonb; v_c uuid; n int := 0; v_miss text[] := '{}';
begin
  for x in select * from jsonb_array_elements(coalesce(p_rows, '[]')) loop
    select id into v_c from public.marketing_campaigns where meta_campaign_id = x->>'campaign_id';
    if v_c is null then
      select id into v_c from public.marketing_campaigns
      where meta_campaign_id is null and code is not null and length(code) >= 3 and lower(x->>'campaign_name') like '%' || lower(code) || '%'
      order by length(code) desc limit 1;
      if v_c is not null then update public.marketing_campaigns set meta_campaign_id = x->>'campaign_id' where id = v_c; end if;
    end if;
    if v_c is null then
      if not (x->>'campaign_name' = any (v_miss)) then v_miss := v_miss || (x->>'campaign_name'); end if;
      continue;
    end if;
    if coalesce((x->>'spend')::numeric, 0) <= 0 then
      delete from public.marketing_spend where campaign_id = v_c and spent_on = (x->>'date')::date and source = 'meta';
      continue;
    end if;
    insert into public.marketing_spend (campaign_id, spent_on, amount, kind, source, note)
    values (v_c, (x->>'date')::date, round((x->>'spend')::numeric, 2), 'ads', 'meta', 'From Meta: ' || left(x->>'campaign_name', 80))
    on conflict (campaign_id, spent_on) where source = 'meta' do update set amount = excluded.amount;
    n := n + 1;
  end loop;
  return jsonb_build_object('saved', n, 'not_matched', to_jsonb(v_miss));
end;
$$;

-- 3. Google reviews in and replies out ------------------------------------------------------------------------------
alter table public.showrooms add column if not exists google_location text;    -- accounts/…/locations/… in Google Business Profile
alter table public.google_reviews add column if not exists reply_posted_at timestamptz;
alter table public.google_reviews add column if not exists reply_error text;

create or replace function public.os_showroom_google_location(p_showroom uuid, p_location text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.os_is_top_exec() or public.os_marketing_staff() or public.os_network_staff()) then raise exception 'Not allowed' using errcode = '42501'; end if;
  if nullif(btrim(p_location), '') is not null and btrim(p_location) !~ '^accounts/[0-9]+/locations/[0-9]+$' then
    raise exception 'Paste it as accounts/<number>/locations/<number>';
  end if;
  update public.showrooms set google_location = nullif(btrim(p_location), '') where id = p_showroom;
end;
$$;

create or replace view public.showroom_google_list as
select s.id, s.name, s.city, s.google_location from public.showrooms s
where s.active and (public.os_is_top_exec() or public.os_marketing_viewer() or public.os_network_viewer());
revoke all on public.showroom_google_list from anon, public;
grant select on public.showroom_google_list to authenticated;

-- Service: reviews read from Google, rows [{external_id, showroom_id, reviewer, rating, body, reviewed_on, reply}].
-- New ones get a reply draft and a customer match; 3 stars or less alert Marketing (as for typed-in reviews).
create or replace function public.os_google_reviews_import(p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare x jsonb; g public.google_reviews; v_r int; v_c uuid; v_brand uuid; n_new int := 0; v_id uuid;
begin
  for x in select * from jsonb_array_elements(coalesce(p_rows, '[]')) loop
    v_r := (x->>'rating')::int;
    if v_r is null or v_r not between 1 and 5 or nullif(x->>'external_id', '') is null then continue; end if;
    select * into g from public.google_reviews where external_id = x->>'external_id';
    if g.id is null then
      select id into v_c from public.contacts where lower(name) = lower(btrim(x->>'reviewer')) and kind = 'customer' and not archived limit 1;
      select (brand_ids)[1] into v_brand from public.showrooms where id = nullif(x->>'showroom_id', '')::uuid;
      insert into public.google_reviews (showroom_id, brand_id, reviewer, rating, body, reviewed_on, contact_id, reply_draft, external_id,
        reply, replied_at, status, reply_posted_at)
      values (nullif(x->>'showroom_id', '')::uuid, v_brand, coalesce(nullif(btrim(x->>'reviewer'), ''), 'Google user'), v_r, nullif(btrim(x->>'body'), ''),
        coalesce(nullif(x->>'reviewed_on', '')::date, current_date), v_c, public.os_review_draft(v_r, x->>'reviewer'), x->>'external_id',
        nullif(btrim(x->>'reply'), ''), case when nullif(btrim(x->>'reply'), '') is not null then now() end,
        case when nullif(btrim(x->>'reply'), '') is not null then 'replied' else 'new' end,
        case when nullif(btrim(x->>'reply'), '') is not null then now() end)
      returning id into v_id;
      n_new := n_new + 1;
      if v_r <= 3 and nullif(btrim(x->>'reply'), '') is null then
        perform public.os_notify('marketing.review_low', v_r || '★ Google review from ' || coalesce(x->>'reviewer', 'a customer'),
          left(coalesce(x->>'body', ''), 140), '/marketing/reviews', null, 'review', v_id);
      end if;
    elsif g.reply is null and nullif(btrim(x->>'reply'), '') is not null then
      update public.google_reviews set reply = btrim(x->>'reply'), replied_at = now(), status = 'replied', reply_posted_at = now() where id = g.id;
    end if;
  end loop;
  return jsonb_build_object('new', n_new);
end;
$$;

-- Service: replies written here that still have to go to Google.
create or replace function public.os_google_reply_queue()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'external_id', g.external_id, 'reply', g.reply)), '[]')
  from public.google_reviews g
  where g.status = 'replied' and g.reply is not null and g.reply_posted_at is null and g.external_id like 'accounts/%';
$$;
create or replace function public.os_google_reply_done(p_id uuid, p_ok boolean, p_error text default null)
returns void language sql security definer set search_path = public as $$
  update public.google_reviews set reply_posted_at = case when p_ok then now() end, reply_error = case when p_ok then null else left(p_error, 300) end
  where id = p_id;
$$;

-- 4. Customer emails (approved broadcasts and the monthly news) ---------------------------------------------------
alter table public.broadcast_recipients add column if not exists attempts int not null default 0;
alter table public.broadcast_recipients add column if not exists last_error text;
alter table public.nurture_sends add column if not exists token_hash text;
alter table public.nurture_sends add column if not exists attempts int not null default 0;
alter table public.nurture_sends add column if not exists last_error text;
alter table public.nurture_sends add column if not exists sent_at timestamptz;

-- Service: the next customer emails, within today's limit. Each gets a fresh stop link (only its hash is kept).
create or replace function public.os_customer_mail_claim(p_limit int default 50)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_left int; r record; v_tok text; out jsonb := '[]'; t jsonb := (select value from public.os_settings where key = 'nurture.template'); v_brand text;
begin
  v_left := least(p_limit, public.os_setting_num('email.customer_daily_limit', 90)::int
    - (select count(*) from public.broadcast_recipients where status = 'sent' and sent_at >= date_trunc('day', now()))::int
    - (select count(*) from public.nurture_sends where status = 'sent' and sent_at >= date_trunc('day', now()))::int);
  if v_left <= 0 then return out; end if;
  for r in select br.id, br.address, b.subject, b.body, coalesce(bd.name, 'Minimal Stroke') as brand, c.name, c.opt_out_at, c.marketing_opt_in
           from public.broadcast_recipients br join public.broadcasts b on b.id = br.broadcast_id join public.contacts c on c.id = br.contact_id
           left join public.brands bd on bd.id = b.brand_id
           where br.status = 'queued' and b.channel = 'email' and b.status = 'queued' and br.attempts < 3
           order by br.id limit v_left loop
    if r.opt_out_at is not null or not r.marketing_opt_in then update public.broadcast_recipients set status = 'skipped' where id = r.id; continue; end if;
    v_tok := encode(gen_random_bytes(16), 'hex');
    update public.broadcast_recipients set token_hash = encode(digest(v_tok, 'sha256'), 'hex') where id = r.id;
    out := out || jsonb_build_object('kind', 'broadcast', 'id', r.id::text, 'to', r.address, 'brand', r.brand,
      'subject', coalesce(r.subject, r.brand), 'text', replace(r.body, '{name}', coalesce(split_part(r.name, ' ', 1), '')), 'stop', v_tok);
    v_left := v_left - 1;
  end loop;
  if v_left <= 0 then return out; end if;
  for r in select s.id, c.email, c.name, c.opt_out_at, c.marketing_opt_in, l.brand_id
           from public.nurture_sends s join public.leads l on l.id = s.lead_id join public.contacts c on c.id = l.contact_id
           where s.status = 'queued' and s.attempts < 3 order by s.id limit v_left loop
    if r.opt_out_at is not null or not r.marketing_opt_in or nullif(btrim(r.email), '') is null then
      update public.nurture_sends set status = 'skipped' where id = r.id; continue;
    end if;
    v_brand := coalesce((select name from public.brands where id = r.brand_id), 'Minimal Stroke');
    v_tok := encode(gen_random_bytes(16), 'hex');
    update public.nurture_sends set token_hash = encode(digest(v_tok, 'sha256'), 'hex') where id = r.id;
    out := out || jsonb_build_object('kind', 'nurture', 'id', r.id::text, 'to', btrim(r.email), 'brand', v_brand,
      'subject', replace(t->>'subject', '{brand}', v_brand),
      'text', replace(replace(t->>'body', '{brand}', v_brand), '{name}', coalesce(split_part(r.name, ' ', 1), '')), 'stop', v_tok);
  end loop;
  return out;
end;
$$;

create or replace function public.os_customer_mail_done(p_kind text, p_id bigint, p_ok boolean, p_error text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_kind = 'broadcast' then
    update public.broadcast_recipients set status = case when p_ok then 'sent' when attempts >= 2 then 'failed' else status end,
      sent_at = case when p_ok then now() end, attempts = attempts + case when p_ok then 0 else 1 end, last_error = case when p_ok then null else left(p_error, 300) end
    where id = p_id;
  else
    update public.nurture_sends set status = case when p_ok then 'sent' when attempts >= 2 then 'skipped' else status end,
      sent_at = case when p_ok then now() end, attempts = attempts + case when p_ok then 0 else 1 end, last_error = case when p_ok then null else left(p_error, 300) end
    where id = p_id;
  end if;
end;
$$;

-- The stop link now also works from the monthly news email.
create or replace function public.os_marketing_stop(p_token text)
returns boolean language plpgsql security definer set search_path = public, extensions as $$
declare v_c uuid; v_h text;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{32}$' then return false; end if;
  v_h := encode(digest(p_token, 'sha256'), 'hex');
  select contact_id into v_c from public.broadcast_recipients where token_hash = v_h;
  if v_c is null then
    select l.contact_id into v_c from public.nurture_sends s join public.leads l on l.id = s.lead_id where s.token_hash = v_h;
  end if;
  if v_c is null then return false; end if;
  update public.contacts set marketing_opt_in = false, opt_out_at = now() where id = v_c;
  return true;
end;
$$;

-- 5. Google Calendar on each person's own account -------------------------------------------------------------------
-- The sign-in is kept encrypted by the server (the key is a server setting, never in the database).
create table if not exists public.user_google_accounts (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  email text not null,
  token_enc text not null,
  connected_at timestamptz not null default now(),
  last_error text, last_error_at timestamptz
);
alter table public.user_google_accounts enable row level security;
revoke all on public.user_google_accounts from anon, authenticated;
alter table public.calendar_events add column if not exists held_by uuid;    -- whose calendar the event is on (null: the company calendar)

create or replace view public.my_google_account as
select email, connected_at, last_error from public.user_google_accounts where user_id = auth.uid();
revoke all on public.my_google_account from anon, public;
grant select on public.my_google_account to authenticated;

create or replace function public.os_google_account_drop()
returns void language sql security definer set search_path = public as $$
  delete from public.user_google_accounts where user_id = auth.uid();
$$;

-- Service: the events to sync now carry the person whose calendar should hold them, and where each one is now.
create or replace function public.os_calendar_owners(p_ids uuid[])
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_object_agg(e.id, jsonb_build_object(
    'owner', case e.entity_type when 'interview' then (select coalesce(i.interviewer_id, i.created_by) from public.interviews i where i.id = e.entity_id)
                                else (select v.person_id from public.visit_bookings v where v.id = e.entity_id) end,
    'held_by', e.held_by)), '{}')
  from public.calendar_events e where e.id = any (p_ids);
$$;
create or replace function public.os_calendar_held(p_id uuid, p_user uuid)
returns void language sql security definer set search_path = public as $$
  update public.calendar_events set held_by = p_user where id = p_id;
$$;

-- revoke from everyone but the server
do $$
declare f text;
begin
  foreach f in array array['os_meta_spend_import(jsonb)', 'os_google_reviews_import(jsonb)', 'os_google_reply_queue()',
    'os_google_reply_done(uuid, boolean, text)', 'os_customer_mail_claim(integer)', 'os_customer_mail_done(text, bigint, boolean, text)',
    'os_calendar_owners(uuid[])', 'os_calendar_held(uuid, uuid)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;
revoke all on function public.os_showroom_google_location(uuid, text) from public, anon;
grant execute on function public.os_showroom_google_location(uuid, text) to authenticated;
revoke all on function public.os_google_account_drop() from public, anon;
grant execute on function public.os_google_account_drop() to authenticated;
