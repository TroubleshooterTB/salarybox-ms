-- STEP 02 of 10 · adds Minimal Stroke OS tables (new tables only; SalaryBox tables are not changed).
-- Paste ALL of this file into a NEW query in the LIVE SQL Editor and press Run. It is all-or-nothing: if anything fails,
-- nothing from this step stays. Then run the next step. Files: 20261224100000_phase1c_inbox.sql, 20261225100000_phase2a_kickoff_design.sql

begin;

create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text);

-- ═════ 20261224100000_phase1c_inbox.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261224100000') then raise exception 'Step already run: 20261224100000_phase1c_inbox.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 1c · Unified lead inbox
-- Every enquiry (website form, Meta lead ad, WhatsApp, Instagram DM, forwarded email, pasted message, imported list)
-- lands as an inbox item. It is parsed (rules, then AI when switched on), checked against existing customers and
-- turned into a lead with an owner automatically. What the rules cannot handle waits for the Sales Head.
-- Additive only: new tables, a new module, one widened check on lead_activities. No SalaryBox table is touched.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Module and starting permissions (the Super Admin edits these in Studio → Roles)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_modules (code, department_code, name, description, sort) values
  ('sales.inbox', 'sales', 'Lead inbox', 'Incoming enquiries, triage and assignment rules', 85)
on conflict (code) do nothing;

insert into public.role_template_permissions (role_template_id, module_code, action, scope)
select rt.id, 'sales.inbox', a.action, 'all'
from (values
  ('gm', array['view', 'create', 'edit', 'approve', 'delete', 'export']),
  ('md', array['view', 'export']),
  ('sales_head', array['view', 'create', 'edit', 'approve', 'export']),
  ('store_manager', array['view', 'approve']),
  ('digital_marketer', array['view', 'create', 'export']),
  ('mis_exec', array['view', 'export'])
) as g(code, actions)
join public.role_templates rt on rt.code = g.code
cross join unnest(g.actions) as a(action)
on conflict do nothing;

-- A repeat enquiry is logged on the lead it belongs to
alter table public.lead_activities drop constraint if exists lead_activities_kind_check;
alter table public.lead_activities add constraint lead_activities_kind_check
  check (kind in ('call', 'whatsapp', 'visit', 'meeting', 'email', 'note', 'stage', 'assign', 'quote', 'enquiry'));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Settings
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('inbox.auto_assign', 'true', 'Turn new enquiries into leads automatically when a rule or earlier owner matches'),
  ('inbox.review_alert_minutes', '30', 'Remind the Sales Head when an enquiry has waited this long for review'),
  ('ai.lead_extract', '{"enabled": true, "model": "claude-opus-5-5", "effort": "low", "daily_limit": 300}',
   'AI reading of enquiry text. Needs ANTHROPIC_API_KEY on the server; without it only the rules parser runs')
on conflict (key) do nothing;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Tables
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.inbox_channels (
  code text primary key check (code ~ '^[a-z0-9_]+$'),
  name text not null,
  kind text not null check (kind in ('webhook', 'meta_leads', 'whatsapp', 'instagram', 'email', 'manual', 'import')),
  source_code text not null references public.lead_sources(code),
  brand_id uuid references public.brands(id),
  segment_code text references public.sales_segments(code),
  campaign text,
  is_active boolean not null default false,
  token_hash text,                                   -- sha256 of the webhook token; the token itself is never stored
  token_hint text,                                   -- last 4 characters, to tell tokens apart
  token_created_at timestamptz,
  config jsonb not null default '{}',
  notes text,
  last_received_at timestamptz,
  received_count int not null default 0,
  sort int not null default 100,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

insert into public.inbox_channels (code, name, kind, source_code, is_active, sort, notes) values
  ('website', 'Website enquiry form', 'webhook', 'website', false, 10,
   'Website forms post here with the channel token. Send "brand": "MS" / "LU" / "UJ" to set the brand.'),
  ('meta_leads', 'Meta / Instagram lead ads', 'meta_leads', 'meta_ads', false, 20,
   'Lead forms on Facebook and Instagram ads. Needs the Meta app keys on the server.'),
  ('whatsapp', 'WhatsApp Business number', 'whatsapp', 'whatsapp', false, 30,
   'New chats on the company WhatsApp number. Needs the WhatsApp Cloud API keys on the server.'),
  ('instagram_dm', 'Instagram DMs', 'instagram', 'instagram_dm', false, 40,
   'Direct messages to the brand Instagram accounts. Needs the Meta app keys on the server.'),
  ('email_sales', 'Sales email inbox', 'email', 'email', false, 50,
   'Emails forwarded from the sales inbox (Google Apps Script or a mail rule) with the channel token.'),
  ('manual', 'Pasted message', 'manual', 'other', true, 90,
   'Messages pasted into the inbox by staff.'),
  ('import', 'Imported list', 'import', 'exhibition', true, 95,
   'Lead lists (exhibitions, campaigns) pasted or uploaded by staff.')
on conflict (code) do nothing;

create table if not exists public.lead_assignment_rules (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  sort int not null default 100,                     -- lower runs first: key accounts → segment → area → fallback
  is_active boolean not null default true,
  channel_codes text[] not null default '{}',        -- empty = any
  source_codes text[] not null default '{}',
  brand_ids uuid[] not null default '{}',
  segment_codes text[] not null default '{}',
  cities text[] not null default '{}',               -- area: city (without case) OR pincode prefix matches
  pincode_prefixes text[] not null default '{}',     -- e.g. 411 for Pune
  keywords text[] not null default '{}',             -- any word in the message or product interest
  set_segment text references public.sales_segments(code),
  set_brand uuid references public.brands(id),
  mode text not null default 'round_robin' check (mode in ('fixed', 'round_robin', 'least_open')),
  user_ids uuid[] not null check (cardinality(user_ids) > 0),
  last_user_id uuid,
  assigned_count int not null default 0,
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

create table if not exists public.inbox_items (
  id uuid primary key default gen_random_uuid(),
  channel_code text not null references public.inbox_channels(code),
  external_id text,                                  -- id from the sender (Meta lead id, message id); stops repeats
  received_at timestamptz not null default now(),
  from_name text,
  from_phone text,
  from_email text,
  subject text,
  body text,
  brand_id uuid references public.brands(id),
  segment_code text references public.sales_segments(code),
  city text,
  pincode text,
  product_interest text,
  campaign text,
  utm jsonb not null default '{}',
  raw jsonb not null default '{}',
  parsed jsonb not null default '{}',                -- what the rules parser found in the text
  ai jsonb,                                          -- what AI found (null = not run)
  extract_status text not null default 'skipped' check (extract_status in ('pending', 'done', 'failed', 'skipped')),
  status text not null default 'new'
    check (status in ('new', 'converted', 'merged', 'needs_review', 'spam', 'ignored')),
  review_reason text,
  review_notified_at timestamptz,
  lead_id uuid references public.leads(id) on delete set null,
  contact_id uuid references public.contacts(id) on delete set null,
  assigned_to uuid references public.profiles(id) on delete set null,
  rule_id uuid references public.lead_assignment_rules(id) on delete set null,
  decided_by uuid references public.profiles(id) on delete set null,
  decided_at timestamptz,
  note text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
alter table public.inbox_items add column if not exists updated_by uuid;
-- Chats (WhatsApp, Instagram): messages from the same sender within a day are one enquiry
alter table public.inbox_items add column if not exists thread_key text;
create index if not exists inbox_items_thread on public.inbox_items (channel_code, thread_key, received_at desc)
  where thread_key is not null;
create unique index if not exists inbox_items_external on public.inbox_items (channel_code, external_id)
  where external_id is not null;
create index if not exists inbox_items_status on public.inbox_items (status, received_at desc);
create index if not exists inbox_items_lead on public.inbox_items (lead_id);

create table if not exists public.ai_calls (
  id bigint generated always as identity primary key,
  feature text not null,
  model text,
  ok boolean not null,
  input_tokens int,
  output_tokens int,
  error text,
  entity_type text,
  entity_id uuid,
  user_id uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists ai_calls_day on public.ai_calls (feature, created_at desc);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Access: reads only; every change goes through the functions below
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.inbox_channels enable row level security;
alter table public.lead_assignment_rules enable row level security;
alter table public.inbox_items enable row level security;
alter table public.ai_calls enable row level security;
revoke all on public.inbox_channels, public.lead_assignment_rules, public.inbox_items, public.ai_calls from anon, authenticated;

-- Channels: no token hash to the browser (column grant), visible to inbox users and settings editors
grant select (code, name, kind, source_code, brand_id, segment_code, campaign, is_active, token_hint, token_created_at,
              config, notes, last_received_at, received_count, sort, updated_at)
  on public.inbox_channels to authenticated;
drop policy if exists "Read: inbox users" on public.inbox_channels;
create policy "Read: inbox users" on public.inbox_channels for select to authenticated
  using (public.os_has_permission('sales.inbox', 'view') or public.os_has_permission('studio.settings', 'edit')
         or public.os_has_permission('sales.leads', 'create'));

grant select on public.lead_assignment_rules to authenticated;
drop policy if exists "Read: inbox users" on public.lead_assignment_rules;
create policy "Read: inbox users" on public.lead_assignment_rules for select to authenticated
  using (public.os_has_permission('sales.inbox', 'view'));

grant select on public.ai_calls to authenticated;
drop policy if exists "Read: settings editors" on public.ai_calls;
create policy "Read: settings editors" on public.ai_calls for select to authenticated
  using (public.os_has_permission('studio.settings', 'edit'));
-- inbox_items: no table grant; read through sales_inbox_list (masks contact details for view-only roles)

drop trigger if exists os_audit on public.inbox_channels;
create trigger os_audit after insert or update or delete on public.inbox_channels
  for each row execute function public.os_audit_trigger('code');
drop trigger if exists os_audit on public.lead_assignment_rules;
create trigger os_audit after insert or update or delete on public.lead_assignment_rules
  for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_touch on public.inbox_channels;
create trigger os_touch before update on public.inbox_channels for each row execute function public.os_touch_updated();
drop trigger if exists os_touch on public.lead_assignment_rules;
create trigger os_touch before update on public.lead_assignment_rules for each row execute function public.os_touch_updated();
drop trigger if exists os_touch on public.inbox_items;
create trigger os_touch before update on public.inbox_items for each row execute function public.os_touch_updated();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Notifications
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('sales.inbox_review', 'sales.inbox', 'Enquiry needs review', 'An enquiry could not be assigned automatically', false, 14),
  ('sales.lead_enquiry_again', 'sales.leads', 'Customer enquired again', 'A customer with an open lead sent a new enquiry', false, 15)
on conflict (key) do nothing;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('sales.inbox_review', 'role', 'sales_head', '{in_app,push}'),
  ('sales.lead_enquiry_again', 'owner', null, '{in_app,push}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Helpers
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_phone_key(p text)
returns text language sql immutable as $$
  select case when length(regexp_replace(coalesce(p, ''), '\D', '', 'g')) >= 10
              then right(regexp_replace(p, '\D', '', 'g'), 10) end;
$$;

-- Pull a phone, email, pincode and "Label: value" fields out of free text. No data access; safe for anyone.
create or replace function public.os_inbox_parse(p_text text)
returns jsonb
language plpgsql
immutable
as $$
declare
  t text := coalesce(p_text, '');
  out jsonb := '{}';
  m text[];
  rest text;
  v text;
begin
  m := regexp_match(t, '(?:\+?91[\s-]?|\m0)?([6-9]\d{4}[\s-]?\d{5})\M');
  if m is not null then out := out || jsonb_build_object('phone', '+91 ' || regexp_replace(m[1], '\D', '', 'g')); end if;
  m := regexp_match(t, '([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})');
  if m is not null then out := out || jsonb_build_object('email', lower(m[1])); end if;
  m := regexp_match(t, '(?i)pin\s*(?:code)?\s*[:\-]?\s*([1-9]\d{2}\s?\d{3})\M');
  if m is null then
    rest := regexp_replace(t, '(\+?91[\s-]?)?[6-9]\d{4}[\s-]?\d{5}', ' ', 'g');      -- keep phone digits out of pincode
    rest := regexp_replace(rest, '(₹|rs\.?|inr|budget|price|amount|cost)\s*[:\-]?\s*[\d,\.]+', ' ', 'gi');  -- and money
    m := regexp_match(rest, '\m([1-9]\d{2}\s?\d{3})\M');
  end if;
  if m is not null then out := out || jsonb_build_object('pincode', regexp_replace(m[1], '\s', '', 'g')); end if;
  m := regexp_match(t, '(?im)^\s*(?:full\s*)?name\s*[:\-]\s*(.{2,80})$');
  if m is not null then out := out || jsonb_build_object('name', btrim(m[1])); end if;
  if not out ? 'name' then  -- "I am Anita Joshi", "this is Sunil Patil", "my name is …" (two or three capitalised words)
    m := regexp_match(t, '(?:\m[Ii]\s*(?:am|''m)|\m[Tt]his\s+is|\m[Mm]y\s+name\s+is)\s+([A-Z][a-z]+(?:\s+[A-Z][a-z]+){0,2})');
    if m is not null then out := out || jsonb_build_object('name', m[1]); end if;
  end if;
  m := regexp_match(t, '(?im)^\s*(?:city|location|town)\s*[:\-]\s*(.{2,60})$');
  if m is not null then out := out || jsonb_build_object('city', btrim(m[1])); end if;
  m := regexp_match(t, '(?im)^\s*(?:requirement|product|interested in|looking for|enquiry for)\s*[:\-]\s*(.{2,200})$');
  if m is not null then out := out || jsonb_build_object('product_interest', btrim(m[1])); end if;
  m := regexp_match(t, '(?im)^\s*(?:budget)\s*[:\-]\s*(.{1,60})$');
  if m is not null then out := out || jsonb_build_object('budget', btrim(m[1])); end if;
  -- Brand words
  v := case when t ~* 'urban\s*jula|\mswing' then 'UJ' when t ~* 'liso' then 'LU' end;
  if v is not null then out := out || jsonb_build_object('brand_code', v); end if;
  return out;
end;
$$;

-- The best value for each field: what the sender gave us, then AI, then the parser.
create or replace function public.os_inbox_fields(i public.inbox_items)
returns jsonb
language sql
stable
as $$
  select jsonb_build_object(
    'name', coalesce(nullif(btrim(i.from_name), ''), nullif(i.ai->>'name', ''), nullif(i.parsed->>'name', '')),
    'phone', coalesce(nullif(btrim(i.from_phone), ''), nullif(i.ai->>'phone', ''), nullif(i.parsed->>'phone', '')),
    'email', coalesce(nullif(btrim(i.from_email), ''), nullif(i.ai->>'email', ''), nullif(i.parsed->>'email', '')),
    'city', coalesce(nullif(btrim(i.city), ''), nullif(i.ai->>'city', ''), nullif(i.parsed->>'city', '')),
    'pincode', coalesce(nullif(btrim(i.pincode), ''), nullif(i.ai->>'pincode', ''), nullif(i.parsed->>'pincode', '')),
    'product_interest', coalesce(nullif(btrim(i.product_interest), ''), nullif(i.ai->>'product_interest', ''),
                                 nullif(i.parsed->>'product_interest', '')),
    'budget', coalesce(nullif(i.ai->>'budget', ''), nullif(i.parsed->>'budget', '')),
    'segment_code', coalesce(i.segment_code, (select code from public.sales_segments where code = i.ai->>'segment_code'),
                             (select segment_code from public.inbox_channels where code = i.channel_code)),
    'brand_id', coalesce(i.brand_id,
                         (select id from public.brands where code = coalesce(i.ai->>'brand_code', i.parsed->>'brand_code')),
                         (select brand_id from public.inbox_channels where code = i.channel_code)),
    'summary', nullif(i.ai->>'summary', '')
  );
$$;

-- The contact behind a phone or email (main company only, customers and architects)
create or replace function public.os_inbox_find_contact(p_phone text, p_email text)
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select c.id from public.contacts c
  where c.scope = 'main' and c.kind in ('customer', 'architect', 'interior_designer', 'other')
    and ((public.os_phone_key(p_phone) is not null
          and right(regexp_replace(coalesce(c.phone, ''), '\D', '', 'g'), 10) = public.os_phone_key(p_phone))
      or (nullif(btrim(p_email), '') is not null and lower(c.email) = lower(btrim(p_email))))
  order by (public.os_phone_key(p_phone) is not null
            and right(regexp_replace(coalesce(c.phone, ''), '\D', '', 'g'), 10) = public.os_phone_key(p_phone)) desc,
           c.created_at desc
  limit 1;
$$;

create or replace function public.os_user_can_take_leads(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.profiles p where p.id = p_user and lower(coalesce(p.status, 'active')) = 'active')
     and coalesce(public.os_has_permission('sales.leads', 'create', p_user), false);
$$;

-- Pick the owner for an item from the ordered rules. Returns (rule id, user id) or nothing.
create or replace function public.os_inbox_pick_owner(i public.inbox_items, f jsonb, p_commit boolean default true)
returns table (rule_id uuid, user_id uuid, set_segment text, set_brand uuid)
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.lead_assignment_rules;
  ch public.inbox_channels;
  txt text := lower(coalesce(i.subject, '') || ' ' || coalesce(i.body, '') || ' ' || coalesce(f->>'product_interest', ''));
  cand uuid[];
  pick uuid;
  pos int;
begin
  select * into ch from public.inbox_channels where code = i.channel_code;
  for r in select * from public.lead_assignment_rules where is_active order by sort, created_at for update loop
    continue when cardinality(r.channel_codes) > 0 and not i.channel_code = any (r.channel_codes);
    continue when cardinality(r.source_codes) > 0 and not ch.source_code = any (r.source_codes);
    continue when cardinality(r.brand_ids) > 0
              and not coalesce((f->>'brand_id')::uuid, '00000000-0000-0000-0000-000000000000') = any (r.brand_ids);
    continue when cardinality(r.segment_codes) > 0 and not coalesce(f->>'segment_code', '') = any (r.segment_codes);
    -- Area: the city OR the pincode matches (either list may be empty)
    continue when (cardinality(r.cities) > 0 or cardinality(r.pincode_prefixes) > 0)
              and not exists (select 1 from unnest(r.cities) c where lower(btrim(c)) = lower(btrim(coalesce(f->>'city', ''))))
              and not exists (select 1 from unnest(r.pincode_prefixes) p
                              where coalesce(f->>'pincode', '') <> '' and f->>'pincode' like btrim(p) || '%');
    continue when cardinality(r.keywords) > 0
              and not exists (select 1 from unnest(r.keywords) k where btrim(k) <> '' and position(lower(btrim(k)) in txt) > 0);

    select array_agg(u order by o) into cand
    from unnest(r.user_ids) with ordinality as x(u, o)
    where public.os_user_can_take_leads(u);
    continue when cand is null;

    if r.mode = 'fixed' then
      pick := cand[1];
    elsif r.mode = 'least_open' then
      select u into pick from unnest(cand) with ordinality as x(u, o)
      order by (select count(*) from public.leads l join public.lead_stages s on s.code = l.stage_code
                where l.owner_id = x.u and l.deleted_at is null and not l.archived and not s.is_closed), o
      limit 1;
    else
      pos := array_position(cand, r.last_user_id);
      pick := cand[coalesce(pos, 0) % cardinality(cand) + 1];
    end if;

    if p_commit then
      update public.lead_assignment_rules set last_user_id = pick, assigned_count = assigned_count + 1 where id = r.id;
    end if;
    rule_id := r.id; user_id := pick; set_segment := r.set_segment; set_brand := r.set_brand;
    return next;
    return;
  end loop;
end;
$$;

-- Create the contact (if new) and the lead for an item. Internal: callers check rights.
create or replace function public.os_inbox_make_lead(p_item uuid, p_owner uuid, f jsonb, p_contact uuid, p_actor uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  i public.inbox_items;
  ch public.inbox_channels;
  v_contact uuid := p_contact;
  v_name text;
  v_lead uuid;
  v_title text;
begin
  select * into i from public.inbox_items where id = p_item;
  select * into ch from public.inbox_channels where code = i.channel_code;
  v_name := coalesce(nullif(btrim(f->>'name'), ''), nullif(btrim(f->>'phone'), ''), nullif(btrim(f->>'email'), ''),
                     'Enquiry ' || to_char(i.received_at at time zone 'Asia/Kolkata', 'DD Mon HH24:MI'));
  if v_contact is null then
    insert into public.contacts (kind, name, phone, email, city, pincode, lead_source, notes)
    values ('customer', v_name, nullif(btrim(f->>'phone'), ''), nullif(lower(btrim(f->>'email')), ''),
            nullif(btrim(f->>'city'), ''), nullif(btrim(f->>'pincode'), ''), ch.source_code,
            'From ' || ch.name)
    returning id into v_contact;
  end if;
  v_title := v_name || coalesce(' · ' || nullif(btrim(f->>'product_interest'), ''), '');
  insert into public.leads (title, contact_id, owner_id, brand_id, segment_code, source_code, stage_code, kind, city,
                            temperature, product_interest, next_followup_at, created_by, created_at)
  values (left(v_title, 200), v_contact, p_owner, nullif(f->>'brand_id', '')::uuid, f->>'segment_code', ch.source_code,
          'new', 'lead', nullif(btrim(f->>'city'), ''),
          case when ch.kind in ('meta_leads', 'whatsapp', 'instagram') then 'warm' end,
          nullif(btrim(f->>'product_interest'), ''),
          greatest(i.received_at, now() - interval '1 day') + make_interval(mins => (select sla_minutes from public.lead_sources
                                                                             where code = ch.source_code)),
          p_actor, least(i.received_at, now()))                     -- the response SLA counts from receipt
  returning id into v_lead;
  insert into public.lead_activities (lead_id, kind, body, meta, created_by)
  values (v_lead, 'enquiry',
          left(coalesce(nullif(btrim(i.subject), '') || E'\n', '') || coalesce(i.body, ''), 4000),
          jsonb_build_object('inbox_item', i.id, 'channel', i.channel_code, 'campaign', coalesce(i.campaign, ch.campaign),
                             'utm', i.utm, 'budget', f->'budget', 'summary', f->'summary'),
          p_actor);
  return v_lead;
end;
$$;

-- Decide what happens to a new item. Internal (service role and the functions below).
create or replace function public.os_inbox_route(p_item uuid)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  i public.inbox_items;
  f jsonb;
  f0 jsonb;
  v_contact uuid;
  open_lead public.leads;
  prev_owner uuid;
  pick record;
  v_owner uuid;
  v_rule uuid;
  v_lead uuid;
  auto boolean := coalesce((select (value)::text::boolean from public.os_settings where key = 'inbox.auto_assign'), true);
  reason text;
begin
  select * into i from public.inbox_items where id = p_item for update;
  if not found or i.status <> 'new' then return coalesce(i.status, 'missing'); end if;
  f := public.os_inbox_fields(i);
  f0 := f;

  if f->>'phone' is null and f->>'email' is null then
    reason := 'No phone number or email in the message';
  else
    v_contact := public.os_inbox_find_contact(f->>'phone', f->>'email');
    if v_contact is not null then
      select l.* into open_lead from public.leads l join public.lead_stages s on s.code = l.stage_code
      where l.contact_id = v_contact and l.deleted_at is null and not l.archived and not s.is_closed and l.scope = 'main'
      order by l.created_at desc limit 1;
      if open_lead.id is not null then
        -- Same customer, lead still open: add the enquiry to it and tell the owner
        insert into public.lead_activities (lead_id, kind, body, meta)
        values (open_lead.id, 'enquiry',
                left(coalesce(nullif(btrim(i.subject), '') || E'\n', '') || coalesce(i.body, ''), 4000),
                jsonb_build_object('inbox_item', i.id, 'channel', i.channel_code, 'campaign', i.campaign));
        update public.leads set last_activity_at = now() where id = open_lead.id;
        update public.inbox_items set status = 'merged', lead_id = open_lead.id, contact_id = v_contact,
                                      assigned_to = open_lead.owner_id, review_reason = null
        where id = p_item;
        if open_lead.owner_id is not null then
          perform public.os_notify('sales.lead_enquiry_again', 'Enquired again: ' || open_lead.title,
                                   left(coalesce(i.body, i.subject, ''), 140), '/sales/leads/' || open_lead.id,
                                   open_lead.owner_id, 'lead', open_lead.id);
        end if;
        return 'merged';
      end if;
      -- Earlier customer: their last salesperson takes it, if still active
      select l.owner_id into prev_owner from public.leads l
      where l.contact_id = v_contact and l.deleted_at is null and l.owner_id is not null
      order by l.created_at desc limit 1;
      if prev_owner is not null and not public.os_user_can_take_leads(prev_owner) then prev_owner := null; end if;
    end if;

    if not auto then
      reason := 'Automatic assignment is switched off';
    else
      select * into pick from public.os_inbox_pick_owner(i, f, false);
      if pick.set_segment is not null and f->>'segment_code' is null then
        f := f || jsonb_build_object('segment_code', pick.set_segment);
      end if;
      if pick.set_brand is not null and f->>'brand_id' is null then
        f := f || jsonb_build_object('brand_id', pick.set_brand);
      end if;
      v_owner := coalesce(prev_owner, pick.user_id);
      if v_owner is null then
        reason := 'No assignment rule matched';
      elsif f->>'segment_code' is null then
        reason := 'Segment not known';
      else
        if prev_owner is null then
          perform 1 from public.os_inbox_pick_owner(i, f0, true);       -- move the round robin on
          v_rule := pick.rule_id;
        end if;
        v_lead := public.os_inbox_make_lead(p_item, v_owner, f, v_contact, null);
        update public.inbox_items set status = 'converted', lead_id = v_lead,
               contact_id = (select contact_id from public.leads where id = v_lead),
               assigned_to = v_owner, rule_id = v_rule, review_reason = null
        where id = p_item;
        perform public.os_notify('sales.lead_assigned', 'New lead: ' || (select title from public.leads where id = v_lead),
                                 'From ' || (select name from public.inbox_channels where code = i.channel_code)
                                   || case when prev_owner is not null then ' · earlier customer of yours' else '' end,
                                 '/sales/leads/' || v_lead, v_owner, 'lead', v_lead);
        return 'converted';
      end if;
    end if;
  end if;

  update public.inbox_items set status = 'needs_review', review_reason = reason, contact_id = v_contact where id = p_item;
  perform public.os_notify('sales.inbox_review', 'Enquiry to review: ' || coalesce(f->>'name', f->>'phone', i.subject, 'new message'),
                           reason, '/sales/inbox?item=' || i.id, null, 'inbox_item', i.id);
  update public.inbox_items set review_notified_at = now() where id = p_item;
  return 'needs_review';
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Intake (server only): webhooks and the AI step call these with the service role
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_inbox_ai_ready()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((select (value->>'enabled')::boolean from public.os_settings where key = 'ai.lead_extract'), false)
     and (select count(*) from public.ai_calls where feature = 'lead_extract' and created_at > now() - interval '1 day')
         < coalesce((select (value->>'daily_limit')::int from public.os_settings where key = 'ai.lead_extract'), 0);
$$;

-- p: external_id, received_at, name, phone, email, subject, body, brand (code), segment, city, pincode,
--    product_interest, campaign, utm{}, raw{}; p_ai: true when the server has an AI key and will call os_inbox_set_ai
create or replace function public.os_inbox_receive(p_channel text, p jsonb, p_ai boolean default false, p_actor uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  ch public.inbox_channels;
  v_id uuid;
  v_ext text := nullif(btrim(p->>'external_id'), '');
  v_body text := left(nullif(btrim(p->>'body'), ''), 20000);
  v_parsed jsonb;
  v_need_ai boolean;
  v_status text;
  v_thread text := nullif(btrim(p->>'thread_key'), '');
  t public.inbox_items;
begin
  select * into ch from public.inbox_channels where code = p_channel;
  if not found then raise exception 'Unknown inbox channel %', p_channel; end if;
  if not ch.is_active then raise exception 'The % channel is switched off', ch.name; end if;

  if v_ext is not null then
    select id into v_id from public.inbox_items where channel_code = p_channel and external_id = v_ext;
    if found then return jsonb_build_object('id', v_id, 'duplicate', true); end if;
  end if;

  -- A later message in the same chat: add it to that enquiry (and to its lead's log), no new alert
  if v_thread is not null then
    select * into t from public.inbox_items
    where channel_code = p_channel and thread_key = v_thread and received_at > now() - interval '24 hours'
    order by received_at desc limit 1 for update;
    if found then
      update public.inbox_items set body = left(coalesce(body || E'\n', '') || coalesce(v_body, ''), 20000),
             from_name = coalesce(from_name, left(nullif(btrim(p->>'name'), ''), 120)),
             parsed = public.os_inbox_parse(coalesce(subject, '') || E'\n' || coalesce(body || E'\n', '') || coalesce(v_body, ''))
      where id = t.id;
      if t.lead_id is not null and v_body is not null then
        insert into public.lead_activities (lead_id, kind, body, meta)
        values (t.lead_id, case when ch.kind = 'whatsapp' then 'whatsapp' else 'note' end, left(v_body, 4000),
                jsonb_build_object('inbox_item', t.id, 'channel', p_channel, 'direction', 'in'));
        update public.leads set last_activity_at = now() where id = t.lead_id;
      elsif t.status = 'needs_review' and t.review_reason like 'No phone%' then
        update public.inbox_items set status = 'new' where id = t.id;      -- the new text may hold the number
        return jsonb_build_object('id', t.id, 'appended', true, 'status', public.os_inbox_route(t.id));
      end if;
      return jsonb_build_object('id', t.id, 'appended', true, 'status', t.status);
    end if;
  end if;

  v_parsed := public.os_inbox_parse(coalesce(p->>'subject', '') || E'\n' || coalesce(v_body, ''));
  insert into public.inbox_items (channel_code, external_id, received_at, from_name, from_phone, from_email, subject, body,
                                  brand_id, segment_code, city, pincode, product_interest, campaign, utm, raw, parsed,
                                  created_by, thread_key)
  values (p_channel, v_ext,
          least(coalesce(nullif(p->>'received_at', '')::timestamptz, now()), now()),
          left(nullif(btrim(p->>'name'), ''), 120), left(nullif(btrim(p->>'phone'), ''), 40),
          left(nullif(lower(btrim(p->>'email')), ''), 160), left(nullif(btrim(p->>'subject'), ''), 300), v_body,
          (select id from public.brands where code = upper(nullif(btrim(p->>'brand'), ''))),
          (select code from public.sales_segments where code = nullif(btrim(p->>'segment'), '')),
          left(nullif(btrim(p->>'city'), ''), 80),
          (select x from (select regexp_replace(coalesce(p->>'pincode', ''), '\D', '', 'g') as x) s where x ~ '^[1-9]\d{5}$'),
          left(nullif(btrim(p->>'product_interest'), ''), 300),
          coalesce(left(nullif(btrim(p->>'campaign'), ''), 200), ch.campaign),
          coalesce(p->'utm', '{}'), coalesce(p->'raw', '{}'), v_parsed, p_actor, v_thread)
  returning id into v_id;

  update public.inbox_channels set last_received_at = now(), received_count = received_count + 1 where code = p_channel;

  -- AI only when it can add something: free text present and a name or contact detail still missing
  v_need_ai := p_ai and public.os_inbox_ai_ready() and length(coalesce(v_body, '')) > 15
               and (coalesce(nullif(btrim(p->>'name'), ''), v_parsed->>'name') is null
                    or coalesce(nullif(btrim(p->>'phone'), ''), v_parsed->>'phone',
                                nullif(btrim(p->>'email'), ''), v_parsed->>'email') is null
                    or coalesce(nullif(btrim(p->>'product_interest'), ''), v_parsed->>'product_interest') is null);
  if v_need_ai then
    update public.inbox_items set extract_status = 'pending' where id = v_id;
    return jsonb_build_object('id', v_id, 'status', 'new', 'ai', true);
  end if;
  v_status := public.os_inbox_route(v_id);
  return jsonb_build_object('id', v_id, 'status', v_status, 'ai', false);
end;
$$;

-- A webhook call: check the channel token, then receive.
create or replace function public.os_inbox_webhook(p_channel text, p_token text, p jsonb, p_ai boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  ch public.inbox_channels;
begin
  select * into ch from public.inbox_channels where code = p_channel;
  if not found or not ch.is_active or ch.token_hash is null
     or ch.token_hash <> encode(sha256(convert_to(coalesce(p_token, ''), 'UTF8')), 'hex') then
    raise exception 'Unknown channel or wrong token' using errcode = '42501';
  end if;
  return public.os_inbox_receive(p_channel, p, p_ai);
end;
$$;

-- The AI result for an item (or a failure), then routing.
create or replace function public.os_inbox_set_ai(p_item uuid, p_ai jsonb, p_ok boolean, p_model text default null,
                                                  p_in int default null, p_out int default null, p_error text default null)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  clean jsonb := '{}';
  k text;
begin
  insert into public.ai_calls (feature, model, ok, input_tokens, output_tokens, error, entity_type, entity_id)
  values ('lead_extract', p_model, p_ok, p_in, p_out, left(p_error, 500), 'inbox_item', p_item);
  if p_ok and p_ai is not null then
    foreach k in array array['name', 'phone', 'email', 'city', 'pincode', 'product_interest', 'segment_code',
                             'brand_code', 'budget', 'summary', 'language'] loop
      if nullif(btrim(p_ai->>k), '') is not null then
        clean := clean || jsonb_build_object(k, left(btrim(p_ai->>k), 300));
      end if;
    end loop;
    if clean ? 'pincode' and not (clean->>'pincode') ~ '^[1-9]\d{5}$' then clean := clean - 'pincode'; end if;
    if clean ? 'phone' and public.os_phone_key(clean->>'phone') is null then clean := clean - 'phone'; end if;
    if clean ? 'email' and not (clean->>'email') ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then clean := clean - 'email'; end if;
  end if;
  update public.inbox_items set ai = case when p_ok then clean else ai end,
                                extract_status = case when p_ok then 'done' else 'failed' end
  where id = p_item and extract_status = 'pending';
  return public.os_inbox_route(p_item);
end;
$$;

-- Items whose AI step never came back are routed without it; reviews waiting too long are reminded once more.
create or replace function public.os_inbox_sweep()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
  n_route int := 0;
  n_remind int := 0;
  mins int := coalesce((select (value)::text::int from public.os_settings where key = 'inbox.review_alert_minutes'), 30);
begin
  for r in select id from public.inbox_items
           where status = 'new' and (extract_status <> 'pending' or created_at < now() - interval '10 minutes')
           limit 200 loop
    update public.inbox_items set extract_status = 'failed' where id = r.id and extract_status = 'pending';
    perform public.os_inbox_route(r.id);
    n_route := n_route + 1;
  end loop;
  for r in select id, coalesce(from_name, from_phone, subject, 'enquiry') as label, review_reason
           from public.inbox_items
           where status = 'needs_review' and received_at < now() - make_interval(mins => mins)
             and (review_notified_at is null or review_notified_at < now() - make_interval(mins => mins))
             and coalesce(review_notified_at, received_at) < received_at + make_interval(mins => mins)  -- one reminder only
           limit 100 loop
    perform public.os_notify('sales.inbox_review', 'Still waiting: ' || r.label, r.review_reason,
                             '/sales/inbox?item=' || r.id, null, 'inbox_item', r.id);
    update public.inbox_items set review_notified_at = now() where id = r.id;
    n_remind := n_remind + 1;
  end loop;
  return jsonb_build_object('routed', n_route, 'reminded', n_remind);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Staff actions
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_inbox_require(p_action text)
returns void
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then raise exception 'Not signed in' using errcode = '42501'; end if;
  if not public.os_has_permission('sales.inbox', p_action) then
    raise exception 'You do not have permission to do this in the lead inbox' using errcode = '42501';
  end if;
end;
$$;

-- Paste one message or a list. p_rows: [{name, phone, email, city, pincode, product_interest, body, segment, brand}]
create or replace function public.os_inbox_capture(p_channel text, p_rows jsonb, p_campaign text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  ch public.inbox_channels;
  r jsonb;
  res jsonb;
  n int := 0;
  n_dup int := 0;
  counts jsonb := '{}';
  ids uuid[] := '{}';
begin
  perform public.os_inbox_require('create');
  select * into ch from public.inbox_channels where code = p_channel;
  if not found or ch.kind not in ('manual', 'import') then raise exception 'Choose the pasted-message or list channel'; end if;
  if jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) = 0 then raise exception 'Nothing to add'; end if;
  if jsonb_array_length(p_rows) > 1000 then raise exception 'Add at most 1,000 rows at a time'; end if;
  for r in select * from jsonb_array_elements(p_rows) loop
    continue when coalesce(btrim(r->>'name'), '') = '' and coalesce(btrim(r->>'phone'), '') = ''
              and coalesce(btrim(r->>'email'), '') = '' and coalesce(btrim(r->>'body'), '') = '';
    res := public.os_inbox_receive(p_channel,
             r || jsonb_build_object('campaign', coalesce(nullif(btrim(r->>'campaign'), ''), nullif(btrim(p_campaign), '')),
                                     'external_id', null),
             false, auth.uid());
    n := n + 1;
    ids := ids || (res->>'id')::uuid;
    counts := counts || jsonb_build_object(res->>'status', coalesce((counts->>(res->>'status'))::int, 0) + 1);
  end loop;
  return jsonb_build_object('added', n, 'by_status', counts, 'ids', to_jsonb(ids));
end;
$$;

-- Create a lead from an item that needs review. p: owner_id, segment_code, brand_id, name, phone, email, city,
-- pincode, product_interest
create or replace function public.os_inbox_convert(p_item uuid, p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  i public.inbox_items;
  f jsonb;
  v_owner uuid := nullif(p->>'owner_id', '')::uuid;
  v_contact uuid;
  v_lead uuid;
  k text;
begin
  perform public.os_inbox_require('approve');
  select * into i from public.inbox_items where id = p_item for update;
  if not found then raise exception 'Enquiry not found'; end if;
  if i.status not in ('needs_review', 'new', 'ignored', 'spam') then
    raise exception 'This enquiry is already handled';
  end if;
  if v_owner is null or not public.os_user_can_take_leads(v_owner) then
    raise exception 'Choose an active salesperson who can take leads';
  end if;
  f := public.os_inbox_fields(i);
  foreach k in array array['name', 'phone', 'email', 'city', 'pincode', 'product_interest', 'segment_code', 'brand_id'] loop
    if p ? k then f := f || jsonb_build_object(k, nullif(btrim(p->>k), '')); end if;
  end loop;
  if f->>'segment_code' is null then raise exception 'Choose the segment'; end if;
  if f->>'name' is null then raise exception 'Enter the customer name'; end if;
  if f->>'phone' is null and f->>'email' is null then raise exception 'Enter a mobile number or email'; end if;
  if f->>'pincode' is not null and not (f->>'pincode') ~ '^[1-9]\d{5}$' then raise exception 'Pincode must be 6 digits'; end if;

  v_contact := public.os_inbox_find_contact(f->>'phone', f->>'email');
  v_lead := public.os_inbox_make_lead(p_item, v_owner, f, v_contact, auth.uid());
  update public.inbox_items set status = 'converted', lead_id = v_lead,
         contact_id = (select contact_id from public.leads where id = v_lead), assigned_to = v_owner,
         decided_by = auth.uid(), decided_at = now(), review_reason = null
  where id = p_item;
  if v_owner <> auth.uid() then
    perform public.os_notify('sales.lead_assigned', 'New lead: ' || (select title from public.leads where id = v_lead),
                             'From the lead inbox', '/sales/leads/' || v_lead, v_owner, 'lead', v_lead);
  end if;
  return v_lead;
end;
$$;

-- Add an item to an existing lead (same customer)
create or replace function public.os_inbox_attach(p_item uuid, p_lead uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  i public.inbox_items;
  l public.leads;
begin
  perform public.os_inbox_require('approve');
  select * into i from public.inbox_items where id = p_item for update;
  if not found then raise exception 'Enquiry not found'; end if;
  if i.status in ('converted', 'merged') then raise exception 'This enquiry is already handled'; end if;
  select * into l from public.leads where id = p_lead and deleted_at is null;
  if not found then raise exception 'Lead not found'; end if;
  insert into public.lead_activities (lead_id, kind, body, meta, created_by)
  values (l.id, 'enquiry', left(coalesce(nullif(btrim(i.subject), '') || E'\n', '') || coalesce(i.body, ''), 4000),
          jsonb_build_object('inbox_item', i.id, 'channel', i.channel_code, 'campaign', i.campaign), auth.uid());
  update public.leads set last_activity_at = now() where id = l.id;
  update public.inbox_items set status = 'merged', lead_id = l.id, contact_id = l.contact_id, assigned_to = l.owner_id,
         decided_by = auth.uid(), decided_at = now(), review_reason = null
  where id = p_item;
  if l.owner_id is not null and l.owner_id <> auth.uid() then
    perform public.os_notify('sales.lead_enquiry_again', 'Enquired again: ' || l.title,
                             left(coalesce(i.body, i.subject, ''), 140), '/sales/leads/' || l.id, l.owner_id, 'lead', l.id);
  end if;
end;
$$;

-- Spam / not a sales enquiry (job seekers, vendors) — or put back for review
create or replace function public.os_inbox_dismiss(p_item uuid, p_status text, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  i public.inbox_items;
begin
  perform public.os_inbox_require('approve');
  if p_status not in ('spam', 'ignored', 'needs_review') then raise exception 'Unknown status'; end if;
  select * into i from public.inbox_items where id = p_item for update;
  if not found then raise exception 'Enquiry not found'; end if;
  if i.status in ('converted', 'merged') then raise exception 'This enquiry already became a lead'; end if;
  if p_status = 'ignored' and nullif(btrim(p_note), '') is null then
    raise exception 'Say why it is not a sales enquiry';
  end if;
  update public.inbox_items set status = p_status, note = coalesce(nullif(btrim(p_note), ''), note),
         decided_by = case when p_status = 'needs_review' then null else auth.uid() end,
         decided_at = case when p_status = 'needs_review' then null else now() end,
         review_reason = case when p_status = 'needs_review' then coalesce(review_reason, 'Put back for review') else review_reason end
  where id = p_item;
end;
$$;

-- Assignment rules: save / delete (Sales Head and above)
-- A list from JSON: an array, or a comma-separated string. Blank items dropped.
create or replace function public.os_jlist(p jsonb)
returns text[]
language sql
immutable
as $$
  select coalesce(array_agg(btrim(x)) filter (where btrim(x) <> ''), '{}')
  from (select jsonb_array_elements_text(p) as x where jsonb_typeof(p) = 'array'
        union all
        select unnest(string_to_array(p #>> '{}', ','))
        where jsonb_typeof(p) = 'string' and btrim(p #>> '{}') !~ '^\['
        union all
        select jsonb_array_elements_text((p #>> '{}')::jsonb)                -- a JSON array sent as text
        where jsonb_typeof(p) = 'string' and btrim(p #>> '{}') ~ '^\[') s;
$$;

create or replace function public.os_inbox_rule_save(p_id uuid, p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid := p_id;
  v_users uuid[];
  u uuid;
  arr text[];
begin
  perform public.os_inbox_require('edit');
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Name the rule'; end if;
  v_users := public.os_jlist(p->'user_ids')::uuid[];
  if cardinality(v_users) = 0 then raise exception 'Choose at least one person'; end if;
  foreach u in array v_users loop
    if not public.os_user_can_take_leads(u) then
      raise exception '% cannot take leads (inactive or no lead permission)',
        coalesce((select full_name from public.profiles where id = u), u::text);
    end if;
  end loop;
  if coalesce(p->>'mode', 'round_robin') not in ('fixed', 'round_robin', 'least_open') then raise exception 'Unknown mode'; end if;

  if v_id is null then
    insert into public.lead_assignment_rules (name, user_ids, updated_by) values (btrim(p->>'name'), v_users, auth.uid())
    returning id into v_id;
  end if;
  update public.lead_assignment_rules set
    name = btrim(p->>'name'),
    sort = coalesce(nullif(p->>'sort', '')::int, sort),
    is_active = coalesce((p->>'is_active')::boolean, is_active),
    channel_codes = public.os_jlist(p->'channel_codes'),
    source_codes = public.os_jlist(p->'source_codes'),
    brand_ids = public.os_jlist(p->'brand_ids')::uuid[],
    segment_codes = public.os_jlist(p->'segment_codes'),
    cities = public.os_jlist(p->'cities'),
    pincode_prefixes = coalesce((select array_agg(x) from unnest(public.os_jlist(p->'pincode_prefixes')) x
                                 where x ~ '^[1-9]\d{0,5}$'), '{}'),
    keywords = public.os_jlist(p->'keywords'),
    set_segment = nullif(p->>'set_segment', ''),
    set_brand = nullif(p->>'set_brand', '')::uuid,
    mode = coalesce(p->>'mode', 'round_robin'),
    user_ids = v_users,
    note = nullif(btrim(p->>'note'), ''),
    updated_by = auth.uid()
  where id = v_id;
  if not found then raise exception 'Rule not found'; end if;
  return v_id;
end;
$$;

create or replace function public.os_inbox_rule_delete(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.os_inbox_require('edit');
  delete from public.lead_assignment_rules where id = p_id;
end;
$$;

-- Which rule would take this item now? (for the review screen; changes nothing)
create or replace function public.os_inbox_preview(p_item uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  i public.inbox_items;
  f jsonb;
  pick record;
  v_contact uuid;
begin
  perform public.os_inbox_require('view');
  select * into i from public.inbox_items where id = p_item;
  if not found then raise exception 'Enquiry not found'; end if;
  f := public.os_inbox_fields(i);
  select * into pick from public.os_inbox_pick_owner(i, f, false);
  v_contact := public.os_inbox_find_contact(f->>'phone', f->>'email');
  return jsonb_build_object(
    'fields', case when public.os_has_permission('sales.inbox', 'approve') then f
                   else f || jsonb_build_object('phone', public.os_mask_phone(f->>'phone'),
                                                'email', public.os_mask_email(f->>'email')) end,
    'rule', (select jsonb_build_object('id', r.id, 'name', r.name) from public.lead_assignment_rules r where r.id = pick.rule_id),
    'suggested_owner', pick.user_id,
    'suggested_owner_name', (select full_name from public.profiles where id = pick.user_id),
    'set_segment', pick.set_segment,
    'matches', coalesce((select jsonb_agg(jsonb_build_object('lead_id', l.id, 'title', l.title, 'stage_code', l.stage_code,
                                                             'owner_name', coalesce(p.full_name, l.legacy_owner_name),
                                                             'created_at', l.created_at) order by l.created_at desc)
                         from public.leads l left join public.profiles p on p.id = l.owner_id
                         where l.contact_id = v_contact and l.deleted_at is null), '[]')
  );
end;
$$;

-- Webhook token for a channel: shown once, only its hash is kept. Settings editors only.
create or replace function public.os_inbox_channel_token(p_channel text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  tok text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
begin
  if not public.os_has_permission('studio.settings', 'edit') then
    raise exception 'Only settings editors can create channel tokens' using errcode = '42501';
  end if;
  update public.inbox_channels set token_hash = encode(sha256(convert_to(tok, 'UTF8')), 'hex'), token_hint = right(tok, 4),
         token_created_at = now(), updated_by = auth.uid()
  where code = p_channel and kind in ('webhook', 'email', 'import');
  if not found then raise exception 'This channel does not use a token'; end if;
  return tok;
end;
$$;

-- Channel settings (on/off, defaults)
create or replace function public.os_inbox_channel_save(p_channel text, p jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_has_permission('studio.settings', 'edit') then
    raise exception 'Only settings editors can change inbox channels' using errcode = '42501';
  end if;
  update public.inbox_channels set
    name = coalesce(nullif(btrim(p->>'name'), ''), name),
    is_active = coalesce((p->>'is_active')::boolean, is_active),
    brand_id = case when p ? 'brand_id' then nullif(p->>'brand_id', '')::uuid else brand_id end,
    segment_code = case when p ? 'segment_code' then nullif(p->>'segment_code', '') else segment_code end,
    source_code = coalesce(nullif(p->>'source_code', ''), source_code),
    campaign = case when p ? 'campaign' then nullif(btrim(p->>'campaign'), '') else campaign end,
    notes = case when p ? 'notes' then nullif(btrim(p->>'notes'), '') else notes end,
    updated_by = auth.uid()
  where code = p_channel;
  if not found then raise exception 'Channel not found'; end if;
end;
$$;

-- New website channels per brand, e.g. website_uj
create or replace function public.os_inbox_channel_add(p_code text, p_name text, p_kind text default 'webhook')
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_has_permission('studio.settings', 'edit') then
    raise exception 'Only settings editors can add inbox channels' using errcode = '42501';
  end if;
  if p_kind not in ('webhook', 'email', 'import') then raise exception 'Only form, email and list channels can be added here'; end if;
  insert into public.inbox_channels (code, name, kind, source_code, updated_by)
  values (lower(btrim(p_code)), btrim(p_name), p_kind,
          case p_kind when 'email' then 'email' when 'import' then 'exhibition' else 'website' end, auth.uid());
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. List view (contact details masked for view-only roles)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace view public.sales_inbox_list as
with me as (select public.os_has_permission('sales.inbox', 'approve') as full_view)
select i.id, i.channel_code, ch.name as channel_name, ch.kind as channel_kind, i.received_at, i.status, i.review_reason,
       i.extract_status,
       coalesce(nullif(btrim(i.from_name), ''), i.ai->>'name', i.parsed->>'name') as name,
       case when me.full_view then coalesce(i.from_phone, i.ai->>'phone', i.parsed->>'phone')
            else public.os_mask_phone(coalesce(i.from_phone, i.ai->>'phone', i.parsed->>'phone')) end as phone,
       case when me.full_view then coalesce(i.from_email, i.ai->>'email', i.parsed->>'email')
            else public.os_mask_email(coalesce(i.from_email, i.ai->>'email', i.parsed->>'email')) end as email,
       i.subject,
       case when me.full_view then i.body
            else regexp_replace(regexp_replace(i.body, '(\+?91[\s-]?)?[6-9]\d{4}[\s-]?\d{5}', '••••• •••••', 'g'),
                                '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '•••@•••', 'g') end as body,
       coalesce(i.city, i.ai->>'city', i.parsed->>'city') as city,
       coalesce(i.pincode, i.ai->>'pincode', i.parsed->>'pincode') as pincode,
       coalesce(i.product_interest, i.ai->>'product_interest', i.parsed->>'product_interest') as product_interest,
       i.ai->>'summary' as ai_summary, i.ai->>'budget' as budget,
       coalesce(i.segment_code, i.ai->>'segment_code', ch.segment_code) as segment_code,
       coalesce(i.brand_id, (select id from public.brands b where b.code = coalesce(i.ai->>'brand_code', i.parsed->>'brand_code')),
                ch.brand_id) as brand_id,
       i.campaign, i.utm, i.lead_id, l.title as lead_title, i.assigned_to, ap.full_name as assigned_name,
       i.rule_id, r.name as rule_name, i.decided_by, dp.full_name as decided_by_name, i.decided_at, i.note,
       i.created_by, cp.full_name as created_by_name, me.full_view
from public.inbox_items i
cross join me
join public.inbox_channels ch on ch.code = i.channel_code
left join public.leads l on l.id = i.lead_id
left join public.profiles ap on ap.id = i.assigned_to
left join public.profiles dp on dp.id = i.decided_by
left join public.profiles cp on cp.id = i.created_by
left join public.lead_assignment_rules r on r.id = i.rule_id
where public.os_has_permission('sales.inbox', 'view');

revoke all on public.sales_inbox_list from anon, public;
grant select on public.sales_inbox_list to authenticated;

-- Rules with the people's names (inbox users may not be able to read each other's profiles)
create or replace view public.lead_assignment_rule_list as
select r.*,
       coalesce((select array_agg(p.full_name order by array_position(r.user_ids, p.id))
                 from public.profiles p where p.id = any(r.user_ids)), '{}') as user_names
from public.lead_assignment_rules r
where public.os_has_permission('sales.inbox', 'view');
revoke all on public.lead_assignment_rule_list from anon, public;
grant select on public.lead_assignment_rule_list to authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 10. Function permissions
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$
declare f text;
begin
  -- Signed-in staff (each checks rights itself)
  foreach f in array array[
    'os_inbox_parse(text)', 'os_inbox_capture(text, jsonb, text)', 'os_inbox_convert(uuid, jsonb)',
    'os_inbox_attach(uuid, uuid)', 'os_inbox_dismiss(uuid, text, text)', 'os_inbox_rule_save(uuid, jsonb)',
    'os_inbox_rule_delete(uuid)', 'os_inbox_preview(uuid)', 'os_inbox_channel_token(text)',
    'os_inbox_channel_save(text, jsonb)', 'os_inbox_channel_add(text, text, text)'
  ] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated, service_role', f);
  end loop;
  -- Server only (webhooks, AI step, cron) and internal helpers
  foreach f in array array[
    'os_inbox_receive(text, jsonb, boolean, uuid)', 'os_inbox_webhook(text, text, jsonb, boolean)',
    'os_inbox_set_ai(uuid, jsonb, boolean, text, int, int, text)', 'os_inbox_sweep()', 'os_inbox_route(uuid)',
    'os_inbox_make_lead(uuid, uuid, jsonb, uuid, uuid)', 'os_inbox_ai_ready()',
    'os_inbox_pick_owner(public.inbox_items, jsonb, boolean)', 'os_inbox_find_contact(text, text)',
    'os_inbox_fields(public.inbox_items)', 'os_user_can_take_leads(uuid)', 'os_inbox_require(text)'
  ] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;

insert into supabase_migrations.schema_migrations (version, name) values ('20261224100000', 'phase1c_inbox');

-- ═════ 20261225100000_phase2a_kickoff_design.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261225100000') then raise exception 'Step already run: 20261225100000_phase2a_kickoff_design.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 2a · Kickoff tasks and the Design workspace
-- When the OM releases an order: each department gets its kickoff tasks, and lines that need design work go to the
-- least-loaded designer as one design job. Drawings are versioned and approved (customer drawings by the customer,
-- technical drawings by the Design Lead). Design freeze moves the order on to production planning. Change requests
-- are raised by anyone on the order and decided by Operations; after freeze an approved change reopens design.
-- Additive only: new tables, new columns on ERP tables, widened checks. No SalaryBox table is touched.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Permissions and settings
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.role_template_permissions (role_template_id, module_code, action, scope)
select rt.id, 'design', a.action, 'all'
from (values
  ('production_manager', array['view']),
  ('factory_manager', array['view']),
  ('qc_supervisor', array['view'])
) as g(code, actions)
join public.role_templates rt on rt.code = g.code
cross join unnest(g.actions) as a(action)
on conflict do nothing;

insert into public.os_settings (key, value, description) values
  ('design.job_days', '5', 'Days a designer gets for a design job before it shows as overdue'),
  ('design.assign_roles', '["product_designer", "jr_designer"]', 'Role templates that receive design jobs automatically'),
  ('kickoff.auto_tasks', 'true', 'Create kickoff tasks for each department when an order is released')
on conflict (key) do nothing;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.orders add column if not exists design_status text not null default 'not_needed'
  check (design_status in ('not_needed', 'in_design', 'frozen'));
alter table public.orders add column if not exists design_frozen_at timestamptz;

alter table public.order_events drop constraint if exists order_events_kind_check;
alter table public.order_events add constraint order_events_kind_check check (kind in
  ('booked', 'payment', 'payment_verified', 'payment_rejected', 'po_submitted', 'po_verified', 'po_rejected',
   'materials_saved', 'materials_approved', 'materials_reopened', 'site_saved', 'ready', 'released', 'override',
   'cancelled', 'note', 'imported',
   'tasks_created', 'task_done', 'task_skipped', 'design_assigned', 'design_output', 'design_approved',
   'design_declined', 'design_frozen', 'design_reopened', 'change_requested', 'change_decided'));

-- What each department must do when an order is released (or when its design is frozen)
create table if not exists public.kickoff_task_templates (
  id uuid primary key default gen_random_uuid(),
  department_code text not null,
  title text not null,
  description text,
  assign_role text not null,                           -- role template code; the least-loaded active person gets it
  trigger_on text not null default 'release' check (trigger_on in ('release', 'freeze')),
  condition text not null default 'always' check (condition in
    ('always', 'custom_lines', 'standard_only', 'project', 'installation', 'swing_ceiling')),
  due_days int not null default 2 check (due_days between 0 and 90),
  sort int not null default 100,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

insert into public.kickoff_task_templates (department_code, title, description, assign_role, trigger_on, condition, due_days, sort)
select * from (values
  ('operations', 'Kickoff meeting with design, purchase, production and logistics',
   'Project orders only. Agree the plan, lots and dates; note action items on the order.', 'om', 'release', 'project', 2, 10),
  ('purchase', 'Check materials and raise purchase requests',
   'Fabric, wicker/rope, aluminium, MS, foam and traded items for this order. Shade lots by MS code.', 'purchase_manager', 'release', 'always', 2, 20),
  ('production', 'Plan production for this order',
   'Job cards per line and job-work dispatches. Standard items can start now.', 'production_manager', 'release', 'standard_only', 3, 30),
  ('production', 'Plan production from the frozen design',
   'Design is frozen: plan job cards and job work from the approved technical drawings.', 'production_manager', 'freeze', 'custom_lines', 3, 31),
  ('logistics', 'Pencil a dispatch slot',
   'Tentative dispatch and installation slot; confirm once production dates are known.', 'logistics_manager', 'release', 'always', 5, 40),
  ('installation', 'Swing ceiling site check',
   'Visit the site, check the ceiling and hanging point, and record photos before scheduling.', 'install_lead', 'release', 'swing_ceiling', 4, 50)
) as v(department_code, title, description, assign_role, trigger_on, condition, due_days, sort)
where not exists (select 1 from public.kickoff_task_templates);

create table if not exists public.order_tasks (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  template_id uuid references public.kickoff_task_templates(id) on delete set null,
  department_code text not null,
  title text not null,
  description text,
  assign_role text,
  assigned_to uuid references public.profiles(id) on delete set null,
  due_at timestamptz,
  status text not null default 'open' check (status in ('open', 'done', 'skipped')),
  note text,
  done_by uuid references public.profiles(id) on delete set null,
  done_at timestamptz,
  overdue_notified_at timestamptz,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (order_id, template_id)
);
create index if not exists order_tasks_open on public.order_tasks (assigned_to, status, due_at);
create index if not exists order_tasks_order on public.order_tasks (order_id);

create table if not exists public.design_jobs (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null unique references public.orders(id) on delete cascade,
  designer_id uuid references public.profiles(id) on delete set null,
  brand_id uuid references public.brands(id),
  status text not null default 'open' check (status in ('open', 'in_progress', 'customer_review', 'frozen', 'cancelled')),
  brief text,
  due_at timestamptz,
  started_at timestamptz,
  frozen_at timestamptz,
  frozen_by uuid references public.profiles(id) on delete set null,
  reopened_count int not null default 0,
  overdue_notified_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index if not exists design_jobs_designer on public.design_jobs (designer_id, status);

create table if not exists public.design_job_lines (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.design_jobs(id) on delete cascade,
  order_line_id uuid not null references public.order_lines(id) on delete cascade,
  needs_customer_drawing boolean not null default true,
  needs_technical_drawing boolean not null default true,
  note text,
  unique (job_id, order_line_id)
);

create table if not exists public.design_outputs (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.design_jobs(id) on delete cascade,
  order_line_id uuid references public.order_lines(id) on delete cascade,   -- null = the whole order
  kind text not null check (kind in ('customer_drawing', 'render', 'technical_drawing', 'other')),
  version int not null default 1,
  attachment_id uuid not null references public.attachments(id) on delete restrict,
  status text not null default 'draft' check (status in ('draft', 'sent', 'approved', 'declined', 'superseded')),
  note text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  decided_by uuid references public.profiles(id) on delete set null,
  decided_at timestamptz,
  decision_method text check (decision_method in ('whatsapp', 'email', 'signed_sheet', 'in_person', 'internal')),
  proof_attachment_id uuid references public.attachments(id) on delete set null,
  decision_note text
);
create index if not exists design_outputs_job on public.design_outputs (job_id, order_line_id, kind, version desc);

create table if not exists public.order_change_requests (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  order_line_id uuid references public.order_lines(id) on delete set null,
  description text not null,
  after_freeze boolean not null default false,
  cost_note text,                                      -- price or cost impact, filled when deciding
  status text not null default 'open' check (status in ('open', 'approved', 'declined')),
  raised_by uuid references public.profiles(id) on delete set null,
  raised_at timestamptz not null default now(),
  decided_by uuid references public.profiles(id) on delete set null,
  decided_at timestamptz,
  decision_note text
);
create index if not exists order_change_requests_open on public.order_change_requests (status, raised_at);

update public.attachment_entity_types set table_name = 'design_jobs' where entity_type = 'design_job';

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Who sees and does what
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_my_role_code(p_user uuid default null)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select rt.code from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
  where ua.user_id = coalesce(p_user, auth.uid()) and ua.is_active;
$$;

-- Operations: decides change requests, reassigns and skips tasks
create or replace function public.os_is_ops_manager()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.os_permission_scope('sales.orders', 'approve') = 'all', false) or public.os_is_top_exec();
$$;

create or replace function public.os_design_job_visible(p_job uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.design_jobs j where j.id = p_job
                 and (public.os_can_see_owned('design', j.designer_id, j.brand_id) or public.os_order_visible(j.order_id)));
$$;

-- The designer (or their lead) may work on the job while it is not frozen
create or replace function public.os_design_can_edit(p_job uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.design_jobs j where j.id = p_job
                 and public.os_can_act_owned('design', 'edit', j.designer_id, j.brand_id));
$$;

create or replace function public.os_design_is_lead()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.os_permission_scope('design', 'approve') = 'all', false);
$$;

create or replace function public.os_task_visible(p_task uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.order_tasks t where t.id = p_task
                 and (t.assigned_to = auth.uid() or t.assign_role = public.os_my_role_code()
                      or public.os_is_ops_manager() or public.os_order_visible(t.order_id)));
$$;

revoke all on function public.os_my_role_code(uuid), public.os_is_ops_manager(), public.os_design_job_visible(uuid),
  public.os_design_can_edit(uuid), public.os_design_is_lead(), public.os_task_visible(uuid) from public, anon;
grant execute on function public.os_my_role_code(uuid), public.os_is_ops_manager(), public.os_design_job_visible(uuid),
  public.os_design_can_edit(uuid), public.os_design_is_lead(), public.os_task_visible(uuid) to authenticated, service_role;

-- Files: design jobs join the record-visibility rule (orders as in Phase 1b)
create or replace function public.os_entity_visible(p_entity_type text, p_entity_id uuid, p_action text default 'view')
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  t public.attachment_entity_types;
  o public.orders;
  j public.design_jobs;
begin
  if auth.uid() is null then
    return false;
  end if;
  if p_entity_type = 'order' then
    select * into o from public.orders where id = p_entity_id;
    if not found then return false; end if;
    return coalesce(case p_action
      when 'view' then public.os_can_see_owned('sales.orders', o.salesperson_id, o.brand_id)
                       or public.os_order_sales_side(o.salesperson_id, o.brand_id)
      when 'delete' then coalesce(public.os_has_permission('accounts', 'approve'), false)
                         or public.os_permission_scope('sales.orders', 'edit') is not distinct from 'all'
      else o.status <> 'cancelled' and (public.os_order_sales_side(o.salesperson_id, o.brand_id)
                                        or public.os_is_doc_verifier())
    end, false);
  end if;
  if p_entity_type = 'design_job' then
    select * into j from public.design_jobs where id = p_entity_id;
    if not found then return false; end if;
    select * into o from public.orders where id = j.order_id;
    return coalesce(case p_action
      when 'view' then public.os_design_job_visible(j.id)
      when 'delete' then public.os_design_is_lead()
      -- designers add drawings; the sales side adds the customer's approval proof
      else j.status <> 'cancelled' and (public.os_design_can_edit(j.id)
                                        or public.os_order_sales_side(o.salesperson_id, o.brand_id))
    end, false);
  end if;
  select * into t from public.attachment_entity_types where entity_type = p_entity_type;
  if not found or not public.os_has_permission(t.module_code, p_action) then
    return false;
  end if;
  return case t.table_name
    when 'leads' then exists (select 1 from public.leads l where l.id = p_entity_id
                              and public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id))
    when 'quotes' then exists (select 1 from public.quotes q where q.id = p_entity_id
                               and public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id))
    when 'contacts' then exists (select 1 from public.contacts c where c.id = p_entity_id
                                 and (public.os_permission_scope('sales.leads', 'view') = 'all'
                                      or public.os_has_permission('accounts', 'view')))
    when 'products' then exists (select 1 from public.products x where x.id = p_entity_id)
    when 'finish_options' then exists (select 1 from public.finish_options x where x.id = p_entity_id)
    else t.table_name is null
  end;
end;
$$;
revoke all on function public.os_entity_visible(text, uuid, text) from public, anon;
grant execute on function public.os_entity_visible(text, uuid, text) to authenticated, service_role;

alter table public.kickoff_task_templates enable row level security;
alter table public.order_tasks enable row level security;
alter table public.design_jobs enable row level security;
alter table public.design_job_lines enable row level security;
alter table public.design_outputs enable row level security;
alter table public.order_change_requests enable row level security;
revoke all on public.kickoff_task_templates, public.order_tasks, public.design_jobs, public.design_job_lines,
  public.design_outputs, public.order_change_requests from anon, authenticated;

grant select on public.kickoff_task_templates to authenticated;
drop policy if exists "Read: staff" on public.kickoff_task_templates;
create policy "Read: staff" on public.kickoff_task_templates for select to authenticated
  using (public.os_my_role_code() is not null or public.is_super_admin(auth.uid()));
-- Tasks, jobs, outputs and change requests are read through the views below

drop trigger if exists os_audit on public.kickoff_task_templates;
create trigger os_audit after insert or update or delete on public.kickoff_task_templates
  for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_audit on public.order_tasks;
create trigger os_audit after insert or update or delete on public.order_tasks
  for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_audit on public.design_jobs;
create trigger os_audit after insert or update or delete on public.design_jobs
  for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_audit on public.design_outputs;
create trigger os_audit after insert or update or delete on public.design_outputs
  for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_audit on public.order_change_requests;
create trigger os_audit after insert or update or delete on public.order_change_requests
  for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_touch on public.kickoff_task_templates;
create trigger os_touch before update on public.kickoff_task_templates for each row execute function public.os_touch_updated();
drop trigger if exists os_touch on public.order_tasks;
create trigger os_touch before update on public.order_tasks for each row execute function public.os_touch_updated();
drop trigger if exists os_touch on public.design_jobs;
create trigger os_touch before update on public.design_jobs for each row execute function public.os_touch_updated();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Notifications
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('orders.task_assigned', 'sales.orders', 'Kickoff task for you', 'A released order needs something from your department', false, 70),
  ('orders.task_overdue', 'sales.orders', 'Kickoff task overdue', 'A kickoff task passed its due date', false, 71),
  ('design.job_assigned', 'design', 'Design job for you', 'A released order has lines that need design', false, 72),
  ('design.job_overdue', 'design', 'Design job overdue', 'A design job passed its due date', false, 73),
  ('design.output_sent', 'design', 'Drawing ready for the customer', 'The designer sent a drawing or render for customer approval', false, 74),
  ('design.output_decided', 'design', 'Drawing approved or declined', 'The customer or Design Lead decided on a drawing', false, 75),
  ('design.tech_to_approve', 'design', 'Technical drawing to approve', 'A technical drawing waits for the Design Lead', false, 76),
  ('design.frozen', 'design', 'Design frozen', 'The order''s design is frozen and moves to production planning', false, 77),
  ('orders.change_requested', 'sales.orders', 'Change request', 'Someone asked to change a released order', true, 78),
  ('orders.change_decided', 'sales.orders', 'Change request decided', 'Operations approved or declined a change', false, 79)
on conflict (key) do nothing;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('orders.task_assigned', 'owner', null, '{in_app,push}'),
  ('orders.task_overdue', 'owner', null, '{in_app,push}'),
  ('orders.task_overdue', 'role', 'om', '{in_app}'),
  ('design.job_assigned', 'owner', null, '{in_app,push}'),
  ('design.job_assigned', 'role', 'design_lead', '{in_app}'),
  ('design.job_overdue', 'owner', null, '{in_app,push}'),
  ('design.job_overdue', 'role', 'design_lead', '{in_app,push}'),
  ('design.output_sent', 'owner', null, '{in_app,push}'),
  ('design.output_decided', 'owner', null, '{in_app,push}'),
  ('design.tech_to_approve', 'role', 'design_lead', '{in_app,push}'),
  ('design.frozen', 'owner', null, '{in_app,push}'),
  ('design.frozen', 'role', 'om', '{in_app}'),
  ('design.frozen', 'role', 'production_manager', '{in_app,push}'),
  ('orders.change_requested', 'role', 'om', '{in_app,push}'),
  ('orders.change_requested', 'owner', null, '{in_app}'),
  ('orders.change_decided', 'owner', null, '{in_app,push}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Kickoff
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- A product line needs design when it is not a plain catalogue item
create or replace function public.os_line_needs_design(l public.order_lines)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select l.line_kind = 'product' and (
    l.product_id is null
    or nullif(btrim(l.customisation_note), '') is not null
    or not coalesce((select p.is_catalogue and not p.archived from public.products p where p.id = l.product_id), false));
$$;

-- Least-loaded active person with one of these role templates (open tasks or open design jobs)
create or replace function public.os_pick_person(p_roles text[], p_kind text default 'task')
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select ua.user_id
  from public.user_access ua
  join public.role_templates rt on rt.id = ua.role_template_id
  join public.profiles p on p.id = ua.user_id
  where ua.is_active and rt.code = any (p_roles) and lower(coalesce(p.status, 'active')) = 'active'
  order by case when p_kind = 'design'
                then (select count(*) from public.design_jobs j where j.designer_id = ua.user_id
                      and j.status in ('open', 'in_progress', 'customer_review'))
                else (select count(*) from public.order_tasks t where t.assigned_to = ua.user_id and t.status = 'open') end,
           (select max(created_at) from public.design_jobs j where j.designer_id = ua.user_id) nulls first,
           p.full_name
  limit 1;
$$;

create or replace function public.os_kickoff_condition(p_order uuid, p_condition text)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  o public.orders;
  has_custom boolean;
begin
  select * into o from public.orders where id = p_order;
  select exists (select 1 from public.order_lines l where l.order_id = p_order and public.os_line_needs_design(l))
    into has_custom;
  return case p_condition
    when 'always' then true
    when 'custom_lines' then has_custom
    when 'standard_only' then not has_custom
    when 'project' then o.segment_code in ('b2b', 'hospitality', 'institutional', 'pmc')
    when 'installation' then coalesce(o.installation_needed, false)
    when 'swing_ceiling' then o.swing_hanging = 'ceiling'
    else false
  end;
end;
$$;

-- Create the tasks for one trigger (release or freeze); returns how many were made
create or replace function public.os_kickoff_tasks(p_order uuid, p_trigger text)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  t public.kickoff_task_templates;
  o public.orders;
  v_user uuid;
  v_id uuid;
  n int := 0;
begin
  if coalesce((select (value)::text::boolean from public.os_settings where key = 'kickoff.auto_tasks'), true) = false then
    return 0;
  end if;
  select * into o from public.orders where id = p_order;
  for t in select * from public.kickoff_task_templates where is_active and trigger_on = p_trigger order by sort loop
    continue when not public.os_kickoff_condition(p_order, t.condition);
    v_user := public.os_pick_person(array[t.assign_role]);
    insert into public.order_tasks (order_id, template_id, department_code, title, description, assign_role, assigned_to,
                                    due_at, created_by)
    values (p_order, t.id, t.department_code, t.title, t.description, t.assign_role, v_user,
            date_trunc('day', now()) + make_interval(days => t.due_days) + interval '18 hours', auth.uid())
    on conflict (order_id, template_id) do nothing
    returning id into v_id;
    continue when v_id is null;
    n := n + 1;
    if v_user is not null then
      perform public.os_notify('orders.task_assigned', t.title || ' · ' || coalesce(o.number, 'order'),
        'Due ' || to_char(date_trunc('day', now()) + make_interval(days => t.due_days), 'DD Mon'),
        '/orders/' || p_order, v_user, 'order', p_order);
    end if;
  end loop;
  if n > 0 then
    perform public.os_order_event(p_order, 'tasks_created',
      n || ' kickoff task' || case when n = 1 then '' else 's' end || case when p_trigger = 'freeze' then ' after design freeze' else '' end);
  end if;
  return n;
end;
$$;

-- Start design for the lines that need it (plus p_line, when a change request brings a standard line into design);
-- returns the job id (null when nothing needs design)
create or replace function public.os_design_start(p_order uuid, p_line uuid default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.orders;
  v_job uuid;
  v_designer uuid;
  v_roles text[];
  days int := coalesce((select (value)::text::int from public.os_settings where key = 'design.job_days'), 5);
begin
  select * into o from public.orders where id = p_order;
  if not exists (select 1 from public.order_lines l where l.order_id = p_order
                 and (public.os_line_needs_design(l) or l.id = p_line)) then
    update public.orders set design_status = 'not_needed' where id = p_order;
    return null;
  end if;
  select coalesce(array_agg(x), array['product_designer', 'jr_designer']) into v_roles
  from jsonb_array_elements_text(coalesce((select value from public.os_settings where key = 'design.assign_roles'), '[]')) x;
  v_designer := public.os_pick_person(v_roles, 'design');
  insert into public.design_jobs (order_id, designer_id, brand_id, due_at, brief)
  values (p_order, v_designer, o.brand_id, date_trunc('day', now()) + make_interval(days => days) + interval '18 hours',
          nullif(btrim(o.site_notes), ''))
  on conflict (order_id) do nothing
  returning id into v_job;
  if v_job is null then return (select id from public.design_jobs where order_id = p_order); end if;
  insert into public.design_job_lines (job_id, order_line_id)
  select v_job, l.id from public.order_lines l where l.order_id = p_order and (public.os_line_needs_design(l) or l.id = p_line)
  on conflict do nothing;
  update public.orders set design_status = 'in_design' where id = p_order;
  perform public.os_order_event(p_order, 'design_assigned',
    'Design job for ' || (select count(*) from public.design_job_lines where job_id = v_job) || ' line(s)'
    || coalesce(' → ' || (select full_name from public.profiles where id = v_designer), ' (no designer available)'));
  perform public.os_notify('design.job_assigned', 'Design job · ' || coalesce(o.number, 'order'),
    (select count(*) from public.design_job_lines where job_id = v_job) || ' line(s) to design',
    '/design/jobs/' || v_job, v_designer, 'design_job', v_job);
  return v_job;
end;
$$;

-- Everything that happens after release
create or replace function public.os_kickoff_start(p_order uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job uuid;
begin
  v_job := public.os_design_start(p_order);
  update public.orders set status = case when v_job is null then 'in_production' else 'in_design' end
  where id = p_order and status = 'released';
  perform public.os_kickoff_tasks(p_order, 'release');
end;
$$;

-- Release (Phase 1b) now starts kickoff straight after
create or replace function public.os_order_release(p_order uuid, p_override_reason text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.orders;
  g jsonb;
  v_override boolean;
begin
  select * into o from public.orders where id = p_order for update;
  if not found then raise exception 'Order not found'; end if;
  if not public.os_can_act_owned('sales.orders', 'approve', o.salesperson_id, o.brand_id) then
    raise exception 'Only Operations can release orders' using errcode = '42501';
  end if;
  if o.status <> 'booked' then raise exception 'This order is not waiting for kickoff'; end if;
  perform public.os_order_refresh(p_order);
  select * into o from public.orders where id = p_order;
  g := public.os_order_gate_calc(p_order);
  v_override := not (g->>'all_ok')::boolean;
  if v_override then
    if not public.os_is_top_exec() then
      raise exception '% kickoff check(s) are still open. Only the GM or MD can release with checks open.', g->>'open'
        using errcode = '42501';
    end if;
    if nullif(btrim(p_override_reason), '') is null then
      raise exception 'Add the reason for releasing with checks open';
    end if;
  end if;
  update public.orders set status = 'released', released_at = now(), released_by = auth.uid(),
    release_override = v_override, release_reason = case when v_override then btrim(p_override_reason) end,
    release_checks = g
  where id = p_order;
  if v_override then
    perform public.os_order_event(p_order, 'override', btrim(p_override_reason), g);
  end if;
  perform public.os_order_event(p_order, 'released', 'Released to design and production');
  perform public.os_notify('orders.released', 'Order released · ' || coalesce(o.number, 'order'),
    case when v_override then 'Released with checks open: ' || btrim(p_override_reason) end,
    '/orders/' || o.id, o.salesperson_id, 'order', o.id);
  perform public.os_kickoff_start(p_order);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Tasks
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_task_done(p_task uuid, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  t public.order_tasks;
begin
  select * into t from public.order_tasks where id = p_task for update;
  if not found then raise exception 'Task not found'; end if;
  if not (t.assigned_to = auth.uid() or t.assign_role = public.os_my_role_code() or public.os_is_ops_manager()) then
    raise exception 'Only the person on this task, their team or Operations can close it' using errcode = '42501';
  end if;
  if t.status <> 'open' then raise exception 'This task is already closed'; end if;
  update public.order_tasks set status = 'done', done_by = auth.uid(), done_at = now(),
         note = coalesce(nullif(btrim(p_note), ''), note)
  where id = p_task;
  perform public.os_order_event(t.order_id, 'task_done', t.title || coalesce(': ' || nullif(btrim(p_note), ''), ''));
end;
$$;

create or replace function public.os_task_skip(p_task uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  t public.order_tasks;
begin
  if not public.os_is_ops_manager() then raise exception 'Only Operations can skip a task' using errcode = '42501'; end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'Say why the task is not needed'; end if;
  select * into t from public.order_tasks where id = p_task for update;
  if not found then raise exception 'Task not found'; end if;
  if t.status <> 'open' then raise exception 'This task is already closed'; end if;
  update public.order_tasks set status = 'skipped', done_by = auth.uid(), done_at = now(), note = btrim(p_reason)
  where id = p_task;
  perform public.os_order_event(t.order_id, 'task_skipped', t.title || ': ' || btrim(p_reason));
end;
$$;

create or replace function public.os_task_assign(p_task uuid, p_user uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  t public.order_tasks;
  o public.orders;
begin
  select * into t from public.order_tasks where id = p_task for update;
  if not found then raise exception 'Task not found'; end if;
  if not (public.os_is_ops_manager() or (t.assign_role = public.os_my_role_code() and t.assigned_to is distinct from p_user
          and (t.assigned_to = auth.uid() or t.assigned_to is null))) then
    raise exception 'Only Operations can move this task' using errcode = '42501';
  end if;
  if t.status <> 'open' then raise exception 'This task is already closed'; end if;
  if not exists (select 1 from public.user_access ua join public.profiles p on p.id = ua.user_id
                 where ua.user_id = p_user and ua.is_active and lower(coalesce(p.status, 'active')) = 'active') then
    raise exception 'Choose an active person';
  end if;
  update public.order_tasks set assigned_to = p_user, overdue_notified_at = null where id = p_task;
  select * into o from public.orders where id = t.order_id;
  if p_user <> auth.uid() then
    perform public.os_notify('orders.task_assigned', t.title || ' · ' || coalesce(o.number, 'order'),
      'Given to you by ' || coalesce((select full_name from public.profiles where id = auth.uid()), 'Operations'),
      '/orders/' || t.order_id, p_user, 'order', t.order_id);
  end if;
end;
$$;

-- People a task can go to: the same role first, then everyone active (Operations only)
create or replace function public.os_task_people(p_task uuid)
returns table (id uuid, full_name text, role_name text, same_role boolean)
language sql
stable
security definer
set search_path = public
as $$
  select p.id, p.full_name, rt.name, rt.code = t.assign_role
  from public.order_tasks t
  join public.user_access ua on ua.is_active
  join public.role_templates rt on rt.id = ua.role_template_id
  join public.profiles p on p.id = ua.user_id and lower(coalesce(p.status, 'active')) = 'active'
  where t.id = p_task and public.os_task_visible(p_task)
    and (rt.code = t.assign_role or public.os_is_ops_manager())
  order by rt.code = t.assign_role desc, p.full_name;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Design
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_design_require_edit(p_job uuid)
returns public.design_jobs
language plpgsql
security definer
set search_path = public
as $$
declare
  j public.design_jobs;
begin
  select * into j from public.design_jobs where id = p_job for update;
  if not found then raise exception 'Design job not found'; end if;
  if not public.os_design_can_edit(p_job) then
    raise exception 'Only the designer on this job or the Design Lead can change it' using errcode = '42501';
  end if;
  if j.status in ('frozen', 'cancelled') then
    raise exception 'The design is frozen. Raise a change request to reopen it.';
  end if;
  return j;
end;
$$;

-- Add a drawing (a new version of that line + kind)
create or replace function public.os_design_output_add(p_job uuid, p_line uuid, p_kind text, p_attachment uuid,
                                                       p_note text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  j public.design_jobs;
  v int;
  v_id uuid;
begin
  j := public.os_design_require_edit(p_job);
  if p_kind not in ('customer_drawing', 'render', 'technical_drawing', 'other') then raise exception 'Unknown drawing kind'; end if;
  if p_line is not null and not exists (select 1 from public.design_job_lines where job_id = p_job and order_line_id = p_line) then
    raise exception 'That line is not part of this design job';
  end if;
  if not exists (select 1 from public.attachments a where a.id = p_attachment and a.entity_type = 'design_job'
                 and a.entity_id = p_job and a.status = 'ready') then
    raise exception 'Upload the file to this design job first';
  end if;
  select coalesce(max(version), 0) + 1 into v from public.design_outputs
  where job_id = p_job and order_line_id is not distinct from p_line and kind = p_kind;
  update public.design_outputs set status = 'superseded'
  where job_id = p_job and order_line_id is not distinct from p_line and kind = p_kind and status in ('draft', 'sent', 'approved', 'declined');
  insert into public.design_outputs (job_id, order_line_id, kind, version, attachment_id, note, created_by)
  values (p_job, p_line, p_kind, v, p_attachment, nullif(btrim(p_note), ''), auth.uid())
  returning id into v_id;
  update public.design_jobs set status = case when status = 'open' then 'in_progress' else status end,
         started_at = coalesce(started_at, now())
  where id = p_job;
  perform public.os_order_event(j.order_id, 'design_output',
    replace(initcap(replace(p_kind, '_', ' ')), 'Customer Drawing', 'Customer drawing') || ' v' || v || ' added');
  if p_kind = 'technical_drawing' then
    perform public.os_notify('design.tech_to_approve', 'Technical drawing to approve · '
      || coalesce((select number from public.orders where id = j.order_id), 'order'),
      'Version ' || v, '/design/jobs/' || p_job, null, 'design_job', p_job);
  end if;
  return v_id;
end;
$$;

-- Send a customer drawing or render to the salesperson to share with the customer
create or replace function public.os_design_output_send(p_output uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  d public.design_outputs;
  j public.design_jobs;
  o public.orders;
begin
  select * into d from public.design_outputs where id = p_output for update;
  if not found then raise exception 'Drawing not found'; end if;
  j := public.os_design_require_edit(d.job_id);
  if d.kind not in ('customer_drawing', 'render') then raise exception 'Only customer drawings and renders go to the customer'; end if;
  if d.status <> 'draft' then raise exception 'This version was already sent or decided'; end if;
  update public.design_outputs set status = 'sent', sent_at = now() where id = p_output;
  update public.design_jobs set status = 'customer_review' where id = d.job_id and status in ('open', 'in_progress');
  select * into o from public.orders where id = j.order_id;
  perform public.os_notify('design.output_sent', 'Drawing ready for the customer · ' || coalesce(o.number, 'order'),
    'Share it with the customer and record their answer on the order', '/orders/' || o.id, o.salesperson_id, 'order', o.id);
end;
$$;

-- Record the decision. Customer drawings/renders: the sales side or the design team, with method and proof.
-- Technical drawings: the Design Lead.
create or replace function public.os_design_output_decide(p_output uuid, p_approve boolean, p_method text default null,
                                                          p_proof uuid default null, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  d public.design_outputs;
  j public.design_jobs;
  o public.orders;
begin
  select * into d from public.design_outputs where id = p_output for update;
  if not found then raise exception 'Drawing not found'; end if;
  select * into j from public.design_jobs where id = d.job_id for update;
  select * into o from public.orders where id = j.order_id;
  if j.status in ('frozen', 'cancelled') then raise exception 'The design is frozen'; end if;
  if d.status not in ('draft', 'sent') then raise exception 'This version is already decided or replaced'; end if;
  if d.kind = 'technical_drawing' then
    if not public.os_design_is_lead() then
      raise exception 'Only the Design Lead approves technical drawings' using errcode = '42501';
    end if;
    p_method := 'internal';
  else
    if not (public.os_design_can_edit(j.id) or public.os_order_sales_side(o.salesperson_id, o.brand_id)) then
      raise exception 'Only the salesperson or the design team can record the customer''s answer' using errcode = '42501';
    end if;
    if p_method is null or p_method not in ('whatsapp', 'email', 'signed_sheet', 'in_person') then
      raise exception 'Say how the customer answered';
    end if;
    if p_approve and p_method <> 'in_person' and p_proof is null then
      raise exception 'Attach the customer''s message or signed sheet as proof';
    end if;
    if p_proof is not null and not exists (select 1 from public.attachments a where a.id = p_proof
        and a.status = 'ready' and ((a.entity_type = 'design_job' and a.entity_id = j.id)
                                    or (a.entity_type = 'order' and a.entity_id = o.id))) then
      raise exception 'The proof must be a file on this order or design job';
    end if;
  end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Say what needs to change'; end if;
  update public.design_outputs set status = case when p_approve then 'approved' else 'declined' end,
         decided_by = auth.uid(), decided_at = now(), decision_method = p_method, proof_attachment_id = p_proof,
         decision_note = nullif(btrim(p_note), '')
  where id = p_output;
  if not p_approve then
    update public.design_jobs set status = 'in_progress' where id = j.id and status = 'customer_review';
  elsif not exists (select 1 from public.design_outputs x where x.job_id = j.id and x.status = 'sent') then
    update public.design_jobs set status = 'in_progress' where id = j.id and status = 'customer_review';
  end if;
  perform public.os_order_event(o.id, case when p_approve then 'design_approved' else 'design_declined' end,
    replace(initcap(replace(d.kind, '_', ' ')), 'Customer Drawing', 'Customer drawing') || ' v' || d.version
    || case when p_approve then ' approved' else ' declined' end || coalesce(': ' || nullif(btrim(p_note), ''), ''));
  if auth.uid() is distinct from j.designer_id then
    perform public.os_notify('design.output_decided',
      case when p_approve then 'Approved · ' else 'Changes asked · ' end || coalesce(o.number, 'order'),
      coalesce(nullif(btrim(p_note), ''), replace(d.kind, '_', ' ') || ' v' || d.version),
      '/design/jobs/' || j.id, j.designer_id, 'design_job', j.id);
  end if;
end;
$$;

-- Lead: which outputs a line needs (before freeze)
create or replace function public.os_design_line_set(p_job uuid, p_line uuid, p_customer boolean, p_technical boolean,
                                                     p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  j public.design_jobs;
begin
  j := public.os_design_require_edit(p_job);
  if not public.os_design_is_lead() and (not p_customer or not p_technical) then
    raise exception 'Only the Design Lead can mark a drawing as not needed' using errcode = '42501';
  end if;
  update public.design_job_lines set needs_customer_drawing = p_customer, needs_technical_drawing = p_technical,
         note = nullif(btrim(p_note), '')
  where job_id = p_job and order_line_id = p_line;
  if not found then raise exception 'That line is not part of this design job'; end if;
end;
$$;

-- Lead: add another line of the order to the job (e.g. a catalogue item with a small change)
create or replace function public.os_design_line_add(p_job uuid, p_line uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  j public.design_jobs;
begin
  j := public.os_design_require_edit(p_job);
  if not exists (select 1 from public.order_lines l where l.id = p_line and l.order_id = j.order_id and l.line_kind = 'product') then
    raise exception 'That line is not on this order';
  end if;
  insert into public.design_job_lines (job_id, order_line_id) values (p_job, p_line) on conflict do nothing;
end;
$$;

create or replace function public.os_design_assign(p_job uuid, p_user uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  j public.design_jobs;
begin
  if not public.os_design_is_lead() then raise exception 'Only the Design Lead can reassign design jobs' using errcode = '42501'; end if;
  select * into j from public.design_jobs where id = p_job for update;
  if not found then raise exception 'Design job not found'; end if;
  if j.status in ('frozen', 'cancelled') then raise exception 'The design is frozen'; end if;
  if not coalesce(public.os_has_permission('design', 'edit', p_user), false) then
    raise exception 'That person cannot work on design jobs';
  end if;
  update public.design_jobs set designer_id = p_user, overdue_notified_at = null where id = p_job;
  perform public.os_order_event(j.order_id, 'design_assigned',
    'Design job given to ' || coalesce((select full_name from public.profiles where id = p_user), 'someone'));
  if p_user <> auth.uid() then
    perform public.os_notify('design.job_assigned', 'Design job · ' || coalesce((select number from public.orders where id = j.order_id), 'order'),
      'Given to you by the Design Lead', '/design/jobs/' || p_job, p_user, 'design_job', p_job);
  end if;
end;
$$;

create or replace function public.os_design_set_due(p_job uuid, p_due date, p_brief text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_design_is_lead() then raise exception 'Only the Design Lead can change the due date' using errcode = '42501'; end if;
  update public.design_jobs set due_at = coalesce(p_due::timestamptz + interval '18 hours', due_at),
         brief = coalesce(nullif(btrim(p_brief), ''), brief), overdue_notified_at = null
  where id = p_job and status not in ('frozen', 'cancelled');
  if not found then raise exception 'Design job not found or frozen'; end if;
end;
$$;

-- What still blocks the freeze (empty = ready)
create or replace function public.os_design_freeze_missing(p_job uuid)
returns text[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(msg order by msg), '{}') from (
    select coalesce(nullif(btrim(ol.description), ''), 'Line') || ': customer drawing not approved' as msg
    from public.design_job_lines jl join public.order_lines ol on ol.id = jl.order_line_id
    where jl.job_id = p_job and jl.needs_customer_drawing
      and not exists (select 1 from public.design_outputs d where d.job_id = p_job and d.order_line_id = jl.order_line_id
                      and d.kind in ('customer_drawing', 'render') and d.status = 'approved')
    union all
    select coalesce(nullif(btrim(ol.description), ''), 'Line') || ': technical drawing not approved'
    from public.design_job_lines jl join public.order_lines ol on ol.id = jl.order_line_id
    where jl.job_id = p_job and jl.needs_technical_drawing
      and not exists (select 1 from public.design_outputs d where d.job_id = p_job and d.order_line_id = jl.order_line_id
                      and d.kind = 'technical_drawing' and d.status = 'approved')
    union all
    select 'Change request waiting for Operations: ' || left(cr.description, 60)
    from public.order_change_requests cr join public.design_jobs j on j.order_id = cr.order_id
    where j.id = p_job and cr.status = 'open'
  ) s;
$$;

create or replace function public.os_design_freeze(p_job uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  j public.design_jobs;
  o public.orders;
  m text[];
begin
  if not public.os_design_is_lead() then raise exception 'Only the Design Lead can freeze a design' using errcode = '42501'; end if;
  select * into j from public.design_jobs where id = p_job for update;
  if not found then raise exception 'Design job not found'; end if;
  if j.status in ('frozen', 'cancelled') then raise exception 'This design is already frozen'; end if;
  m := public.os_design_freeze_missing(p_job);
  if cardinality(m) > 0 then raise exception 'Not ready to freeze: %', array_to_string(m, '; '); end if;
  update public.design_jobs set status = 'frozen', frozen_at = now(), frozen_by = auth.uid() where id = p_job;
  update public.orders set design_status = 'frozen', design_frozen_at = now(),
         status = case when status in ('released', 'in_design') then 'in_production' else status end
  where id = j.order_id
  returning * into o;
  perform public.os_order_event(j.order_id, 'design_frozen', 'Design frozen; drawings locked for production');
  perform public.os_notify('design.frozen', 'Design frozen · ' || coalesce(o.number, 'order'),
    'Production planning can start from the approved drawings', '/orders/' || o.id, o.salesperson_id, 'order', o.id);
  perform public.os_kickoff_tasks(j.order_id, 'freeze');
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Change requests
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_change_request_raise(p_order uuid, p_line uuid, p_description text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.orders;
  v_id uuid;
begin
  select * into o from public.orders where id = p_order;
  if not found then raise exception 'Order not found'; end if;
  if not (public.os_order_visible(p_order)
          or exists (select 1 from public.design_jobs j where j.order_id = p_order and public.os_design_job_visible(j.id))) then
    raise exception 'You cannot see this order' using errcode = '42501';
  end if;
  if o.status in ('booked', 'cancelled', 'dispatched', 'delivered', 'closed') then
    raise exception 'Change requests are for released orders. Before release, edit the quote or materials directly.';
  end if;
  if nullif(btrim(p_description), '') is null then raise exception 'Describe the change'; end if;
  if p_line is not null and not exists (select 1 from public.order_lines where id = p_line and order_id = p_order) then
    raise exception 'That line is not on this order';
  end if;
  insert into public.order_change_requests (order_id, order_line_id, description, after_freeze, raised_by)
  values (p_order, p_line, btrim(p_description), o.design_status = 'frozen', auth.uid())
  returning id into v_id;
  perform public.os_order_event(p_order, 'change_requested', btrim(p_description));
  perform public.os_notify('orders.change_requested', 'Change request · ' || coalesce(o.number, 'order'),
    left(btrim(p_description), 140), '/orders/' || p_order, o.salesperson_id, 'order', p_order);
  return v_id;
end;
$$;

create or replace function public.os_change_request_decide(p_id uuid, p_approve boolean, p_note text default null,
                                                           p_cost_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  cr public.order_change_requests;
  o public.orders;
  j public.design_jobs;
begin
  if not public.os_is_ops_manager() then raise exception 'Only Operations decides change requests' using errcode = '42501'; end if;
  select * into cr from public.order_change_requests where id = p_id for update;
  if not found then raise exception 'Change request not found'; end if;
  if cr.status <> 'open' then raise exception 'This change request is already decided'; end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Say why the change is declined'; end if;
  select * into o from public.orders where id = cr.order_id for update;
  if p_approve and o.design_status = 'frozen' and nullif(btrim(p_cost_note), '') is null then
    raise exception 'The design is frozen: note the price or cost impact (or "none")';
  end if;
  update public.order_change_requests set status = case when p_approve then 'approved' else 'declined' end,
         decided_by = auth.uid(), decided_at = now(), decision_note = nullif(btrim(p_note), ''),
         cost_note = nullif(btrim(p_cost_note), '')
  where id = p_id;
  perform public.os_order_event(o.id, 'change_decided',
    case when p_approve then 'Change approved: ' else 'Change declined: ' end || left(cr.description, 120)
    || coalesce(' (' || nullif(btrim(p_note), '') || ')', ''));
  if p_approve then
    select * into j from public.design_jobs where order_id = o.id for update;
    if found then
      if cr.order_line_id is not null then
        insert into public.design_job_lines (job_id, order_line_id) values (j.id, cr.order_line_id) on conflict do nothing;
      end if;
      if j.status = 'frozen' then
        update public.design_jobs set status = 'in_progress', frozen_at = null, frozen_by = null,
               reopened_count = reopened_count + 1, overdue_notified_at = null,
               due_at = greatest(coalesce(due_at, now()), now() + interval '3 days')
        where id = j.id;
        update public.orders set design_status = 'in_design', design_frozen_at = null,
               status = case when status = 'in_production' then 'in_design' else status end
        where id = o.id;
        perform public.os_order_event(o.id, 'design_reopened', 'Design reopened for an approved change');
      end if;
      perform public.os_notify('design.job_assigned', 'Change to design · ' || coalesce(o.number, 'order'),
        left(cr.description, 140), '/design/jobs/' || j.id, j.designer_id, 'design_job', j.id);
    elsif cr.order_line_id is not null then
      -- a standard order now needs design work for this line (os_design_start tells the designer)
      if public.os_design_start(o.id, cr.order_line_id) is not null then
        update public.orders set status = case when status = 'in_production' then 'in_design' else status end
        where id = o.id;
      end if;
    end if;
  end if;
  if cr.raised_by is distinct from auth.uid() then
    perform public.os_notify('orders.change_decided',
      case when p_approve then 'Change approved · ' else 'Change declined · ' end || coalesce(o.number, 'order'),
      left(cr.description, 140), '/orders/' || o.id, cr.raised_by, 'order', o.id);
  end if;
end;
$$;

-- A cancelled order (GM/MD exception) stops its design job and closes its open tasks
create or replace function public.os_order_cancel_kickoff()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.design_jobs set status = 'cancelled' where order_id = new.id and status <> 'cancelled';
  update public.order_tasks set status = 'skipped', done_at = now(), done_by = auth.uid(), note = 'Order cancelled'
  where order_id = new.id and status = 'open';
  update public.order_change_requests set status = 'declined', decided_at = now(), decided_by = auth.uid(),
         decision_note = 'Order cancelled'
  where order_id = new.id and status = 'open';
  return new;
end;
$$;
revoke all on function public.os_order_cancel_kickoff() from public, anon, authenticated;
drop trigger if exists os_order_cancel_kickoff on public.orders;
create trigger os_order_cancel_kickoff after update of status on public.orders
  for each row when (new.status = 'cancelled' and old.status is distinct from 'cancelled')
  execute function public.os_order_cancel_kickoff();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Sweep (run by the 5-minute cron): overdue tasks and design jobs, told once
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_kickoff_sweep()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
  n_task int := 0;
  n_design int := 0;
begin
  for r in select t.id, t.title, t.order_id, t.assigned_to, o.number from public.order_tasks t
           join public.orders o on o.id = t.order_id
           where t.status = 'open' and t.due_at < now() and t.overdue_notified_at is null and o.status <> 'cancelled'
           limit 200 loop
    perform public.os_notify('orders.task_overdue', 'Overdue: ' || r.title, coalesce(r.number, 'order'),
      '/orders/' || r.order_id, r.assigned_to, 'order', r.order_id);
    update public.order_tasks set overdue_notified_at = now() where id = r.id;
    n_task := n_task + 1;
  end loop;
  for r in select j.id, j.designer_id, o.number from public.design_jobs j join public.orders o on o.id = j.order_id
           where j.status in ('open', 'in_progress', 'customer_review') and j.due_at < now() and j.overdue_notified_at is null
           limit 100 loop
    perform public.os_notify('design.job_overdue', 'Design overdue · ' || coalesce(r.number, 'order'), null,
      '/design/jobs/' || r.id, r.designer_id, 'design_job', r.id);
    update public.design_jobs set overdue_notified_at = now() where id = r.id;
    n_design := n_design + 1;
  end loop;
  return jsonb_build_object('tasks', n_task, 'design', n_design);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 10. Views (each applies its own visibility rule; no prices for the design and factory side)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace view public.order_task_list as
select t.id, t.order_id, o.number as order_number, coalesce(o.number, o.legacy_number) as order_ref, o.status as order_status,
       c.name as contact_name, o.site_city, b.code as brand_code, o.segment_code,
       t.department_code, t.title, t.description, t.assign_role, rt.name as assign_role_name,
       t.assigned_to, p.full_name as assigned_name, t.due_at, t.status, t.note, t.done_by, dp.full_name as done_by_name,
       t.done_at, t.created_at,
       (t.status = 'open' and t.due_at < now()) as overdue,
       (t.assigned_to = auth.uid()) as mine,
       (t.status = 'open' and (t.assigned_to = auth.uid() or t.assign_role = public.os_my_role_code()
                               or public.os_is_ops_manager())) as can_close,
       public.os_is_ops_manager() as can_manage,
       -- what the order is, without prices: departments without order access still see what to buy, plan or ship
       coalesce((select jsonb_agg(jsonb_build_object('description', ol.description, 'qty', ol.qty, 'placement', ol.placement,
                   'note', ol.customisation_note, 'dims', ol.dims) order by ol.sort)
                 from public.order_lines ol where ol.order_id = t.order_id and ol.line_kind = 'product'), '[]') as lines,
       o.site_ready_date, o.installation_needed, o.swing_hanging
from public.order_tasks t
join public.orders o on o.id = t.order_id
left join public.contacts c on c.id = o.contact_id
left join public.brands b on b.id = o.brand_id
left join public.role_templates rt on rt.code = t.assign_role
left join public.profiles p on p.id = t.assigned_to
left join public.profiles dp on dp.id = t.done_by
where t.assigned_to = auth.uid() or t.assign_role = public.os_my_role_code()
   or public.os_is_ops_manager() or public.os_order_visible(t.order_id);

create or replace view public.design_job_list as
select j.id, j.order_id, o.number as order_number, coalesce(o.number, o.legacy_number) as order_ref, o.status as order_status,
       c.name as contact_name, o.site_city, b.code as brand_code, b.name as brand_name, o.segment_code,
       o.salesperson_id, sp.full_name as salesperson_name,
       j.designer_id, d.full_name as designer_name, j.status, j.brief, j.due_at, j.started_at, j.frozen_at,
       fb.full_name as frozen_by_name, j.reopened_count, j.created_at,
       (j.status in ('open', 'in_progress', 'customer_review') and j.due_at < now()) as overdue,
       (select count(*) from public.design_job_lines jl where jl.job_id = j.id) as line_count,
       (select count(*) from public.design_outputs x where x.job_id = j.id and x.status = 'sent') as waiting_customer,
       (select count(*) from public.design_outputs x where x.job_id = j.id and x.status = 'draft'
          and x.kind = 'technical_drawing') as waiting_lead,
       (select count(*) from public.order_change_requests cr where cr.order_id = j.order_id and cr.status = 'open') as open_changes,
       public.os_design_freeze_missing(j.id) as freeze_missing,
       (public.os_design_can_edit(j.id) and j.status not in ('frozen', 'cancelled')) as can_edit,
       public.os_design_is_lead() as is_lead,
       public.os_order_sales_side(o.salesperson_id, o.brand_id) as is_sales_side
from public.design_jobs j
join public.orders o on o.id = j.order_id
left join public.contacts c on c.id = o.contact_id
left join public.brands b on b.id = o.brand_id
left join public.profiles sp on sp.id = o.salesperson_id
left join public.profiles d on d.id = j.designer_id
left join public.profiles fb on fb.id = j.frozen_by
where public.os_design_job_visible(j.id);

-- Lines of a design job with what the factory needs: product, size, note and the chosen materials
create or replace view public.design_job_line_list as
select jl.id, jl.job_id, jl.order_line_id, ol.sort, ol.description, ol.qty, ol.dims, ol.placement, ol.customisation_note,
       pr.name as product_name, coalesce(pr.code, pr.legacy_code) as product_code, lb.code as line_brand_code,
       jl.needs_customer_drawing, jl.needs_technical_drawing, jl.note,
       coalesce((select jsonb_agg(jsonb_build_object('qty', s.qty, 'note', s.note,
                   'choices', (select coalesce(jsonb_agg(jsonb_build_object('slot', ms.name, 'option', fo.name, 'code', fo.code,
                                                                            'image', fo.image_path) order by ms.sort), '[]')
                               from public.quote_material_choices ch
                               join public.material_slots ms on ms.key = ch.slot_key
                               join public.finish_options fo on fo.id = ch.finish_option_id
                               where ch.set_id = s.id)) order by s.sort)
                 from public.quote_line_material_sets s where s.line_id = ol.quote_line_id), '[]') as material_sets
from public.design_job_lines jl
join public.order_lines ol on ol.id = jl.order_line_id
left join public.products pr on pr.id = ol.product_id
left join public.brands lb on lb.id = ol.brand_id
where public.os_design_job_visible(jl.job_id);

create or replace view public.design_output_list as
select d.id, d.job_id, d.order_line_id, d.kind, d.version, d.status, d.note, d.created_at, cb.full_name as created_by_name,
       d.sent_at, d.decided_at, db.full_name as decided_by_name, d.decision_method, d.decision_note,
       a.id as attachment_id, a.bucket, a.path, a.filename, a.mime_type,
       pa.id as proof_id, pa.bucket as proof_bucket, pa.path as proof_path, pa.filename as proof_filename
from public.design_outputs d
join public.attachments a on a.id = d.attachment_id
left join public.attachments pa on pa.id = d.proof_attachment_id
left join public.profiles cb on cb.id = d.created_by
left join public.profiles db on db.id = d.decided_by
where public.os_design_job_visible(d.job_id);

-- The factory's view: only the latest approved technical drawing per line
create or replace view public.order_drawings_current as
select distinct on (d.job_id, d.order_line_id) d.job_id, j.order_id, d.order_line_id, d.id as output_id, d.version,
       d.decided_at as approved_at, a.bucket, a.path, a.filename
from public.design_outputs d
join public.design_jobs j on j.id = d.job_id
join public.attachments a on a.id = d.attachment_id
where d.kind = 'technical_drawing' and d.status = 'approved' and public.os_design_job_visible(d.job_id)
order by d.job_id, d.order_line_id, d.version desc;

create or replace view public.order_change_request_list as
select cr.id, cr.order_id, coalesce(o.number, o.legacy_number) as order_ref, c.name as contact_name,
       cr.order_line_id, ol.description as line_description, cr.description, cr.after_freeze, cr.cost_note, cr.status,
       cr.raised_by, rb.full_name as raised_by_name, cr.raised_at, cr.decided_by, db.full_name as decided_by_name,
       cr.decided_at, cr.decision_note, public.os_is_ops_manager() as can_decide
from public.order_change_requests cr
join public.orders o on o.id = cr.order_id
left join public.contacts c on c.id = o.contact_id
left join public.order_lines ol on ol.id = cr.order_line_id
left join public.profiles rb on rb.id = cr.raised_by
left join public.profiles db on db.id = cr.decided_by
where public.os_order_visible(cr.order_id)
   or exists (select 1 from public.design_jobs j where j.order_id = cr.order_id and public.os_design_job_visible(j.id));

-- Designers for the Team board (load per person)
create or replace function public.os_design_team()
returns table (id uuid, full_name text, role_name text, open_jobs bigint, overdue_jobs bigint)
language sql
stable
security definer
set search_path = public
as $$
  select p.id, p.full_name, rt.name,
         (select count(*) from public.design_jobs j where j.designer_id = p.id and j.status in ('open', 'in_progress', 'customer_review')),
         (select count(*) from public.design_jobs j where j.designer_id = p.id and j.status in ('open', 'in_progress', 'customer_review')
            and j.due_at < now())
  from public.user_access ua
  join public.role_templates rt on rt.id = ua.role_template_id
  join public.profiles p on p.id = ua.user_id and lower(coalesce(p.status, 'active')) = 'active'
  where ua.is_active and coalesce(public.os_has_permission('design', 'edit', p.id), false)
    and rt.code not in ('gm', 'md') and coalesce(public.os_has_permission('design', 'view'), false)
  order by rt.code = 'design_lead', p.full_name;
$$;

revoke all on public.order_task_list, public.design_job_list, public.design_job_line_list, public.design_output_list,
  public.order_drawings_current, public.order_change_request_list from anon, public;
grant select on public.order_task_list, public.design_job_list, public.design_job_line_list, public.design_output_list,
  public.order_drawings_current, public.order_change_request_list to authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 11. Function grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$
declare
  f text;
begin
  foreach f in array array[
    'os_task_done(uuid, text)', 'os_task_skip(uuid, text)', 'os_task_assign(uuid, uuid)', 'os_task_people(uuid)',
    'os_design_output_add(uuid, uuid, text, uuid, text)', 'os_design_output_send(uuid)',
    'os_design_output_decide(uuid, boolean, text, uuid, text)', 'os_design_line_set(uuid, uuid, boolean, boolean, text)',
    'os_design_line_add(uuid, uuid)', 'os_design_assign(uuid, uuid)', 'os_design_set_due(uuid, date, text)',
    'os_design_freeze(uuid)', 'os_design_freeze_missing(uuid)', 'os_change_request_raise(uuid, uuid, text)',
    'os_change_request_decide(uuid, boolean, text, text)', 'os_design_team()', 'os_order_release(uuid, text)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated, service_role', f);
  end loop;
  foreach f in array array[
    'os_line_needs_design(public.order_lines)', 'os_pick_person(text[], text)', 'os_kickoff_condition(uuid, text)',
    'os_kickoff_tasks(uuid, text)', 'os_design_start(uuid, uuid)', 'os_kickoff_start(uuid)', 'os_kickoff_sweep()',
    'os_design_require_edit(uuid)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;

insert into supabase_migrations.schema_migrations (version, name) values ('20261225100000', 'phase2a_kickoff_design');

commit;
select 'Step 02 of 10 done' as result;
