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
