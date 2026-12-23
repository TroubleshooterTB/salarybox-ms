-- STEP 09 of 10 · adds Minimal Stroke OS tables (new tables only; SalaryBox tables are not changed).
-- Paste ALL of this file into a NEW query in the LIVE SQL Editor and press Run. It is all-or-nothing: if anything fails,
-- nothing from this step stays. Then run the next step. Files: 20270109100000_phase7c_marketing.sql, 20270110100000_phase8a_hr.sql, 20270111100000_phase8b_office.sql, 20270112100000_phase8c_connections.sql, 20270113100000_odoo_history.sql

begin;

create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text);

-- ═════ 20270109100000_phase7c_marketing.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270109100000') then raise exception 'Step already run: 20270109100000_phase7c_marketing.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 7c: marketing.
-- Campaigns and events with their spend, the leads and orders they brought (returns per campaign); a content
-- calendar the GM approves; an asset library fed by uploads and by installation photos the customer agreed to;
-- customer broadcasts to people who said yes (with a link to stop them); monthly nurture of cold leads; customer
-- referral codes and rewards; Google reviews with replies. Sending email or WhatsApp waits for those services:
-- messages are queued and marked, nothing is sent from here. Additive only.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, alerts
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('referral.reward', '{"type":"credit","amount":5000,"new_customer_pct":5}', 'Customer referral: reward to the referrer once the referred order is paid in full, and the welcome discount %'),
  ('nurture.months', '6', 'Months of monthly nurture messages before a silent cold lead is closed as no response'),
  ('nurture.auto_close', 'true', 'Close a lead as lost (no response) after the nurture months with no reply')
on conflict (key) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('marketing.post_to_approve', 'marketing', 'Post to approve', 'A post in the content calendar waits for approval', false, 150),
  ('marketing.post_decided', 'marketing', 'Post approved or sent back', 'Your post was approved or needs changes', false, 151),
  ('marketing.broadcast_to_approve', 'marketing', 'Broadcast to approve', 'A message to customers waits for approval', false, 152),
  ('marketing.review_low', 'marketing', 'Low Google rating', 'A review of 3 stars or less came in', true, 153),
  ('marketing.photos_to_review', 'marketing', 'Photos to review', 'New finished-product photos wait for review', false, 154),
  ('marketing.referral_reward', 'accounts', 'Referral reward due', 'A customer earned a referral reward', false, 155)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('marketing.post_to_approve', 'role', 'gm', '{in_app,push}'),
  ('marketing.post_decided', 'owner', null, '{in_app,push}'),
  ('marketing.broadcast_to_approve', 'role', 'gm', '{in_app,push}'),
  ('marketing.review_low', 'role', 'digital_marketer', '{in_app,push}'), ('marketing.review_low', 'role', 'om', '{in_app,push}'),
  ('marketing.photos_to_review', 'role', 'digital_marketer', '{in_app}'), ('marketing.photos_to_review', 'role', 'social_media', '{in_app}'),
  ('marketing.referral_reward', 'role', 'accountant', '{in_app}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

create or replace function public.os_marketing_staff()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_has_permission('marketing', 'edit') or public.os_is_top_exec());
$$;
create or replace function public.os_marketing_viewer()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_has_permission('marketing', 'view') or public.os_is_top_exec()
    or public.os_my_role_code() in ('sales_head', 'mis_exec'));
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Campaigns and events, spend, returns
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.marketing_campaigns (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  code text unique,                              -- the tag on enquiries from this campaign (inbox channel "campaign")
  brand_id uuid references public.brands(id) on delete set null,
  channel text not null default 'meta_ads' check (channel in ('meta_ads', 'google_ads', 'instagram', 'exhibition', 'print', 'whatsapp', 'email', 'referral', 'other')),
  starts_on date not null default current_date,
  ends_on date,
  budget numeric(14,2),
  venue text, city text,                         -- events
  note text,
  active boolean not null default true,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.marketing_spend (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.marketing_campaigns(id) on delete cascade,
  spent_on date not null,
  amount numeric(14,2) not null check (amount > 0),
  kind text not null default 'ads' check (kind in ('ads', 'stall', 'travel', 'printing', 'samples', 'other')),
  note text,
  source text not null default 'manual' check (source in ('manual', 'meta')),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.leads add column if not exists campaign_id uuid references public.marketing_campaigns(id) on delete set null;
alter table public.leads add column if not exists referral_code_id uuid;
create index if not exists leads_campaign on public.leads (campaign_id) where campaign_id is not null;
alter table public.marketing_campaigns enable row level security;
alter table public.marketing_spend enable row level security;
revoke all on public.marketing_campaigns, public.marketing_spend from anon, authenticated;

-- An enquiry from the inbox that carries a campaign tag gives its lead that campaign.
create or replace function public.os_inbox_campaign_fill()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.lead_id is not null and nullif(btrim(new.campaign), '') is not null then
    update public.leads l set campaign_id = c.id from public.marketing_campaigns c
    where l.id = new.lead_id and l.campaign_id is null and lower(c.code) = lower(btrim(new.campaign));
  end if;
  return new;
end;
$$;
drop trigger if exists inbox_campaign_fill on public.inbox_items;
create trigger inbox_campaign_fill after insert or update of lead_id on public.inbox_items for each row execute function public.os_inbox_campaign_fill();

create or replace function public.os_mkt_campaign_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_marketing_staff() then raise exception 'Only Marketing or the GM manage campaigns' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Name the campaign'; end if;
  if v_id is null then
    insert into public.marketing_campaigns (name, code, brand_id, channel, starts_on, ends_on, budget, venue, city, note, created_by)
    values (btrim(p->>'name'), nullif(lower(btrim(p->>'code')), ''), nullif(p->>'brand_id', '')::uuid, coalesce(nullif(p->>'channel', ''), 'meta_ads'),
      coalesce(nullif(p->>'starts_on', '')::date, current_date), nullif(p->>'ends_on', '')::date, nullif(p->>'budget', '')::numeric,
      nullif(btrim(p->>'venue'), ''), nullif(btrim(p->>'city'), ''), nullif(btrim(p->>'note'), ''), auth.uid())
    returning id into v_id;
  else
    update public.marketing_campaigns set name = btrim(p->>'name'), code = nullif(lower(btrim(p->>'code')), ''), brand_id = nullif(p->>'brand_id', '')::uuid,
      channel = coalesce(nullif(p->>'channel', ''), channel), starts_on = coalesce(nullif(p->>'starts_on', '')::date, starts_on),
      ends_on = nullif(p->>'ends_on', '')::date, budget = nullif(p->>'budget', '')::numeric, venue = nullif(btrim(p->>'venue'), ''),
      city = nullif(btrim(p->>'city'), ''), note = nullif(btrim(p->>'note'), ''), active = coalesce((p->>'active')::boolean, active)
    where id = v_id;
  end if;
  return v_id;
exception when unique_violation then raise exception 'Another campaign already uses that tag';
end;
$$;

create or replace function public.os_mkt_spend_add(p_campaign uuid, p_on date, p_amount numeric, p_kind text default 'ads', p_note text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if not public.os_marketing_staff() then raise exception 'Only Marketing or the GM record spend' using errcode = '42501'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'Enter the amount spent'; end if;
  if p_on is null or p_on > current_date then raise exception 'Enter the date (not in the future)'; end if;
  insert into public.marketing_spend (campaign_id, spent_on, amount, kind, note, created_by)
  values (p_campaign, p_on, round(p_amount, 2), coalesce(p_kind, 'ads'), nullif(btrim(p_note), ''), auth.uid()) returning id into v_id;
  return v_id;
end;
$$;

-- Tag a lead with a campaign or event (exhibition stall capture, or a correction).
create or replace function public.os_lead_set_campaign(p_lead uuid, p_campaign uuid)
returns void language plpgsql security definer set search_path = public as $$
declare l public.leads;
begin
  select * into l from public.leads where id = p_lead;
  if l.id is null then raise exception 'Lead not found'; end if;
  if not (public.os_marketing_staff() or public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id)) then
    raise exception 'You cannot change this lead' using errcode = '42501';
  end if;
  update public.leads set campaign_id = p_campaign where id = p_lead;
end;
$$;

-- Returns per campaign: spend, leads, won, orders booked and their value, cost per lead and per order.
create or replace view public.marketing_campaign_list as
select c.id, c.name, c.code, c.brand_id, b.name as brand_name, c.channel, c.starts_on, c.ends_on, c.budget, c.venue, c.city, c.note, c.active,
       coalesce(s.spend, 0) as spend, coalesce(l.leads, 0) as leads, coalesce(l.won, 0) as won,
       coalesce(o.orders, 0) as orders, coalesce(o.value, 0) as order_value,
       case when coalesce(l.leads, 0) > 0 then round(coalesce(s.spend, 0) / l.leads, 0) end as cost_per_lead,
       case when coalesce(o.orders, 0) > 0 then round(coalesce(s.spend, 0) / o.orders, 0) end as cost_per_order,
       case when coalesce(s.spend, 0) > 0 then round(coalesce(o.value, 0) / s.spend, 1) end as return_x
from public.marketing_campaigns c left join public.brands b on b.id = c.brand_id
left join (select campaign_id, sum(amount) as spend from public.marketing_spend group by 1) s on s.campaign_id = c.id
left join (select campaign_id, count(*) as leads, count(*) filter (where stage_code = 'won') as won from public.leads
           where campaign_id is not null and deleted_at is null group by 1) l on l.campaign_id = c.id
left join (select ld.campaign_id, count(*) as orders, sum(od.amount_total) as value from public.orders od join public.leads ld on ld.id = od.lead_id
           where ld.campaign_id is not null and od.status <> 'cancelled' group by 1) o on o.campaign_id = c.id
where public.os_marketing_viewer();

create or replace view public.marketing_spend_list as
select s.*, c.name as campaign_name, p.full_name as created_by_name
from public.marketing_spend s join public.marketing_campaigns c on c.id = s.campaign_id left join public.profiles p on p.id = s.created_by
where public.os_marketing_viewer();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Content calendar and asset library
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.marketing_assets (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid references public.brands(id) on delete set null,
  kind text not null default 'photo' check (kind in ('photo', 'video', 'catalogue', 'brochure', 'logo', 'other')),
  title text,
  bucket text not null default 'os-catalogue',
  path text not null,
  tags text[] not null default '{}',
  product_id uuid references public.products(id) on delete set null,
  order_id uuid references public.orders(id) on delete set null,
  source text not null default 'upload' check (source in ('upload', 'installation', 'qc')),
  source_attachment_id uuid unique references public.attachments(id) on delete set null,
  status text not null default 'approved' check (status in ('review', 'approved', 'rejected')),
  for_partners boolean not null default false,
  created_by uuid references public.profiles(id) on delete set null,
  reviewed_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.content_posts (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid references public.brands(id) on delete set null,
  channel text not null default 'instagram' check (channel in ('instagram', 'facebook', 'youtube', 'website', 'whatsapp', 'pinterest', 'linkedin')),
  planned_for date not null,
  title text not null,
  caption text,
  asset_ids uuid[] not null default '{}',
  status text not null default 'draft' check (status in ('draft', 'to_approve', 'approved', 'changes', 'published', 'dropped')),
  decision_note text,
  published_at timestamptz, published_url text,
  owner_id uuid references public.profiles(id) on delete set null,
  approved_by uuid references public.profiles(id) on delete set null, approved_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.marketing_assets enable row level security;
alter table public.content_posts enable row level security;
revoke all on public.marketing_assets, public.content_posts from anon, authenticated;

create or replace function public.os_asset_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_marketing_staff() then raise exception 'Only Marketing manage the library' using errcode = '42501'; end if;
  if v_id is null then
    if nullif(p->>'path', '') is null then raise exception 'Upload the file first'; end if;
    insert into public.marketing_assets (brand_id, kind, title, path, tags, product_id, for_partners, created_by, reviewed_by)
    values (nullif(p->>'brand_id', '')::uuid, coalesce(nullif(p->>'kind', ''), 'photo'), nullif(btrim(p->>'title'), ''), p->>'path',
      coalesce((select array_agg(lower(btrim(x))) from jsonb_array_elements_text(p->'tags') x where btrim(x) <> ''), '{}'),
      nullif(p->>'product_id', '')::uuid, coalesce((p->>'for_partners')::boolean, false), auth.uid(), auth.uid())
    returning id into v_id;
  else
    update public.marketing_assets set brand_id = nullif(p->>'brand_id', '')::uuid, title = nullif(btrim(p->>'title'), ''),
      kind = coalesce(nullif(p->>'kind', ''), kind), product_id = nullif(p->>'product_id', '')::uuid,
      tags = coalesce((select array_agg(lower(btrim(x))) from jsonb_array_elements_text(p->'tags') x where btrim(x) <> ''), tags),
      for_partners = coalesce((p->>'for_partners')::boolean, for_partners),
      status = coalesce(nullif(p->>'status', ''), status), reviewed_by = case when p ? 'status' then auth.uid() else reviewed_by end
    where id = v_id;
  end if;
  return v_id;
end;
$$;

-- Installation "after" photos of orders whose customer agreed to photos join the review queue (sweep).
create or replace function public.os_asset_collect()
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  insert into public.marketing_assets (brand_id, kind, title, bucket, path, order_id, source, source_attachment_id, status, tags)
  select o.brand_id, 'photo', coalesce(c.city, '') || ' · ' || coalesce(o.number, ''), a.bucket, a.path, o.id, 'installation', a.id, 'review',
         array_remove(array[lower(c.city)], null)
  from public.installations i join public.orders o on o.id = i.order_id left join public.contacts c on c.id = o.contact_id
  join public.attachments a on a.entity_type = 'installation' and a.entity_id = i.id and a.status = 'ready' and a.label = 'After photo'
  where i.photo_consent is true
    and not exists (select 1 from public.marketing_assets m where m.source_attachment_id = a.id);
  get diagnostics n = row_count;
  if n > 0 then
    perform public.os_notify('marketing.photos_to_review', n || ' new finished-product photo' || case when n = 1 then '' else 's' end || ' to review',
      'From installations where the customer agreed to photos.', '/marketing/library', null, 'asset', null);
  end if;
  return n;
end;
$$;
revoke all on function public.os_asset_collect() from public, anon, authenticated;

create or replace function public.os_post_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_old public.content_posts;
begin
  if not public.os_marketing_staff() then raise exception 'Only Marketing plan posts' using errcode = '42501'; end if;
  if nullif(btrim(p->>'title'), '') is null then raise exception 'Give the post a title'; end if;
  if v_id is null then
    insert into public.content_posts (brand_id, channel, planned_for, title, caption, asset_ids, owner_id)
    values (nullif(p->>'brand_id', '')::uuid, coalesce(nullif(p->>'channel', ''), 'instagram'), (p->>'planned_for')::date, btrim(p->>'title'),
      nullif(btrim(p->>'caption'), ''), coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(p->'asset_ids') x), '{}'), auth.uid())
    returning id into v_id;
  else
    select * into v_old from public.content_posts where id = v_id for update;
    if v_old.status in ('published', 'dropped') then raise exception 'This post is closed'; end if;
    update public.content_posts set brand_id = nullif(p->>'brand_id', '')::uuid, channel = coalesce(nullif(p->>'channel', ''), channel),
      planned_for = coalesce((p->>'planned_for')::date, planned_for), title = btrim(p->>'title'), caption = nullif(btrim(p->>'caption'), ''),
      asset_ids = coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(p->'asset_ids') x), asset_ids),
      status = case when v_old.status = 'approved' then 'draft' else status end      -- an edit after approval needs approval again
    where id = v_id;
  end if;
  return v_id;
end;
$$;

-- Move a post: submit (to_approve), approve / changes (GM or MD), published (with link), dropped.
create or replace function public.os_post_move(p_id uuid, p_status text, p_note text default null, p_url text default null)
returns void language plpgsql security definer set search_path = public as $$
declare c public.content_posts;
begin
  select * into c from public.content_posts where id = p_id for update;
  if c.id is null then raise exception 'Post not found'; end if;
  if p_status in ('approved', 'changes') then
    if not public.os_is_top_exec() then raise exception 'Only the GM or MD approve posts' using errcode = '42501'; end if;
    if c.status <> 'to_approve' then raise exception 'This post is not waiting for approval'; end if;
    if p_status = 'changes' and nullif(btrim(p_note), '') is null then raise exception 'Say what to change'; end if;
    update public.content_posts set status = p_status, decision_note = nullif(btrim(p_note), ''), approved_by = auth.uid(), approved_at = now() where id = p_id;
    perform public.os_notify('marketing.post_decided', case when p_status = 'approved' then 'Post approved: ' else 'Changes asked: ' end || c.title,
      nullif(btrim(p_note), ''), '/marketing/calendar', c.owner_id, 'post', c.id);
    return;
  end if;
  if not public.os_marketing_staff() then raise exception 'Only Marketing move posts' using errcode = '42501'; end if;
  if p_status = 'to_approve' then
    if c.status not in ('draft', 'changes') then raise exception 'Only a draft can be sent for approval'; end if;
    update public.content_posts set status = 'to_approve' where id = p_id;
    perform public.os_notify('marketing.post_to_approve', 'Post to approve: ' || c.title, to_char(c.planned_for, 'DD Mon') || ' · ' || c.channel,
      '/marketing/calendar', null, 'post', c.id);
  elsif p_status = 'published' then
    if c.status <> 'approved' then raise exception 'Only an approved post can be marked published'; end if;
    update public.content_posts set status = 'published', published_at = now(), published_url = nullif(btrim(p_url), '') where id = p_id;
  elsif p_status = 'dropped' then
    update public.content_posts set status = 'dropped', decision_note = coalesce(nullif(btrim(p_note), ''), decision_note) where id = p_id;
  else
    raise exception 'Unknown step';
  end if;
end;
$$;

create or replace view public.marketing_asset_list as
select a.*, b.name as brand_name, pr.name as product_name, o.number as order_number
from public.marketing_assets a left join public.brands b on b.id = a.brand_id left join public.products pr on pr.id = a.product_id
left join public.orders o on o.id = a.order_id
where (public.os_marketing_viewer() and (a.status = 'approved' or public.os_marketing_staff()))
   or (a.status = 'approved' and auth.uid() is not null and coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') = 'staff')
   or (a.status = 'approved' and a.for_partners and public.os_my_partner() is not null
       and (a.brand_id is null or a.brand_id in (select brand_id from public.partner_brands where partner_id = public.os_my_partner() and active)));

create or replace view public.content_post_list as
select c.*, b.name as brand_name, p.full_name as owner_name, ap.full_name as approved_by_name
from public.content_posts c left join public.brands b on b.id = c.brand_id left join public.profiles p on p.id = c.owner_id
left join public.profiles ap on ap.id = c.approved_by
where public.os_marketing_viewer();

-- Library pictures are opened by anyone who can see them in the list (staff and, for partner pictures, partners).
drop policy if exists "OS catalogue: marketing library open" on storage.objects;
create policy "OS catalogue: marketing library open" on storage.objects for select to authenticated
using (bucket_id = 'os-catalogue' and name like 'library/%' and exists (select 1 from public.marketing_asset_list a where a.path = storage.objects.name));
-- Installation photos sit in os-files; once in the library they open for whoever sees them in the list.
drop policy if exists "OS files: marketing library open" on storage.objects;
create policy "OS files: marketing library open" on storage.objects for select to authenticated
using (bucket_id = 'os-files' and exists (select 1 from public.marketing_asset_list a where a.bucket = 'os-files' and a.path = storage.objects.name));
drop policy if exists "OS catalogue: marketing upload" on storage.objects;
create policy "OS catalogue: marketing upload" on storage.objects for insert to authenticated
with check (bucket_id = 'os-catalogue' and name like 'library/%' and public.os_marketing_staff());

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Broadcasts to customers who said yes; stop link
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.contacts add column if not exists marketing_opt_in boolean not null default false;
alter table public.contacts add column if not exists opt_in_at timestamptz;
alter table public.contacts add column if not exists opt_out_at timestamptz;

create table if not exists public.broadcasts (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  brand_id uuid references public.brands(id) on delete set null,
  channel text not null default 'email' check (channel in ('email', 'whatsapp')),
  audience jsonb not null default '{}',          -- {bought: true|false|null, city, brand_id, segment}
  subject text,
  body text not null,
  status text not null default 'draft' check (status in ('draft', 'to_approve', 'approved', 'queued', 'cancelled')),
  recipients int not null default 0,
  created_by uuid references public.profiles(id) on delete set null,
  approved_by uuid references public.profiles(id) on delete set null, approved_at timestamptz,
  queued_at timestamptz,
  created_at timestamptz not null default now()
);
create table if not exists public.broadcast_recipients (
  id bigserial primary key,
  broadcast_id uuid not null references public.broadcasts(id) on delete cascade,
  contact_id uuid not null references public.contacts(id) on delete cascade,
  address text not null,
  token_hash text not null unique,
  status text not null default 'queued' check (status in ('queued', 'sent', 'failed', 'skipped')),
  sent_at timestamptz,
  unique (broadcast_id, contact_id)
);
alter table public.broadcasts enable row level security;
alter table public.broadcast_recipients enable row level security;
revoke all on public.broadcasts, public.broadcast_recipients from anon, authenticated;

-- Customers who said yes and match the audience, with an address for the channel.
create or replace function public.os_broadcast_audience(p_channel text, p_audience jsonb)
returns table (contact_id uuid, address text) language sql stable security definer set search_path = public as $$
  select c.id, case when p_channel = 'email' then lower(btrim(c.email)) else regexp_replace(c.phone, '\D', '', 'g') end
  from public.contacts c
  where c.marketing_opt_in and c.opt_out_at is null and not c.archived and c.scope = 'main'
    and (case when p_channel = 'email' then nullif(btrim(c.email), '') else nullif(btrim(c.phone), '') end) is not null
    and (nullif(p_audience->>'city', '') is null or lower(c.city) = lower(p_audience->>'city'))
    and (nullif(p_audience->>'bought', '') is null
         or (p_audience->>'bought')::boolean = exists (select 1 from public.orders o where o.contact_id = c.id and o.status <> 'cancelled'
              and (nullif(p_audience->>'brand_id', '') is null or o.brand_id = (p_audience->>'brand_id')::uuid)))
    and (nullif(p_audience->>'segment', '') is null or exists (select 1 from public.leads l where l.contact_id = c.id and l.segment_code = p_audience->>'segment'));
$$;
revoke all on function public.os_broadcast_audience(text, jsonb) from public, anon, authenticated;

create or replace function public.os_broadcast_save(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_n int; v_ch text := coalesce(nullif(p->>'channel', ''), 'email');
begin
  if not public.os_marketing_staff() then raise exception 'Only Marketing write broadcasts' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null or nullif(btrim(p->>'body'), '') is null then raise exception 'Give the broadcast a name and a message'; end if;
  if v_ch = 'email' and nullif(btrim(p->>'subject'), '') is null then raise exception 'An email needs a subject'; end if;
  select count(*) into v_n from public.os_broadcast_audience(v_ch, coalesce(p->'audience', '{}'));
  if v_id is null then
    insert into public.broadcasts (name, brand_id, channel, audience, subject, body, recipients, created_by)
    values (btrim(p->>'name'), nullif(p->>'brand_id', '')::uuid, v_ch, coalesce(p->'audience', '{}'), nullif(btrim(p->>'subject'), ''), btrim(p->>'body'), v_n, auth.uid())
    returning id into v_id;
  else
    update public.broadcasts set name = btrim(p->>'name'), brand_id = nullif(p->>'brand_id', '')::uuid, channel = v_ch, audience = coalesce(p->'audience', '{}'),
      subject = nullif(btrim(p->>'subject'), ''), body = btrim(p->>'body'), recipients = v_n, status = 'draft'
    where id = v_id and status in ('draft', 'to_approve', 'approved');
    if not found then raise exception 'This broadcast is already queued'; end if;
  end if;
  return jsonb_build_object('id', v_id, 'recipients', v_n);
end;
$$;

-- submit → to_approve (Marketing); approve (GM/MD); queue (GM/MD or Marketing once approved): recipients are listed with
-- a stop link each and wait for the sending service.
create or replace function public.os_broadcast_move(p_id uuid, p_step text)
returns int language plpgsql security definer set search_path = public, extensions as $$
declare b public.broadcasts; n int := 0; r record; v_tok text;
begin
  select * into b from public.broadcasts where id = p_id for update;
  if b.id is null then raise exception 'Broadcast not found'; end if;
  if p_step = 'submit' then
    if not public.os_marketing_staff() then raise exception 'Only Marketing send broadcasts for approval' using errcode = '42501'; end if;
    if b.status <> 'draft' then raise exception 'Only a draft can be sent for approval'; end if;
    update public.broadcasts set status = 'to_approve' where id = p_id;
    perform public.os_notify('marketing.broadcast_to_approve', 'Message to customers to approve: ' || b.name, b.recipients || ' people · ' || b.channel,
      '/marketing/broadcasts', null, 'broadcast', b.id);
  elsif p_step = 'approve' then
    if not public.os_is_top_exec() then raise exception 'Only the GM or MD approve broadcasts' using errcode = '42501'; end if;
    if b.status <> 'to_approve' then raise exception 'This broadcast is not waiting for approval'; end if;
    update public.broadcasts set status = 'approved', approved_by = auth.uid(), approved_at = now() where id = p_id;
  elsif p_step = 'queue' then
    if not (public.os_is_top_exec() or public.os_marketing_staff()) then raise exception 'Not allowed' using errcode = '42501'; end if;
    if b.status <> 'approved' then raise exception 'Approve it first'; end if;
    for r in select * from public.os_broadcast_audience(b.channel, b.audience) loop
      v_tok := encode(gen_random_bytes(16), 'hex');
      insert into public.broadcast_recipients (broadcast_id, contact_id, address, token_hash)
      values (b.id, r.contact_id, r.address, encode(digest(v_tok, 'sha256'), 'hex')) on conflict do nothing;
      n := n + 1;
    end loop;
    update public.broadcasts set status = 'queued', queued_at = now(), recipients = n where id = p_id;
  elsif p_step = 'cancel' then
    if not public.os_marketing_staff() then raise exception 'Not allowed' using errcode = '42501'; end if;
    update public.broadcasts set status = 'cancelled' where id = p_id and status <> 'queued';
  else raise exception 'Unknown step';
  end if;
  return n;
end;
$$;

-- The customer's stop link (service only): no more marketing messages.
create or replace function public.os_marketing_stop(p_token text)
returns boolean language plpgsql security definer set search_path = public, extensions as $$
declare v_c uuid;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{32}$' then return false; end if;
  select contact_id into v_c from public.broadcast_recipients where token_hash = encode(digest(p_token, 'sha256'), 'hex');
  if v_c is null then return false; end if;
  update public.contacts set marketing_opt_in = false, opt_out_at = now() where id = v_c;
  return true;
end;
$$;
revoke all on function public.os_marketing_stop(text) from public, anon, authenticated;

-- Staff record that a customer said yes (or no) to offers and news.
create or replace function public.os_contact_opt_in(p_contact uuid, p_yes boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') <> 'staff' then raise exception 'Staff only' using errcode = '42501'; end if;
  update public.contacts set marketing_opt_in = p_yes, opt_in_at = case when p_yes then now() else opt_in_at end,
    opt_out_at = case when p_yes then null else now() end where id = p_contact;
end;
$$;

create or replace view public.broadcast_list as
select b.*, br.name as brand_name, p.full_name as created_by_name, ap.full_name as approved_by_name,
       (select count(*) from public.broadcast_recipients r where r.broadcast_id = b.id and r.status = 'sent') as sent
from public.broadcasts b left join public.brands br on br.id = b.brand_id left join public.profiles p on p.id = b.created_by
left join public.profiles ap on ap.id = b.approved_by
where public.os_marketing_viewer();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Nurture of cold leads
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.nurture_sends (
  id bigserial primary key,
  lead_id uuid not null references public.leads(id) on delete cascade,
  month date not null,
  status text not null default 'queued' check (status in ('queued', 'sent', 'skipped')),
  created_at timestamptz not null default now(),
  unique (lead_id, month)
);
alter table public.nurture_sends enable row level security;
revoke all on public.nurture_sends from anon, authenticated;

-- Monthly (sweep, on the 1st): cold open leads whose customer said yes get a nurture message queued; a lead nurtured
-- for the set months with no activity since the first message is closed as lost (no response) and the owner told.
create or replace function public.os_nurture_run()
returns jsonb language plpgsql security definer set search_path = public as $$
declare m date := date_trunc('month', public.os_today())::date; n_q int; n_c int := 0; v_months int := public.os_setting_num('nurture.months', 6)::int; r record;
begin
  insert into public.nurture_sends (lead_id, month)
  select l.id, m from public.leads l join public.contacts c on c.id = l.contact_id
  where l.deleted_at is null and not l.archived and l.temperature = 'cold' and public.os_lead_is_open(l.stage_code)
    and c.marketing_opt_in and c.opt_out_at is null and nullif(btrim(c.email), '') is not null
  on conflict do nothing;
  get diagnostics n_q = row_count;
  if coalesce((select value from public.os_settings where key = 'nurture.auto_close'), 'true'::jsonb) <> 'false'::jsonb then
    for r in select l.id, l.owner_id, l.title from public.leads l
             where public.os_lead_is_open(l.stage_code) and l.deleted_at is null and l.temperature = 'cold'
               and (select count(*) from public.nurture_sends s where s.lead_id = l.id) >= v_months
               and coalesce(l.last_activity_at, l.created_at) < (select min(created_at) from public.nurture_sends s where s.lead_id = l.id) loop
      update public.leads set stage_code = 'lost', lost_reason_code = 'no_response', lost_note = 'No reply after ' || v_months || ' months of messages', closed_at = now() where id = r.id;
      insert into public.lead_activities (lead_id, kind, body, created_by) values (r.id, 'stage', 'Closed as lost: no reply after ' || v_months || ' months of messages', null);
      n_c := n_c + 1;
    end loop;
  end if;
  return jsonb_build_object('queued', n_q, 'closed', n_c);
end;
$$;
revoke all on function public.os_nurture_run() from public, anon, authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Referrals
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.referral_codes (
  id uuid primary key default gen_random_uuid(),
  contact_id uuid not null unique references public.contacts(id) on delete cascade,
  code text not null unique,
  order_id uuid references public.orders(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.referral_rewards (
  id uuid primary key default gen_random_uuid(),
  code_id uuid not null references public.referral_codes(id) on delete cascade,
  referred_order_id uuid not null unique references public.orders(id) on delete cascade,
  amount numeric(14,2) not null,
  status text not null default 'due' check (status in ('due', 'given', 'cancelled')),
  given_note text, given_by uuid references public.profiles(id) on delete set null, given_at timestamptz,
  created_at timestamptz not null default now()
);
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'leads_referral_code_fk') then
    alter table public.leads add constraint leads_referral_code_fk foreign key (referral_code_id) references public.referral_codes(id) on delete set null;
  end if;
end $$;
alter table public.referral_codes enable row level security;
alter table public.referral_rewards enable row level security;
revoke all on public.referral_codes, public.referral_rewards from anon, authenticated;

-- A customer's code: first name + 4 characters, made once.
create or replace function public.os_referral_code(p_contact uuid, p_order uuid default null)
returns text language plpgsql security definer set search_path = public as $$
declare v text; c public.contacts; i int := 0;
begin
  select code into v from public.referral_codes where contact_id = p_contact;
  if v is not null then return v; end if;
  select * into c from public.contacts where id = p_contact;
  if c.id is null then raise exception 'Customer not found'; end if;
  loop
    v := upper(left(regexp_replace(coalesce(split_part(c.name, ' ', 1), 'MS'), '[^A-Za-z]', '', 'g'), 6)) || upper(substr(md5(random()::text), 1, 4));
    exit when not exists (select 1 from public.referral_codes where code = v);
    i := i + 1; if i > 10 then raise exception 'Could not make a code'; end if;
  end loop;
  insert into public.referral_codes (contact_id, code, order_id) values (p_contact, v, p_order);
  return v;
end;
$$;
revoke all on function public.os_referral_code(uuid, uuid) from public, anon;
grant execute on function public.os_referral_code(uuid, uuid) to authenticated;

-- Attach a code to a lead (the new customer was referred).
create or replace function public.os_lead_referral(p_lead uuid, p_code text)
returns text language plpgsql security definer set search_path = public as $$
declare l public.leads; r public.referral_codes;
begin
  select * into l from public.leads where id = p_lead;
  if l.id is null then raise exception 'Lead not found'; end if;
  if not public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id) then raise exception 'You cannot change this lead' using errcode = '42501'; end if;
  select * into r from public.referral_codes where code = upper(btrim(p_code));
  if r.id is null then raise exception 'No customer has that code'; end if;
  if r.contact_id = l.contact_id then raise exception 'A customer cannot refer themselves'; end if;
  update public.leads set referral_code_id = r.id, source_code = 'referral' where id = p_lead;
  insert into public.lead_activities (lead_id, kind, body, created_by)
  values (p_lead, 'note', 'Referred by ' || (select name from public.contacts where id = r.contact_id) || ' (code ' || r.code || ')', auth.uid());
  return (select name from public.contacts where id = r.contact_id);
end;
$$;

-- Daily: codes for customers whose orders were delivered; rewards due once a referred order is paid in full.
create or replace function public.os_referral_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare n_codes int := 0; n_rew int := 0; r record; v_amt numeric := coalesce((select (value->>'amount')::numeric from public.os_settings where key = 'referral.reward'), 0);
begin
  for r in select distinct on (o.contact_id) o.contact_id, o.id from public.orders o
           where o.status in ('delivered', 'closed') and o.contact_id is not null and not o.imported
             and not exists (select 1 from public.referral_codes x where x.contact_id = o.contact_id) loop
    perform public.os_referral_code(r.contact_id, r.id); n_codes := n_codes + 1;
  end loop;
  for r in select o.id as order_id, l.referral_code_id, o.number from public.orders o join public.leads l on l.id = o.lead_id
           where l.referral_code_id is not null and o.status <> 'cancelled' and o.amount_total > 0
             and o.paid_verified >= o.amount_total - 1
             and not exists (select 1 from public.referral_rewards w where w.referred_order_id = o.id) loop
    insert into public.referral_rewards (code_id, referred_order_id, amount) values (r.referral_code_id, r.order_id, v_amt);
    perform public.os_notify('marketing.referral_reward', 'Referral reward due · ' || coalesce(r.number, 'order'), '₹' || to_char(v_amt, 'FM99,99,990') || ' to the customer who referred it',
      '/marketing/referrals', null, 'order', r.order_id);
    n_rew := n_rew + 1;
  end loop;
  return jsonb_build_object('codes', n_codes, 'rewards', n_rew);
end;
$$;
revoke all on function public.os_referral_sweep() from public, anon, authenticated;

create or replace function public.os_referral_give(p_reward uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.os_has_permission('accounts', 'approve') or public.os_is_top_exec()) then raise exception 'Only Accounts mark rewards given' using errcode = '42501'; end if;
  if nullif(btrim(p_note), '') is null then raise exception 'Note how it was given (credit note number, voucher…)'; end if;
  update public.referral_rewards set status = 'given', given_note = btrim(p_note), given_by = auth.uid(), given_at = now() where id = p_reward and status = 'due';
end;
$$;

create or replace view public.referral_list as
select rc.id, rc.code, rc.contact_id, c.name as customer, c.city, rc.created_at, o.number as from_order,
       (select count(*) from public.leads l where l.referral_code_id = rc.id) as referred_leads,
       (select count(*) from public.leads l join public.orders od on od.lead_id = l.id where l.referral_code_id = rc.id and od.status <> 'cancelled') as referred_orders,
       (select coalesce(sum(amount), 0) from public.referral_rewards w where w.code_id = rc.id and w.status = 'due') as reward_due,
       (select coalesce(sum(amount), 0) from public.referral_rewards w where w.code_id = rc.id and w.status = 'given') as reward_given
from public.referral_codes rc join public.contacts c on c.id = rc.contact_id left join public.orders o on o.id = rc.order_id
where public.os_marketing_viewer() or public.os_has_permission('accounts', 'view');

create or replace view public.referral_reward_list as
select w.*, rc.code, c.name as referrer, o.number as referred_order, oc.name as referred_customer
from public.referral_rewards w join public.referral_codes rc on rc.id = w.code_id join public.contacts c on c.id = rc.contact_id
join public.orders o on o.id = w.referred_order_id left join public.contacts oc on oc.id = o.contact_id
where public.os_marketing_viewer() or public.os_has_permission('accounts', 'view');

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Google reviews
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.google_reviews (
  id uuid primary key default gen_random_uuid(),
  showroom_id uuid references public.showrooms(id) on delete set null,
  brand_id uuid references public.brands(id) on delete set null,
  reviewer text not null,
  rating int not null check (rating between 1 and 5),
  body text,
  reviewed_on date not null default current_date,
  contact_id uuid references public.contacts(id) on delete set null,
  reply_draft text,
  reply text, replied_at timestamptz, replied_by uuid references public.profiles(id) on delete set null,
  status text not null default 'new' check (status in ('new', 'replied', 'ignored')),
  external_id text unique,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.google_reviews enable row level security;
revoke all on public.google_reviews from anon, authenticated;

-- A short reply draft in plain words, by rating (until an AI writer is connected).
create or replace function public.os_review_draft(p_rating int, p_name text)
returns text language sql immutable as $$
  select case
    when p_rating >= 4 then 'Thank you so much, ' || coalesce(split_part(p_name, ' ', 1), '') || '! We are glad you love your new furniture. Enjoy it, and do share a photo of your space with us.'
    when p_rating = 3 then 'Thank you for your feedback, ' || coalesce(split_part(p_name, ' ', 1), '') || '. We would like to do better: our team will call you to understand what we can improve.'
    else 'We are sorry to hear this, ' || coalesce(split_part(p_name, ' ', 1), '') || '. This is not the experience we want for you. Our team will call you today to put it right.' end;
$$;

create or replace function public.os_review_add(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_r int := (p->>'rating')::int; v_c uuid;
begin
  if not public.os_marketing_staff() then raise exception 'Only Marketing record reviews' using errcode = '42501'; end if;
  if nullif(btrim(p->>'reviewer'), '') is null or v_r is null then raise exception 'Enter the name and the stars'; end if;
  select id into v_c from public.contacts where lower(name) = lower(btrim(p->>'reviewer')) and kind = 'customer' and not archived limit 1;
  insert into public.google_reviews (showroom_id, brand_id, reviewer, rating, body, reviewed_on, contact_id, reply_draft, created_by)
  values (nullif(p->>'showroom_id', '')::uuid, nullif(p->>'brand_id', '')::uuid, btrim(p->>'reviewer'), v_r, nullif(btrim(p->>'body'), ''),
    coalesce(nullif(p->>'reviewed_on', '')::date, current_date), v_c, public.os_review_draft(v_r, btrim(p->>'reviewer')), auth.uid())
  returning id into v_id;
  if v_r <= 3 then
    perform public.os_notify('marketing.review_low', v_r || '★ review from ' || btrim(p->>'reviewer'), left(coalesce(p->>'body', ''), 140),
      '/marketing/reviews', null, 'review', v_id);
  end if;
  return v_id;
end;
$$;

create or replace function public.os_review_reply(p_id uuid, p_reply text, p_ignore boolean default false)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_marketing_staff() then raise exception 'Only Marketing reply to reviews' using errcode = '42501'; end if;
  if p_ignore then update public.google_reviews set status = 'ignored' where id = p_id; return; end if;
  if nullif(btrim(p_reply), '') is null then raise exception 'Write the reply'; end if;
  update public.google_reviews set reply = btrim(p_reply), replied_at = now(), replied_by = auth.uid(), status = 'replied' where id = p_id;
end;
$$;

create or replace view public.google_review_list as
select g.*, s.name as showroom_name, b.name as brand_name, c.name as customer_name
from public.google_reviews g left join public.showrooms s on s.id = g.showroom_id left join public.brands b on b.id = g.brand_id
left join public.contacts c on c.id = g.contact_id
where public.os_marketing_viewer();

-- What the lead page shows under Marketing: its campaign, who referred it, and whether the customer said yes to offers.
create or replace function public.os_lead_marketing(p_lead uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare l public.leads; c public.contacts;
begin
  if not exists (select 1 from public.sales_lead_list where id = p_lead) then raise exception 'Lead not found'; end if;
  select * into l from public.leads where id = p_lead;
  select * into c from public.contacts where id = l.contact_id;
  return jsonb_build_object(
    'campaign_id', l.campaign_id, 'campaign_name', (select name from public.marketing_campaigns where id = l.campaign_id),
    'referral_code', (select code from public.referral_codes where id = l.referral_code_id),
    'referrer', (select ct.name from public.referral_codes r join public.contacts ct on ct.id = r.contact_id where r.id = l.referral_code_id),
    'contact_id', c.id, 'opt_in', coalesce(c.marketing_opt_in, false), 'has_email', nullif(btrim(c.email), '') is not null,
    'campaigns', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name) order by m.starts_on desc) from public.marketing_campaigns m
                           where m.active and (m.brand_id is null or m.brand_id = l.brand_id)), '[]'::jsonb));
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Sweep, grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_marketing_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_photos int; v_ref jsonb; v_nur jsonb := '{}';
begin
  v_photos := public.os_asset_collect();
  v_ref := public.os_referral_sweep();
  if extract(day from public.os_today()) = 1 then v_nur := public.os_nurture_run(); end if;
  return jsonb_build_object('photos', v_photos, 'referrals', v_ref, 'nurture', v_nur);
end;
$$;

do $$
declare f text;
begin
  foreach f in array array['os_marketing_staff()', 'os_marketing_viewer()', 'os_mkt_campaign_save(jsonb)', 'os_mkt_spend_add(uuid, date, numeric, text, text)',
    'os_lead_set_campaign(uuid, uuid)', 'os_asset_save(jsonb)', 'os_post_save(jsonb)', 'os_post_move(uuid, text, text, text)',
    'os_broadcast_save(jsonb)', 'os_broadcast_move(uuid, text)', 'os_contact_opt_in(uuid, boolean)', 'os_lead_referral(uuid, text)',
    'os_referral_give(uuid, text)', 'os_lead_marketing(uuid)', 'os_review_add(jsonb)', 'os_review_reply(uuid, text, boolean)', 'os_review_draft(integer, text)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
  foreach f in array array['os_marketing_stop(text)', 'os_marketing_sweep()', 'os_asset_collect()', 'os_referral_sweep()', 'os_nurture_run()'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;
revoke all on public.marketing_campaign_list, public.marketing_spend_list, public.marketing_asset_list, public.content_post_list,
  public.broadcast_list, public.referral_list, public.referral_reward_list, public.google_review_list from public, anon;
grant select on public.marketing_campaign_list, public.marketing_spend_list, public.marketing_asset_list, public.content_post_list,
  public.broadcast_list, public.referral_list, public.referral_reward_list, public.google_review_list to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270109100000', 'phase7c_marketing');

-- ═════ 20270110100000_phase8a_hr.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270110100000') then raise exception 'Step already run: 20270110100000_phase8a_hr.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 8a: HR additions beside SalaryBox. Hiring (openings, candidates, interviews, offers with GM/MD salary approval and
-- a link the candidate accepts), joining and leaving checklists (leaving is blocked until company assets are back),
-- job description signing in order (employee, team leader, GM, MD), probation reviews, quarterly and yearly reviews with
-- an increment band, HR letters, company assets with acknowledgement, announcements with read receipts, staff purchases,
-- and monthly incentives from approved scorecards.
-- SalaryBox tables are only read: salaries, payroll adjustments and expense claims stay in SalaryBox. Approved increments,
-- incentives and staff-purchase deductions are listed here for HR to enter there. Additive only.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, numbers, alerts, who is HR
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('hr.probation_months', '6', 'Probation length for new joiners, in months'),
  ('hr.join_items', '["Documents collected (ID, address, PAN, bank, photo)","SalaryBox profile made","ERP access and role set","Company phone / laptop issued if needed","Job description shared for signing","Welcome and induction done"]', 'Joining checklist'),
  ('hr.exit_items', '["Resignation accepted","Handover of work and customers done","Company assets returned","ERP and SalaryBox access closed","Final settlement worked out","Experience and relieving letter issued"]', 'Leaving checklist'),
  ('appraisal.bands', '{"5":[12,15],"4":[8,12],"3":[5,8],"2":[0,3],"1":[0,0]}', 'Increment % range suggested for each yearly rating (1–5)'),
  ('incentive.bands', '[{"min":90,"amount":3000},{"min":75,"amount":1500}]', 'Monthly incentive (₹) by approved scorecard score, highest band first'),
  ('staff_purchase.limit', '100000', 'Yearly staff purchase limit per person (₹ at staff price)'),
  ('staff_purchase.pct_off', '30', 'Staff price: % off MRP')
on conflict (key) do nothing;

insert into public.os_feature_flags (key, name, description) values
  ('module_hr', 'HR', 'Hiring, joining and leaving, job descriptions, reviews, letters, company items, announcements')
on conflict (key) do nothing;

insert into public.number_series (code, name, format, per_brand) values
  ('hr_letter', 'HR letter', 'HR/{FY}/{SEQ}', false),
  ('company_asset', 'Company asset tag', 'AST/{SEQ}', false)
on conflict (code) do nothing;
update public.number_series set reset_every = 'never' where code = 'company_asset' and reset_every = 'fy';

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('hr.opening_to_approve', 'hr.recruitment', 'Hiring request to approve', 'A department asks to hire', false, 160),
  ('hr.offer_to_approve', 'hr.recruitment', 'Offer salary to approve', 'An offer waits for GM/MD approval of the salary', false, 161),
  ('hr.offer_answered', 'hr.recruitment', 'Offer accepted or declined', 'A candidate answered the offer', false, 162),
  ('hr.interview', 'hr.recruitment', 'Interview for you', 'You are the interviewer', false, 163),
  ('hr.jd_to_sign', 'hr.self', 'Job description to sign', 'A job description waits for your signature', false, 164),
  ('hr.probation_due', 'hr.recruitment', 'Probation review due', 'A probation ends in 15 days', false, 165),
  ('hr.review_due', 'hr.recruitment', 'Review to fill', 'A quarterly or yearly review waits for you', false, 166),
  ('hr.letter_ready', 'hr.self', 'Letter ready', 'Your letter is ready to download', false, 167),
  ('hr.asset_to_confirm', 'hr.self', 'Confirm a company item', 'Confirm you received a company item', false, 168),
  ('hr.announcement', 'hr.self', 'Announcement', 'A new announcement to read', false, 169),
  ('hr.staff_purchase', 'hr.recruitment', 'Staff purchase to approve', 'A staff purchase waits for approval', false, 170)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('hr.opening_to_approve', 'role', 'gm', '{in_app,push}'),
  ('hr.offer_to_approve', 'role', 'gm', '{in_app,push}'), ('hr.offer_to_approve', 'role', 'md', '{in_app}'),
  ('hr.offer_answered', 'role', 'hr_manager', '{in_app,push}'),
  ('hr.interview', 'owner', null, '{in_app,push}'),
  ('hr.jd_to_sign', 'owner', null, '{in_app,push}'),
  ('hr.probation_due', 'owner', null, '{in_app,push}'), ('hr.probation_due', 'role', 'hr_manager', '{in_app}'),
  ('hr.review_due', 'owner', null, '{in_app,push}'),
  ('hr.letter_ready', 'owner', null, '{in_app,push}'),
  ('hr.asset_to_confirm', 'owner', null, '{in_app,push}'),
  ('hr.announcement', 'owner', null, '{in_app,push}'),
  ('hr.staff_purchase', 'role', 'gm', '{in_app}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

create or replace function public.os_hr_staff()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_has_permission('hr.recruitment', 'edit') or public.os_is_top_exec());
$$;
-- HR, the person themself, or anyone above them in the reporting line.
create or replace function public.os_hr_can_see(p_person uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (p_person = auth.uid() or public.os_hr_staff() or public.os_is_manager_of(auth.uid(), p_person));
$$;
create or replace function public.os_is_staff_user()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') = 'staff';
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Hiring
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.job_openings (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  role_template_id uuid references public.role_templates(id) on delete set null,
  department text,
  branch text,
  positions int not null default 1 check (positions between 1 and 50),
  budget_ctc numeric(14,2),                     -- yearly, upper limit
  reason text,
  status text not null default 'to_approve' check (status in ('to_approve', 'open', 'declined', 'filled', 'closed')),
  decision_note text,
  raised_by uuid references public.profiles(id) on delete set null,
  approved_by uuid references public.profiles(id) on delete set null, approved_at timestamptz,
  created_at timestamptz not null default now()
);
create table if not exists public.candidates (
  id uuid primary key default gen_random_uuid(),
  opening_id uuid references public.job_openings(id) on delete set null,
  name text not null,
  phone text, email text, city text,
  source text not null default 'portal' check (source in ('portal', 'referral', 'walk_in', 'agency', 'campus', 'other')),
  referred_by uuid references public.profiles(id) on delete set null,
  current_ctc numeric(14,2), expected_ctc numeric(14,2), notice_days int,
  resume_path text,
  stage text not null default 'new' check (stage in ('new', 'screening', 'interview', 'offer', 'joined', 'rejected', 'withdrew')),
  stage_note text,
  profile_id uuid references public.profiles(id) on delete set null,   -- once joined
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.interviews (
  id uuid primary key default gen_random_uuid(),
  candidate_id uuid not null references public.candidates(id) on delete cascade,
  round int not null default 1,
  at timestamptz not null,
  mode text not null default 'in_person' check (mode in ('in_person', 'phone', 'video')),
  interviewer_id uuid not null references public.profiles(id) on delete restrict,
  result text not null default 'pending' check (result in ('pending', 'pass', 'fail', 'hold', 'no_show')),
  feedback text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.offers (
  id uuid primary key default gen_random_uuid(),
  candidate_id uuid not null references public.candidates(id) on delete cascade,
  title text not null,
  ctc numeric(14,2) not null check (ctc > 0),
  joining_date date not null,
  terms text,
  status text not null default 'to_approve' check (status in ('to_approve', 'approved', 'declined_internal', 'sent', 'accepted', 'declined', 'withdrawn')),
  decision_note text,
  token_hash text unique,
  answered_name text, answered_at timestamptz, answer_note text,
  approved_by uuid references public.profiles(id) on delete set null, approved_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists candidates_opening on public.candidates (opening_id);
create index if not exists interviews_when on public.interviews (at);
alter table public.job_openings enable row level security;
alter table public.candidates enable row level security;
alter table public.interviews enable row level security;
alter table public.offers enable row level security;
revoke all on public.job_openings, public.candidates, public.interviews, public.offers from anon, authenticated;

-- Department heads (anyone with a team) and HR raise; the GM or MD approve.
create or replace function public.os_opening_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not (public.os_hr_staff() or exists (select 1 from public.user_access where reports_to = auth.uid() and is_active)) then
    raise exception 'Only HR or a team leader can ask to hire' using errcode = '42501';
  end if;
  if nullif(btrim(p->>'title'), '') is null then raise exception 'Name the role'; end if;
  if v_id is null then
    insert into public.job_openings (title, role_template_id, department, branch, positions, budget_ctc, reason, raised_by)
    values (btrim(p->>'title'), nullif(p->>'role_template_id', '')::uuid, nullif(btrim(p->>'department'), ''), nullif(btrim(p->>'branch'), ''),
      coalesce(nullif(p->>'positions', '')::int, 1), nullif(p->>'budget_ctc', '')::numeric, nullif(btrim(p->>'reason'), ''), auth.uid())
    returning id into v_id;
    if public.os_is_top_exec() then
      update public.job_openings set status = 'open', approved_by = auth.uid(), approved_at = now() where id = v_id;
    else
      perform public.os_notify('hr.opening_to_approve', 'Hiring request: ' || btrim(p->>'title'), coalesce(p->>'positions', '1') || ' position(s)', '/hr/hiring', null, 'job_opening', v_id);
    end if;
  else
    update public.job_openings set title = btrim(p->>'title'), department = nullif(btrim(p->>'department'), ''), branch = nullif(btrim(p->>'branch'), ''),
      positions = coalesce(nullif(p->>'positions', '')::int, positions), budget_ctc = nullif(p->>'budget_ctc', '')::numeric, reason = nullif(btrim(p->>'reason'), ''),
      status = coalesce(nullif(p->>'status', ''), status)
    where id = v_id and (public.os_hr_staff() or raised_by = auth.uid());
  end if;
  return v_id;
end;
$$;

create or replace function public.os_opening_decide(p_id uuid, p_ok boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD approve hiring' using errcode = '42501'; end if;
  if not p_ok and nullif(btrim(p_note), '') is null then raise exception 'Say why'; end if;
  update public.job_openings set status = case when p_ok then 'open' else 'declined' end, decision_note = nullif(btrim(p_note), ''),
    approved_by = auth.uid(), approved_at = now() where id = p_id and status = 'to_approve';
  if not found then raise exception 'This request is not waiting for approval'; end if;
end;
$$;

create or replace function public.os_candidate_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_phone text := nullif(right(regexp_replace(coalesce(p->>'phone', ''), '\D', '', 'g'), 10), '');
begin
  if not public.os_hr_staff() then raise exception 'Only HR adds candidates' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Enter the name'; end if;
  if v_id is null then
    if v_phone is not null and exists (select 1 from public.candidates where right(regexp_replace(coalesce(phone, ''), '\D', '', 'g'), 10) = v_phone
         and opening_id is not distinct from nullif(p->>'opening_id', '')::uuid and stage not in ('rejected', 'withdrew')) then
      raise exception 'This person is already a candidate for this role';
    end if;
    insert into public.candidates (opening_id, name, phone, email, city, source, referred_by, current_ctc, expected_ctc, notice_days, resume_path, created_by)
    values (nullif(p->>'opening_id', '')::uuid, btrim(p->>'name'), nullif(btrim(p->>'phone'), ''), nullif(lower(btrim(p->>'email')), ''), nullif(btrim(p->>'city'), ''),
      coalesce(nullif(p->>'source', ''), 'portal'), nullif(p->>'referred_by', '')::uuid, nullif(p->>'current_ctc', '')::numeric, nullif(p->>'expected_ctc', '')::numeric,
      nullif(p->>'notice_days', '')::int, nullif(p->>'resume_path', ''), auth.uid())
    returning id into v_id;
  else
    update public.candidates set name = btrim(p->>'name'), phone = nullif(btrim(p->>'phone'), ''), email = nullif(lower(btrim(p->>'email')), ''),
      city = nullif(btrim(p->>'city'), ''), opening_id = nullif(p->>'opening_id', '')::uuid, current_ctc = nullif(p->>'current_ctc', '')::numeric,
      expected_ctc = nullif(p->>'expected_ctc', '')::numeric, notice_days = nullif(p->>'notice_days', '')::int,
      resume_path = coalesce(nullif(p->>'resume_path', ''), resume_path), updated_at = now()
    where id = v_id;
  end if;
  return v_id;
end;
$$;

create or replace function public.os_candidate_stage(p_id uuid, p_stage text, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_hr_staff() then raise exception 'Only HR moves candidates' using errcode = '42501'; end if;
  if p_stage not in ('new', 'screening', 'interview', 'rejected', 'withdrew') then raise exception 'Use the offer and joining steps for that'; end if;
  if p_stage in ('rejected', 'withdrew') and nullif(btrim(p_note), '') is null then raise exception 'Say why'; end if;
  update public.candidates set stage = p_stage, stage_note = coalesce(nullif(btrim(p_note), ''), stage_note), updated_at = now() where id = p_id and stage <> 'joined';
end;
$$;

create or replace function public.os_interview_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; i public.interviews; c public.candidates;
begin
  if v_id is null then
    if not public.os_hr_staff() then raise exception 'Only HR books interviews' using errcode = '42501'; end if;
    select * into c from public.candidates where id = (p->>'candidate_id')::uuid;
    if c.id is null then raise exception 'Candidate not found'; end if;
    if nullif(p->>'at', '') is null or nullif(p->>'interviewer_id', '') is null then raise exception 'Pick the time and the interviewer'; end if;
    insert into public.interviews (candidate_id, round, at, mode, interviewer_id, created_by)
    values (c.id, coalesce(nullif(p->>'round', '')::int, 1 + (select count(*) from public.interviews where candidate_id = c.id)), (p->>'at')::timestamptz,
      coalesce(nullif(p->>'mode', ''), 'in_person'), (p->>'interviewer_id')::uuid, auth.uid())
    returning id into v_id;
    update public.candidates set stage = 'interview', updated_at = now() where id = c.id and stage in ('new', 'screening');
    perform public.os_notify('hr.interview', 'Interview: ' || c.name, to_char((p->>'at')::timestamptz at time zone 'Asia/Kolkata', 'DD Mon, HH12:MI AM'),
      '/hr/hiring', (p->>'interviewer_id')::uuid, 'interview', v_id);
  else
    select * into i from public.interviews where id = v_id;
    if not (public.os_hr_staff() or i.interviewer_id = auth.uid()) then raise exception 'Only the interviewer or HR record the result' using errcode = '42501'; end if;
    if coalesce(p->>'result', 'pending') in ('fail', 'hold') and nullif(btrim(p->>'feedback'), '') is null then raise exception 'Add a few words of feedback'; end if;
    update public.interviews set result = coalesce(nullif(p->>'result', ''), result), feedback = coalesce(nullif(btrim(p->>'feedback'), ''), feedback),
      at = coalesce(nullif(p->>'at', '')::timestamptz, at) where id = v_id;
  end if;
  return v_id;
end;
$$;

-- An offer always needs the GM or MD to approve the salary before it goes out.
create or replace function public.os_offer_make(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; c public.candidates; v_budget numeric;
begin
  if not public.os_hr_staff() then raise exception 'Only HR makes offers' using errcode = '42501'; end if;
  select * into c from public.candidates where id = (p->>'candidate_id')::uuid;
  if c.id is null then raise exception 'Candidate not found'; end if;
  if nullif(p->>'ctc', '') is null or nullif(p->>'joining_date', '') is null then raise exception 'Enter the yearly salary and the joining date'; end if;
  update public.offers set status = 'withdrawn' where candidate_id = c.id and status in ('to_approve', 'approved', 'sent');
  insert into public.offers (candidate_id, title, ctc, joining_date, terms, created_by)
  values (c.id, coalesce(nullif(btrim(p->>'title'), ''), (select title from public.job_openings where id = c.opening_id), 'Offer'),
    (p->>'ctc')::numeric, (p->>'joining_date')::date, nullif(btrim(p->>'terms'), ''), auth.uid())
  returning id into v_id;
  update public.candidates set stage = 'offer', updated_at = now() where id = c.id;
  select budget_ctc into v_budget from public.job_openings where id = c.opening_id;
  perform public.os_notify('hr.offer_to_approve', 'Offer to approve: ' || c.name, '₹' || to_char((p->>'ctc')::numeric, 'FM99,99,99,990') || ' a year'
    || case when v_budget is not null and (p->>'ctc')::numeric > v_budget then ' (above the budget)' else '' end, '/hr/hiring', null, 'offer', v_id);
  return v_id;
end;
$$;

create or replace function public.os_offer_decide(p_id uuid, p_ok boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD approve a salary' using errcode = '42501'; end if;
  if not p_ok and nullif(btrim(p_note), '') is null then raise exception 'Say why'; end if;
  update public.offers set status = case when p_ok then 'approved' else 'declined_internal' end, decision_note = nullif(btrim(p_note), ''),
    approved_by = auth.uid(), approved_at = now() where id = p_id and status = 'to_approve';
  if not found then raise exception 'This offer is not waiting for approval'; end if;
end;
$$;

-- Approved offer → a link for the candidate (returns the token once; only its hash is kept).
create or replace function public.os_offer_send(p_id uuid)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_tok text := encode(gen_random_bytes(16), 'hex');
begin
  if not public.os_hr_staff() then raise exception 'Only HR sends offers' using errcode = '42501'; end if;
  update public.offers set status = 'sent', token_hash = encode(digest(v_tok, 'sha256'), 'hex') where id = p_id and status in ('approved', 'sent');
  if not found then raise exception 'Approve the offer first'; end if;
  return v_tok;
end;
$$;

-- Candidate's offer page (service only).
create or replace function public.os_offer_view(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public, extensions as $$
declare o public.offers; c public.candidates;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{32}$' then return null; end if;
  select * into o from public.offers where token_hash = encode(digest(p_token, 'sha256'), 'hex') and status in ('sent', 'accepted', 'declined');
  if o.id is null then return null; end if;
  select * into c from public.candidates where id = o.candidate_id;
  return jsonb_build_object('name', c.name, 'title', o.title, 'ctc', o.ctc, 'joining_date', o.joining_date, 'terms', o.terms, 'status', o.status,
    'answered_name', o.answered_name, 'answered_at', o.answered_at,
    'company', (select value->>'legal_name' from public.os_settings where key = 'company.profile'));
end;
$$;

create or replace function public.os_offer_answer(p_token text, p_accept boolean, p_name text, p_note text default null)
returns void language plpgsql security definer set search_path = public, extensions as $$
declare o public.offers; c public.candidates;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{32}$' then raise exception 'This link has expired.'; end if;
  select * into o from public.offers where token_hash = encode(digest(p_token, 'sha256'), 'hex') for update;
  if o.id is null or o.status <> 'sent' then raise exception 'This link has expired.'; end if;
  if nullif(btrim(p_name), '') is null then raise exception 'Please type your full name.'; end if;
  update public.offers set status = case when p_accept then 'accepted' else 'declined' end, answered_name = btrim(p_name), answered_at = now(),
    answer_note = nullif(btrim(p_note), '') where id = o.id;
  select * into c from public.candidates where id = o.candidate_id;
  if not p_accept then update public.candidates set stage = 'withdrew', stage_note = 'Declined the offer' || coalesce(': ' || nullif(btrim(p_note), ''), ''), updated_at = now() where id = c.id; end if;
  perform public.os_notify('hr.offer_answered', c.name || case when p_accept then ' accepted the offer' else ' declined the offer' end,
    'Joining ' || to_char(o.joining_date, 'DD Mon YYYY'), '/hr/hiring', null, 'offer', o.id);
end;
$$;

create or replace view public.job_opening_list as
select j.*, rt.name as role_name, p.full_name as raised_by_name, ap.full_name as approved_by_name,
       (select count(*) from public.candidates c where c.opening_id = j.id and c.stage not in ('rejected', 'withdrew')) as candidates,
       (select count(*) from public.candidates c where c.opening_id = j.id and c.stage = 'joined') as joined
from public.job_openings j left join public.role_templates rt on rt.id = j.role_template_id
left join public.profiles p on p.id = j.raised_by left join public.profiles ap on ap.id = j.approved_by
where public.os_hr_staff() or j.raised_by = auth.uid();

create or replace view public.candidate_list as
select c.*, j.title as opening_title, rp.full_name as referred_by_name,
       (select jsonb_agg(jsonb_build_object('id', i.id, 'round', i.round, 'at', i.at, 'mode', i.mode, 'interviewer', ip.full_name, 'interviewer_id', i.interviewer_id,
                'result', i.result, 'feedback', i.feedback) order by i.at) from public.interviews i join public.profiles ip on ip.id = i.interviewer_id where i.candidate_id = c.id) as interviews,
       (select jsonb_build_object('id', o.id, 'title', o.title, 'ctc', o.ctc, 'joining_date', o.joining_date, 'status', o.status, 'decision_note', o.decision_note,
                'answered_name', o.answered_name, 'answered_at', o.answered_at)
        from public.offers o where o.candidate_id = c.id order by o.created_at desc limit 1) as offer
from public.candidates c left join public.job_openings j on j.id = c.opening_id left join public.profiles rp on rp.id = c.referred_by
where public.os_hr_staff() or exists (select 1 from public.interviews i where i.candidate_id = c.id and i.interviewer_id = auth.uid());

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Joining and leaving, probation
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.hr_checklist_items (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('join', 'exit')),
  sort int not null default 0,
  item text not null,
  done_at timestamptz, done_by uuid references public.profiles(id) on delete set null, note text,
  created_at timestamptz not null default now()
);
create unique index if not exists hr_checklist_one on public.hr_checklist_items (profile_id, kind, item);
create table if not exists public.hr_exits (
  profile_id uuid primary key references public.profiles(id) on delete cascade,
  resigned_on date not null default current_date,
  last_day date not null,
  reason text,
  kind text not null default 'resigned' check (kind in ('resigned', 'let_go', 'retired', 'contract_end', 'absconding')),
  status text not null default 'open' check (status in ('open', 'settled', 'withdrawn')),
  settled_by uuid references public.profiles(id) on delete set null, settled_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.hr_probation (
  profile_id uuid primary key references public.profiles(id) on delete cascade,
  starts_on date not null,
  ends_on date not null,
  status text not null default 'on' check (status in ('on', 'confirmed', 'extended', 'exited')),
  manager_note text,
  decided_by uuid references public.profiles(id) on delete set null, decided_at timestamptz,
  reminded_at timestamptz
);
alter table public.hr_checklist_items enable row level security;
alter table public.hr_exits enable row level security;
alter table public.hr_probation enable row level security;
revoke all on public.hr_checklist_items, public.hr_exits, public.hr_probation from anon, authenticated;

-- Start joining for someone already in SalaryBox: checklist, probation, and their job description to sign.
create or replace function public.os_hr_start_joining(p_profile uuid, p_candidate uuid default null)
returns int language plpgsql security definer set search_path = public as $$
declare v_join date; n int; v_items jsonb := coalesce((select value from public.os_settings where key = 'hr.join_items'), '[]');
begin
  if not public.os_hr_staff() then raise exception 'Only HR starts joining' using errcode = '42501'; end if;
  select coalesce(joining_date, current_date) into v_join from public.profiles where id = p_profile;
  if not found then raise exception 'Person not found'; end if;
  insert into public.hr_checklist_items (profile_id, kind, sort, item)
  select p_profile, 'join', ord, x from jsonb_array_elements_text(v_items) with ordinality t(x, ord) on conflict do nothing;
  get diagnostics n = row_count;
  insert into public.hr_probation (profile_id, starts_on, ends_on)
  values (p_profile, v_join, (v_join + make_interval(months => public.os_setting_num('hr.probation_months', 6)::int))::date) on conflict do nothing;
  if p_candidate is not null then
    update public.candidates set stage = 'joined', profile_id = p_profile, updated_at = now() where id = p_candidate;
    update public.job_openings j set status = 'filled' where j.id = (select opening_id from public.candidates where id = p_candidate)
      and (select count(*) from public.candidates c where c.opening_id = j.id and c.stage = 'joined') >= j.positions;
  end if;
  perform public.os_jd_request(p_profile);
  return n;
end;
$$;

create or replace function public.os_hr_check(p_item uuid, p_done boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare it public.hr_checklist_items;
begin
  if not public.os_hr_staff() then raise exception 'Only HR ticks the checklist' using errcode = '42501'; end if;
  select * into it from public.hr_checklist_items where id = p_item;
  if it.id is null then raise exception 'Item not found'; end if;
  if p_done and it.kind = 'exit' and it.item ilike '%settlement%' and exists (select 1 from public.company_assets a where a.holder_id = it.profile_id and a.status = 'issued') then
    raise exception 'Company items are still with this person. Get them back (or record the recovery) before the final settlement.';
  end if;
  update public.hr_checklist_items set done_at = case when p_done then now() end, done_by = case when p_done then auth.uid() end,
    note = coalesce(nullif(btrim(p_note), ''), note) where id = p_item;
end;
$$;

create or replace function public.os_hr_start_exit(p jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare v_p uuid := (p->>'profile_id')::uuid; n int; v_items jsonb := coalesce((select value from public.os_settings where key = 'hr.exit_items'), '[]');
begin
  if not public.os_hr_staff() then raise exception 'Only HR records a leaving' using errcode = '42501'; end if;
  if nullif(p->>'last_day', '') is null then raise exception 'Enter the last working day'; end if;
  insert into public.hr_exits (profile_id, resigned_on, last_day, reason, kind, created_by)
  values (v_p, coalesce(nullif(p->>'resigned_on', '')::date, current_date), (p->>'last_day')::date, nullif(btrim(p->>'reason'), ''), coalesce(nullif(p->>'kind', ''), 'resigned'), auth.uid())
  on conflict (profile_id) do update set last_day = excluded.last_day, reason = excluded.reason, kind = excluded.kind, status = 'open';
  insert into public.hr_checklist_items (profile_id, kind, sort, item)
  select v_p, 'exit', ord, x from jsonb_array_elements_text(v_items) with ordinality t(x, ord) on conflict do nothing;
  get diagnostics n = row_count;
  return n;
end;
$$;

create or replace function public.os_hr_settle_exit(p_profile uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_hr_staff() then raise exception 'Only HR settles' using errcode = '42501'; end if;
  if exists (select 1 from public.company_assets where holder_id = p_profile and status = 'issued') then
    raise exception 'Company items are still with this person.';
  end if;
  if exists (select 1 from public.hr_checklist_items where profile_id = p_profile and kind = 'exit' and done_at is null and item not ilike '%letter%') then
    raise exception 'Finish the leaving checklist first.';
  end if;
  update public.hr_exits set status = 'settled', settled_by = auth.uid(), settled_at = now() where profile_id = p_profile and status = 'open';
end;
$$;

-- Manager or HR decide the probation: confirm, extend (new date), or exit.
create or replace function public.os_probation_decide(p_profile uuid, p_status text, p_note text, p_new_end date default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.os_hr_staff() or public.os_is_manager_of(auth.uid(), p_profile)) then raise exception 'Only the manager or HR decide' using errcode = '42501'; end if;
  if p_status not in ('confirmed', 'extended', 'exited') then raise exception 'Unknown decision'; end if;
  if nullif(btrim(p_note), '') is null then raise exception 'Add a short note on how the probation went'; end if;
  if p_status = 'extended' and (p_new_end is null or p_new_end <= current_date) then raise exception 'Pick the new end date'; end if;
  update public.hr_probation set status = p_status, manager_note = btrim(p_note), decided_by = auth.uid(), decided_at = now(),
    ends_on = coalesce(case when p_status = 'extended' then p_new_end end, ends_on), reminded_at = case when p_status = 'extended' then null else reminded_at end
  where profile_id = p_profile;
  if not found then raise exception 'No probation recorded for this person'; end if;
  if p_status = 'confirmed' then
    insert into public.hr_letters (profile_id, kind, purpose, status, requested_by) values (p_profile, 'confirmation', 'Confirmation after probation', 'requested', auth.uid());
  end if;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Job descriptions and signing (employee → team leader → GM → MD)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.jd_documents (
  id uuid primary key default gen_random_uuid(),
  role_template_id uuid references public.role_templates(id) on delete set null,
  title text not null,
  version text not null default '1.0',
  body text,
  file_path text,
  active boolean not null default true,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.jd_signatures (
  id uuid primary key default gen_random_uuid(),
  jd_id uuid not null references public.jd_documents(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,   -- whose job description
  step text not null check (step in ('employee', 'team_leader', 'gm', 'md')),
  signer_id uuid references public.profiles(id) on delete set null,
  signed_name text, signed_at timestamptz,
  unique (jd_id, profile_id, step)
);
alter table public.jd_documents enable row level security;
alter table public.jd_signatures enable row level security;
revoke all on public.jd_documents, public.jd_signatures from anon, authenticated;

create or replace function public.os_jd_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_hr_staff() then raise exception 'Only HR keeps job descriptions' using errcode = '42501'; end if;
  if nullif(btrim(p->>'title'), '') is null then raise exception 'Name the job description'; end if;
  if v_id is null then
    insert into public.jd_documents (role_template_id, title, version, body, file_path, created_by)
    values (nullif(p->>'role_template_id', '')::uuid, btrim(p->>'title'), coalesce(nullif(btrim(p->>'version'), ''), '1.0'), nullif(p->>'body', ''), nullif(p->>'file_path', ''), auth.uid())
    returning id into v_id;
    -- A new version for a role retires the old one (signatures on it stay as the record).
    update public.jd_documents set active = false where role_template_id = nullif(p->>'role_template_id', '')::uuid and id <> v_id and nullif(p->>'role_template_id', '') is not null;
  else
    update public.jd_documents set title = btrim(p->>'title'), version = coalesce(nullif(btrim(p->>'version'), ''), version), body = nullif(p->>'body', ''),
      file_path = coalesce(nullif(p->>'file_path', ''), file_path), active = coalesce((p->>'active')::boolean, active)
    where id = v_id and not exists (select 1 from public.jd_signatures s where s.jd_id = v_id and s.signed_at is not null);
    if not found then raise exception 'Someone has signed this version. Make a new version instead.'; end if;
  end if;
  return v_id;
end;
$$;

-- Ask a person to sign the job description of their role (HR, or at joining). The GM's own skips the team leader step; the MD signs only as MD.
create or replace function public.os_jd_request(p_profile uuid, p_jd uuid default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_jd uuid := p_jd; v_role uuid; v_code text;
begin
  if not public.os_hr_staff() then raise exception 'Only HR sends job descriptions' using errcode = '42501'; end if;
  select role_template_id into v_role from public.user_access where user_id = p_profile;
  select code into v_code from public.role_templates where id = v_role;
  if v_jd is null then select id into v_jd from public.jd_documents where role_template_id = v_role and active order by created_at desc limit 1; end if;
  if v_jd is null then return null; end if;
  insert into public.jd_signatures (jd_id, profile_id, step)
  select v_jd, p_profile, s from unnest(case when v_code = 'md' then array['md'] when v_code = 'gm' then array['employee', 'md'] else array['employee', 'team_leader', 'gm', 'md'] end) s
  on conflict do nothing;
  perform public.os_notify('hr.jd_to_sign', 'Please read and sign your job description', (select title from public.jd_documents where id = v_jd), '/me', p_profile, 'jd', v_jd);
  return v_jd;
end;
$$;

-- Sign the next step that is yours. Order: the employee first, then their team leader, then the GM, then the MD.
create or replace function public.os_jd_sign(p_sig uuid, p_name text)
returns void language plpgsql security definer set search_path = public as $$
declare s public.jd_signatures; v_ok boolean; v_role text := public.os_my_role_code(); v_lead uuid;
begin
  select * into s from public.jd_signatures where id = p_sig for update;
  if s.id is null or s.signed_at is not null then raise exception 'Nothing to sign here'; end if;
  if nullif(btrim(p_name), '') is null then raise exception 'Type your full name to sign'; end if;
  if exists (select 1 from public.jd_signatures x where x.jd_id = s.jd_id and x.profile_id = s.profile_id and x.signed_at is null
             and array_position(array['employee', 'team_leader', 'gm', 'md'], x.step) < array_position(array['employee', 'team_leader', 'gm', 'md'], s.step)) then
    raise exception 'The earlier signatures are not done yet';
  end if;
  select reports_to into v_lead from public.user_access where user_id = s.profile_id;
  v_ok := case s.step when 'employee' then s.profile_id = auth.uid()
                      when 'team_leader' then v_lead = auth.uid() or (v_lead is null and v_role = 'gm')
                      when 'gm' then v_role = 'gm'
                      when 'md' then v_role = 'md' end;
  if not coalesce(v_ok, false) then raise exception 'This signature is not yours' using errcode = '42501'; end if;
  update public.jd_signatures set signer_id = auth.uid(), signed_name = btrim(p_name), signed_at = now() where id = p_sig;
  -- tell the next signer
  perform public.os_notify('hr.jd_to_sign', 'Job description to sign: ' || (select full_name from public.profiles where id = s.profile_id), null, '/me',
    case n.step when 'team_leader' then coalesce(v_lead, (select ua.user_id from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id where rt.code = 'gm' and ua.is_active limit 1))
                when 'gm' then (select ua.user_id from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id where rt.code = 'gm' and ua.is_active limit 1)
                when 'md' then (select ua.user_id from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id where rt.code = 'md' and ua.is_active limit 1) end,
    'jd', s.jd_id)
  from (select step from public.jd_signatures x where x.jd_id = s.jd_id and x.profile_id = s.profile_id and x.signed_at is null
        order by array_position(array['employee', 'team_leader', 'gm', 'md'], x.step) limit 1) n;
end;
$$;

-- Is the next signature on this person's job description mine to give?
create or replace function public.os_jd_my_turn(p_person uuid, p_step text)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(case p_step
    when 'employee' then p_person = auth.uid()
    when 'team_leader' then (select reports_to from public.user_access where user_id = p_person) = auth.uid()
                            or ((select reports_to from public.user_access where user_id = p_person) is null and public.os_my_role_code() = 'gm')
    when 'gm' then public.os_my_role_code() = 'gm'
    when 'md' then public.os_my_role_code() = 'md' end, false);
$$;

-- Who has signed what; each person sees their own and the signatures waiting for them.
create or replace view public.jd_signing_list as
select j.id as jd_id, j.title, j.version, j.body, j.file_path, s.profile_id, p.full_name as person, p.department,
       jsonb_agg(jsonb_build_object('id', s.id, 'step', s.step, 'signed_name', s.signed_name, 'signed_at', s.signed_at, 'signer', sp.full_name)
                 order by array_position(array['employee', 'team_leader', 'gm', 'md'], s.step)) as steps,
       bool_and(s.signed_at is not null) as complete,
       (select x.id from public.jd_signatures x where x.jd_id = j.id and x.profile_id = s.profile_id and x.signed_at is null
        order by array_position(array['employee', 'team_leader', 'gm', 'md'], x.step) limit 1) as next_sig,
       (select x.step from public.jd_signatures x where x.jd_id = j.id and x.profile_id = s.profile_id and x.signed_at is null
        order by array_position(array['employee', 'team_leader', 'gm', 'md'], x.step) limit 1) as next_step,
       public.os_jd_my_turn(s.profile_id, (select x.step from public.jd_signatures x where x.jd_id = j.id and x.profile_id = s.profile_id and x.signed_at is null
        order by array_position(array['employee', 'team_leader', 'gm', 'md'], x.step) limit 1)) as my_turn
from public.jd_signatures s join public.jd_documents j on j.id = s.jd_id join public.profiles p on p.id = s.profile_id
left join public.profiles sp on sp.id = s.signer_id
where public.os_hr_can_see(s.profile_id) or public.os_my_role_code() in ('gm', 'md')
group by j.id, s.profile_id, p.full_name, p.department;

create or replace view public.jd_document_list as
select j.*, rt.name as role_name,
       (select count(distinct profile_id) from public.jd_signatures s where s.jd_id = j.id) as people,
       (select count(*) from (select profile_id from public.jd_signatures s where s.jd_id = j.id group by profile_id having bool_and(signed_at is not null)) x) as fully_signed
from public.jd_documents j left join public.role_templates rt on rt.id = j.role_template_id
where public.os_is_staff_user();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Reviews (quarterly and yearly) with an increment band
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.hr_reviews (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('quarter', 'year')),
  period text not null,                         -- e.g. 2026-Q3, FY 2026-27
  self_note text,
  rating int check (rating between 1 and 5),
  strengths text, improve text, training text,
  scorecard_avg numeric(5,1),
  increment_from numeric(5,2), increment_to numeric(5,2),
  increment_pct numeric(5,2),
  status text not null default 'self' check (status in ('self', 'manager', 'to_approve', 'approved', 'entered')),
  manager_id uuid references public.profiles(id) on delete set null,
  approved_by uuid references public.profiles(id) on delete set null, approved_at timestamptz,
  entered_by uuid references public.profiles(id) on delete set null, entered_at timestamptz,
  created_at timestamptz not null default now(),
  unique (profile_id, kind, period)
);
alter table public.hr_reviews enable row level security;
revoke all on public.hr_reviews from anon, authenticated;

-- HR opens a review round for a list of people (or everyone active).
create or replace function public.os_review_open(p_kind text, p_period text, p_people uuid[] default null)
returns int language plpgsql security definer set search_path = public as $$
declare n int; r record;
begin
  if not public.os_hr_staff() then raise exception 'Only HR opens reviews' using errcode = '42501'; end if;
  if p_kind not in ('quarter', 'year') or nullif(btrim(p_period), '') is null then raise exception 'Pick quarter or year, and the period'; end if;
  insert into public.hr_reviews (profile_id, kind, period, manager_id, scorecard_avg)
  select ua.user_id, p_kind, btrim(p_period), ua.reports_to,
         (select round(avg(k.score), 1) from public.kpi_scorecards k where k.user_id = ua.user_id and k.status = 'approved'
            and k.month >= (current_date - case when p_kind = 'year' then 365 else 92 end))
  from public.user_access ua join public.profiles p on p.id = ua.user_id
  where ua.is_active and ua.user_type = 'staff' and coalesce(p.is_active, true) and (p_people is null or ua.user_id = any(p_people))
  on conflict do nothing;
  get diagnostics n = row_count;
  for r in select id, profile_id from public.hr_reviews where kind = p_kind and period = btrim(p_period) and status = 'self' and created_at > now() - interval '1 minute' loop
    perform public.os_notify('hr.review_due', 'Your ' || case when p_kind = 'year' then 'yearly' else 'quarterly' end || ' review: please add your note', p_period, '/me', r.profile_id, 'review', r.id);
  end loop;
  return n;
end;
$$;

-- Self note → manager rating and notes → (year) HR sends for approval with the band → GM/MD approve the % → HR marks it entered in SalaryBox.
create or replace function public.os_review_save(p_id uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare r public.hr_reviews; v_band jsonb;
begin
  select * into r from public.hr_reviews where id = p_id for update;
  if r.id is null then raise exception 'Review not found'; end if;
  if r.status = 'self' then
    if r.profile_id <> auth.uid() and not public.os_hr_staff() then raise exception 'This step is for the person' using errcode = '42501'; end if;
    update public.hr_reviews set self_note = nullif(btrim(p->>'self_note'), ''), status = 'manager' where id = p_id;
    perform public.os_notify('hr.review_due', 'Review to fill: ' || (select full_name from public.profiles where id = r.profile_id), r.period, '/hr/reviews', r.manager_id, 'review', r.id);
  elsif r.status = 'manager' then
    if not (public.os_is_manager_of(auth.uid(), r.profile_id) or public.os_hr_staff()) then raise exception 'This step is for the manager' using errcode = '42501'; end if;
    if nullif(p->>'rating', '') is null then raise exception 'Give a rating from 1 to 5'; end if;
    if (p->>'rating')::int in (1, 5) and nullif(btrim(p->>'strengths'), '') is null and nullif(btrim(p->>'improve'), '') is null then
      raise exception 'A rating of 1 or 5 needs a reason';
    end if;
    v_band := (select value from public.os_settings where key = 'appraisal.bands')->(p->>'rating');
    update public.hr_reviews set rating = (p->>'rating')::int, strengths = nullif(btrim(p->>'strengths'), ''), improve = nullif(btrim(p->>'improve'), ''),
      training = nullif(btrim(p->>'training'), ''),
      increment_from = case when r.kind = 'year' then (v_band->>0)::numeric end, increment_to = case when r.kind = 'year' then (v_band->>1)::numeric end,
      status = case when r.kind = 'year' then 'to_approve' else 'approved' end,
      approved_at = case when r.kind = 'quarter' then now() end
    where id = p_id;
  elsif r.status = 'to_approve' then
    if not public.os_is_top_exec() then raise exception 'Only the GM or MD approve an increment' using errcode = '42501'; end if;
    if nullif(p->>'increment_pct', '') is null then raise exception 'Enter the increment %%'; end if;
    update public.hr_reviews set increment_pct = (p->>'increment_pct')::numeric, status = 'approved', approved_by = auth.uid(), approved_at = now() where id = p_id;
    insert into public.hr_letters (profile_id, kind, purpose, status, requested_by)
    values (r.profile_id, 'increment', 'Increment of ' || (p->>'increment_pct') || '% from the ' || r.period || ' review', 'requested', auth.uid());
  elsif r.status = 'approved' and r.kind = 'year' then
    if not public.os_hr_staff() then raise exception 'Only HR' using errcode = '42501'; end if;
    update public.hr_reviews set status = 'entered', entered_by = auth.uid(), entered_at = now() where id = p_id;
  else
    raise exception 'This review is closed';
  end if;
end;
$$;

create or replace view public.hr_review_list as
select r.*, p.full_name as person, p.department, p.job_title, m.full_name as manager_name, ap.full_name as approved_by_name,
       case when public.os_hr_staff() or public.os_is_top_exec() or r.profile_id = auth.uid() then case when p.salary_type = 'Monthly' then p.ctc_amount * 12 else p.ctc_amount end end as current_ctc
from public.hr_reviews r join public.profiles p on p.id = r.profile_id left join public.profiles m on m.id = r.manager_id left join public.profiles ap on ap.id = r.approved_by
where public.os_hr_can_see(r.profile_id);

create or replace view public.hr_probation_list as
select b.*, p.full_name as person, p.department, p.job_title, ua.reports_to, m.full_name as manager_name, (b.ends_on - current_date) as days_left
from public.hr_probation b join public.profiles p on p.id = b.profile_id left join public.user_access ua on ua.user_id = b.profile_id
left join public.profiles m on m.id = ua.reports_to
where public.os_hr_can_see(b.profile_id);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. HR letters
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.hr_letters (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('salary_certificate', 'experience', 'relieving', 'address_proof', 'employment', 'confirmation', 'increment', 'offer')),
  purpose text,
  status text not null default 'requested' check (status in ('requested', 'issued', 'declined')),
  number text unique,
  body text,
  decision_note text,
  requested_by uuid references public.profiles(id) on delete set null,
  issued_by uuid references public.profiles(id) on delete set null, issued_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.hr_letters enable row level security;
revoke all on public.hr_letters from anon, authenticated;

create or replace function public.os_letter_request(p_kind text, p_purpose text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if not public.os_is_staff_user() then raise exception 'Staff only' using errcode = '42501'; end if;
  if p_kind not in ('salary_certificate', 'experience', 'address_proof', 'employment') then raise exception 'HR issues that letter on its own'; end if;
  if exists (select 1 from public.hr_letters where profile_id = auth.uid() and kind = p_kind and status = 'requested') then raise exception 'You already asked for this letter'; end if;
  insert into public.hr_letters (profile_id, kind, purpose, requested_by) values (auth.uid(), p_kind, nullif(btrim(p_purpose), ''), auth.uid()) returning id into v_id;
  return v_id;
end;
$$;

-- HR raises a letter for someone (relieving, experience, …) to issue later.
create or replace function public.os_hr_letter_raise(p_profile uuid, p_kind text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if not public.os_hr_staff() then raise exception 'Only HR' using errcode = '42501'; end if;
  if p_profile is null then raise exception 'Pick the person'; end if;
  if p_kind not in ('salary_certificate', 'experience', 'relieving', 'address_proof', 'employment', 'confirmation') then raise exception 'Unknown letter'; end if;
  insert into public.hr_letters (profile_id, kind, requested_by) values (p_profile, p_kind, auth.uid()) returning id into v_id;
  return v_id;
end;
$$;

-- HR issues: the letter text is written from the person's details and frozen with a number. Experience and relieving
-- letters wait until company items are back.
create or replace function public.os_letter_issue(p_id uuid, p_body text default null, p_decline text default null)
returns text language plpgsql security definer set search_path = public as $$
declare l public.hr_letters; p public.profiles; v_co text := coalesce((select value->>'legal_name' from public.os_settings where key = 'company.profile'), 'Minimal Stroke Studio Pvt. Ltd.');
        v_body text; v_no text; v_ex public.hr_exits; v_inc text;
begin
  if not public.os_hr_staff() then raise exception 'Only HR issues letters' using errcode = '42501'; end if;
  select * into l from public.hr_letters where id = p_id for update;
  if l.id is null or l.status <> 'requested' then raise exception 'This letter is not waiting'; end if;
  if p_decline is not null then
    update public.hr_letters set status = 'declined', decision_note = btrim(p_decline), issued_by = auth.uid(), issued_at = now() where id = p_id;
    return null;
  end if;
  select * into p from public.profiles where id = l.profile_id;
  select * into v_ex from public.hr_exits where profile_id = l.profile_id;
  if l.kind in ('experience', 'relieving') and exists (select 1 from public.company_assets where holder_id = l.profile_id and status = 'issued') then
    raise exception 'Company items are still with this person.';
  end if;
  v_inc := (select increment_pct::text from public.hr_reviews where profile_id = l.profile_id and status in ('approved', 'entered') and increment_pct is not null order by approved_at desc limit 1);
  v_body := coalesce(nullif(btrim(p_body), ''), case l.kind
    when 'salary_certificate' then 'This is to certify that ' || p.full_name || ' (employee no. ' || coalesce(p.employee_id, '—') || ') is working with ' || v_co || ' as ' || coalesce(p.job_title, 'a member of staff')
         || ' since ' || coalesce(to_char(p.joining_date, 'DD Month YYYY'), '—') || ', with a yearly salary (CTC) of ₹' || coalesce(to_char(case when p.salary_type = 'Monthly' then p.ctc_amount * 12 else p.ctc_amount end, 'FM99,99,99,990'), '—') || '.'
         || coalesce(' This certificate is issued for ' || l.purpose || '.', '')
    when 'employment' then 'This is to confirm that ' || p.full_name || ' is employed with ' || v_co || ' as ' || coalesce(p.job_title, 'a member of staff') || ' since ' || coalesce(to_char(p.joining_date, 'DD Month YYYY'), '—') || '.'
         || coalesce(' Issued for ' || l.purpose || '.', '')
    when 'address_proof' then 'This is to confirm that ' || p.full_name || ' is employed with ' || v_co || ' since ' || coalesce(to_char(p.joining_date, 'DD Month YYYY'), '—') || '. Issued on request as proof of employment for address verification.'
    when 'experience' then 'This is to certify that ' || p.full_name || ' worked with ' || v_co || ' as ' || coalesce(p.job_title, 'a member of staff') || ' from ' || coalesce(to_char(p.joining_date, 'DD Month YYYY'), '—')
         || ' to ' || coalesce(to_char(coalesce(v_ex.last_day, p.date_of_leaving), 'DD Month YYYY'), '—') || '. We wish them the very best.'
    when 'relieving' then 'This is to confirm that ' || p.full_name || ' has been relieved from the services of ' || v_co || ' at the close of ' || coalesce(to_char(coalesce(v_ex.last_day, p.date_of_leaving), 'DD Month YYYY'), '—')
         || ', with all dues and company items settled.'
    when 'confirmation' then 'Dear ' || p.full_name || ', we are pleased to confirm your employment as ' || coalesce(p.job_title, 'a member of staff') || ' with ' || v_co || ' after the successful completion of your probation.'
    when 'increment' then 'Dear ' || p.full_name || ', in recognition of your work, we are pleased to revise your yearly salary by ' || coalesce(v_inc, '—') || '%. HR will share the revised breakup.'
    else coalesce(l.purpose, '') end);
  v_no := public.next_document_number('hr_letter', null);
  update public.hr_letters set status = 'issued', number = v_no, body = v_body, issued_by = auth.uid(), issued_at = now() where id = p_id;
  perform public.os_notify('hr.letter_ready', 'Your letter is ready', v_no, '/me', l.profile_id, 'hr_letter', p_id);
  return v_no;
end;
$$;

-- Letterhead for printed HR letters: company name, address, GSTIN, phone, email only (never bank details).
create or replace function public.os_hr_letterhead()
returns jsonb language sql stable security definer set search_path = public as $$
  select case when public.os_is_staff_user() then
    (select jsonb_build_object('legal_name', value->>'legal_name', 'address', value->>'address', 'gstin', value->>'gstin', 'phone', value->>'phone',
       'email', value->>'email', 'cin', value->>'cin') from public.os_settings where key = 'company.profile') end;
$$;

create or replace view public.hr_letter_list as
select l.*, p.full_name as person, p.employee_id, p.job_title, p.department, ib.full_name as issued_by_name, ib.job_title as issued_by_title
from public.hr_letters l join public.profiles p on p.id = l.profile_id left join public.profiles ib on ib.id = l.issued_by
where l.profile_id = auth.uid() or public.os_hr_staff();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Company assets
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.company_assets (
  id uuid primary key default gen_random_uuid(),
  tag text not null unique,
  kind text not null default 'phone' check (kind in ('phone', 'laptop', 'tablet', 'sim', 'tool', 'vehicle', 'furniture', 'other')),
  name text not null,
  serial text,
  value numeric(12,2),
  bought_on date,
  holder_id uuid references public.profiles(id) on delete set null,
  status text not null default 'store' check (status in ('store', 'issued', 'repair', 'lost', 'retired')),
  condition text,
  note text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.asset_moves (
  id uuid primary key default gen_random_uuid(),
  asset_id uuid not null references public.company_assets(id) on delete cascade,
  action text not null check (action in ('issue', 'return', 'repair', 'lost', 'recovered_cost', 'retire')),
  profile_id uuid references public.profiles(id) on delete set null,
  condition text, note text,
  acked_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.company_assets enable row level security;
alter table public.asset_moves enable row level security;
revoke all on public.company_assets, public.asset_moves from anon, authenticated;

create or replace function public.os_asset_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select public.os_hr_staff() or public.os_my_role_code() in ('admin_exec', 'factory_admin');
$$;

create or replace function public.os_company_asset_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_asset_admin() then raise exception 'Only HR or Admin keep the asset list' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Name the item'; end if;
  if v_id is null then
    insert into public.company_assets (tag, kind, name, serial, value, bought_on, condition, note, created_by)
    values (coalesce(nullif(upper(btrim(p->>'tag')), ''), public.next_document_number('company_asset', null)), coalesce(nullif(p->>'kind', ''), 'other'), btrim(p->>'name'),
      nullif(btrim(p->>'serial'), ''), nullif(p->>'value', '')::numeric, nullif(p->>'bought_on', '')::date, nullif(btrim(p->>'condition'), ''), nullif(btrim(p->>'note'), ''), auth.uid())
    returning id into v_id;
  else
    update public.company_assets set kind = coalesce(nullif(p->>'kind', ''), kind), name = btrim(p->>'name'), serial = nullif(btrim(p->>'serial'), ''),
      value = nullif(p->>'value', '')::numeric, condition = nullif(btrim(p->>'condition'), ''), note = nullif(btrim(p->>'note'), '') where id = v_id;
  end if;
  return v_id;
exception when unique_violation then raise exception 'That tag is already used';
end;
$$;

-- issue (to a person; they confirm in the app), return, repair, lost, recovered_cost (HR recovers the value), retire.
create or replace function public.os_company_asset_move(p_asset uuid, p_action text, p_person uuid default null, p_note text default null, p_condition text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.company_assets; v_move uuid;
begin
  if not public.os_asset_admin() then raise exception 'Only HR or Admin move company items' using errcode = '42501'; end if;
  select * into a from public.company_assets where id = p_asset for update;
  if a.id is null then raise exception 'Item not found'; end if;
  if p_action = 'issue' then
    if a.status <> 'store' then raise exception 'This item is not in the store'; end if;
    if p_person is null then raise exception 'Pick the person'; end if;
    update public.company_assets set status = 'issued', holder_id = p_person, condition = coalesce(nullif(btrim(p_condition), ''), condition) where id = p_asset;
  elsif p_action = 'return' then
    if a.status not in ('issued', 'repair') then raise exception 'This item is not out'; end if;
    update public.company_assets set status = 'store', holder_id = null, condition = coalesce(nullif(btrim(p_condition), ''), condition) where id = p_asset;
  elsif p_action = 'repair' then
    update public.company_assets set status = 'repair' where id = p_asset;
  elsif p_action in ('lost', 'recovered_cost') then
    if nullif(btrim(p_note), '') is null then raise exception 'Note what happened'; end if;
    if p_action = 'recovered_cost' and not public.os_is_top_exec() then raise exception 'Only the GM approves recovering the cost instead of the item' using errcode = '42501'; end if;
    update public.company_assets set status = 'lost', holder_id = null where id = p_asset;
  elsif p_action = 'retire' then
    update public.company_assets set status = 'retired', holder_id = null where id = p_asset and status in ('store', 'repair', 'lost');
    if not found then raise exception 'Take the item back first'; end if;
  else raise exception 'Unknown step';
  end if;
  insert into public.asset_moves (asset_id, action, profile_id, condition, note, created_by)
  values (p_asset, p_action, coalesce(p_person, a.holder_id), nullif(btrim(p_condition), ''), nullif(btrim(p_note), ''), auth.uid()) returning id into v_move;
  if p_action = 'issue' then
    perform public.os_notify('hr.asset_to_confirm', 'Please confirm you received: ' || a.name, a.tag, '/me', p_person, 'asset_move', v_move);
  end if;
end;
$$;

create or replace function public.os_company_asset_ack(p_move uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.asset_moves set acked_at = now() where id = p_move and profile_id = auth.uid() and action = 'issue' and acked_at is null;
  if not found then raise exception 'Nothing to confirm'; end if;
end;
$$;

create or replace view public.company_asset_list as
select a.*, h.full_name as holder_name, h.department as holder_department,
       (select jsonb_build_object('id', m.id, 'at', m.created_at, 'acked_at', m.acked_at) from public.asset_moves m where m.asset_id = a.id and m.action = 'issue' order by m.created_at desc limit 1) as last_issue
from public.company_assets a left join public.profiles h on h.id = a.holder_id
where public.os_asset_admin() or a.holder_id = auth.uid();

create or replace view public.hr_people_list as
select p.id, p.full_name, p.employee_id, p.department, p.job_title, p.branch, p.joining_date, p.date_of_leaving, coalesce(p.is_active, true) as active,
       ua.reports_to, m.full_name as manager_name, rt.name as role_name,
       (select jsonb_agg(jsonb_build_object('id', i.id, 'item', i.item, 'done_at', i.done_at, 'note', i.note) order by i.sort) from public.hr_checklist_items i where i.profile_id = p.id and i.kind = 'join') as joining,
       (select jsonb_agg(jsonb_build_object('id', i.id, 'item', i.item, 'done_at', i.done_at, 'note', i.note) order by i.sort) from public.hr_checklist_items i where i.profile_id = p.id and i.kind = 'exit') as leaving,
       (select row_to_json(e)::jsonb from public.hr_exits e where e.profile_id = p.id) as exit,
       (select count(*) from public.company_assets a where a.holder_id = p.id and a.status = 'issued') as assets_held
from public.profiles p left join public.user_access ua on ua.user_id = p.id left join public.profiles m on m.id = ua.reports_to
left join public.role_templates rt on rt.id = ua.role_template_id
where public.os_hr_staff() and coalesce(ua.user_type, 'staff') = 'staff';

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Announcements
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.announcements (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  body text not null,
  language text not null default 'en' check (language in ('en', 'hi', 'mr')),
  departments text[] not null default '{}',     -- empty = everyone
  branches text[] not null default '{}',
  needs_agree boolean not null default false,   -- policies: "I have read and agree"
  pinned_until date,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.announcement_reads (
  announcement_id uuid not null references public.announcements(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  read_at timestamptz not null default now(),
  agreed boolean not null default false,
  primary key (announcement_id, profile_id)
);
alter table public.announcements enable row level security;
alter table public.announcement_reads enable row level security;
revoke all on public.announcements, public.announcement_reads from anon, authenticated;

create or replace function public.os_announcement_for(a public.announcements, p_person uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles p left join public.user_access ua on ua.user_id = p.id
                 where p.id = p_person and coalesce(p.is_active, true) and coalesce(ua.user_type, 'staff') = 'staff'
                   and (cardinality(a.departments) = 0 or p.department = any(a.departments) or ua.department_code = any(a.departments))
                   and (cardinality(a.branches) = 0 or p.branch = any(a.branches)));
$$;

create or replace function public.os_announcement_post(p jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare a public.announcements; n int := 0; r record;
begin
  if not (public.os_hr_staff() or public.os_is_top_exec()) then raise exception 'Only HR or the GM post announcements' using errcode = '42501'; end if;
  if nullif(btrim(p->>'title'), '') is null or nullif(btrim(p->>'body'), '') is null then raise exception 'Write a title and the message'; end if;
  insert into public.announcements (title, body, language, departments, branches, needs_agree, pinned_until, created_by)
  values (btrim(p->>'title'), btrim(p->>'body'), coalesce(nullif(p->>'language', ''), 'en'),
    coalesce((select array_agg(x) from jsonb_array_elements_text(p->'departments') x where btrim(x) <> ''), '{}'),
    coalesce((select array_agg(x) from jsonb_array_elements_text(p->'branches') x where btrim(x) <> ''), '{}'),
    coalesce((p->>'needs_agree')::boolean, false), nullif(p->>'pinned_until', '')::date, auth.uid())
  returning * into a;
  for r in select p2.id from public.profiles p2 where public.os_announcement_for(a, p2.id) loop
    perform public.os_notify('hr.announcement', a.title, left(a.body, 140), '/me', r.id, 'announcement', a.id);
    n := n + 1;
  end loop;
  return n;
end;
$$;

create or replace function public.os_announcement_read(p_id uuid, p_agree boolean default false)
returns void language plpgsql security definer set search_path = public as $$
declare a public.announcements;
begin
  select * into a from public.announcements where id = p_id;
  if a.id is null or not public.os_announcement_for(a, auth.uid()) then raise exception 'Not for you'; end if;
  insert into public.announcement_reads (announcement_id, profile_id, agreed) values (p_id, auth.uid(), coalesce(p_agree, false))
  on conflict (announcement_id, profile_id) do update set agreed = announcement_reads.agreed or excluded.agreed;
end;
$$;

create or replace view public.announcement_list as
select a.*, p.full_name as posted_by,
       (select row_to_json(r)::jsonb from public.announcement_reads r where r.announcement_id = a.id and r.profile_id = auth.uid()) as my_read,
       case when public.os_hr_staff() then (select count(*) from public.profiles x where public.os_announcement_for(a, x.id)) end as audience,
       case when public.os_hr_staff() then (select count(*) from public.announcement_reads r where r.announcement_id = a.id) end as reads,
       case when public.os_hr_staff() then (select count(*) from public.announcement_reads r where r.announcement_id = a.id and r.agreed) end as agreed
from public.announcements a left join public.profiles p on p.id = a.created_by
where public.os_hr_staff() or public.os_announcement_for(a, auth.uid());

-- Who has not read an announcement (HR sends a reminder from here).
create or replace function public.os_announcement_unread(p_id uuid)
returns table (profile_id uuid, full_name text, department text) language plpgsql stable security definer set search_path = public as $$
declare a public.announcements;
begin
  if not public.os_hr_staff() then raise exception 'Only HR' using errcode = '42501'; end if;
  select * into a from public.announcements where id = p_id;
  return query select p.id, p.full_name, p.department from public.profiles p
    where public.os_announcement_for(a, p.id) and not exists (select 1 from public.announcement_reads r where r.announcement_id = p_id and r.profile_id = p.id
      and (r.agreed or not a.needs_agree)) order by p.full_name;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Staff purchases and incentives (lists for HR to enter in SalaryBox)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.staff_purchases (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  description text not null,
  qty int not null default 1 check (qty > 0),
  mrp numeric(12,2) not null,
  staff_price numeric(12,2) not null,
  pay_by text not null default 'link' check (pay_by in ('link', 'salary')),
  instalments int not null default 1 check (instalments between 1 and 12),
  status text not null default 'to_approve' check (status in ('to_approve', 'approved', 'declined', 'entered', 'cancelled')),
  decision_note text,
  approved_by uuid references public.profiles(id) on delete set null, approved_at timestamptz,
  entered_by uuid references public.profiles(id) on delete set null, entered_at timestamptz,
  created_at timestamptz not null default now()
);
create table if not exists public.hr_incentives (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles(id) on delete cascade,
  month date not null,
  score numeric(5,1) not null,
  amount numeric(12,2) not null,
  scorecard_id uuid references public.kpi_scorecards(id) on delete set null,
  status text not null default 'to_enter' check (status in ('to_enter', 'entered', 'cancelled')),
  entered_by uuid references public.profiles(id) on delete set null, entered_at timestamptz,
  unique (profile_id, month)
);
alter table public.staff_purchases enable row level security;
alter table public.hr_incentives enable row level security;
revoke all on public.staff_purchases, public.hr_incentives from anon, authenticated;

-- Product search for staff purchases (catalogue items, MRP only), for staff who don't otherwise see the catalogue.
create or replace function public.os_staff_product_search(p_q text)
returns table (id uuid, name text, code text, mrp numeric) language sql stable security definer set search_path = public as $$
  select p.id, p.name, p.code, p.mrp from public.products p
  where public.os_is_staff_user() and p.is_catalogue and not p.archived and p.mrp > 0 and length(btrim(coalesce(p_q, ''))) >= 2
    and (p.name ilike '%' || btrim(p_q) || '%' or p.code ilike '%' || btrim(p_q) || '%')
  order by p.name limit 20;
$$;

create or replace function public.os_staff_purchase_ask(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_mrp numeric; v_name text; v_qty int := greatest(coalesce(nullif(p->>'qty', '')::int, 1), 1);
        v_price numeric; v_used numeric; v_limit numeric := public.os_setting_num('staff_purchase.limit', 100000);
begin
  if not public.os_is_staff_user() then raise exception 'Staff only' using errcode = '42501'; end if;
  if nullif(p->>'product_id', '') is not null then
    select mrp, name into v_mrp, v_name from public.products where id = (p->>'product_id')::uuid;
  else
    v_mrp := nullif(p->>'mrp', '')::numeric; v_name := nullif(btrim(p->>'description'), '');
  end if;
  if v_mrp is null or v_mrp <= 0 or v_name is null then raise exception 'Pick the product (or describe it with its MRP)'; end if;
  v_price := round(v_mrp * v_qty * (1 - public.os_setting_num('staff_purchase.pct_off', 30) / 100.0), 0);
  select coalesce(sum(staff_price), 0) into v_used from public.staff_purchases
  where profile_id = auth.uid() and status in ('to_approve', 'approved', 'entered') and created_at >= date_trunc('year', now() - interval '3 months') + interval '3 months';
  if v_used + v_price > v_limit then raise exception 'This goes over your yearly staff purchase limit (₹% used of ₹%)', to_char(v_used, 'FM99,99,990'), to_char(v_limit, 'FM99,99,990'); end if;
  insert into public.staff_purchases (profile_id, product_id, description, qty, mrp, staff_price, pay_by, instalments)
  values (auth.uid(), nullif(p->>'product_id', '')::uuid, v_name, v_qty, v_mrp * v_qty, v_price, coalesce(nullif(p->>'pay_by', ''), 'link'),
    case when p->>'pay_by' = 'salary' then least(greatest(coalesce(nullif(p->>'instalments', '')::int, 1), 1), 12) else 1 end)
  returning id into v_id;
  perform public.os_notify('hr.staff_purchase', 'Staff purchase: ' || (select full_name from public.profiles where id = auth.uid()), v_name || ' · ₹' || to_char(v_price, 'FM99,99,990'), '/hr/purchases', null, 'staff_purchase', v_id);
  return v_id;
end;
$$;

create or replace function public.os_staff_purchase_decide(p_id uuid, p_step text, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_step in ('approved', 'declined') then
    if not public.os_is_top_exec() then raise exception 'Only the GM approves staff purchases' using errcode = '42501'; end if;
    if p_step = 'declined' and nullif(btrim(p_note), '') is null then raise exception 'Say why'; end if;
    update public.staff_purchases set status = p_step, decision_note = nullif(btrim(p_note), ''), approved_by = auth.uid(), approved_at = now() where id = p_id and status = 'to_approve';
  elsif p_step = 'entered' then
    if not public.os_hr_staff() then raise exception 'Only HR' using errcode = '42501'; end if;
    update public.staff_purchases set status = 'entered', entered_by = auth.uid(), entered_at = now() where id = p_id and status = 'approved';
  elsif p_step = 'cancelled' then
    update public.staff_purchases set status = 'cancelled' where id = p_id and status = 'to_approve' and (profile_id = auth.uid() or public.os_hr_staff());
  else raise exception 'Unknown step';
  end if;
  if not found then raise exception 'This purchase cannot move to that step'; end if;
end;
$$;

-- On the 3rd (sweep) or by HR: incentives for last month from approved scorecards.
create or replace function public.os_incentive_run(p_month date default null)
returns int language plpgsql security definer set search_path = public as $$
declare m date := coalesce(date_trunc('month', p_month)::date, (date_trunc('month', public.os_today()) - interval '1 month')::date); n int;
        v_bands jsonb := coalesce((select value from public.os_settings where key = 'incentive.bands'), '[]');
begin
  if auth.uid() is not null and not public.os_hr_staff() then raise exception 'Only HR' using errcode = '42501'; end if;
  insert into public.hr_incentives (profile_id, month, score, amount, scorecard_id)
  select k.user_id, m, k.score,
         (select (b->>'amount')::numeric from jsonb_array_elements(v_bands) b where k.score >= (b->>'min')::numeric order by (b->>'min')::numeric desc limit 1), k.id
  from public.kpi_scorecards k
  where k.month = m and k.status = 'approved' and k.score is not null
    and exists (select 1 from jsonb_array_elements(v_bands) b where k.score >= (b->>'min')::numeric)
  on conflict (profile_id, month) do nothing;
  get diagnostics n = row_count;
  return n;
end;
$$;

create or replace function public.os_incentive_entered(p_ids uuid[])
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not public.os_hr_staff() then raise exception 'Only HR' using errcode = '42501'; end if;
  update public.hr_incentives set status = 'entered', entered_by = auth.uid(), entered_at = now() where id = any(p_ids) and status = 'to_enter';
  get diagnostics n = row_count;
  return n;
end;
$$;

create or replace view public.staff_purchase_list as
select s.*, p.full_name as person, p.department, ap.full_name as approved_by_name
from public.staff_purchases s join public.profiles p on p.id = s.profile_id left join public.profiles ap on ap.id = s.approved_by
where s.profile_id = auth.uid() or public.os_hr_staff();

create or replace view public.hr_incentive_list as
select i.*, p.full_name as person, p.department, p.employee_id
from public.hr_incentives i join public.profiles p on p.id = i.profile_id
where i.profile_id = auth.uid() or public.os_hr_staff();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 10. Sweep and grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_hr_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare n_prob int := 0; n_inc int := 0; r record;
begin
  for r in select b.profile_id, b.ends_on, p.full_name, ua.reports_to from public.hr_probation b join public.profiles p on p.id = b.profile_id
           left join public.user_access ua on ua.user_id = b.profile_id
           where b.status in ('on', 'extended') and b.ends_on <= public.os_today() + 15 and b.reminded_at is null loop
    perform public.os_notify('hr.probation_due', 'Probation review due: ' || r.full_name, 'Ends ' || to_char(r.ends_on, 'DD Mon'), '/hr/people', r.reports_to, 'probation', r.profile_id);
    update public.hr_probation set reminded_at = now() where profile_id = r.profile_id;
    n_prob := n_prob + 1;
  end loop;
  if extract(day from public.os_today()) = 3 then n_inc := public.os_incentive_run(null); end if;
  return jsonb_build_object('probation', n_prob, 'incentives', n_inc);
end;
$$;

do $$
declare f text;
begin
  foreach f in array array['os_hr_staff()', 'os_hr_can_see(uuid)', 'os_hr_letterhead()', 'os_is_staff_user()', 'os_asset_admin()',
    'os_opening_save(jsonb)', 'os_opening_decide(uuid, boolean, text)', 'os_candidate_save(jsonb)', 'os_candidate_stage(uuid, text, text)',
    'os_interview_save(jsonb)', 'os_offer_make(jsonb)', 'os_offer_decide(uuid, boolean, text)', 'os_offer_send(uuid)',
    'os_hr_start_joining(uuid, uuid)', 'os_hr_check(uuid, boolean, text)', 'os_hr_start_exit(jsonb)', 'os_hr_settle_exit(uuid)',
    'os_probation_decide(uuid, text, text, date)', 'os_jd_save(jsonb)', 'os_jd_request(uuid, uuid)', 'os_jd_sign(uuid, text)', 'os_jd_my_turn(uuid, text)',
    'os_review_open(text, text, uuid[])', 'os_review_save(uuid, jsonb)', 'os_letter_request(text, text)', 'os_hr_letter_raise(uuid, text)', 'os_letter_issue(uuid, text, text)',
    'os_company_asset_save(jsonb)', 'os_company_asset_move(uuid, text, uuid, text, text)', 'os_company_asset_ack(uuid)',
    'os_announcement_post(jsonb)', 'os_announcement_read(uuid, boolean)', 'os_announcement_unread(uuid)',
    'os_staff_purchase_ask(jsonb)', 'os_staff_product_search(text)', 'os_staff_purchase_decide(uuid, text, text)', 'os_incentive_run(date)', 'os_incentive_entered(uuid[])'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
  foreach f in array array['os_offer_view(text)', 'os_offer_answer(text, boolean, text, text)', 'os_hr_sweep()'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;
revoke all on function public.os_announcement_for(public.announcements, uuid) from public, anon;
grant execute on function public.os_announcement_for(public.announcements, uuid) to authenticated;
grant execute on function public.os_incentive_run(date) to service_role;

revoke all on public.job_opening_list, public.candidate_list, public.jd_signing_list, public.jd_document_list, public.hr_review_list,
  public.hr_probation_list, public.hr_people_list, public.hr_letter_list, public.company_asset_list, public.announcement_list,
  public.staff_purchase_list, public.hr_incentive_list from public, anon;
grant select on public.job_opening_list, public.candidate_list, public.jd_signing_list, public.jd_document_list, public.hr_review_list,
  public.hr_probation_list, public.hr_people_list, public.hr_letter_list, public.company_asset_list, public.announcement_list,
  public.staff_purchase_list, public.hr_incentive_list to authenticated;

-- Résumés go to the private os-files bucket under hr/; HR alone may upload and open them.
drop policy if exists "OS files: HR resumes" on storage.objects;
create policy "OS files: HR resumes" on storage.objects for select to authenticated using (bucket_id = 'os-files' and name like 'hr/%' and public.os_hr_staff());
drop policy if exists "OS files: HR resumes upload" on storage.objects;
create policy "OS files: HR resumes upload" on storage.objects for insert to authenticated with check (bucket_id = 'os-files' and name like 'hr/%' and public.os_hr_staff());

insert into supabase_migrations.schema_migrations (version, name) values ('20270110100000', 'phase8a_hr');

-- ═════ 20270111100000_phase8b_office.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270111100000') then raise exception 'Step already run: 20270111100000_phase8b_office.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 8b: Office and admin. Filing and renewal deadlines with proof, a document store with renewal reminders,
-- insurance policies and claims (alert when stock is worth more than the stock policy covers), the factory gate log,
-- approval cover while someone is away (their deputy gets exactly their approval rights, for those dates only),
-- the year-end checklist and year lock, problem reports from any screen, devices, the system health page, and a log
-- for "Ask the ERP". Additive only; SalaryBox tables are only read.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Module, role, settings, alerts, who is office staff
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_modules (code, department_code, name, description, sort) values
  ('office', 'management', 'Office and admin', 'Deadlines, documents, insurance, gate log, year end', 95)
on conflict (code) do nothing;

insert into public.role_templates (code, name, department_code, user_type) values ('security_guard', 'Security Guard', 'operations', 'staff')
on conflict (code) do nothing;

insert into public.role_template_permissions (role_template_id, module_code, action, scope)
select rt.id, 'office', a.action, a.scope
from public.role_templates rt
join (values
  ('admin_exec', 'view', 'all'), ('admin_exec', 'create', 'all'), ('admin_exec', 'edit', 'all'),
  ('factory_admin', 'view', 'all'), ('factory_admin', 'create', 'all'), ('factory_admin', 'edit', 'all'),
  ('accountant', 'view', 'all'), ('accountant', 'edit', 'all'),
  ('hr_manager', 'view', 'all'), ('hr_manager', 'edit', 'all'),
  ('om', 'view', 'all'),
  ('security_guard', 'create', 'plant'), ('stores_keeper', 'create', 'plant'), ('factory_manager', 'create', 'plant'),
  ('gm', 'view', 'all'), ('gm', 'create', 'all'), ('gm', 'edit', 'all'), ('gm', 'approve', 'all'),
  ('md', 'view', 'all'), ('md', 'approve', 'all')
) as a(code, action, scope) on a.code = rt.code
on conflict do nothing;

insert into public.os_feature_flags (key, name, description) values
  ('module_office', 'Office and admin', 'Deadlines, documents, insurance, gate log, approval cover, year end')
on conflict (key) do nothing;

insert into public.os_settings (key, value, description) values
  ('office.remind_days', '[7, 3, 1]', 'Days before a filing deadline to remind its owner'),
  ('office.renew_days', '[30, 15, 7]', 'Days before a document or policy expires to remind its owner'),
  ('office.year_end_items', '["Full physical stock count done and differences posted","Balance confirmations sent to partners and vendors","Replies to balance confirmations checked","Open orders and goods on the way listed at 31 March","Delivered but not invoiced list sent to the CA","Received but not billed list sent to the CA","Fixed assets and company items checked","CA has signed off the year"]', 'Year-end checklist'),
  ('devices.required', 'false', 'When true, staff can use the ERP only on devices the Super Admin has approved'),
  ('ai.ask', '{"model": "claude-opus-5-5", "effort": "low", "enabled": true, "daily_limit": 200, "per_user_daily": 30}', 'Ask the ERP: model and daily limits'),
  ('help.articles', '[{"q":"How do I ask for a letter?","a":"Open My page, choose the letter under Letters, write what it is for and tap Ask HR."},{"q":"How do I report a problem?","a":"Tap Report a problem at the bottom of the menu, write what went wrong and add a screenshot if you can."},{"q":"Who approves when my manager is away?","a":"Their deputy, for the days they are away. You will see who in the alert."}]', 'Short how-to answers used by Ask the ERP')
on conflict (key) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('office.deadline', 'office', 'Filing deadline', 'A filing or payment deadline is coming up', false, 180),
  ('office.deadline_missed', 'office', 'Filing deadline missed', 'A filing or payment deadline has passed without being marked done', true, 181),
  ('office.renewal', 'office', 'Renewal due', 'A document or insurance policy expires soon', false, 182),
  ('office.underinsured', 'office', 'Stock worth more than insured', 'Stock value is above the stock policy''s sum insured', true, 183),
  ('office.returnable_late', 'office', 'Returnable item not back', 'An item that left the gate on a returnable pass is past its return date', false, 184),
  ('office.cover', 'office', 'Approval cover', 'You are covering someone''s approvals', false, 185),
  ('office.problem', 'studio.settings', 'Problem reported', 'Someone reported a problem from a screen', false, 186),
  ('office.device', 'studio.users', 'Device to approve', 'A new device is waiting for approval', false, 187),
  ('office.problem_reply', 'studio.settings', 'Reply to your problem report', 'Your problem report was fixed or answered', false, 188)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('office.deadline', 'owner', null, '{in_app,push}'),
  ('office.deadline_missed', 'owner', null, '{in_app,push}'), ('office.deadline_missed', 'role', 'gm', '{in_app,push,email}'),
  ('office.renewal', 'owner', null, '{in_app,push}'), ('office.renewal', 'role', 'admin_exec', '{in_app}'),
  ('office.underinsured', 'role', 'gm', '{in_app,push}'), ('office.underinsured', 'role', 'accountant', '{in_app}'),
  ('office.returnable_late', 'role', 'admin_exec', '{in_app}'), ('office.returnable_late', 'role', 'factory_admin', '{in_app}'),
  ('office.cover', 'owner', null, '{in_app,push}'),
  ('office.problem', 'role', 'gm', '{in_app}'), ('office.problem', 'role', 'developer', '{in_app}'),
  ('office.device', 'role', 'gm', '{in_app}'), ('office.problem_reply', 'owner', null, '{in_app,push}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

create or replace function public.os_office_staff()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_has_permission('office', 'edit') or public.os_is_top_exec());
$$;
create or replace function public.os_office_viewer()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_has_permission('office', 'view') or public.os_is_top_exec() or public.os_my_role_code() = 'ca_readonly');
$$;
create or replace function public.os_super_or_dev()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.is_super_admin(auth.uid()) or public.os_my_role_code() in ('gm', 'developer'));
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Filing and payment deadlines
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.compliance_rules (
  id uuid primary key default gen_random_uuid(),
  code text unique,
  title text not null,
  kind text not null default 'other' check (kind in ('gst', 'tds', 'pf', 'esi', 'pt', 'job_work', 'roc', 'income_tax', 'licence', 'other')),
  repeat text not null check (repeat in ('monthly', 'quarterly', 'half_yearly', 'yearly', 'once')),
  due_day int not null default 1 check (due_day between 1 and 31),    -- day of the month it falls due
  due_months int[] not null default '{}',                             -- for quarterly / half-yearly / yearly: which months (1–12)
  once_on date,
  owner_role text,                                                    -- role code (accountant, hr_manager, …)
  owner_id uuid references public.profiles(id) on delete set null,    -- a named person instead
  note text,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create table if not exists public.compliance_tasks (
  id uuid primary key default gen_random_uuid(),
  rule_id uuid references public.compliance_rules(id) on delete cascade,
  title text not null,
  period text,                                                        -- e.g. Nov 2026, Q3 2026-27
  due_on date not null,
  owner_id uuid references public.profiles(id) on delete set null,
  status text not null default 'open' check (status in ('open', 'done', 'not_needed')),
  done_at timestamptz, done_by uuid references public.profiles(id) on delete set null,
  reference text, proof_path text, note text,
  reminded int[] not null default '{}',
  created_at timestamptz not null default now(),
  unique (rule_id, due_on)
);
alter table public.compliance_rules enable row level security;
alter table public.compliance_tasks enable row level security;
revoke all on public.compliance_rules, public.compliance_tasks from anon, authenticated;

insert into public.compliance_rules (code, title, kind, repeat, due_day, due_months, owner_role, note) values
  ('gstr1', 'GSTR-1 (sales return)', 'gst', 'monthly', 11, '{}', 'accountant', 'From the CA pack sales register'),
  ('gstr3b', 'GSTR-3B and GST payment', 'gst', 'monthly', 20, '{}', 'accountant', null),
  ('tds_pay', 'TDS payment (challan 281)', 'tds', 'monthly', 7, '{}', 'accountant', 'TDS deducted on bills last month'),
  ('pf', 'PF payment and ECR', 'pf', 'monthly', 15, '{}', 'hr_manager', 'From SalaryBox payroll'),
  ('esi', 'ESI payment', 'esi', 'monthly', 15, '{}', 'hr_manager', 'From SalaryBox payroll'),
  ('pt', 'Professional tax (Maharashtra)', 'pt', 'monthly', 30, '{}', 'hr_manager', null),
  ('tds_q', 'TDS return (24Q / 26Q)', 'tds', 'quarterly', 31, '{1,5,7,10}', 'accountant', 'Q4 is due 31 May'),
  ('itc04', 'ITC-04 (goods sent for job work)', 'job_work', 'half_yearly', 25, '{4,10}', 'accountant', 'From the outside-work challans'),
  ('aoc4', 'AOC-4 (financial statements to ROC)', 'roc', 'yearly', 29, '{10}', 'accountant', 'With the CA'),
  ('mgt7', 'MGT-7 (annual return to ROC)', 'roc', 'yearly', 28, '{11}', 'accountant', 'With the CA'),
  ('itr', 'Company income tax return', 'income_tax', 'yearly', 31, '{10}', 'accountant', 'With the CA')
on conflict (code) do nothing;

-- Next due date of a rule on or after a day (due day capped at the month's last day).
create or replace function public.os_compliance_next(r public.compliance_rules, p_from date)
returns date language plpgsql immutable as $$
declare m date := date_trunc('month', p_from)::date; d date; i int := 0;
begin
  if r.repeat = 'once' then return case when r.once_on >= p_from then r.once_on end; end if;
  while i < 25 loop
    if r.repeat = 'monthly' or extract(month from m)::int = any(r.due_months) then
      d := least(m + (r.due_day - 1), (m + interval '1 month' - interval '1 day')::date);
      if d >= p_from then return d; end if;
    end if;
    m := (m + interval '1 month')::date; i := i + 1;
  end loop;
  return null;
end;
$$;

create or replace function public.os_compliance_owner(r public.compliance_rules)
returns uuid language sql stable security definer set search_path = public as $$
  select coalesce(r.owner_id, (select ua.user_id from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
                               where rt.code = r.owner_role and ua.is_active order by ua.user_id limit 1));
$$;

-- Make the tasks for the next 45 days (sweep, or on saving a rule).
create or replace function public.os_compliance_plan()
returns int language plpgsql security definer set search_path = public as $$
declare r public.compliance_rules; d date; n int := 0; c int;
begin
  for r in select * from public.compliance_rules where active loop
    d := public.os_compliance_next(r, public.os_today() - 31);
    while d is not null and d <= public.os_today() + 45 loop
      insert into public.compliance_tasks (rule_id, title, period, due_on, owner_id)
      values (r.id, r.title, case when r.repeat = 'monthly' then to_char(d - interval '1 month', 'Mon YYYY') when r.repeat = 'yearly' then 'FY ' || public.os_fy_of((d - interval '8 months')::date) else 'due ' || to_char(d, 'Mon YYYY') end, d, public.os_compliance_owner(r))
      on conflict (rule_id, due_on) do nothing;
      get diagnostics c = row_count; n := n + c;
      d := public.os_compliance_next(r, d + 1);
    end loop;
  end loop;
  return n;
end;
$$;

create or replace function public.os_compliance_rule_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_office_staff() then raise exception 'Only office staff keep the deadlines' using errcode = '42501'; end if;
  if nullif(btrim(p->>'title'), '') is null then raise exception 'Name the deadline'; end if;
  if coalesce(p->>'repeat', '') not in ('monthly', 'quarterly', 'half_yearly', 'yearly', 'once') then raise exception 'Pick how often'; end if;
  if p->>'repeat' = 'once' and nullif(p->>'once_on', '') is null then raise exception 'Pick the date'; end if;
  if p->>'repeat' in ('quarterly', 'half_yearly', 'yearly') and coalesce(jsonb_array_length(p->'due_months'), 0) = 0 then raise exception 'Pick the months it falls due'; end if;
  if v_id is null then
    insert into public.compliance_rules (title, kind, repeat, due_day, due_months, once_on, owner_role, owner_id, note)
    values (btrim(p->>'title'), coalesce(nullif(p->>'kind', ''), 'other'), p->>'repeat', coalesce(nullif(p->>'due_day', '')::int, 1),
      coalesce((select array_agg(x::int) from jsonb_array_elements_text(p->'due_months') x), '{}'), nullif(p->>'once_on', '')::date,
      nullif(p->>'owner_role', ''), nullif(p->>'owner_id', '')::uuid, nullif(btrim(p->>'note'), ''))
    returning id into v_id;
  else
    update public.compliance_rules set title = btrim(p->>'title'), kind = coalesce(nullif(p->>'kind', ''), kind), repeat = p->>'repeat',
      due_day = coalesce(nullif(p->>'due_day', '')::int, due_day), due_months = coalesce((select array_agg(x::int) from jsonb_array_elements_text(p->'due_months') x), '{}'),
      once_on = nullif(p->>'once_on', '')::date, owner_role = nullif(p->>'owner_role', ''), owner_id = nullif(p->>'owner_id', '')::uuid,
      note = nullif(btrim(p->>'note'), ''), active = coalesce((p->>'active')::boolean, active)
    where id = v_id;
    delete from public.compliance_tasks where rule_id = v_id and status = 'open' and due_on > public.os_today();
  end if;
  perform public.os_compliance_plan();
  return v_id;
end;
$$;

-- Mark done (with the challan / acknowledgement number or a file) or not needed this time.
create or replace function public.os_compliance_done(p_id uuid, p_status text, p_reference text default null, p_proof text default null, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare t public.compliance_tasks;
begin
  select * into t from public.compliance_tasks where id = p_id;
  if t.id is null then raise exception 'Not found'; end if;
  if not (public.os_office_staff() or t.owner_id = auth.uid()) then raise exception 'Only the owner or office staff' using errcode = '42501'; end if;
  if p_status = 'done' and nullif(btrim(p_reference), '') is null and nullif(p_proof, '') is null then
    raise exception 'Add the challan or acknowledgement number, or attach the proof';
  end if;
  if p_status = 'not_needed' and nullif(btrim(p_note), '') is null then raise exception 'Say why it is not needed'; end if;
  if p_status not in ('done', 'not_needed', 'open') then raise exception 'Unknown status'; end if;
  update public.compliance_tasks set status = p_status, done_at = case when p_status = 'open' then null else now() end,
    done_by = case when p_status = 'open' then null else auth.uid() end, reference = coalesce(nullif(btrim(p_reference), ''), reference),
    proof_path = coalesce(nullif(p_proof, ''), proof_path), note = coalesce(nullif(btrim(p_note), ''), note)
  where id = p_id;
end;
$$;

create or replace view public.compliance_task_list as
select t.*, r.kind, r.repeat, r.note as rule_note, o.full_name as owner_name, d.full_name as done_by_name, (t.due_on - public.os_today()) as days_left
from public.compliance_tasks t left join public.compliance_rules r on r.id = t.rule_id
left join public.profiles o on o.id = t.owner_id left join public.profiles d on d.id = t.done_by
where public.os_office_viewer() or t.owner_id = auth.uid();

create or replace view public.compliance_rule_list as
select r.*, o.full_name as owner_name, rt.name as owner_role_name
from public.compliance_rules r left join public.profiles o on o.id = r.owner_id left join public.role_templates rt on rt.code = r.owner_role
where public.os_office_viewer();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Document store and insurance
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.vault_documents (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  kind text not null default 'other' check (kind in ('lease', 'licence', 'registration', 'agreement', 'amc', 'trademark', 'certificate', 'other')),
  party text,
  number text,
  starts_on date, expires_on date,
  owner_id uuid references public.profiles(id) on delete set null,
  access text not null default 'office' check (access in ('office', 'management')),   -- management = GM/MD only
  file_path text,
  note text,
  reminded int[] not null default '{}',
  archived boolean not null default false,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.insurance_policies (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('fire', 'stock', 'transit', 'staff_accident', 'machinery', 'vehicle', 'liability', 'other')),
  insurer text not null,
  policy_no text not null,
  covers text,
  sum_insured numeric(14,2) not null check (sum_insured >= 0),
  premium numeric(12,2),
  starts_on date not null, ends_on date not null check (ends_on > starts_on),
  agent text,
  file_path text,
  owner_id uuid references public.profiles(id) on delete set null,
  reminded int[] not null default '{}',
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (insurer, policy_no)
);
create table if not exists public.insurance_claims (
  id uuid primary key default gen_random_uuid(),
  policy_id uuid not null references public.insurance_policies(id) on delete restrict,
  incident_on date not null,
  what text not null,
  loss_amount numeric(14,2) not null check (loss_amount >= 0),
  ticket_id uuid,                                    -- after-sales ticket for transit damage, when there is one
  order_id uuid references public.orders(id) on delete set null,
  status text not null default 'intimated' check (status in ('intimated', 'survey', 'documents', 'settled', 'rejected', 'withdrawn')),
  claim_no text,
  settled_amount numeric(14,2),
  note text,
  updated_at timestamptz not null default now(),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.vault_documents enable row level security;
alter table public.insurance_policies enable row level security;
alter table public.insurance_claims enable row level security;
revoke all on public.vault_documents, public.insurance_policies, public.insurance_claims from anon, authenticated;

create or replace function public.os_vault_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_office_staff() then raise exception 'Only office staff keep documents' using errcode = '42501'; end if;
  if nullif(btrim(p->>'title'), '') is null then raise exception 'Name the document'; end if;
  if coalesce(p->>'access', 'office') = 'management' and not public.os_is_top_exec() then raise exception 'Only the GM or MD can keep a management-only document' using errcode = '42501'; end if;
  if v_id is null then
    insert into public.vault_documents (title, kind, party, number, starts_on, expires_on, owner_id, access, file_path, note, created_by)
    values (btrim(p->>'title'), coalesce(nullif(p->>'kind', ''), 'other'), nullif(btrim(p->>'party'), ''), nullif(btrim(p->>'number'), ''),
      nullif(p->>'starts_on', '')::date, nullif(p->>'expires_on', '')::date, coalesce(nullif(p->>'owner_id', '')::uuid, auth.uid()),
      coalesce(nullif(p->>'access', ''), 'office'), nullif(p->>'file_path', ''), nullif(btrim(p->>'note'), ''), auth.uid())
    returning id into v_id;
  else
    update public.vault_documents set title = btrim(p->>'title'), kind = coalesce(nullif(p->>'kind', ''), kind), party = nullif(btrim(p->>'party'), ''),
      number = nullif(btrim(p->>'number'), ''), starts_on = nullif(p->>'starts_on', '')::date, expires_on = nullif(p->>'expires_on', '')::date,
      owner_id = coalesce(nullif(p->>'owner_id', '')::uuid, owner_id), file_path = coalesce(nullif(p->>'file_path', ''), file_path),
      note = nullif(btrim(p->>'note'), ''), archived = coalesce((p->>'archived')::boolean, archived),
      reminded = case when expires_on is distinct from nullif(p->>'expires_on', '')::date then '{}' else reminded end
    where id = v_id and (access = 'office' or public.os_is_top_exec());
  end if;
  return v_id;
end;
$$;

create or replace function public.os_policy_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_office_staff() then raise exception 'Only office staff keep policies' using errcode = '42501'; end if;
  if nullif(btrim(p->>'insurer'), '') is null or nullif(btrim(p->>'policy_no'), '') is null then raise exception 'Enter the insurer and policy number'; end if;
  if nullif(p->>'starts_on', '') is null or nullif(p->>'ends_on', '') is null or nullif(p->>'sum_insured', '') is null then raise exception 'Enter the dates and the sum insured'; end if;
  if v_id is null then
    insert into public.insurance_policies (kind, insurer, policy_no, covers, sum_insured, premium, starts_on, ends_on, agent, file_path, owner_id, created_by)
    values (coalesce(nullif(p->>'kind', ''), 'other'), btrim(p->>'insurer'), btrim(p->>'policy_no'), nullif(btrim(p->>'covers'), ''), (p->>'sum_insured')::numeric,
      nullif(p->>'premium', '')::numeric, (p->>'starts_on')::date, (p->>'ends_on')::date, nullif(btrim(p->>'agent'), ''), nullif(p->>'file_path', ''),
      coalesce(nullif(p->>'owner_id', '')::uuid, auth.uid()), auth.uid())
    returning id into v_id;
  else
    update public.insurance_policies set kind = coalesce(nullif(p->>'kind', ''), kind), insurer = btrim(p->>'insurer'), policy_no = btrim(p->>'policy_no'),
      covers = nullif(btrim(p->>'covers'), ''), sum_insured = (p->>'sum_insured')::numeric, premium = nullif(p->>'premium', '')::numeric,
      starts_on = (p->>'starts_on')::date, reminded = case when ends_on <> (p->>'ends_on')::date then '{}' else reminded end, ends_on = (p->>'ends_on')::date,
      agent = nullif(btrim(p->>'agent'), ''), file_path = coalesce(nullif(p->>'file_path', ''), file_path)
    where id = v_id;
  end if;
  return v_id;
exception when unique_violation then raise exception 'This policy number is already recorded';
end;
$$;

create or replace function public.os_claim_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_status text := coalesce(nullif(p->>'status', ''), 'intimated');
begin
  if not public.os_office_staff() then raise exception 'Only office staff handle claims' using errcode = '42501'; end if;
  if v_status = 'settled' and nullif(p->>'settled_amount', '') is null then raise exception 'Enter the amount the insurer paid'; end if;
  if v_id is null then
    if nullif(p->>'policy_id', '') is null or nullif(btrim(p->>'what'), '') is null or nullif(p->>'incident_on', '') is null then raise exception 'Pick the policy, the date and what happened'; end if;
    if not exists (select 1 from public.insurance_policies where id = (p->>'policy_id')::uuid and (p->>'incident_on')::date between starts_on and ends_on) then
      raise exception 'The policy was not running on that date';
    end if;
    insert into public.insurance_claims (policy_id, incident_on, what, loss_amount, ticket_id, order_id, status, claim_no, note, created_by)
    values ((p->>'policy_id')::uuid, (p->>'incident_on')::date, btrim(p->>'what'), coalesce(nullif(p->>'loss_amount', '')::numeric, 0),
      nullif(p->>'ticket_id', '')::uuid, nullif(p->>'order_id', '')::uuid, v_status, nullif(btrim(p->>'claim_no'), ''), nullif(btrim(p->>'note'), ''), auth.uid())
    returning id into v_id;
  else
    update public.insurance_claims set status = v_status, claim_no = coalesce(nullif(btrim(p->>'claim_no'), ''), claim_no),
      settled_amount = coalesce(nullif(p->>'settled_amount', '')::numeric, settled_amount), note = coalesce(nullif(btrim(p->>'note'), ''), note), updated_at = now()
    where id = v_id;
  end if;
  return v_id;
end;
$$;

-- Stock at average buying price against the running stock policies.
create or replace function public.os_stock_cover()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'stock_value', (select round(coalesce(sum(s.qty * coalesce(c.avg_cost, 0)), 0)) from public.stock_on_hand s left join public.stock_item_costs c on c.item_id = s.item_id),
    'sum_insured', (select coalesce(sum(sum_insured), 0) from public.insurance_policies where kind = 'stock' and public.os_today() between starts_on and ends_on));
$$;

create or replace view public.vault_document_list as
select d.*, o.full_name as owner_name, (d.expires_on - public.os_today()) as days_left
from public.vault_documents d left join public.profiles o on o.id = d.owner_id
where public.os_office_viewer() and (d.access = 'office' or public.os_is_top_exec());

create or replace view public.insurance_policy_list as
select p.*, o.full_name as owner_name, (p.ends_on - public.os_today()) as days_left,
       public.os_today() between p.starts_on and p.ends_on as running,
       (select count(*) from public.insurance_claims c where c.policy_id = p.id and c.status not in ('settled', 'rejected', 'withdrawn')) as open_claims
from public.insurance_policies p left join public.profiles o on o.id = p.owner_id
where public.os_office_viewer();

create or replace view public.insurance_claim_list as
select c.*, p.insurer, p.policy_no, p.kind as policy_kind, o.number as order_number
from public.insurance_claims c join public.insurance_policies p on p.id = c.policy_id left join public.orders o on o.id = c.order_id
where public.os_office_viewer();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Factory gate log
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.gate_entries (
  id uuid primary key default gen_random_uuid(),
  plant_id uuid references public.plants(id) on delete set null,
  direction text not null check (direction in ('in', 'out')),
  kind text not null check (kind in ('visitor', 'vendor_vehicle', 'transporter', 'material', 'other')),
  name text not null,
  phone text,
  company text,
  vehicle_no text,
  meeting text,                                      -- whom they meet
  purpose text,
  reference text,                                    -- PO, challan, dispatch or gate pass number
  items text,
  returnable boolean not null default false,
  return_due date,
  returned_at timestamptz,
  photo_path text,
  at timestamptz not null default now(),
  left_at timestamptz,
  reminded_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null
);
create index if not exists gate_entries_at on public.gate_entries (at desc);
alter table public.gate_entries enable row level security;
revoke all on public.gate_entries from anon, authenticated;

create or replace function public.os_gate_can()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_has_permission('office', 'create') or public.os_is_top_exec());
$$;

create or replace function public.os_gate_add(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if not public.os_gate_can() then raise exception 'Only security, stores or admin record the gate' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Enter the name'; end if;
  if coalesce((p->>'returnable')::boolean, false) and nullif(p->>'return_due', '') is null then raise exception 'Enter when it comes back'; end if;
  insert into public.gate_entries (plant_id, direction, kind, name, phone, company, vehicle_no, meeting, purpose, reference, items, returnable, return_due, photo_path, created_by)
  values (coalesce(nullif(p->>'plant_id', '')::uuid, (select plant_ids[1] from public.user_access where user_id = auth.uid()), (select id from public.plants order by code limit 1)),
    coalesce(nullif(p->>'direction', ''), 'in'), coalesce(nullif(p->>'kind', ''), 'visitor'), btrim(p->>'name'), nullif(btrim(p->>'phone'), ''),
    nullif(btrim(p->>'company'), ''), nullif(upper(regexp_replace(coalesce(p->>'vehicle_no', ''), '\s', '', 'g')), ''), nullif(btrim(p->>'meeting'), ''),
    nullif(btrim(p->>'purpose'), ''), nullif(btrim(p->>'reference'), ''), nullif(btrim(p->>'items'), ''),
    coalesce((p->>'returnable')::boolean, false), nullif(p->>'return_due', '')::date, nullif(p->>'photo_path', ''), auth.uid())
  returning id into v_id;
  return v_id;
end;
$$;

-- left (visitor or vehicle went out) / returned (returnable item came back)
create or replace function public.os_gate_mark(p_id uuid, p_what text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_gate_can() then raise exception 'Only security, stores or admin' using errcode = '42501'; end if;
  if p_what = 'left' then update public.gate_entries set left_at = now() where id = p_id and left_at is null;
  elsif p_what = 'returned' then update public.gate_entries set returned_at = now() where id = p_id and returnable and returned_at is null;
  else raise exception 'Unknown step'; end if;
  if not found then raise exception 'Already marked'; end if;
end;
$$;

-- The guard sees today's entries; office staff see everything. Phone numbers only for office staff.
create or replace view public.gate_entry_list as
select g.id, g.plant_id, pl.name as plant_name, g.direction, g.kind, g.name,
       case when public.os_office_viewer() then g.phone else regexp_replace(coalesce(g.phone, ''), '\d(?=\d{4})', '•', 'g') end as phone,
       g.company, g.vehicle_no, g.meeting, g.purpose, g.reference, g.items, g.returnable, g.return_due, g.returned_at, g.photo_path, g.at, g.left_at,
       c.full_name as recorded_by
from public.gate_entries g left join public.plants pl on pl.id = g.plant_id left join public.profiles c on c.id = g.created_by
where public.os_office_viewer() or (public.os_gate_can() and (g.at >= public.os_today() - 1 or (g.returnable and g.returned_at is null)));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Approval cover
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.approval_deputies (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  deputy_id uuid not null references public.profiles(id) on delete cascade,
  auto_on_leave boolean not null default true,
  updated_at timestamptz not null default now(),
  check (user_id <> deputy_id)
);
create table if not exists public.approval_covers (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,      -- who is away
  deputy_id uuid not null references public.profiles(id) on delete cascade,
  starts_on date not null, ends_on date not null check (ends_on >= starts_on),
  reason text,
  source text not null default 'manual' check (source in ('manual', 'leave')),
  leave_id uuid,
  status text not null default 'active' check (status in ('active', 'ended', 'cancelled')),
  override_ids uuid[] not null default '{}',
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  check (user_id <> deputy_id)
);
create unique index if not exists approval_covers_leave on public.approval_covers (leave_id) where leave_id is not null;
alter table public.approval_deputies enable row level security;
alter table public.approval_covers enable row level security;
revoke all on public.approval_deputies, public.approval_covers from anon, authenticated;

-- Give the deputy the away person's approval rights as expiring overrides (never more than that person has).
create or replace function public.os_cover_apply(p_cover uuid)
returns int language plpgsql security definer set search_path = public as $$
declare c public.approval_covers; ids uuid[] := '{}'; v uuid; r record;
begin
  select * into c from public.approval_covers where id = p_cover;
  if c.id is null or c.status <> 'active' then return 0; end if;
  for r in
    select p.module_code, p.scope from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id and rt.is_active
    join public.role_template_permissions p on p.role_template_id = rt.id
    where ua.user_id = c.user_id and ua.is_active and p.action = 'approve'
      and not public.os_has_permission(p.module_code, 'approve', c.deputy_id)
  loop
    insert into public.user_permission_overrides (user_id, module_code, action, effect, scope, reason, expires_at, created_by)
    values (c.deputy_id, r.module_code, 'approve', 'grant', r.scope,
      'Covering approvals for ' || (select full_name from public.profiles where id = c.user_id) || ' until ' || to_char(c.ends_on, 'DD Mon'),
      (c.ends_on + 1)::timestamp at time zone 'Asia/Kolkata', coalesce(auth.uid(), c.created_by))
    returning id into v;
    ids := ids || v;
  end loop;
  update public.approval_covers set override_ids = override_ids || ids where id = c.id;
  return coalesce(array_length(ids, 1), 0);
end;
$$;

create or replace function public.os_cover_add(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_user uuid := coalesce(nullif(p->>'user_id', '')::uuid, auth.uid()); v_dep uuid := nullif(p->>'deputy_id', '')::uuid;
        v_role text; v_dep_role text; v_from date := coalesce(nullif(p->>'starts_on', '')::date, public.os_today()); v_to date := nullif(p->>'ends_on', '')::date;
begin
  if auth.uid() is not null and v_user <> auth.uid() and not (public.os_is_top_exec() or public.os_has_permission('studio.users', 'edit')) then
    raise exception 'Set cover for yourself, or ask the GM' using errcode = '42501';
  end if;
  if v_dep is null or v_to is null then raise exception 'Pick the deputy and the last day'; end if;
  if v_dep = v_user then raise exception 'Pick someone else'; end if;
  if v_to < v_from or v_to > v_from + 60 then raise exception 'Cover can run up to 60 days'; end if;
  v_role := public.os_my_role_code(v_user); v_dep_role := public.os_my_role_code(v_dep);
  if v_role = 'md' and coalesce(v_dep_role, '') <> 'gm' then raise exception 'Only the GM can cover the MD''s approvals'; end if;
  if v_role = 'gm' and coalesce(v_dep_role, '') <> 'md' then raise exception 'Only the MD can cover the GM''s approvals'; end if;
  if coalesce((select user_type from public.user_access where user_id = v_dep), 'staff') <> 'staff' then raise exception 'The deputy must be staff'; end if;
  insert into public.approval_covers (user_id, deputy_id, starts_on, ends_on, reason, source, leave_id, created_by)
  values (v_user, v_dep, v_from, v_to, nullif(btrim(p->>'reason'), ''), coalesce(nullif(p->>'source', ''), 'manual'), nullif(p->>'leave_id', '')::uuid, coalesce(auth.uid(), v_user))
  returning id into v_id;
  if v_from <= public.os_today() then perform public.os_cover_apply(v_id); end if;
  perform public.os_notify('office.cover', 'You are covering approvals for ' || (select full_name from public.profiles where id = v_user),
    to_char(v_from, 'DD Mon') || ' to ' || to_char(v_to, 'DD Mon'), '/office/cover', v_dep, 'approval_cover', v_id);
  return v_id;
end;
$$;

create or replace function public.os_cover_cancel(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare c public.approval_covers;
begin
  select * into c from public.approval_covers where id = p_id;
  if c.id is null or c.status <> 'active' then raise exception 'Not active'; end if;
  if not (c.user_id = auth.uid() or c.created_by = auth.uid() or public.os_is_top_exec()) then raise exception 'Not yours' using errcode = '42501'; end if;
  delete from public.user_permission_overrides where id = any(c.override_ids);
  update public.approval_covers set status = 'cancelled' where id = p_id;
end;
$$;

create or replace function public.os_deputy_set(p_deputy uuid, p_auto boolean default true)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_deputy is null then delete from public.approval_deputies where user_id = auth.uid(); return; end if;
  if p_deputy = auth.uid() then raise exception 'Pick someone else'; end if;
  insert into public.approval_deputies (user_id, deputy_id, auto_on_leave) values (auth.uid(), p_deputy, coalesce(p_auto, true))
  on conflict (user_id) do update set deputy_id = excluded.deputy_id, auto_on_leave = excluded.auto_on_leave, updated_at = now();
end;
$$;

-- Daily: start covers whose day has come, end finished ones, and make covers from approved leave in SalaryBox.
create or replace function public.os_cover_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; n_new int := 0; n_start int := 0; n_end int := 0;
begin
  for r in select l.id, l.user_id, l.start_date, l.end_date, d.deputy_id from public.leave_requests l
           join public.approval_deputies d on d.user_id = l.user_id and d.auto_on_leave
           where l.status = 'Approved' and l.end_date >= public.os_today() and l.start_date <= public.os_today() + 7
             and exists (select 1 from public.user_access ua join public.role_template_permissions p on p.role_template_id = ua.role_template_id
                         where ua.user_id = l.user_id and ua.is_active and p.action = 'approve')
             and not exists (select 1 from public.approval_covers c where c.leave_id = l.id) loop
    begin
      perform public.os_cover_add(jsonb_build_object('user_id', r.user_id, 'deputy_id', r.deputy_id, 'starts_on', greatest(r.start_date, public.os_today()),
        'ends_on', r.end_date, 'reason', 'On leave', 'source', 'leave', 'leave_id', r.id));
      n_new := n_new + 1;
    exception when others then null;   -- e.g. a GM whose deputy is not the MD: skipped, they set cover by hand
    end;
  end loop;
  for r in select id from public.approval_covers where status = 'active' and starts_on <= public.os_today() and override_ids = '{}' loop
    if public.os_cover_apply(r.id) > 0 then n_start := n_start + 1; end if;
  end loop;
  for r in select id, override_ids from public.approval_covers where status = 'active' and ends_on < public.os_today() loop
    delete from public.user_permission_overrides where id = any(r.override_ids);
    update public.approval_covers set status = 'ended' where id = r.id;
    n_end := n_end + 1;
  end loop;
  return jsonb_build_object('new', n_new, 'started', n_start, 'ended', n_end);
end;
$$;

create or replace view public.approval_cover_list as
select c.id, c.user_id, u.full_name as person, c.deputy_id, d.full_name as deputy, c.starts_on, c.ends_on, c.reason, c.source, c.status,
       coalesce(array_length(c.override_ids, 1), 0) as rights, c.created_at
from public.approval_covers c join public.profiles u on u.id = c.user_id join public.profiles d on d.id = c.deputy_id
where c.user_id = auth.uid() or c.deputy_id = auth.uid() or public.os_is_top_exec() or public.os_has_permission('studio.users', 'edit');

create or replace view public.my_deputy as
select d.user_id, d.deputy_id, p.full_name as deputy, d.auto_on_leave from public.approval_deputies d join public.profiles p on p.id = d.deputy_id
where d.user_id = auth.uid();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Year end and year lock
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.year_end_items (
  id uuid primary key default gen_random_uuid(),
  fy text not null,                                  -- 2026-27
  sort int not null default 0,
  item text not null,
  done_at timestamptz, done_by uuid references public.profiles(id) on delete set null, note text,
  unique (fy, item)
);
create table if not exists public.fy_locks (
  fy text primary key,
  ends_on date not null,
  locked_at timestamptz, locked_by uuid references public.profiles(id) on delete set null,
  reopened_at timestamptz, reopened_by uuid references public.profiles(id) on delete set null, reopen_reason text
);
alter table public.year_end_items enable row level security;
alter table public.fy_locks enable row level security;
revoke all on public.year_end_items, public.fy_locks from anon, authenticated;

create or replace function public.os_fy_of(d date)
returns text language sql immutable as $$
  select case when extract(month from d) >= 4 then extract(year from d)::int || '-' || lpad(((extract(year from d)::int + 1) % 100)::text, 2, '0')
              else (extract(year from d)::int - 1) || '-' || lpad((extract(year from d)::int % 100)::text, 2, '0') end;
$$;

create or replace function public.os_year_end_start(p_fy text)
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not (public.os_has_permission('accounts', 'edit') or public.os_is_top_exec()) then raise exception 'Accounts or the GM' using errcode = '42501'; end if;
  if p_fy !~ '^\d{4}-\d{2}$' then raise exception 'Write the year like 2026-27'; end if;
  insert into public.year_end_items (fy, sort, item)
  select p_fy, ord, x from jsonb_array_elements_text((select value from public.os_settings where key = 'office.year_end_items')) with ordinality t(x, ord)
  on conflict do nothing;
  get diagnostics n = row_count;
  insert into public.fy_locks (fy, ends_on) values (p_fy, make_date(left(p_fy, 4)::int + 1, 3, 31)) on conflict do nothing;
  return n;
end;
$$;

create or replace function public.os_year_end_tick(p_id uuid, p_done boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.os_has_permission('accounts', 'edit') or public.os_is_top_exec()) then raise exception 'Accounts or the GM' using errcode = '42501'; end if;
  update public.year_end_items set done_at = case when p_done then now() end, done_by = case when p_done then auth.uid() end,
    note = coalesce(nullif(btrim(p_note), ''), note) where id = p_id
    and not exists (select 1 from public.fy_locks l where l.fy = year_end_items.fy and l.locked_at is not null and l.reopened_at is null);
end;
$$;

-- Lock: only after every item is ticked (the last one is the CA's sign-off). Super Admin can reopen with a reason.
create or replace function public.os_year_lock(p_fy text, p_lock boolean, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_lock then
    if not public.os_is_top_exec() then raise exception 'Only the GM or MD lock the year' using errcode = '42501'; end if;
    if exists (select 1 from public.year_end_items where fy = p_fy and done_at is null) or not exists (select 1 from public.year_end_items where fy = p_fy) then
      raise exception 'Finish the year-end checklist first';
    end if;
    update public.fy_locks set locked_at = now(), locked_by = auth.uid(), reopened_at = null, reopened_by = null, reopen_reason = null where fy = p_fy;
  else
    if not public.is_super_admin(auth.uid()) then raise exception 'Only the Super Admin reopens a year' using errcode = '42501'; end if;
    if nullif(btrim(p_reason), '') is null then raise exception 'Say why'; end if;
    update public.fy_locks set reopened_at = now(), reopened_by = auth.uid(), reopen_reason = btrim(p_reason) where fy = p_fy and locked_at is not null;
  end if;
end;
$$;

create or replace function public.os_date_locked(d date)
returns boolean language sql stable security definer set search_path = public as $$
  select d is not null and exists (select 1 from public.fy_locks l where l.fy = public.os_fy_of(d) and l.locked_at is not null and l.reopened_at is null);
$$;

-- Guard money documents dated in a locked year (new rows, or changes to rows dated there).
create or replace function public.os_fy_guard()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_new date; v_old date; col text := tg_argv[0];
begin
  v_new := (to_jsonb(new) ->> col)::date;
  if tg_op = 'UPDATE' then v_old := (to_jsonb(old) ->> col)::date; end if;
  if public.os_date_locked(v_new) or public.os_date_locked(v_old) then
    raise exception 'That date is in a closed year (%). Ask the Super Admin to reopen it.', public.os_fy_of(coalesce(v_new, v_old));
  end if;
  return new;
end;
$$;
do $$
declare t record;
begin
  for t in select * from (values ('invoices', 'invoice_date'), ('vendor_bills', 'bill_date'), ('vendor_payments', 'paid_on'),
                                 ('credit_notes', 'note_date'), ('debit_notes', 'note_date'), ('order_payments', 'received_on'), ('cash_closings', 'day')) v(tbl, col) loop
    execute format('drop trigger if exists fy_guard on public.%I', t.tbl);
    execute format('create trigger fy_guard before insert or update on public.%I for each row execute function public.os_fy_guard(%L)', t.tbl, t.col);
  end loop;
end $$;

create or replace view public.year_end_list as
select i.*, d.full_name as done_by_name, l.locked_at, l.reopened_at, l.reopen_reason, lb.full_name as locked_by_name
from public.year_end_items i left join public.profiles d on d.id = i.done_by left join public.fy_locks l on l.fy = i.fy left join public.profiles lb on lb.id = l.locked_by
where public.os_has_permission('accounts', 'view') or public.os_is_top_exec() or public.os_my_role_code() = 'ca_readonly';

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Problem reports, devices, job runs, Ask the ERP log, system health
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.problem_reports (
  id uuid primary key default gen_random_uuid(),
  reported_by uuid references public.profiles(id) on delete set null,
  page text,
  note text not null,
  screenshot_path text,
  device text,
  status text not null default 'new' check (status in ('new', 'seen', 'fixed', 'wont_fix')),
  reply text,
  handled_by uuid references public.profiles(id) on delete set null, handled_at timestamptz,
  created_at timestamptz not null default now()
);
create table if not exists public.os_devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  device_hash text not null,
  label text,
  user_agent text,
  status text not null default 'pending' check (status in ('pending', 'approved', 'blocked')),
  first_seen timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  decided_by uuid references public.profiles(id) on delete set null, decided_at timestamptz,
  unique (user_id, device_hash)
);
create table if not exists public.os_job_runs (
  id bigserial primary key,
  job text not null,
  ran_at timestamptz not null default now(),
  ok boolean not null,
  result jsonb
);
create index if not exists os_job_runs_job on public.os_job_runs (job, ran_at desc);
create table if not exists public.ask_log (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references public.profiles(id) on delete set null,
  question text not null,
  answer text,
  views_used text[] not null default '{}',
  ok boolean not null default true,
  helpful boolean,
  created_at timestamptz not null default now()
);
alter table public.problem_reports enable row level security;
alter table public.os_devices enable row level security;
alter table public.os_job_runs enable row level security;
alter table public.ask_log enable row level security;
revoke all on public.problem_reports, public.os_devices, public.os_job_runs, public.ask_log from anon, authenticated;

create or replace function public.os_problem_report(p_page text, p_note text, p_screenshot text default null, p_device text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if auth.uid() is null then raise exception 'Sign in first' using errcode = '42501'; end if;
  if nullif(btrim(p_note), '') is null then raise exception 'Write what went wrong'; end if;
  if (select count(*) from public.problem_reports where reported_by = auth.uid() and created_at > now() - interval '1 hour') >= 10 then
    raise exception 'Too many reports in an hour; please wait a little';
  end if;
  insert into public.problem_reports (reported_by, page, note, screenshot_path, device)
  values (auth.uid(), left(p_page, 300), left(btrim(p_note), 4000), nullif(p_screenshot, ''), left(p_device, 300)) returning id into v_id;
  perform public.os_notify('office.problem', 'Problem reported: ' || coalesce((select full_name from public.profiles where id = auth.uid()), ''),
    left(btrim(p_note), 140), '/studio/health', null, 'problem_report', v_id);
  return v_id;
end;
$$;

create or replace function public.os_problem_handle(p_id uuid, p_status text, p_reply text default null)
returns void language plpgsql security definer set search_path = public as $$
declare r public.problem_reports;
begin
  if not public.os_super_or_dev() then raise exception 'Only the Super Admin or developer' using errcode = '42501'; end if;
  if p_status not in ('seen', 'fixed', 'wont_fix') then raise exception 'Unknown status'; end if;
  update public.problem_reports set status = p_status, reply = coalesce(nullif(btrim(p_reply), ''), reply), handled_by = auth.uid(), handled_at = now()
  where id = p_id returning * into r;
  if r.id is null then raise exception 'Not found'; end if;
  if p_status in ('fixed', 'wont_fix') and r.reported_by is not null then
    perform public.os_notify('office.problem_reply', case when p_status = 'fixed' then 'Your problem report is fixed' else 'About your problem report' end,
      coalesce(nullif(btrim(p_reply), ''), left(r.note, 140)), null, r.reported_by, 'problem_report', r.id);
  end if;
end;
$$;

-- The app calls this on start with a random id kept on the device. Returns approved / pending / blocked,
-- and whether approval is required at all.
create or replace function public.os_device_checkin(p_device text, p_label text default null, p_agent text default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_hash text; d public.os_devices; v_req boolean := coalesce((select value::text = 'true' from public.os_settings where key = 'devices.required'), false); v_new boolean := false;
begin
  if auth.uid() is null then return null; end if;
  if p_device is null or length(p_device) < 16 or length(p_device) > 100 then raise exception 'Bad device id'; end if;
  v_hash := encode(digest(p_device, 'sha256'), 'hex');
  select * into d from public.os_devices where user_id = auth.uid() and device_hash = v_hash;
  if d.id is null then
    insert into public.os_devices (user_id, device_hash, label, user_agent, status)
    values (auth.uid(), v_hash, left(p_label, 100), left(p_agent, 300),
      case when not v_req or not exists (select 1 from public.os_devices where user_id = auth.uid()) then 'approved' else 'pending' end)
    returning * into d;
    v_new := true;
    if d.status = 'pending' then
      perform public.os_notify('office.device', 'New device for ' || coalesce((select full_name from public.profiles where id = auth.uid()), ''), left(p_label, 100), '/studio/devices', null, 'device', d.id);
    end if;
  else
    update public.os_devices set last_seen = now(), user_agent = coalesce(left(p_agent, 300), user_agent) where id = d.id;
  end if;
  return jsonb_build_object('status', d.status, 'required', v_req, 'new', v_new);
end;
$$;

create or replace function public.os_device_decide(p_id uuid, p_status text, p_label text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.is_super_admin(auth.uid()) or public.os_has_permission('studio.users', 'edit')) then raise exception 'Only the Super Admin' using errcode = '42501'; end if;
  if p_status not in ('approved', 'blocked', 'pending') then raise exception 'Unknown status'; end if;
  update public.os_devices set status = p_status, label = coalesce(nullif(btrim(p_label), ''), label), decided_by = auth.uid(), decided_at = now() where id = p_id;
end;
$$;

create or replace view public.os_device_list as
select d.id, d.user_id, p.full_name as person, d.label, d.user_agent, d.status, d.first_seen, d.last_seen, b.full_name as decided_by_name, d.decided_at
from public.os_devices d join public.profiles p on p.id = d.user_id left join public.profiles b on b.id = d.decided_by
where d.user_id = auth.uid() or public.is_super_admin(auth.uid()) or public.os_has_permission('studio.users', 'edit');

create or replace view public.problem_report_list as
select r.*, p.full_name as reported_by_name, h.full_name as handled_by_name
from public.problem_reports r left join public.profiles p on p.id = r.reported_by left join public.profiles h on h.id = r.handled_by
where r.reported_by = auth.uid() or public.os_super_or_dev();

-- Recorded by the daily alert run (service): one row per run with each part's result.
create or replace function public.os_job_record(p_job text, p_ok boolean, p_result jsonb)
returns void language sql security definer set search_path = public as $$
  insert into public.os_job_runs (job, ok, result) values (p_job, p_ok, p_result);
  delete from public.os_job_runs where ran_at < now() - interval '90 days';
$$;

create or replace function public.os_system_health()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare last_run public.os_job_runs;
begin
  if not public.os_super_or_dev() then raise exception 'Only the Super Admin or developer' using errcode = '42501'; end if;
  select * into last_run from public.os_job_runs where job = 'daily' order by ran_at desc limit 1;
  return jsonb_build_object(
    'daily_run', case when last_run.id is null then null else jsonb_build_object('at', last_run.ran_at, 'ok', last_run.ok,
        'failed_parts', (select coalesce(jsonb_agg(k), '[]') from jsonb_each(coalesce(last_run.result, '{}')) e(k, v) where jsonb_typeof(v) = 'object' and v ? 'error')) end,
    'alerts', jsonb_build_object(
        'waiting', (select count(*) from public.notification_outbox where status = 'pending' and scheduled_for <= now()),
        'oldest_waiting', (select min(scheduled_for) from public.notification_outbox where status = 'pending' and scheduled_for <= now()),
        'failed_7d', (select count(*) from public.notification_outbox where status = 'failed' and created_at > now() - interval '7 days')),
    'ai', jsonb_build_object(
        'calls_today', (select count(*) from public.ai_calls where created_at >= public.os_today()),
        'failed_today', (select count(*) from public.ai_calls where created_at >= public.os_today() and not ok)),
    'inbox', jsonb_build_object('waiting_review', (select count(*) from public.inbox_items where status = 'needs_review')),
    'problems', jsonb_build_object('new', (select count(*) from public.problem_reports where status = 'new'),
        'open', (select count(*) from public.problem_reports where status in ('new', 'seen'))),
    'devices_pending', (select count(*) from public.os_devices where status = 'pending'),
    'imports', (select jsonb_agg(x) from (select source, status, started_at from public.import_runs order by started_at desc limit 3) x),
    'storage_mb', (select round(coalesce(sum((metadata->>'size')::bigint), 0) / 1048576.0) from storage.objects),
    'database_mb', round(pg_database_size(current_database()) / 1048576.0)
  );
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Sweep
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_office_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; d int; n_rem int := 0; n_miss int := 0; n_ren int := 0; n_ret int := 0; cov jsonb; sc jsonb;
        rem int[] := coalesce((select array_agg(x::int) from jsonb_array_elements_text((select value from public.os_settings where key = 'office.remind_days')) x), '{7,3,1}');
        ren int[] := coalesce((select array_agg(x::int) from jsonb_array_elements_text((select value from public.os_settings where key = 'office.renew_days')) x), '{30,15,7}');
begin
  perform public.os_compliance_plan();
  for r in select * from public.compliance_tasks where status = 'open' and due_on >= public.os_today() loop
    d := r.due_on - public.os_today();
    if d = any(rem) and not (d = any(r.reminded)) then
      perform public.os_notify('office.deadline', r.title || ' due ' || to_char(r.due_on, 'DD Mon'), coalesce(r.period, ''), '/office', r.owner_id, 'compliance_task', r.id);
      update public.compliance_tasks set reminded = reminded || d where id = r.id; n_rem := n_rem + 1;
    end if;
  end loop;
  for r in select * from public.compliance_tasks where status = 'open' and due_on < public.os_today() and not (-1 = any(reminded)) loop
    perform public.os_notify('office.deadline_missed', 'Missed: ' || r.title, 'Was due ' || to_char(r.due_on, 'DD Mon'), '/office', r.owner_id, 'compliance_task', r.id);
    update public.compliance_tasks set reminded = reminded || -1 where id = r.id; n_miss := n_miss + 1;
  end loop;
  for r in select id, title, expires_on, owner_id, reminded from public.vault_documents where not archived and expires_on >= public.os_today() loop
    d := r.expires_on - public.os_today();
    if d = any(ren) and not (d = any(r.reminded)) then
      perform public.os_notify('office.renewal', 'Renew: ' || r.title, 'Expires ' || to_char(r.expires_on, 'DD Mon YYYY'), '/office/documents', r.owner_id, 'vault_document', r.id);
      update public.vault_documents set reminded = reminded || d where id = r.id; n_ren := n_ren + 1;
    end if;
  end loop;
  for r in select id, insurer, policy_no, kind, ends_on, owner_id, reminded from public.insurance_policies where ends_on >= public.os_today() loop
    d := r.ends_on - public.os_today();
    if d = any(ren) and not (d = any(r.reminded)) then
      perform public.os_notify('office.renewal', 'Renew insurance: ' || r.insurer || ' ' || r.policy_no, 'Ends ' || to_char(r.ends_on, 'DD Mon YYYY'), '/office/insurance', r.owner_id, 'insurance_policy', r.id);
      update public.insurance_policies set reminded = reminded || d where id = r.id; n_ren := n_ren + 1;
    end if;
  end loop;
  for r in select id, name, items, return_due from public.gate_entries where returnable and returned_at is null and return_due < public.os_today() and reminded_at is null loop
    perform public.os_notify('office.returnable_late', 'Not back yet: ' || coalesce(r.items, r.name), 'Was due ' || to_char(r.return_due, 'DD Mon'), '/office/gate', null, 'gate_entry', r.id);
    update public.gate_entries set reminded_at = now() where id = r.id; n_ret := n_ret + 1;
  end loop;
  sc := public.os_stock_cover();
  if extract(isodow from public.os_today()) = 1 and (sc->>'sum_insured')::numeric > 0 and (sc->>'stock_value')::numeric > (sc->>'sum_insured')::numeric then
    perform public.os_notify('office.underinsured', 'Stock is worth more than the stock insurance',
      '₹' || to_char((sc->>'stock_value')::numeric, 'FM99,99,99,990') || ' in stock against ₹' || to_char((sc->>'sum_insured')::numeric, 'FM99,99,99,990') || ' insured',
      '/office/insurance', null, 'insurance', null);
  end if;
  cov := public.os_cover_sweep();
  return jsonb_build_object('reminders', n_rem, 'missed', n_miss, 'renewals', n_ren, 'returnables', n_ret, 'cover', cov);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Grants and storage
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$
declare f text;
begin
  foreach f in array array['os_office_staff()', 'os_office_viewer()', 'os_super_or_dev()', 'os_gate_can()',
    'os_compliance_rule_save(jsonb)', 'os_compliance_done(uuid, text, text, text, text)', 'os_vault_save(jsonb)', 'os_policy_save(jsonb)',
    'os_claim_save(jsonb)', 'os_stock_cover()', 'os_gate_add(jsonb)', 'os_gate_mark(uuid, text)', 'os_cover_add(jsonb)', 'os_cover_cancel(uuid)',
    'os_deputy_set(uuid, boolean)', 'os_year_end_start(text)', 'os_year_end_tick(uuid, boolean, text)', 'os_year_lock(text, boolean, text)',
    'os_date_locked(date)', 'os_problem_report(text, text, text, text)', 'os_problem_handle(uuid, text, text)', 'os_device_checkin(text, text, text)',
    'os_device_decide(uuid, text, text)', 'os_system_health()'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
  foreach f in array array['os_compliance_plan()', 'os_cover_apply(uuid)', 'os_cover_sweep()', 'os_office_sweep()', 'os_job_record(text, boolean, jsonb)',
    'os_compliance_owner(public.compliance_rules)', 'os_fy_guard()'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;

revoke all on public.compliance_task_list, public.compliance_rule_list, public.vault_document_list, public.insurance_policy_list, public.insurance_claim_list,
  public.gate_entry_list, public.approval_cover_list, public.my_deputy, public.year_end_list, public.os_device_list, public.problem_report_list from public, anon;
grant select on public.compliance_task_list, public.compliance_rule_list, public.vault_document_list, public.insurance_policy_list, public.insurance_claim_list,
  public.gate_entry_list, public.approval_cover_list, public.my_deputy, public.year_end_list, public.os_device_list, public.problem_report_list to authenticated;

-- Files: office documents and proofs under os-files office/ (office staff); problem screenshots under problems/<user>/ (the reporter and the Super Admin/developer).
drop policy if exists "OS files: office read" on storage.objects;
create policy "OS files: office read" on storage.objects for select to authenticated using (bucket_id = 'os-files' and name like 'office/%' and public.os_office_viewer());
drop policy if exists "OS files: office upload" on storage.objects;
create policy "OS files: office upload" on storage.objects for insert to authenticated with check (bucket_id = 'os-files' and name like 'office/%' and (public.os_office_staff() or public.os_gate_can()));
drop policy if exists "OS files: problem screenshots read" on storage.objects;
create policy "OS files: problem screenshots read" on storage.objects for select to authenticated
  using (bucket_id = 'os-files' and name like 'problems/%' and (split_part(name, '/', 2) = auth.uid()::text or public.os_super_or_dev()));
drop policy if exists "OS files: problem screenshots upload" on storage.objects;
create policy "OS files: problem screenshots upload" on storage.objects for insert to authenticated
  with check (bucket_id = 'os-files' and name like ('problems/' || auth.uid()::text || '/%'));

insert into supabase_migrations.schema_migrations (version, name) values ('20270111100000', 'phase8b_office');

-- ═════ 20270112100000_phase8c_connections.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270112100000') then raise exception 'Step already run: 20270112100000_phase8c_connections.sql is on live. Stop and tell Claude.'; end if; end $guard$;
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

insert into supabase_migrations.schema_migrations (version, name) values ('20270112100000', 'phase8c_connections');

-- ═════ 20270113100000_odoo_history.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270113100000') then raise exception 'Step already run: 20270113100000_odoo_history.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Odoo history: everything the importer brings beyond the records themselves. Additive only.
--   • lead log notes, emails, WhatsApp/SMS, stage/owner/won/lost changes and Odoo's open follow-ups go into the lead's
--     own activity log (lead_activities, marked meta.source = 'odoo' with the Odoo author's name);
--   • lead tags; files on leads, quotes and contacts (attachments, already keyed by legacy_odoo_id);
--   • quote notes, Odoo projects and tasks, calendar meetings: a read-only Odoo archive, searchable;
--   • the Studio recruitment list: candidates in HR → Hiring.

alter table public.leads add column if not exists tags text[] not null default '{}';
alter table public.candidates add column if not exists legacy_odoo_id int unique;
alter table public.lead_activities add column if not exists legacy_odoo_id text unique;     -- 'mail.message:123', 'mail.activity:45'

create table if not exists public.odoo_archive (
  id uuid primary key,
  kind text not null check (kind in ('quote_note', 'contact_note', 'project', 'task', 'meeting')),
  title text,
  body text,
  stage text,
  people text,                       -- assignees / attendees / author, as names
  starts_at timestamptz,
  ends_at timestamptz,
  parent_id uuid,                    -- task → its project
  lead_id uuid references public.leads(id) on delete set null,
  quote_id uuid references public.quotes(id) on delete set null,
  contact_id uuid references public.contacts(id) on delete set null,
  legacy_model text not null,
  legacy_odoo_id int not null,
  created_at timestamptz not null default now(),
  unique (legacy_model, legacy_odoo_id)
);
create index if not exists odoo_archive_quote on public.odoo_archive (quote_id) where quote_id is not null;
create index if not exists odoo_archive_kind on public.odoo_archive (kind, starts_at desc);
alter table public.odoo_archive enable row level security;
revoke all on public.odoo_archive from anon, authenticated;

-- Quote notes follow the quote's own visibility; the rest of the archive (projects, tasks, meetings, contact notes)
-- is for management, operations and the Super Admin.
create or replace view public.odoo_archive_list as
select a.id, a.kind, a.title, a.body, a.stage, a.people, a.starts_at, a.ends_at, a.parent_id, a.lead_id, a.quote_id, a.contact_id,
       q.legacy_number as quote_number, c.name as contact_name, p.title as project_title
from public.odoo_archive a
left join public.quotes q on q.id = a.quote_id
left join public.contacts c on c.id = a.contact_id
left join public.odoo_archive p on p.id = a.parent_id
where auth.uid() is not null and (
  public.os_is_top_exec() or public.os_has_permission('studio.settings', 'view') or public.os_has_permission('sales.orders', 'approve')
  or (a.kind = 'quote_note' and q.id is not null and public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id)));
revoke all on public.odoo_archive_list from anon, public;
grant select on public.odoo_archive_list to authenticated;

-- Lead tags, read with the lead's own visibility.
create or replace view public.lead_tag_list as
select l.id as lead_id, l.tags from public.leads l
where cardinality(l.tags) > 0 and public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id);
revoke all on public.lead_tag_list from anon, public;
grant select on public.lead_tag_list to authenticated;

-- Files on Odoo tasks open from the Odoo archive page.
insert into public.attachment_entity_types (entity_type, module_code, table_name) values ('odoo_archive', 'studio.settings', null)
on conflict (entity_type) do nothing;

insert into supabase_migrations.schema_migrations (version, name) values ('20270113100000', 'odoo_history');

commit;
select 'Step 09 of 10 done' as result;
