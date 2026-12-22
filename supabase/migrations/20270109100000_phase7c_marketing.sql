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
