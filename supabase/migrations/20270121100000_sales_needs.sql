-- Sales needs (22 Dec 2026): what the sales team asked for after the first look.
--  1. a picture per quote line (photo, render or drawing) for the printed quote and its material-selection pages
--  2. the salesperson's confidence (%) and the expected closing month on every enquiry
--  3. "my incentive": earned so far, the next slab and how much more to collect
--  5. discussion on an enquiry with @tags; tagged people are told and can open it
--  6. collaborators (architects, interior designers, PMCs, builders, purchase managers, developers):
--     a relationship owner, how often to meet them, every meeting logged, and the clients they bring
--  8. WhatsApp sent from the salesperson's own phone, logged on the enquiry
-- 10. ask for help: a salesperson asks the Sales Head, GM or MD about an enquiry, quote or order
-- Additive only. Words on screens for collaborators never say commission or fee.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 0. Settings and alerts
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('collaborator.meet_every_days', '30', 'How often a salesperson meets each collaborator (architect, ID, PMC, builder), in days'),
  ('whatsapp.templates', jsonb_build_array(
     jsonb_build_object('name', 'First hello', 'text', 'Hello {name}, this is {me} from Minimal Stroke. Thank you for your interest. When would be a good time to talk?'),
     jsonb_build_object('name', 'Follow-up', 'text', 'Hello {name}, {me} from Minimal Stroke here. Just checking if you had a chance to look at our proposal. Happy to help with anything.'),
     jsonb_build_object('name', 'Showroom invite', 'text', 'Hello {name}, we would love to show you the pieces in person. Our Baner showroom is open 10 am to 8 pm. Shall I book a time for you?'),
     jsonb_build_object('name', 'Quotation', 'text', 'Hello {name}, please find your quotation {quote} here: {link}. Let me know if you would like any changes.'),
     jsonb_build_object('name', 'Collaborator catch-up', 'text', 'Hello {name}, {me} from Minimal Stroke. We have some new pieces I think your clients would love. Could I drop by this week?')
   ), 'WhatsApp message templates. {name} customer, {me} salesperson, {quote} quote number, {link} link')
on conflict (key) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('sales.mention', 'sales.leads', 'Tagged in a discussion', 'Someone tagged you in a discussion on an enquiry', false, 40),
  ('sales.help_asked', 'sales.leads', 'Help asked', 'A salesperson asked you for help', false, 41),
  ('sales.help_answered', 'sales.leads', 'Help answered', 'Your request for help was answered', false, 42),
  ('sales.collaborator_due', 'sales.leads', 'Collaborator to meet', 'A collaborator is due for a meeting', false, 43)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select e, 'owner', null, '{in_app,push}'
from unnest(array['sales.mention', 'sales.help_asked', 'sales.help_answered', 'sales.collaborator_due']) e
where not exists (select 1 from public.notification_rules where event_key = e);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Quote line pictures
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.quote_lines add column if not exists image_path text;   -- os-files path of a quotes attachment
alter table public.order_lines add column if not exists image_path text;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Confidence and closing month; 6. collaborators
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.leads add column if not exists confidence_pct int check (confidence_pct between 0 and 100);
-- leads.deadline (date) already exists: it now holds the expected closing month (first day of the month)

alter table public.contacts drop constraint if exists contacts_kind_check;
alter table public.contacts add constraint contacts_kind_check check (kind in
  ('customer', 'architect', 'interior_designer', 'pmc', 'builder', 'purchase_manager', 'developer', 'partner', 'vendor', 'other'));
alter table public.contacts add column if not exists salutation text;                 -- Mr., Mrs., Ms., Dr., Ar., ID
alter table public.contacts add column if not exists owner_id uuid references public.profiles(id) on delete set null;
alter table public.contacts add column if not exists meet_every_days int check (meet_every_days between 7 and 365);
alter table public.contacts add column if not exists next_meet_on date;
alter table public.contacts add column if not exists collaborator_id uuid references public.contacts(id) on delete set null;  -- the firm / principal they work with
alter table public.contacts add column if not exists site_supervisor text;

create or replace function public.os_is_collaborator_kind(p_kind text)
returns boolean language sql immutable as $$
  select p_kind in ('architect', 'interior_designer', 'pmc', 'builder', 'purchase_manager', 'developer')
$$;

-- Quotes and orders remember the collaborator too (copied from the enquiry, changeable on the quote)
alter table public.quotes add column if not exists collaborator_id uuid references public.contacts(id) on delete set null;
alter table public.orders add column if not exists collaborator_id uuid references public.contacts(id) on delete set null;

create or replace function public.os_quote_collaborator_default()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.collaborator_id is null and new.lead_id is not null then
    select architect_contact_id into new.collaborator_id from public.leads where id = new.lead_id;
  end if;
  return new;
end;
$$;
drop trigger if exists quotes_collaborator_default on public.quotes;
create trigger quotes_collaborator_default before insert on public.quotes
  for each row execute function public.os_quote_collaborator_default();

create or replace function public.os_order_collaborator_default()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.collaborator_id is null then
    select coalesce(q.collaborator_id, l.architect_contact_id) into new.collaborator_id
    from public.quotes q left join public.leads l on l.id = q.lead_id where q.id = new.quote_id;
  end if;
  return new;
end;
$$;
drop trigger if exists orders_collaborator_default on public.orders;
create trigger orders_collaborator_default before insert on public.orders
  for each row execute function public.os_order_collaborator_default();

update public.quotes q set collaborator_id = l.architect_contact_id
from public.leads l where l.id = q.lead_id and q.collaborator_id is null and l.architect_contact_id is not null;
update public.orders o set collaborator_id = q.collaborator_id
from public.quotes q where q.id = o.quote_id and o.collaborator_id is null and q.collaborator_id is not null;

-- Linking (or changing) the collaborator on an enquiry carries to its quotes and orders that had none or the old one
create or replace function public.os_lead_collab_sync()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.quotes set collaborator_id = new.architect_contact_id
  where lead_id = new.id and (collaborator_id is null or collaborator_id = old.architect_contact_id);
  update public.orders o set collaborator_id = new.architect_contact_id
  from public.quotes q
  where q.id = o.quote_id and q.lead_id = new.id and (o.collaborator_id is null or o.collaborator_id = old.architect_contact_id);
  return new;
end;
$$;
drop trigger if exists leads_collab_sync on public.leads;
create trigger leads_collab_sync after update of architect_contact_id on public.leads
  for each row when (new.architect_contact_id is distinct from old.architect_contact_id)
  execute function public.os_lead_collab_sync();

-- Every meeting, call or message with a collaborator
create table if not exists public.collaborator_touches (
  id uuid primary key default gen_random_uuid(),
  contact_id uuid not null references public.contacts(id) on delete cascade,
  kind text not null check (kind in ('call', 'whatsapp', 'visit', 'meeting', 'showroom', 'event', 'gift', 'note')),
  note text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists collaborator_touches_contact on public.collaborator_touches (contact_id, created_at desc);
alter table public.collaborator_touches enable row level security;
revoke all on public.collaborator_touches from anon, authenticated;

create or replace function public.os_sales_staff()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and coalesce(public.os_has_permission('sales.leads', 'view'), false)
     and coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') = 'staff'
$$;

create or replace function public.os_collaborator_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_kind text := coalesce(nullif(p->>'kind', ''), 'architect'); v_name text := nullif(btrim(p->>'name'), '');
  v_owner uuid; c public.contacts;
begin
  if not public.os_sales_staff() then raise exception 'Only the sales team keeps collaborators' using errcode = '42501'; end if;
  if not public.os_is_collaborator_kind(v_kind) then raise exception 'Choose architect, interior designer, PMC, builder, purchase manager or developer'; end if;
  if v_name is null then raise exception 'Enter the name'; end if;
  v_owner := coalesce(nullif(p->>'owner_id', '')::uuid, auth.uid());
  if v_id is null then
    if nullif(btrim(p->>'phone'), '') is null and nullif(btrim(p->>'email'), '') is null then raise exception 'Enter a mobile number or email'; end if;
    insert into public.contacts (kind, is_company, name, salutation, job_title, phone, email, city, notes, owner_id, meet_every_days,
                                 next_meet_on, collaborator_id, client_type, lead_source)
    values (v_kind, coalesce((p->>'is_company')::boolean, false), v_name, nullif(btrim(p->>'salutation'), ''), nullif(btrim(p->>'job_title'), ''),
            nullif(btrim(p->>'phone'), ''), nullif(btrim(p->>'email'), ''), nullif(btrim(p->>'city'), ''), nullif(btrim(p->>'notes'), ''),
            v_owner, nullif(p->>'meet_every_days', '')::int, current_date + coalesce(nullif(p->>'meet_every_days', '')::int, 7),
            nullif(p->>'collaborator_id', '')::uuid, initcap(replace(v_kind, '_', ' ')), 'sales')
    returning id into v_id;
    return v_id;
  end if;
  select * into c from public.contacts where id = v_id for update;
  if not found then raise exception 'Collaborator not found'; end if;
  if c.owner_id is not null and c.owner_id <> auth.uid() and not public.os_is_top_exec()
     and public.os_my_role_code() <> 'sales_head' and not public.os_is_manager_of(auth.uid(), c.owner_id) then
    raise exception 'Only %''s owner or their manager can change this', c.name using errcode = '42501';
  end if;
  update public.contacts set
    kind = v_kind, name = v_name,
    salutation = case when p ? 'salutation' then nullif(btrim(p->>'salutation'), '') else salutation end,
    job_title = case when p ? 'job_title' then nullif(btrim(p->>'job_title'), '') else job_title end,
    phone = case when p ? 'phone' and coalesce(p->>'phone', '') !~ '•' then nullif(btrim(p->>'phone'), '') else phone end,
    email = case when p ? 'email' and coalesce(p->>'email', '') !~ '•' then nullif(btrim(p->>'email'), '') else email end,
    city = case when p ? 'city' then nullif(btrim(p->>'city'), '') else city end,
    notes = case when p ? 'notes' then nullif(btrim(p->>'notes'), '') else notes end,
    owner_id = v_owner,
    meet_every_days = case when p ? 'meet_every_days' then nullif(p->>'meet_every_days', '')::int else meet_every_days end,
    next_meet_on = case when p ? 'next_meet_on' then nullif(p->>'next_meet_on', '')::date else next_meet_on end,
    collaborator_id = case when p ? 'collaborator_id' then nullif(p->>'collaborator_id', '')::uuid else collaborator_id end,
    updated_at = now()
  where id = v_id;
  return v_id;
end;
$$;

-- A contact (customer) can be turned into a collaborator, or a collaborator's kind changed, without a new record
create or replace function public.os_contact_set_kind(p_contact uuid, p_kind text, p_salutation text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_sales_staff() then raise exception 'Only the sales team can change this' using errcode = '42501'; end if;
  if p_kind not in ('customer', 'architect', 'interior_designer', 'pmc', 'builder', 'purchase_manager', 'developer', 'other') then
    raise exception 'Unknown kind';
  end if;
  update public.contacts set kind = p_kind, salutation = coalesce(nullif(btrim(p_salutation), ''), salutation),
    owner_id = case when public.os_is_collaborator_kind(p_kind) then coalesce(owner_id, auth.uid()) else owner_id end,
    next_meet_on = case when public.os_is_collaborator_kind(p_kind) then coalesce(next_meet_on, current_date + 7) else next_meet_on end,
    updated_at = now()
  where id = p_contact;
end;
$$;

create or replace function public.os_collaborator_touch(p_contact uuid, p_kind text, p_note text, p_next_on date default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; c public.contacts; v_every int;
begin
  if not public.os_sales_staff() then raise exception 'Only the sales team logs collaborator meetings' using errcode = '42501'; end if;
  select * into c from public.contacts where id = p_contact;
  if not found or not public.os_is_collaborator_kind(c.kind) then raise exception 'Collaborator not found'; end if;
  if p_next_on is not null and p_next_on < current_date then raise exception 'The next meeting must be today or later'; end if;
  insert into public.collaborator_touches (contact_id, kind, note, created_by)
  values (p_contact, p_kind, nullif(btrim(p_note), ''), auth.uid()) returning id into v_id;
  v_every := coalesce(c.meet_every_days, (select (value #>> '{}')::int from public.os_settings where key = 'collaborator.meet_every_days'), 30);
  update public.contacts set next_meet_on = coalesce(p_next_on, current_date + v_every),
    owner_id = coalesce(owner_id, auth.uid()), updated_at = now()
  where id = p_contact;
  return v_id;
end;
$$;

-- Collaborators with what they brought. "Brought" = enquiries linked to them, and orders from those
create or replace view public.collaborator_list as
with lk as (
  select l.architect_contact_id as cid, count(*) as enquiries,
         count(*) filter (where public.os_lead_is_open(l.stage_code) and l.deleted_at is null) as open_enquiries,
         max(l.created_at) as last_enquiry_at
  from public.leads l where l.architect_contact_id is not null and l.deleted_at is null group by 1
), od as (
  select o.collaborator_id as cid, count(*) as orders, coalesce(sum(o.amount_total), 0) as order_value,
         coalesce(sum(o.amount_total) filter (where o.created_at >= date_trunc('year', now() - interval '3 months') + interval '3 months'), 0) as order_value_fy,
         max(o.created_at) as last_order_at
  from public.orders o where o.collaborator_id is not null and o.status <> 'cancelled' group by 1
), tc as (
  select contact_id as cid, count(*) as touches, max(created_at) as last_touch_at from public.collaborator_touches group by 1
)
select c.id, c.kind, c.salutation, c.name, c.is_company, c.job_title, c.city, c.notes,
  case when public.os_phone_visible(c.owner_id) or c.owner_id is null then c.phone else public.os_mask_phone(c.phone) end as phone,
  case when public.os_phone_visible(c.owner_id) or c.owner_id is null then c.email else public.os_mask_email(c.email) end as email,
  (public.os_phone_visible(c.owner_id) or c.owner_id is null) as phone_visible,
  c.owner_id, op.full_name as owner_name, c.meet_every_days, c.next_meet_on,
  (c.next_meet_on is not null and c.next_meet_on < current_date) as meet_overdue,
  c.collaborator_id, fc.name as collaborator_name,
  coalesce(lk.enquiries, 0) as enquiries, coalesce(lk.open_enquiries, 0) as open_enquiries, lk.last_enquiry_at,
  coalesce(od.orders, 0) as orders, coalesce(od.order_value, 0) as order_value, coalesce(od.order_value_fy, 0) as order_value_fy, od.last_order_at,
  coalesce(tc.touches, 0) as touches, tc.last_touch_at, c.legacy_odoo_id, c.created_at
from public.contacts c
left join lk on lk.cid = c.id
left join od on od.cid = c.id
left join tc on tc.cid = c.id
left join public.profiles op on op.id = c.owner_id
left join public.contacts fc on fc.id = c.collaborator_id
where public.os_is_collaborator_kind(c.kind) and c.scope = 'main' and not c.archived and public.os_sales_staff();

create or replace view public.collaborator_touch_list as
select t.id, t.contact_id, t.kind, t.note, t.created_by, p.full_name as by_name, t.created_at
from public.collaborator_touches t left join public.profiles p on p.id = t.created_by
where public.os_sales_staff();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Discussion with @tags
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.lead_comments (
  id uuid primary key default gen_random_uuid(),
  lead_id uuid not null references public.leads(id) on delete cascade,
  body text not null,
  mentions uuid[] not null default '{}',
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists lead_comments_lead on public.lead_comments (lead_id, created_at);
create index if not exists lead_comments_mentions on public.lead_comments using gin (mentions);
alter table public.lead_comments enable row level security;
revoke all on public.lead_comments from anon, authenticated;

create or replace function public.os_lead_tagged(p_lead uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.lead_comments where lead_id = p_lead and auth.uid() = any (mentions))
$$;

create or replace function public.os_lead_comment(p_lead uuid, p_body text, p_mentions uuid[] default '{}')
returns uuid language plpgsql security definer set search_path = public as $$
declare l public.leads; v_id uuid; u uuid; v_me text;
begin
  select * into l from public.leads where id = p_lead;
  if not found or l.deleted_at is not null then raise exception 'Enquiry not found'; end if;
  if not (public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id) or public.os_lead_tagged(p_lead)) then
    raise exception 'You cannot see this enquiry' using errcode = '42501';
  end if;
  if nullif(btrim(p_body), '') is null then raise exception 'Write something first'; end if;
  insert into public.lead_comments (lead_id, body, mentions, created_by)
  values (p_lead, btrim(p_body), coalesce((select array_agg(distinct m) from unnest(p_mentions) m where m <> auth.uid()), '{}'), auth.uid())
  returning id into v_id;
  select full_name into v_me from public.profiles where id = auth.uid();
  for u in select distinct m from unnest(p_mentions) m where m <> auth.uid() loop
    perform public.os_notify('sales.mention', coalesce(v_me, 'Someone') || ' tagged you: ' || l.title, left(btrim(p_body), 140),
                             '/sales/leads/' || p_lead || '#discussion', u, 'lead', p_lead);
  end loop;
  -- the owner hears about comments on their enquiry from others
  if l.owner_id is not null and l.owner_id <> auth.uid() and not (l.owner_id = any (p_mentions)) then
    perform public.os_notify('sales.mention', coalesce(v_me, 'Someone') || ' wrote on ' || l.title, left(btrim(p_body), 140),
                             '/sales/leads/' || p_lead || '#discussion', l.owner_id, 'lead', p_lead);
  end if;
  return v_id;
end;
$$;

create or replace view public.lead_comment_list as
select k.id, k.lead_id, k.body, k.mentions, k.created_by, p.full_name as by_name, k.created_at,
  l.title as lead_title, (auth.uid() = any (k.mentions)) as mentions_me
from public.lead_comments k
join public.leads l on l.id = k.lead_id
left join public.profiles p on p.id = k.created_by
where public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id) or auth.uid() = any (k.mentions)
   or exists (select 1 from public.lead_comments k2 where k2.lead_id = k.lead_id and auth.uid() = any (k2.mentions));

-- People who can be tagged: active staff with sales access
create or replace view public.sales_people_tag_list as
select p.id, p.full_name, rt.name as role_name, rt.code as role_code
from public.profiles p
join public.user_access ua on ua.user_id = p.id and ua.is_active and ua.user_type = 'staff'
left join public.role_templates rt on rt.id = ua.role_template_id
where public.os_sales_staff() and coalesce(p.is_active, true)
  and rt.code in ('sales_head', 'bdm', 'field_sales', 'store_manager', 'asst_store_manager', 'gm', 'md', 'om',
                  'cost_accountant', 'design_lead', 'product_designer', 'jr_designer', 'production_engineer', 'accountant', 'mis_exec');

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 10. Ask for help
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.help_requests (
  id uuid primary key default gen_random_uuid(),
  lead_id uuid references public.leads(id) on delete cascade,
  quote_id uuid references public.quotes(id) on delete cascade,
  order_id uuid references public.orders(id) on delete cascade,
  topic text not null default 'other' check (topic in ('price', 'discount', 'design', 'delivery', 'customer', 'other')),
  message text not null,
  asked_by uuid not null references public.profiles(id) on delete cascade,
  asked_to uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'open' check (status in ('open', 'answered', 'closed')),
  answer text,
  answered_by uuid references public.profiles(id) on delete set null,
  answered_at timestamptz,
  closed_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists help_requests_to on public.help_requests (asked_to, status);
create index if not exists help_requests_by on public.help_requests (asked_by, status);
alter table public.help_requests enable row level security;
revoke all on public.help_requests from anon, authenticated;

create or replace view public.help_people_list as
select p.id, p.full_name, rt.code as role_code, rt.name as role_name
from public.profiles p
join public.user_access ua on ua.user_id = p.id and ua.is_active and ua.user_type = 'staff'
join public.role_templates rt on rt.id = ua.role_template_id
where rt.code in ('sales_head', 'gm', 'md') and coalesce(p.is_active, true) and p.id <> auth.uid() and public.os_sales_staff();

create or replace function public.os_help_ask(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_to uuid := nullif(p->>'asked_to', '')::uuid; v_lead uuid := nullif(p->>'lead_id', '')::uuid;
  v_quote uuid := nullif(p->>'quote_id', '')::uuid; v_order uuid := nullif(p->>'order_id', '')::uuid; v_title text; v_link text; v_me text;
begin
  if not public.os_sales_staff() then raise exception 'Only the sales team can ask here' using errcode = '42501'; end if;
  if nullif(btrim(p->>'message'), '') is null then raise exception 'Write what you need help with'; end if;
  if v_to is null or not exists (select 1 from public.help_people_list where id = v_to) then
    raise exception 'Choose the Sales Head, GM or MD';
  end if;
  if v_quote is not null and v_lead is null then select lead_id into v_lead from public.quotes where id = v_quote; end if;
  if v_order is not null and v_quote is null then select quote_id into v_quote from public.orders where id = v_order; end if;
  insert into public.help_requests (lead_id, quote_id, order_id, topic, message, asked_by, asked_to)
  values (v_lead, v_quote, v_order, coalesce(nullif(p->>'topic', ''), 'other'), btrim(p->>'message'), auth.uid(), v_to)
  returning id into v_id;
  v_title := coalesce((select number from public.orders where id = v_order), (select coalesce(number, legacy_number) from public.quotes where id = v_quote),
                      (select title from public.leads where id = v_lead), 'a question');
  v_link := case when v_order is not null then '/orders/' || v_order when v_quote is not null then '/sales/quotes/' || v_quote
                 when v_lead is not null then '/sales/leads/' || v_lead else '/sales/help' end;
  select full_name into v_me from public.profiles where id = auth.uid();
  perform public.os_notify('sales.help_asked', coalesce(v_me, 'A salesperson') || ' needs help: ' || v_title, left(btrim(p->>'message'), 140),
                           '/sales/help', v_to, 'help', v_id);
  if v_lead is not null then
    insert into public.lead_activities (lead_id, kind, body, created_by)
    select v_lead, 'note', 'Asked ' || (select full_name from public.profiles where id = v_to) || ' for help: ' || btrim(p->>'message'), auth.uid()
    where exists (select 1 from public.leads where id = v_lead);
  end if;
  return v_id;
end;
$$;

create or replace function public.os_help_answer(p_id uuid, p_answer text, p_close boolean default false)
returns void language plpgsql security definer set search_path = public as $$
declare h public.help_requests; v_me text;
begin
  select * into h from public.help_requests where id = p_id for update;
  if not found then raise exception 'Request not found'; end if;
  if h.asked_to <> auth.uid() and not public.os_is_top_exec() then raise exception 'Only the person asked can answer' using errcode = '42501'; end if;
  if nullif(btrim(p_answer), '') is null then raise exception 'Write your answer'; end if;
  update public.help_requests set answer = btrim(p_answer), answered_by = auth.uid(), answered_at = now(),
    status = case when p_close then 'closed' else 'answered' end, closed_at = case when p_close then now() end
  where id = p_id;
  select full_name into v_me from public.profiles where id = auth.uid();
  perform public.os_notify('sales.help_answered', coalesce(v_me, 'Your manager') || ' answered', left(btrim(p_answer), 140),
                           '/sales/help', h.asked_by, 'help', p_id);
  if h.lead_id is not null then
    insert into public.lead_activities (lead_id, kind, body, created_by) values (h.lead_id, 'note', coalesce(v_me, 'Manager') || ' answered: ' || btrim(p_answer), auth.uid());
  end if;
end;
$$;

create or replace function public.os_help_close(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.help_requests set status = 'closed', closed_at = now()
  where id = p_id and (asked_by = auth.uid() or asked_to = auth.uid() or public.os_is_top_exec()) and status <> 'closed';
  if not found then raise exception 'Request not found or already closed'; end if;
end;
$$;

create or replace view public.help_request_list as
select h.id, h.lead_id, h.quote_id, h.order_id, h.topic, h.message, h.status, h.answer, h.answered_at, h.closed_at, h.created_at,
  h.asked_by, pb.full_name as asked_by_name, h.asked_to, pt.full_name as asked_to_name, pa.full_name as answered_by_name,
  l.title as lead_title, coalesce(q.number, q.legacy_number) as quote_number, o.number as order_number,
  (h.asked_to = auth.uid()) as for_me, (h.asked_by = auth.uid()) as mine
from public.help_requests h
join public.profiles pb on pb.id = h.asked_by
join public.profiles pt on pt.id = h.asked_to
left join public.profiles pa on pa.id = h.answered_by
left join public.leads l on l.id = h.lead_id
left join public.quotes q on q.id = h.quote_id
left join public.orders o on o.id = h.order_id
where h.asked_by = auth.uid() or h.asked_to = auth.uid() or public.os_is_top_exec()
   or (public.os_my_role_code() = 'sales_head' and public.os_is_manager_of(auth.uid(), h.asked_by));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Forecast on an enquiry; 8. WhatsApp sent from the salesperson's phone
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_lead_forecast(p_lead uuid, p_confidence int, p_close_month date)
returns void language plpgsql security definer set search_path = public as $$
declare l public.leads;
begin
  select * into l from public.leads where id = p_lead for update;
  if not found or l.deleted_at is not null then raise exception 'Enquiry not found'; end if;
  if not public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id) then
    raise exception 'You do not have permission to change this enquiry' using errcode = '42501';
  end if;
  if p_confidence is not null and (p_confidence < 0 or p_confidence > 100) then raise exception 'Confidence is between 0 and 100%%'; end if;
  if p_close_month is not null and p_close_month < date_trunc('month', now())::date then raise exception 'The closing month cannot be in the past'; end if;
  update public.leads set confidence_pct = p_confidence,
    deadline = case when p_close_month is null then null else date_trunc('month', p_close_month)::date end
  where id = p_lead;
  if p_confidence is distinct from l.confidence_pct or date_trunc('month', p_close_month) is distinct from date_trunc('month', l.deadline) then
    insert into public.lead_activities (lead_id, kind, body, created_by)
    values (p_lead, 'note', 'Forecast: ' || coalesce(p_confidence || '% sure', 'no confidence set') ||
            coalesce(', closing in ' || to_char(p_close_month, 'Mon YYYY'), ''), auth.uid());
  end if;
end;
$$;

create or replace function public.os_lead_whatsapp_sent(p_lead uuid, p_text text)
returns void language plpgsql security definer set search_path = public as $$
declare l public.leads;
begin
  select * into l from public.leads where id = p_lead;
  if not found then raise exception 'Enquiry not found'; end if;
  if not public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id) then
    raise exception 'You do not have permission to update this enquiry' using errcode = '42501';
  end if;
  insert into public.lead_activities (lead_id, kind, body, created_by) values (p_lead, 'whatsapp', 'Sent on WhatsApp: ' || left(btrim(p_text), 600), auth.uid());
  update public.leads set last_activity_at = now(), first_response_at = coalesce(first_response_at, now()),
    stage_code = case when stage_code = 'new' then 'qualified' else stage_code end
  where id = p_lead;
end;
$$;

-- Enquiry list: confidence, weighted value, collaborator kind, discussion count, open help; tagged people can see it
create or replace view public.sales_lead_list as
select
  l.id, l.title, l.stage_code, l.segment_code, l.source_code, l.temperature, l.kind, l.product_interest,
  l.brand_id, b.code as brand_code, l.owner_id, coalesce(op.full_name, l.legacy_owner_name) as owner_name,
  l.contact_id, c.name as contact_name, c.is_company as contact_is_company,
  case when public.os_phone_visible(l.owner_id) then c.phone else public.os_mask_phone(c.phone) end as contact_phone,
  case when public.os_phone_visible(l.owner_id) then c.email else public.os_mask_email(c.email) end as contact_email,
  public.os_phone_visible(l.owner_id) as phone_visible,
  coalesce(l.city, c.city) as city, l.expected_value, l.probability, l.lost_reason_code, l.lost_note,
  l.next_followup_at, l.first_response_at, l.last_activity_at, l.deadline, l.closed_at,
  l.archived, l.scope, l.deleted_at, l.legacy_odoo_id, l.created_at, l.updated_at,
  l.architect_contact_id, ac.name as architect_name, l.stage as legacy_stage,
  l.confidence_pct, round(coalesce(l.expected_value, 0) * coalesce(l.confidence_pct, l.probability, 0) / 100, 0) as weighted_value,
  ac.kind as architect_kind, c.salutation as contact_salutation, c.kind as contact_kind,
  (select count(*) from public.lead_comments k where k.lead_id = l.id) as comment_count,
  (select count(*) from public.help_requests h where h.lead_id = l.id and h.status = 'open') as open_help
from public.leads l
left join public.contacts c on c.id = l.contact_id
left join public.contacts ac on ac.id = l.architect_contact_id
left join public.profiles op on op.id = l.owner_id
left join public.brands b on b.id = l.brand_id
where (public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id) or public.os_lead_tagged(l.id))
  and (l.deleted_at is null or public.os_permission_scope('sales.leads', 'edit') = 'all');

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. My incentive this month
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_my_incentive(p_month date default null, p_user uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m date := date_trunc('month', coalesce(p_month, current_date))::date; u uuid := coalesce(p_user, auth.uid());
  v_target numeric; v_coll numeric; v_pending numeric; v_ach numeric; v_rate numeric; v_role text; v_next record; v_slabs jsonb;
  v_cash boolean; v_pipe numeric; v_pipe_n int; v_stmt record; v_days_left int;
begin
  if u <> auth.uid() and not public.os_is_top_exec() and public.os_my_role_code() not in ('hr_manager', 'accountant')
     and not (public.os_my_role_code() = 'sales_head' and public.os_is_manager_of(auth.uid(), u)) then
    raise exception 'You can see only your own incentive' using errcode = '42501';
  end if;
  v_role := public.os_my_role_code(u);
  v_cash := coalesce((select value from public.os_settings where key = 'commission.count_cash'), 'true'::jsonb) <> 'false'::jsonb;
  select coalesce(sum(amount), 0) into v_target from public.sales_targets where month = m and user_id = u;
  select coalesce(sum(pm.amount) filter (where pm.status = 'verified'), 0), coalesce(sum(pm.amount) filter (where pm.status = 'pending'), 0)
    into v_coll, v_pending
  from public.order_payments pm join public.orders o on o.id = pm.order_id
  where o.salesperson_id = u and pm.received_on >= m and pm.received_on < m + interval '1 month' and (v_cash or pm.mode <> 'cash');
  v_ach := case when v_target > 0 then round(v_coll / v_target * 100, 1) else null end;
  select rate_pct into v_rate from public.commission_slabs s
  where s.active and (s.role_code is null or s.role_code = v_role) and coalesce(v_ach, 0) >= s.from_pct and (s.to_pct is null or coalesce(v_ach, 0) < s.to_pct)
  order by (s.role_code is not null) desc, s.from_pct desc limit 1;
  select s.from_pct, s.rate_pct into v_next from public.commission_slabs s
  where s.active and (s.role_code is null or s.role_code = v_role) and s.from_pct > coalesce(v_ach, 0)
  order by s.from_pct limit 1;
  select coalesce(jsonb_agg(jsonb_build_object('from_pct', s.from_pct, 'to_pct', s.to_pct, 'rate_pct', s.rate_pct) order by s.from_pct), '[]')
    into v_slabs
  from public.commission_slabs s where s.active and (s.role_code is null or s.role_code = v_role);
  select coalesce(sum(round(coalesce(l.expected_value, 0) * coalesce(l.confidence_pct, l.probability, 0) / 100)), 0), count(*)
    into v_pipe, v_pipe_n
  from public.leads l where l.owner_id = u and l.deleted_at is null and public.os_lead_is_open(l.stage_code)
    and l.deadline >= m and l.deadline < m + interval '1 month';
  select status, amount into v_stmt from public.commission_statements where user_id = u and month = m;
  v_days_left := greatest((m + interval '1 month')::date - current_date, 0);
  return jsonb_build_object(
    'month', m, 'target', v_target, 'collected', v_coll, 'pending', v_pending, 'achievement_pct', v_ach,
    'rate_pct', coalesce(v_rate, 0), 'earned', round(v_coll * coalesce(v_rate, 0) / 100),
    'next_from_pct', v_next.from_pct, 'next_rate_pct', v_next.rate_pct,
    'to_next', case when v_next.from_pct is not null and v_target > 0 then greatest(round(v_target * v_next.from_pct / 100 - v_coll), 0) end,
    'earned_at_next', case when v_next.from_pct is not null and v_target > 0 then round(v_target * v_next.from_pct / 100 * v_next.rate_pct / 100) end,
    'slabs', v_slabs, 'pipeline_this_month', v_pipe, 'pipeline_count', v_pipe_n, 'days_left', v_days_left,
    'statement_status', v_stmt.status, 'statement_amount', v_stmt.amount);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Collaborators due: reminder once a day to the owner (from the daily alert run)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_collaborator_sweep()
returns int language plpgsql security definer set search_path = public as $$
declare r record; n int := 0;
begin
  for r in select owner_id, count(*) as due, min(name) as first_name from public.contacts
           where public.os_is_collaborator_kind(kind) and owner_id is not null and next_meet_on = current_date and scope = 'main' and not archived
           group by owner_id loop
    perform public.os_notify('sales.collaborator_due', r.due || ' collaborator' || case when r.due = 1 then '' else 's' end || ' to meet today',
                             case when r.due = 1 then r.first_name else r.first_name || ' and others' end, '/sales/collaborators', r.owner_id, 'contact', null);
    n := n + 1;
  end loop;
  return n;
end;
$$;

grant execute on function public.os_collaborator_save(jsonb), public.os_contact_set_kind(uuid, text, text),
  public.os_collaborator_touch(uuid, text, text, date), public.os_lead_comment(uuid, text, uuid[]),
  public.os_help_ask(jsonb), public.os_help_answer(uuid, text, boolean), public.os_help_close(uuid),
  public.os_lead_forecast(uuid, int, date), public.os_lead_whatsapp_sent(uuid, text), public.os_my_incentive(date, uuid)
  to authenticated;
revoke execute on function public.os_collaborator_sweep() from public, anon, authenticated;
grant select on public.collaborator_list, public.collaborator_touch_list, public.lead_comment_list, public.sales_people_tag_list,
  public.help_people_list, public.help_request_list, public.sales_lead_list to authenticated;

-- Quote lines keep their picture when the quote is saved or a revision / primary quote is made
CREATE OR REPLACE FUNCTION public.os_quote_save(p_quote uuid, p jsonb)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me uuid := auth.uid();
  q public.quotes;
  ln jsonb;
  st jsonb;
  ch record;
  v_line uuid;
  v_set uuid;
  v_sort int := 0;
  v_ssort int;
  pr public.products;
  v_mrp numeric;
  v_qty numeric;
  v_disc numeric;
  v_kind text;
  v_max numeric := 0;
  v_status text;
  v_sheet uuid;
  v_req uuid;
begin
  select * into q from public.quotes where id = p_quote for update;
  if not found then raise exception 'Quote not found'; end if;
  if not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
    raise exception 'You do not have permission to change this quote' using errcode = '42501';
  end if;
  if q.state <> 'draft' then raise exception 'Only a draft can be changed. Make a revision instead.'; end if;
  if q.approval_status = 'pending' then raise exception 'Waiting for discount approval. Withdraw the request to edit.'; end if;

  update public.quotes set
    show_gst = coalesce((p->>'show_gst')::boolean, show_gst),
    show_total = coalesce((p->>'show_total')::boolean, show_total),
    show_unit_discounted = coalesce((p->>'show_unit_discounted')::boolean, show_unit_discounted),
    show_discount_total = coalesce((p->>'show_discount_total')::boolean, show_discount_total),
    cover_page = coalesce((p->>'cover_page')::boolean, cover_page),
    notes = case when p ? 'notes' then nullif(btrim(p->>'notes'), '') else notes end,
    site_city = case when p ? 'site_city' then nullif(btrim(p->>'site_city'), '') else site_city end,
    advance_pct = case when p ? 'advance_pct' then least(greatest(coalesce(nullif(p->>'advance_pct', '')::numeric, advance_pct), 0), 100) else advance_pct end,
    valid_until = case when p ? 'valid_until' and nullif(p->>'valid_until', '') is not null
                       then least((p->>'valid_until')::date, coalesce(quote_date, current_date) + 90) else valid_until end
  where id = p_quote;

  if p ? 'lines' then
    delete from public.quote_lines where quote_id = p_quote;
    for ln in select * from jsonb_array_elements(coalesce(p->'lines', '[]'::jsonb)) loop
      v_sort := v_sort + 10;
      v_kind := coalesce(nullif(ln->>'line_kind', ''), 'product');
      if v_kind not in ('product', 'section', 'note') then raise exception 'Unknown line type'; end if;
      if v_kind <> 'product' then
        insert into public.quote_lines (quote_id, sort, line_kind, description, qty, unit_mrp, discount_pct, amount, option_group)
        values (p_quote, v_sort, v_kind, nullif(btrim(ln->>'description'), ''), 0, null, 0, null, nullif(btrim(ln->>'option_group'), ''));
        continue;
      end if;
      pr := null;
      if nullif(ln->>'product_id', '') is not null then
        select * into pr from public.products where id = (ln->>'product_id')::uuid;
        if not found then raise exception 'A product on this quote no longer exists'; end if;
      end if;
      -- a costed item keeps its sheet only if that sheet was priced for Sales
      v_sheet := null;
      v_req := null;
      if nullif(ln->>'cost_sheet_id', '') is not null then
        select s.id, r.id into v_sheet, v_req from public.cost_sheets s
        left join public.costing_requests r on r.sheet_id = s.id and r.status in ('costed', 'approved')
        where s.id = (ln->>'cost_sheet_id')::uuid and (s.status = 'approved' or r.id is not null);
      end if;
      v_qty := coalesce(nullif(ln->>'qty', '')::numeric, 1);
      if v_qty <= 0 then raise exception 'Quantity must be more than 0'; end if;
      v_mrp := round(coalesce(nullif(ln->>'unit_mrp', '')::numeric, pr.mrp, 0), 2);
      if v_mrp < 0 then raise exception 'MRP cannot be negative'; end if;
      v_disc := round(coalesce(nullif(ln->>'discount_pct', '')::numeric, 0), 2);
      if v_disc < 0 or v_disc > 100 then raise exception 'Discount must be between 0 and 100%%'; end if;
      if v_mrp > 0 then v_max := greatest(v_max, v_disc); end if;

      insert into public.quote_lines (quote_id, sort, line_kind, product_id, brand_id, description, qty, unit_mrp,
                                      discount_pct, amount, dims, placement, customisation_required,
                                      customisation_note, option_group, mrp_overridden, gst_rate, cost_sheet_id, costing_request_id, image_path)
      values (p_quote, v_sort, 'product', pr.id, coalesce(pr.brand_id, nullif(ln->>'brand_id', '')::uuid),
              coalesce(nullif(btrim(ln->>'description'), ''), pr.name, 'Item'), v_qty, v_mrp, v_disc,
              round(v_qty * v_mrp * (1 - v_disc / 100), 0), coalesce(ln->'dims', '{}'::jsonb),
              nullif(btrim(ln->>'placement'), ''), nullif(btrim(ln->>'customisation_note'), '') is not null or v_sheet is not null,
              nullif(btrim(ln->>'customisation_note'), ''), nullif(btrim(ln->>'option_group'), ''),
              pr.id is not null and pr.mrp is not null and v_mrp <> pr.mrp, coalesce(pr.gst_rate, 18), v_sheet,
              coalesce(v_req, nullif(ln->>'costing_request_id', '')::uuid), nullif(btrim(ln->>'image_path'), ''))
      returning id into v_line;

      v_ssort := 0;
      for st in select * from jsonb_array_elements(coalesce(ln->'sets', '[]'::jsonb)) loop
        v_ssort := v_ssort + 1;
        insert into public.quote_line_material_sets (line_id, qty, sort, note)
        values (v_line, coalesce(nullif(st->>'qty', '')::numeric, v_qty), v_ssort, nullif(btrim(st->>'note'), ''))
        returning id into v_set;
        for ch in select key, value from jsonb_each_text(coalesce(st->'choices', '{}'::jsonb)) loop
          if nullif(ch.value, '') is not null then
            insert into public.quote_material_choices (set_id, slot_key, finish_option_id)
            values (v_set, ch.key, ch.value::uuid);
          end if;
        end loop;
      end loop;
    end loop;
  end if;

  perform public.os_quote_recalc(p_quote);
  select approval_status into v_status from public.quotes where id = p_quote;
  return v_status;
end;
$function$;

CREATE OR REPLACE FUNCTION public.os_quote_derive(p_quote uuid, p_type text DEFAULT NULL::text, p_line_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  me uuid := auth.uid();
  q public.quotes;
  v_id uuid;
  ln public.quote_lines;
  v_line uuid;
  st public.quote_line_material_sets;
  v_set uuid;
  v_type text;
  v_code text;
  seg public.sales_segments;
begin
  select * into q from public.quotes where id = p_quote;
  if not found or not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id)
     or not public.os_has_permission('sales.quotes', 'create') then
    raise exception 'Quote not found';
  end if;
  v_type := coalesce(p_type, q.quote_type, 'primary');
  if v_type not in ('selection', 'primary') then raise exception 'Unknown quote type'; end if;
  select code into v_code from public.brands where id = q.brand_id;
  select * into seg from public.sales_segments where code = coalesce(q.segment_code, 'showroom');

  insert into public.quotes (number, lead_id, contact_id, salesperson_id, brand_id, segment_code, quote_type, state,
                             quote_date, valid_until, price_includes_gst, advance_pct, cover_page, show_gst, show_total,
                             show_unit_discounted, show_discount_total, site_city, notes, parent_quote_id, revision,
                             approved_discount_pct, created_by)
  values (public.next_document_number('quote', coalesce(v_code, 'MS')), q.lead_id, q.contact_id, q.salesperson_id,
          q.brand_id, q.segment_code, v_type, 'draft', current_date, current_date + coalesce(seg.quote_validity_days, 15),
          q.price_includes_gst, q.advance_pct, q.cover_page, q.show_gst, case when v_type = 'selection' then false else true end,
          q.show_unit_discounted, q.show_discount_total, q.site_city, q.notes, q.id,
          case when v_type = q.quote_type then q.revision + 1 else 0 end,
          -- an approval carries over only to an unchanged revision of the same type
          case when v_type = q.quote_type and q.approval_status = 'approved' then q.approved_discount_pct end, me)
  returning id into v_id;

  for ln in select * from public.quote_lines where quote_id = p_quote
            and (p_line_ids is null or id = any (p_line_ids) or line_kind <> 'product') order by sort loop
    insert into public.quote_lines (quote_id, sort, line_kind, product_id, brand_id, description, qty, unit_mrp,
                                    discount_pct, amount, dims, placement, customisation_required, customisation_note,
                                    option_group, mrp_overridden, gst_rate, image_path)
    values (v_id, ln.sort, ln.line_kind, ln.product_id, ln.brand_id, ln.description, ln.qty, ln.unit_mrp, ln.discount_pct,
            ln.amount, ln.dims, ln.placement, ln.customisation_required, ln.customisation_note,
            case when v_type = 'primary' then null else ln.option_group end, ln.mrp_overridden, ln.gst_rate, ln.image_path)
    returning id into v_line;
    for st in select * from public.quote_line_material_sets where line_id = ln.id order by sort loop
      insert into public.quote_line_material_sets (line_id, qty, sort, note) values (v_line, st.qty, st.sort, st.note)
      returning id into v_set;
      insert into public.quote_material_choices (set_id, slot_key, finish_option_id)
      select v_set, slot_key, finish_option_id from public.quote_material_choices where set_id = st.id;
    end loop;
  end loop;

  -- Drop section headings left with nothing under them is not needed; totals and approval are recomputed
  perform public.os_quote_recalc(v_id);
  return v_id;
end;
$function$;
