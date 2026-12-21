-- Phase 5b: installation teams and calendar, site checks, installer job page (staff in the app, contractors by secret link),
-- sign-off with signature and photos; the customer link (order tracking before delivery, handover after it: a warranty card
-- per piece, care guides, invoices, feedback and a 24-hour damage report).
-- Additive only. SalaryBox tables are not touched.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, alerts, event kinds, file types
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('install.jobs_per_team_day', '2', 'Most installation jobs one team takes on one day'),
  ('install.checklist', '["Pieces unpacked and checked for damage", "Placed as agreed with the customer", "Levelled and fixed firmly", "Cushions and covers fitted", "Customer shown how to use and care for it", "Packing waste taken away"]',
   'Checklist the installer ticks before the customer signs'),
  ('handover.damage_hours', '24', 'Hours after delivery during which the customer can report transit damage on their link'),
  ('handover.review_urls', '{}', 'Google review link per brand code, e.g. {"MS": "https://g.page/r/..."}; shown after a good rating')
on conflict (key) do nothing;

insert into public.attachment_entity_types (entity_type, module_code, table_name) values
  ('installation', 'installation', null),
  ('customer_report', 'installation', null)
on conflict (entity_type) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('install.to_plan', 'installation', 'Installation to plan', 'An order needing installation is ready: give it a team and a date', false, 160),
  ('install.assigned', 'installation', 'Installation job for you', 'Your team has an installation job on a date', false, 161),
  ('install.planned', 'sales.orders', 'Installation date set', 'Your customer''s installation has a team and a date', false, 162),
  ('install.site_check_failed', 'installation', 'Site not ready', 'A site check found the site not ready (e.g. ceiling not strong enough for a swing)', false, 163),
  ('install.issue', 'installation', 'Problem at installation', 'An installer reported a problem at site', true, 164),
  ('install.done', 'sales.orders', 'Installed', 'An installation was finished and signed by the customer', false, 165),
  ('install.overdue', 'installation', 'Installation not finished', 'A planned installation date has passed without sign-off', false, 166),
  ('order.damage_reported', 'sales.orders', 'Damage reported by customer', 'The customer reported damage on their link after delivery', true, 167),
  ('order.feedback_low', 'sales.orders', 'Low customer rating', 'The customer gave a rating of 3 or less', false, 168)
on conflict (key) do nothing;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('install.to_plan', 'role', 'logistics_manager', '{in_app,push}'),
  ('install.to_plan', 'role', 'install_lead', '{in_app}'),
  ('install.assigned', 'owner', null, '{in_app,push}'),
  ('install.planned', 'owner', null, '{in_app}'),
  ('install.site_check_failed', 'owner', null, '{in_app,push}'),
  ('install.site_check_failed', 'role', 'logistics_manager', '{in_app}'),
  ('install.issue', 'owner', null, '{in_app,push}'),
  ('install.issue', 'role', 'logistics_manager', '{in_app,push}'),
  ('install.issue', 'role', 'om', '{in_app}'),
  ('install.done', 'owner', null, '{in_app,push}'),
  ('install.overdue', 'role', 'logistics_manager', '{in_app,push}'),
  ('order.damage_reported', 'owner', null, '{in_app,push}'),
  ('order.damage_reported', 'role', 'om', '{in_app,push}'),
  ('order.damage_reported', 'role', 'logistics_manager', '{in_app,push}'),
  ('order.feedback_low', 'owner', null, '{in_app,push}'),
  ('order.feedback_low', 'role', 'om', '{in_app,push}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

alter table public.order_events drop constraint if exists order_events_kind_check;
alter table public.order_events add constraint order_events_kind_check check (kind in
  ('booked', 'payment', 'payment_verified', 'payment_rejected', 'po_submitted', 'po_verified', 'po_rejected', 'materials_saved',
   'materials_approved', 'materials_reopened', 'site_saved', 'ready', 'released', 'override', 'cancelled', 'note', 'imported',
   'tasks_created', 'task_done', 'task_skipped', 'design_assigned', 'design_output', 'design_approved', 'design_declined',
   'design_frozen', 'design_reopened', 'change_requested', 'change_decided', 'bom_drafted', 'bom_checked', 'bom_locked',
   'bom_reopened', 'materials_reserved', 'materials_ready', 'materials_issued', 'jobwork_sent', 'jobwork_back', 'rework', 'scrap',
   'promise', 'delay', 'priority',
   'packed', 'invoice', 'storage_waiver', 'dispatch_release', 'shipment', 'dispatched', 'delivered',
   'install', 'installed', 'customer_link', 'customer_report'));

alter table public.orders add column if not exists installed_at timestamptz;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Our own installation teams and contractor teams (a contractor team works from a secret job link, no login).
create table if not exists public.install_teams (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  kind text not null default 'own' check (kind in ('own', 'contractor')),
  lead_id uuid references public.profiles(id) on delete set null,
  member_ids uuid[] not null default '{}',
  contractor_id uuid references public.contacts(id) on delete set null,
  phone text,
  area text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

-- One installation job per order (a cancelled one can be followed by a new one).
create table if not exists public.installations (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  status text not null default 'to_plan' check (status in ('to_plan', 'planned', 'on_site', 'done', 'cancelled')),
  site_check text not null default 'not_needed' check (site_check in ('not_needed', 'needed', 'ok', 'failed')),
  site_check_note text,
  site_check_by uuid references public.profiles(id) on delete set null,
  site_check_at timestamptz,
  team_id uuid references public.install_teams(id) on delete set null,
  scheduled_on date,
  slot text check (slot in ('morning', 'afternoon', 'full_day')),
  plan_note text,
  planned_by uuid references public.profiles(id) on delete set null,
  planned_at timestamptz,
  customer_told_at timestamptz,
  arrived_at timestamptz,
  arrived_lat numeric(9,6),
  arrived_lng numeric(9,6),
  checklist jsonb not null default '[]',
  done_at timestamptz,
  signed_by_name text,
  photo_consent boolean,
  done_note text,
  done_by_name text,
  overdue_flagged_at timestamptz,
  cancel_reason text,
  created_at timestamptz not null default now()
);
create unique index if not exists installations_one_live on public.installations (order_id) where status <> 'cancelled';
create index if not exists installations_day on public.installations (scheduled_on, team_id);

-- Secret links with no login: the customer's order link, and a contractor's job link. Only a hash of the token is kept.
create table if not exists public.public_links (
  id uuid primary key default gen_random_uuid(),
  token_hash text not null unique,
  kind text not null check (kind in ('customer', 'install_job')),
  ref_id uuid not null,
  created_by uuid,
  created_at timestamptz not null default now(),
  closed_at timestamptz,
  last_seen_at timestamptz,
  seen_count int not null default 0
);
create index if not exists public_links_ref on public.public_links (kind, ref_id);

-- What customers and installers report: feedback (rating), transit damage, a problem at installation.
create table if not exists public.customer_reports (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  installation_id uuid references public.installations(id) on delete set null,
  kind text not null check (kind in ('feedback', 'damage', 'install_issue')),
  rating smallint check (rating between 1 and 5),
  body text,
  source text not null default 'customer' check (source in ('customer', 'installer', 'staff')),
  reporter_name text,
  status text not null default 'open' check (status in ('open', 'handled')),
  handled_by uuid references public.profiles(id) on delete set null,
  handled_at timestamptz,
  handled_note text,
  created_at timestamptz not null default now()
);
create index if not exists customer_reports_order on public.customer_reports (order_id, kind);

-- Warranty in months per part of a piece. The most specific rule wins: a material maker, then the series, then the brand.
create table if not exists public.warranty_rules (
  id uuid primary key default gen_random_uuid(),
  component text not null check (component in ('frame', 'fabric', 'weave', 'wood', 'stone_glass')),
  brand_id uuid references public.brands(id) on delete cascade,
  series_id uuid references public.brand_series(id) on delete cascade,
  maker_match text,                    -- matched against the material's maker or name, e.g. Agora, Rehau
  months int not null check (months between 0 and 240),
  note text,
  sort int not null default 100
);

-- Care guide per material family, printed on the customer's handover page for the materials on their order.
create table if not exists public.care_guides (
  family_code text primary key,        -- fabric, wicker_rope, powder_coat, wood, stone, glass
  title text not null,
  tips text[] not null default '{}',
  sort int not null default 100
);

alter table public.install_teams enable row level security;
alter table public.installations enable row level security;
alter table public.public_links enable row level security;
alter table public.customer_reports enable row level security;
alter table public.warranty_rules enable row level security;
alter table public.care_guides enable row level security;
revoke all on public.install_teams, public.installations, public.public_links, public.customer_reports,
  public.warranty_rules, public.care_guides from anon, authenticated;

-- Starting rules from the quotation terms (Suave/Premium 5 years, Metro/Project 2, Liso Urbano 1; Agora fabric 5;
-- Rehau weave 3, other weaves 1). Editable later; the user confirms the Urban Jula tiers.
insert into public.warranty_rules (component, brand_id, series_id, maker_match, months, note, sort)
select r.component, b.id, s.id, r.maker, r.months, r.note, r.sort
from (values
  ('frame', 'MS', 'PREM', null, 60, 'Premium (Suave) frame', 10),
  ('frame', 'MS', 'PROJ', null, 24, 'Project Series (Metro) frame', 10),
  ('frame', 'UJ', 'MS', null, 60, 'Urban Jula, Minimal Stroke tier frame', 10),
  ('frame', 'UJ', 'LU', null, 12, 'Urban Jula, Liso Urbano tier frame', 10),
  ('frame', 'LU', 'LU', null, 12, 'Liso Urbano frame', 10),
  ('frame', 'MS', null, null, 24, 'Minimal Stroke frame', 20),
  ('frame', 'LU', null, null, 12, 'Liso Urbano frame', 20),
  ('frame', 'UJ', null, null, 12, 'Urban Jula frame', 20),
  ('frame', null, null, null, 12, 'Frame', 90),
  ('fabric', null, null, 'Agora', 60, 'Agora fabric (Spain)', 10),
  ('fabric', null, null, null, 12, 'Fabric, as per the maker', 90),
  ('weave', null, null, 'Rehau', 36, 'Rehau wicker (Germany)', 10),
  ('weave', null, null, null, 12, 'Wicker or rope', 90),
  ('wood', null, null, null, 12, 'Wood', 90),
  ('stone_glass', null, null, null, 12, 'Stone or glass top', 90)
) as r(component, brand, series, maker, months, note, sort)
left join public.brands b on b.code = r.brand
left join public.brand_series s on s.brand_id = b.id and s.code = r.series
where not exists (select 1 from public.warranty_rules w where w.note = r.note and w.component = r.component);

insert into public.care_guides (family_code, title, tips, sort) values
  ('powder_coat', 'Frame (powder coated)', array[
    'Wipe with a soft damp cloth and mild soap; dry it afterwards.',
    'Do not use abrasive pads, thinner or strong cleaners.',
    'Near the sea, rinse with fresh water once a month to keep salt off.',
    'Touch up any deep scratch early; ask us for the matching shade.'], 10),
  ('fabric', 'Outdoor fabric and cushions', array[
    'Brush off dust and leaves; clean spills at once with a damp cloth.',
    'For stains, mild soap in lukewarm water; rinse well and air dry.',
    'Stand cushions on their edge after rain so they drain and dry quickly.',
    'Store cushions in a dry place or under a cover during the monsoon.'], 20),
  ('wicker_rope', 'Wicker and rope weave', array[
    'Vacuum or brush the weave gently; wash with mild soap and water.',
    'Do not pull loose ends; call us and we will fix them.',
    'Avoid sharp objects and heavy point loads on the weave.',
    'A cover in heavy rain and strong sun keeps the colour longer.'], 30),
  ('wood', 'Wood', array[
    'Dust with a dry cloth; wipe spills straight away.',
    'Keep out of standing water; use coasters and mats for hot or wet things.',
    'Re-oil or re-polish once a year to keep the finish.'], 40),
  ('stone', 'Stone top', array[
    'Wipe with a damp cloth; use pH-neutral cleaners only.',
    'Wipe acidic spills (lemon, wine, vinegar) at once.',
    'Do not drop heavy objects on the edges.'], 50),
  ('glass', 'Glass top', array[
    'Clean with glass cleaner and a soft cloth.',
    'Do not place very hot items directly on the glass.',
    'Lift, do not slide, heavy objects across it.'], 60)
on conflict (family_code) do nothing;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Helpers: who plans, who is on a job, warranty months
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Plans installations: Logistics Manager, Installation Team Lead, the top executives.
create or replace function public.os_install_planner()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or coalesce(public.os_has_permission('installation', 'approve'), false)
    or coalesce(public.os_my_role_code() in ('install_lead', 'logistics_manager'), false));
$$;

-- On the team doing this job (lead or member).
create or replace function public.os_install_member(p_team uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and exists (select 1 from public.install_teams t
    where t.id = p_team and (t.lead_id = auth.uid() or auth.uid() = any (t.member_ids)));
$$;

create or replace function public.os_warranty_months(p_component text, p_brand uuid, p_series uuid, p_maker text, p_name text)
returns int language sql stable security definer set search_path = public as $$
  select w.months from public.warranty_rules w
  where w.component = p_component
    and (w.brand_id is null or w.brand_id = p_brand) and (w.series_id is null or w.series_id = p_series)
    and (w.maker_match is null or coalesce(p_maker, '') ilike '%' || w.maker_match || '%' or coalesce(p_name, '') ilike '%' || w.maker_match || '%')
  order by (w.maker_match is not null) desc, (w.series_id is not null) desc, (w.brand_id is not null) desc, w.sort
  limit 1;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Installation jobs: made when an order needing installation is ready; site check; plan; cancel
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_install_ensure(p_order uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  v_id uuid;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null or o.installation_needed is not true or o.status not in ('ready', 'dispatched', 'delivered') then return null; end if;
  select id into v_id from public.installations where order_id = o.id and status <> 'cancelled';
  if v_id is not null then return v_id; end if;
  insert into public.installations (order_id, site_check, checklist)
  values (o.id, case when o.swing_hanging = 'ceiling' then 'needed' else 'not_needed' end,
          coalesce((select jsonb_agg(jsonb_build_object('item', x, 'done', false))
                    from jsonb_array_elements_text((select value from public.os_settings where key = 'install.checklist')) x), '[]'))
  returning id into v_id;
  perform public.os_order_event(o.id, 'install', case when o.swing_hanging = 'ceiling'
    then 'Installation to plan; the ceiling needs a site check first' else 'Installation to plan' end);
  perform public.os_notify('install.to_plan', 'Installation to plan · ' || coalesce(o.number, 'order'),
    coalesce(o.site_city, '') || case when o.swing_hanging = 'ceiling' then ' · ceiling swing: check the site first' else '' end,
    '/dispatch/install/' || v_id, null, 'installation', v_id);
  return v_id;
end;
$$;

create or replace function public.os_orders_install_trigger()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'cancelled' then
    update public.installations set status = 'cancelled', cancel_reason = 'Order cancelled'
    where order_id = new.id and status in ('to_plan', 'planned');
  elsif new.status in ('ready', 'dispatched', 'delivered') and new.installation_needed is true then
    perform public.os_install_ensure(new.id);
  end if;
  return new;
end;
$$;
drop trigger if exists orders_install on public.orders;
create trigger orders_install after update of status, installation_needed on public.orders
  for each row execute function public.os_orders_install_trigger();

create or replace function public.os_install_team_save(p_id uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := p_id;
  v_name text := nullif(trim(p->>'name'), '');
  v_kind text := coalesce(nullif(p->>'kind', ''), 'own');
  v_members uuid[] := coalesce((select array_agg(x::uuid) from jsonb_array_elements_text(coalesce(p->'member_ids', '[]')) x), '{}');
begin
  if not public.os_install_planner() then raise exception 'Only logistics can edit installation teams' using errcode = '42501'; end if;
  if v_name is null then raise exception 'Give the team a name'; end if;
  if v_kind not in ('own', 'contractor') then raise exception 'Unknown team kind'; end if;
  if v_kind = 'contractor' and nullif(p->>'phone', '') is null then raise exception 'Add the contractor''s phone, for the job link'; end if;
  if v_id is null then
    insert into public.install_teams (name, kind, lead_id, member_ids, contractor_id, phone, area, is_active, updated_by)
    values (v_name, v_kind, nullif(p->>'lead_id', '')::uuid, v_members, nullif(p->>'contractor_id', '')::uuid,
            nullif(trim(p->>'phone'), ''), nullif(trim(p->>'area'), ''), coalesce((p->>'is_active')::boolean, true), auth.uid())
    returning id into v_id;
  else
    update public.install_teams set name = v_name, kind = v_kind, lead_id = nullif(p->>'lead_id', '')::uuid, member_ids = v_members,
      contractor_id = nullif(p->>'contractor_id', '')::uuid, phone = nullif(trim(p->>'phone'), ''), area = nullif(trim(p->>'area'), ''),
      is_active = coalesce((p->>'is_active')::boolean, true), updated_at = now(), updated_by = auth.uid()
    where id = v_id;
    if not found then raise exception 'Team not found'; end if;
  end if;
  return v_id;
end;
$$;

-- Site check before planning (ceiling swings): ok, or not ready with what needs doing.
create or replace function public.os_install_site_check(p_inst uuid, p_ok boolean, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare
  i public.installations;
  o public.orders;
begin
  select * into i from public.installations where id = p_inst for update;
  if i.id is null then raise exception 'Installation not found'; end if;
  if not (public.os_install_planner() or public.os_install_member(i.team_id)) then
    raise exception 'Only the installation team or logistics can record a site check' using errcode = '42501';
  end if;
  if i.status not in ('to_plan', 'planned') then raise exception 'This job is past planning'; end if;
  if not p_ok and nullif(trim(p_note), '') is null then raise exception 'Say what is not ready at the site'; end if;
  select * into o from public.orders where id = i.order_id;
  update public.installations set site_check = case when p_ok then 'ok' else 'failed' end, site_check_note = nullif(trim(p_note), ''),
    site_check_by = auth.uid(), site_check_at = now(),
    status = case when p_ok then status else 'to_plan' end,
    scheduled_on = case when p_ok then scheduled_on end, slot = case when p_ok then slot end, team_id = case when p_ok then team_id end
  where id = i.id;
  perform public.os_order_event(o.id, 'install', case when p_ok then 'Site checked: ready' else 'Site not ready: ' || trim(p_note) end);
  if not p_ok then
    perform public.os_notify('install.site_check_failed', 'Site not ready · ' || coalesce(o.number, 'order'), trim(p_note),
      '/orders/' || o.id, o.salesperson_id, 'installation', i.id);
  end if;
end;
$$;

create or replace function public.os_install_plan(p_inst uuid, p_team uuid, p_date date, p_slot text, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare
  i public.installations;
  o public.orders;
  t public.install_teams;
  v_n int;
  v_max int := public.os_setting_num('install.jobs_per_team_day', 2)::int;
  v_when text;
  m uuid;
begin
  if not public.os_install_planner() then raise exception 'Only logistics can plan installations' using errcode = '42501'; end if;
  select * into i from public.installations where id = p_inst for update;
  if i.id is null then raise exception 'Installation not found'; end if;
  if i.status not in ('to_plan', 'planned') then raise exception 'This job is already under way or closed'; end if;
  if i.site_check in ('needed', 'failed') then raise exception 'Check the site first: the ceiling must be confirmed before a date is given'; end if;
  select * into t from public.install_teams where id = p_team;
  if t.id is null or not t.is_active then raise exception 'Pick an active team'; end if;
  if p_date is null or p_date < public.os_today() then raise exception 'Pick a date from today on'; end if;
  if coalesce(p_slot, '') not in ('morning', 'afternoon', 'full_day') then raise exception 'Pick morning, afternoon or full day'; end if;
  select count(*) into v_n from public.installations
  where team_id = t.id and scheduled_on = p_date and status in ('planned', 'on_site') and id <> i.id;
  if v_n >= v_max then
    raise exception '% already has % job(s) on %', t.name, v_n, to_char(p_date, 'DD Mon');
  end if;
  select * into o from public.orders where id = i.order_id;
  update public.installations set status = 'planned', team_id = t.id, scheduled_on = p_date, slot = p_slot,
    plan_note = nullif(trim(p_note), ''), planned_by = auth.uid(), planned_at = now(), customer_told_at = null, overdue_flagged_at = null
  where id = i.id;
  v_when := to_char(p_date, 'Dy DD Mon') || ', ' || replace(p_slot, '_', ' ');
  perform public.os_order_event(o.id, 'install', 'Installation planned: ' || v_when || ' · ' || t.name);
  foreach m in array (t.member_ids || case when t.lead_id is null then '{}'::uuid[] else array[t.lead_id] end) loop
    perform public.os_notify('install.assigned', 'Installation · ' || v_when,
      coalesce(o.number, '') || ' · ' || coalesce(o.site_city, ''), '/dispatch/install/' || i.id, m, 'installation', i.id);
  end loop;
  perform public.os_notify('install.planned', 'Installation date · ' || coalesce(o.number, 'order'), v_when || ' · ' || t.name,
    '/orders/' || o.id, o.salesperson_id, 'installation', i.id);
end;
$$;

create or replace function public.os_install_told(p_inst uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_install_planner() then raise exception 'Only logistics can do this' using errcode = '42501'; end if;
  update public.installations set customer_told_at = now() where id = p_inst and status = 'planned';
  if not found then raise exception 'Plan the job first'; end if;
end;
$$;

create or replace function public.os_install_cancel(p_inst uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare
  i public.installations;
begin
  if not public.os_install_planner() then raise exception 'Only logistics can cancel installations' using errcode = '42501'; end if;
  if nullif(trim(p_reason), '') is null then raise exception 'Say why'; end if;
  update public.installations set status = 'cancelled', cancel_reason = trim(p_reason)
  where id = p_inst and status in ('to_plan', 'planned', 'on_site') returning * into i;
  if i.id is null then raise exception 'Only an open job can be cancelled'; end if;
  update public.public_links set closed_at = now() where kind = 'install_job' and ref_id = i.id and closed_at is null;
  perform public.os_order_event(i.order_id, 'install', 'Installation cancelled: ' || trim(p_reason));
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. At site: arrive, tick the checklist, report a problem, finish with signature and photos.
--    One core, used by staff in the app and by contractors through their job link.
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_install_do(p_inst uuid, p_action text, p jsonb, p_actor text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  i public.installations;
  o public.orders;
  v_id uuid;
  v_list jsonb;
begin
  select * into i from public.installations where id = p_inst for update;
  if i.id is null then raise exception 'Installation not found'; end if;
  if i.status in ('done', 'cancelled') then raise exception 'This job is closed'; end if;
  select * into o from public.orders where id = i.order_id;
  p := coalesce(p, '{}');

  if p_action = 'arrive' then
    if i.status = 'to_plan' then raise exception 'This job has no date yet'; end if;
    update public.installations set status = 'on_site', arrived_at = coalesce(arrived_at, now()),
      arrived_lat = coalesce(arrived_lat, case when p->>'lat' ~ '^-?[0-9]+(\.[0-9]+)?$' then (p->>'lat')::numeric end),
      arrived_lng = coalesce(arrived_lng, case when p->>'lng' ~ '^-?[0-9]+(\.[0-9]+)?$' then (p->>'lng')::numeric end)
    where id = i.id;
    if i.arrived_at is null then perform public.os_order_event(o.id, 'install', 'Installers at site · ' || coalesce(p_actor, '')); end if;

  elsif p_action = 'checklist' then
    if jsonb_typeof(p->'checklist') <> 'array' then raise exception 'Unknown checklist'; end if;
    select coalesce(jsonb_agg(jsonb_build_object('item', e->>'item', 'done',
             coalesce((select (x->>'done')::boolean from jsonb_array_elements(p->'checklist') x where x->>'item' = e->>'item' limit 1), false))
             order by n), '[]')
      into v_list from jsonb_array_elements(i.checklist) with ordinality as t(e, n);
    update public.installations set checklist = v_list where id = i.id;

  elsif p_action = 'issue' then
    if nullif(trim(p->>'note'), '') is null then raise exception 'Write what the problem is'; end if;
    insert into public.customer_reports (order_id, installation_id, kind, body, source, reporter_name)
    values (o.id, i.id, 'install_issue', trim(p->>'note'), 'installer', p_actor) returning id into v_id;
    perform public.os_order_event(o.id, 'customer_report', 'Problem at installation: ' || trim(p->>'note'));
    perform public.os_notify('install.issue', 'Problem at installation · ' || coalesce(o.number, 'order'), trim(p->>'note'),
      '/dispatch/reports', o.salesperson_id, 'installation', i.id);
    return jsonb_build_object('ok', true, 'report_id', v_id);

  elsif p_action = 'done' then
    if i.status <> 'on_site' then raise exception 'Mark that you are at the site first'; end if;
    if exists (select 1 from jsonb_array_elements(i.checklist) e where not coalesce((e->>'done')::boolean, false)) then
      raise exception 'Tick every item on the checklist first';
    end if;
    if nullif(trim(p->>'signed_by'), '') is null then raise exception 'Write the name of the person who signs'; end if;
    if not exists (select 1 from public.attachments where entity_type = 'installation' and entity_id = i.id and status = 'ready'
                   and label = 'Customer signature') then
      raise exception 'Get the customer''s signature first';
    end if;
    if not exists (select 1 from public.attachments where entity_type = 'installation' and entity_id = i.id and status = 'ready'
                   and label = 'After photo') then
      raise exception 'Add at least one photo of the installed pieces';
    end if;
    update public.installations set status = 'done', done_at = now(), signed_by_name = trim(p->>'signed_by'),
      photo_consent = coalesce((p->>'photo_consent')::boolean, false), done_note = nullif(trim(p->>'note'), ''), done_by_name = p_actor
    where id = i.id;
    update public.orders set installed_at = now(), updated_at = now() where id = o.id;
    update public.public_links set closed_at = now() where kind = 'install_job' and ref_id = i.id and closed_at is null;
    perform public.os_order_event(o.id, 'installed', 'Installed and signed by ' || trim(p->>'signed_by'));
    perform public.os_notify('install.done', 'Installed · ' || coalesce(o.number, 'order'),
      'Signed by ' || trim(p->>'signed_by') || '. Share the customer link for the warranty card.', '/orders/' || o.id,
      o.salesperson_id, 'installation', i.id);
  else
    raise exception 'Unknown action';
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.os_install_act(p_inst uuid, p_action text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_team uuid;
begin
  select team_id into v_team from public.installations where id = p_inst;
  if not (public.os_install_planner() or public.os_install_member(v_team)) then
    raise exception 'Only the installation team or logistics can do this' using errcode = '42501';
  end if;
  return public.os_install_do(p_inst, p_action, p, (select full_name from public.profiles where id = auth.uid()));
end;
$$;

create or replace function public.os_customer_report_handle(p_id uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare
  r public.customer_reports;
begin
  select * into r from public.customer_reports where id = p_id for update;
  if r.id is null then raise exception 'Report not found'; end if;
  if not (public.os_dispatch_staff() or public.os_install_planner() or coalesce(public.os_my_role_code() = 'om', false)
          or public.os_order_money_viewer(r.order_id)) then
    raise exception 'You cannot close this report' using errcode = '42501';
  end if;
  if nullif(trim(p_note), '') is null then raise exception 'Write what was done'; end if;
  update public.customer_reports set status = 'handled', handled_by = auth.uid(), handled_at = now(), handled_note = trim(p_note)
  where id = r.id;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Warranty card and care guides for an order
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_order_warranty(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  o public.orders;
  v_start date;
  l record;
  s record;
  m record;
  v_pieces jsonb := '[]';
  v_parts jsonb;
  v_frame text;
  v_months int;
  v_coat text;
  v_fams text[] := array['powder_coat'];
  v_sets int;
  v_any boolean := false;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then return null; end if;
  v_start := (case when o.installation_needed then coalesce(o.installed_at, o.delivered_at) else o.delivered_at end at time zone 'Asia/Kolkata')::date;
  for l in select ol.id, ol.sort, ol.qty, ol.quote_line_id, coalesce(p.name, ol.description) as name,
                  coalesce(ol.brand_id, p.brand_id) as brand_id, p.series_id, bs.default_frame_material as frame
           from public.order_lines ol left join public.products p on p.id = ol.product_id
           left join public.brand_series bs on bs.id = p.series_id
           where ol.order_id = p_order and ol.line_kind = 'product' order by ol.sort loop
    select count(*) into v_sets from public.quote_line_material_sets where line_id = l.quote_line_id;
    for s in select ms.id, ms.qty, row_number() over (order by ms.sort, ms.created_at) as n
             from public.quote_line_material_sets ms where ms.line_id = l.quote_line_id
             union all select null::uuid, l.qty, 1 where v_sets = 0 loop
      v_coat := (select fo.name from public.quote_material_choices c join public.finish_options fo on fo.id = c.finish_option_id
                 where c.set_id = s.id and fo.family_code = 'powder_coat' limit 1);
      v_frame := coalesce(l.frame, 'Frame') || coalesce(' · powder coat ' || v_coat, '');
      v_months := coalesce(public.os_warranty_months('frame', l.brand_id, l.series_id, null, null), 12);
      v_parts := jsonb_build_array(jsonb_build_object('part', 'Frame', 'material', v_frame, 'months', v_months,
        'until', case when v_start is not null then (v_start + make_interval(months => v_months))::date end));
      for m in select distinct on (comp, fo.name) fo.name, fo.maker, fo.code, fo.family_code,
                      case fo.family_code when 'fabric' then 'fabric' when 'wicker_rope' then 'weave' when 'wood_type' then 'wood'
                                          when 'stone' then 'stone_glass' when 'glass' then 'stone_glass' end as comp
               from public.quote_material_choices c join public.finish_options fo on fo.id = c.finish_option_id
               where c.set_id = s.id and fo.family_code in ('fabric', 'wicker_rope', 'wood_type', 'stone', 'glass')
               order by comp, fo.name loop
        v_any := true;
        v_fams := v_fams || case m.family_code when 'wood_type' then 'wood' else m.family_code end;
        v_months := coalesce(public.os_warranty_months(m.comp, l.brand_id, l.series_id, m.maker, m.name), 12);
        v_parts := v_parts || jsonb_build_object(
          'part', case m.comp when 'fabric' then 'Fabric' when 'weave' then 'Weave' when 'wood' then 'Wood' else 'Top' end,
          'material', trim(coalesce(m.maker || ' ', '') || m.name || coalesce(' (' || m.code || ')', '')), 'months', v_months,
          'until', case when v_start is not null then (v_start + make_interval(months => v_months))::date end);
      end loop;
      v_pieces := v_pieces || jsonb_build_object('line_id', l.id, 'name', l.name, 'qty', s.qty,
        'set_no', case when v_sets > 1 then s.n end, 'sets', v_sets, 'parts', v_parts);
    end loop;
  end loop;
  if not v_any then v_fams := v_fams || array['fabric', 'wicker_rope']; end if;
  return jsonb_build_object('starts_on', v_start, 'pieces', v_pieces,
    'care', coalesce((select jsonb_agg(jsonb_build_object('title', g.title, 'tips', to_jsonb(g.tips)) order by g.sort)
                      from public.care_guides g where g.family_code = any (v_fams)), '[]'));
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Secret links: the customer's order link and a contractor's job link
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_link_create(p_kind text, p_ref uuid)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare
  v_token text;
  v_status text;
begin
  if p_kind = 'customer' then
    select status into v_status from public.orders where id = p_ref;
    if v_status is null then raise exception 'Order not found'; end if;
    if v_status = 'cancelled' then raise exception 'This order is cancelled'; end if;
    if not (public.os_order_money_viewer(p_ref) or public.os_dispatch_staff() or public.os_install_planner()) then
      raise exception 'You cannot share this order' using errcode = '42501';
    end if;
  elsif p_kind = 'install_job' then
    if not public.os_install_planner() then raise exception 'Only logistics can share job links' using errcode = '42501'; end if;
    select status into v_status from public.installations where id = p_ref;
    if v_status is null then raise exception 'Installation not found'; end if;
    if v_status not in ('planned', 'on_site') then raise exception 'Plan the job before sharing it'; end if;
  else
    raise exception 'Unknown link';
  end if;
  update public.public_links set closed_at = now() where kind = p_kind and ref_id = p_ref and closed_at is null;
  v_token := encode(gen_random_bytes(24), 'hex');
  insert into public.public_links (token_hash, kind, ref_id, created_by)
  values (encode(digest(v_token, 'sha256'), 'hex'), p_kind, p_ref, auth.uid());
  if p_kind = 'customer' then perform public.os_order_event(p_ref, 'customer_link', 'Customer link made'); end if;
  return v_token;
end;
$$;

-- Service only: an open link by its token.
create or replace function public.os_link_find(p_token text)
returns public.public_links language plpgsql security definer set search_path = public, extensions as $$
declare
  k public.public_links;
  v_status text;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{48}$' then return null; end if;
  select * into k from public.public_links where token_hash = encode(digest(p_token, 'sha256'), 'hex');
  if not found or k.closed_at is not null then return null; end if;
  if k.kind = 'customer' then
    select status into v_status from public.orders where id = k.ref_id;
    if v_status is null or v_status = 'cancelled' then update public.public_links set closed_at = now() where id = k.id; return null; end if;
  else
    select status into v_status from public.installations where id = k.ref_id;
    if v_status is null or v_status in ('done', 'cancelled') then update public.public_links set closed_at = now() where id = k.id; return null; end if;
  end if;
  return k;
end;
$$;

-- What the customer sees: progress, vehicle, installation date, balance and how to pay; after delivery the
-- warranty card, care guides and invoices. No costs, no staff-only notes.
create or replace function public.os_customer_view(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  o public.orders;
  v_brand public.brands;
  v_co jsonb := coalesce((select value from public.os_settings where key = 'company.profile'), '{}');
  v_due jsonb;
  v_inst record;
  v_hours int := public.os_setting_num('handover.damage_hours', 24)::int;
  v_fb public.customer_reports;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then return null; end if;
  select * into v_brand from public.brands where id = o.brand_id;
  v_due := public.os_order_due(o.id);
  select i.status, i.scheduled_on, i.slot, i.site_check, i.done_at, i.signed_by_name, t.name as team_name into v_inst
  from public.installations i left join public.install_teams t on t.id = i.team_id
  where i.order_id = o.id and i.status <> 'cancelled' limit 1;
  select * into v_fb from public.customer_reports where order_id = o.id and kind = 'feedback' order by created_at desc limit 1;
  return jsonb_build_object(
    'order', jsonb_build_object('number', o.number, 'status', o.status, 'order_date', o.order_date, 'promised_date', o.promised_date,
      'customer', (select name from public.contacts where id = o.contact_id), 'city', o.site_city,
      'installation_needed', coalesce(o.installation_needed, false)),
    'brand', jsonb_build_object('code', v_brand.code, 'name', v_brand.name, 'tagline', v_brand.tagline, 'instagram', v_brand.instagram,
      'website', v_brand.website),
    'salesperson', (select jsonb_build_object('name', p.full_name, 'phone', p.phone_number) from public.profiles p where p.id = o.salesperson_id),
    'company', jsonb_build_object('name', v_co->>'legal_name', 'phone', v_co->>'phone', 'email', v_co->>'email', 'address', v_co->>'address'),
    'stages', jsonb_build_array(
      jsonb_build_object('key', 'booked', 'label', 'Order confirmed', 'at', o.created_at, 'done', true),
      jsonb_build_object('key', 'making', 'label', 'Being made', 'at', o.released_at,
        'done', o.status in ('in_design', 'in_production', 'ready', 'dispatched', 'delivered', 'closed')),
      jsonb_build_object('key', 'ready', 'label', 'Ready at the factory', 'at', o.ready_at, 'done', o.ready_at is not null),
      jsonb_build_object('key', 'dispatched', 'label', 'On the way', 'at', o.dispatched_at, 'done', o.dispatched_at is not null),
      jsonb_build_object('key', 'delivered', 'label', 'Delivered', 'at', o.delivered_at, 'done', o.delivered_at is not null))
      || case when coalesce(o.installation_needed, false) then jsonb_build_array(jsonb_build_object('key', 'installed', 'label', 'Installed',
           'at', o.installed_at, 'done', o.installed_at is not null)) else '[]'::jsonb end,
    'items', coalesce((select jsonb_agg(jsonb_build_object('name', coalesce(p.name, l.description), 'qty', l.qty) order by l.sort)
                       from public.order_lines l left join public.products p on p.id = l.product_id
                       where l.order_id = o.id and l.line_kind = 'product'), '[]'),
    'shipments', coalesce((select jsonb_agg(jsonb_build_object('mode', s.mode, 'carrier', s.carrier, 'ref', s.ref, 'vehicle', s.vehicle,
                       'driver_name', s.driver_name, 'driver_phone', s.driver_phone, 'status', s.status, 'loaded_at', s.loaded_at,
                       'delivered_at', s.delivered_at, 'received_by', s.received_by_name) order by s.booked_at)
                       from public.shipments s where s.order_id = o.id and s.status <> 'cancelled'), '[]'),
    'installation', case when v_inst.status is not null then jsonb_build_object('status', v_inst.status, 'date', v_inst.scheduled_on,
      'slot', v_inst.slot, 'team', v_inst.team_name, 'site_check', v_inst.site_check, 'done_at', v_inst.done_at,
      'signed_by', v_inst.signed_by_name) end,
    'money', jsonb_build_object('total', v_due->'total', 'paid', v_due->'paid', 'balance', v_due->'balance',
      'storage', v_due->'storage'->'total',
      'upi', case when (v_due->>'balance')::numeric > 0 then v_co->>'upi' end,
      'bank', case when (v_due->>'balance')::numeric > 0 then v_co->'bank' end),
    'invoices', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'number', i.number, 'date', i.invoice_date, 'total', i.total)
                          order by i.invoice_date) from public.invoices i where i.order_id = o.id and i.status = 'issued'), '[]'),
    'handover', case when o.delivered_at is not null then public.os_order_warranty(o.id) end,
    'feedback', case when v_fb.id is not null then jsonb_build_object('rating', v_fb.rating, 'body', v_fb.body, 'at', v_fb.created_at) end,
    'damage', jsonb_build_object('open_until', o.delivered_at + make_interval(hours => v_hours),
      'open', o.delivered_at is not null and now() <= o.delivered_at + make_interval(hours => v_hours),
      'reported', (select count(*) from public.customer_reports r where r.order_id = o.id and r.kind = 'damage')),
    'review_url', (select value->>v_brand.code from public.os_settings where key = 'handover.review_urls'));
end;
$$;

-- A contractor's view of one job: the site, the customer to call, what to install, the checklist.
create or replace function public.os_install_job_view(p_inst uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  i public.installations;
  o public.orders;
begin
  select * into i from public.installations where id = p_inst;
  if i.id is null then return null; end if;
  select * into o from public.orders where id = i.order_id;
  return jsonb_build_object('id', i.id, 'status', i.status, 'date', i.scheduled_on, 'slot', i.slot, 'plan_note', i.plan_note,
    'site_check', i.site_check, 'site_check_note', i.site_check_note, 'arrived_at', i.arrived_at, 'checklist', i.checklist,
    'team', (select name from public.install_teams where id = i.team_id),
    'order_number', o.number, 'customer', (select name from public.contacts where id = o.contact_id),
    'site_address', o.site_address, 'site_city', o.site_city, 'site_pincode', o.site_pincode,
    'site_contact_name', o.site_contact_name, 'site_contact_phone', o.site_contact_phone, 'site_access', o.site_access,
    'site_notes', o.site_notes, 'swing_hanging', o.swing_hanging,
    'items', coalesce((select jsonb_agg(jsonb_build_object('name', coalesce(p.name, l.description), 'qty', l.qty, 'note', l.customisation_note)
                       order by l.sort) from public.order_lines l left join public.products p on p.id = l.product_id
                       where l.order_id = o.id and l.line_kind = 'product'), '[]'),
    'boxes', (select count(*) from public.order_boxes b where b.order_id = o.id),
    'files', coalesce((select jsonb_agg(jsonb_build_object('label', a.label, 'filename', a.filename) order by a.created_at)
                       from public.attachments a where a.entity_type = 'installation' and a.entity_id = i.id and a.status = 'ready'), '[]'));
end;
$$;

create or replace function public.os_link_view(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.public_links;
begin
  k := public.os_link_find(p_token);
  if k.id is null then return null; end if;
  update public.public_links set last_seen_at = now(), seen_count = seen_count + 1 where id = k.id;
  if k.kind = 'customer' then return jsonb_build_object('kind', 'customer') || public.os_customer_view(k.ref_id); end if;
  return jsonb_build_object('kind', 'install_job') || public.os_install_job_view(k.ref_id);
end;
$$;

create or replace function public.os_link_act(p_token text, p_action text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.public_links;
  o public.orders;
  v_rating int;
  v_id uuid;
  v_hours int := public.os_setting_num('handover.damage_hours', 24)::int;
begin
  k := public.os_link_find(p_token);
  if k.id is null then raise exception 'This link has expired or the work is finished'; end if;
  p := coalesce(p, '{}');
  if k.kind = 'install_job' then
    return public.os_install_do(k.ref_id, p_action, p,
      (select t.name from public.installations i join public.install_teams t on t.id = i.team_id where i.id = k.ref_id));
  end if;

  select * into o from public.orders where id = k.ref_id;
  if (select count(*) from public.customer_reports where order_id = o.id and source = 'customer'
        and created_at > now() - interval '1 hour') >= 6 then
    raise exception 'Too many messages in an hour; please call us';
  end if;
  if p_action = 'feedback' then
    v_rating := case when p->>'rating' ~ '^[1-5]$' then (p->>'rating')::int end;
    if v_rating is null then raise exception 'Pick a rating from 1 to 5'; end if;
    if o.delivered_at is null then raise exception 'You can rate us once your order is delivered'; end if;
    if exists (select 1 from public.customer_reports where order_id = o.id and kind = 'feedback') then
      raise exception 'Thank you, your rating is already saved';
    end if;
    insert into public.customer_reports (order_id, kind, rating, body, source, reporter_name)
    values (o.id, 'feedback', v_rating, nullif(left(trim(p->>'comment'), 1000), ''), 'customer', 'Customer') returning id into v_id;
    perform public.os_order_event(o.id, 'customer_report', 'Customer rated ' || v_rating || ' of 5');
    if v_rating <= 3 then
      perform public.os_notify('order.feedback_low', 'Rating ' || v_rating || '/5 · ' || coalesce(o.number, 'order'),
        coalesce(nullif(left(trim(p->>'comment'), 200), ''), 'No comment.') || ' Call the customer.', '/dispatch/reports',
        o.salesperson_id, 'order', o.id);
    end if;
    return jsonb_build_object('ok', true, 'report_id', v_id);
  elsif p_action = 'damage' then
    if o.delivered_at is null then raise exception 'You can report damage once your order is delivered'; end if;
    if now() > o.delivered_at + make_interval(hours => v_hours) then
      raise exception 'The % hour window to report transit damage has passed; please call us', v_hours;
    end if;
    if nullif(trim(p->>'note'), '') is null then raise exception 'Write what is damaged'; end if;
    insert into public.customer_reports (order_id, kind, body, source, reporter_name)
    values (o.id, 'damage', left(trim(p->>'note'), 1000), 'customer', 'Customer') returning id into v_id;
    perform public.os_order_event(o.id, 'customer_report', 'Customer reported damage: ' || left(trim(p->>'note'), 200));
    perform public.os_notify('order.damage_reported', 'Damage reported · ' || coalesce(o.number, 'order'), left(trim(p->>'note'), 200),
      '/dispatch/reports', o.salesperson_id, 'order', o.id);
    return jsonb_build_object('ok', true, 'report_id', v_id);
  end if;
  raise exception 'Unknown action';
end;
$$;

create or replace function public.os_link_file_begin(p_token text, p_kind text, p_filename text, p_mime text, p_size bigint, p_ref uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.public_links;
  safe text := regexp_replace(coalesce(nullif(trim(p_filename), ''), 'file'), '[^A-Za-z0-9._-]+', '-', 'g');
  v_entity text;
  v_id uuid;
  v_label text;
  a public.attachments;
begin
  k := public.os_link_find(p_token);
  if k.id is null then raise exception 'This link has expired or the work is finished'; end if;
  if p_size is null or p_size > 15 * 1024 * 1024 then raise exception 'Files can be at most 15 MB'; end if;
  if coalesce(p_mime, '') !~ '^(image/(jpeg|png|webp|heic|heif)|video/(mp4|quicktime)|application/pdf)$' then
    raise exception 'Upload a photo, a short video or a PDF';
  end if;
  if k.kind = 'customer' then
    if p_kind <> 'damage' then raise exception 'Unknown file kind'; end if;
    select id into v_id from public.customer_reports where id = p_ref and order_id = k.ref_id and kind = 'damage'
      and created_at > now() - interval '1 day';
    if v_id is null then raise exception 'Report the damage first'; end if;
    v_entity := 'customer_report'; v_label := 'Damage photo';
  else
    v_label := case p_kind when 'before' then 'Before photo' when 'after' then 'After photo' when 'signature' then 'Customer signature'
                           when 'site' then 'Site photo' when 'issue' then 'Problem photo' end;
    if v_label is null then raise exception 'Unknown file kind'; end if;
    v_entity := 'installation'; v_id := k.ref_id;
  end if;
  if (select count(*) from public.attachments where entity_type = v_entity and entity_id = v_id and uploaded_by is null
        and created_at > now() - interval '1 day') >= 30 then
    raise exception 'Too many files today from this link';
  end if;
  insert into public.attachments (entity_type, entity_id, path, filename, mime_type, size_bytes, label, version, status, uploaded_by)
  values (v_entity, v_id, v_entity || '/' || v_id || '/link-' || gen_random_uuid() || '-' || left(safe, 100),
          p_filename, p_mime, p_size, v_label, 1, 'pending', null)
  returning * into a;
  return jsonb_build_object('id', a.id, 'bucket', a.bucket, 'path', a.path);
end;
$$;

create or replace function public.os_link_file_done(p_token text, p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  k public.public_links;
begin
  k := public.os_link_find(p_token);
  if k.id is null then raise exception 'This link has expired or the work is finished'; end if;
  update public.attachments a set status = 'ready'
  where a.id = p_id and a.status = 'pending' and a.uploaded_by is null
    and ((k.kind = 'install_job' and a.entity_type = 'installation' and a.entity_id = k.ref_id)
      or (k.kind = 'customer' and a.entity_type = 'customer_report'
          and a.entity_id in (select r.id from public.customer_reports r where r.order_id = k.ref_id)));
  if not found then raise exception 'File not found'; end if;
end;
$$;

-- An issued invoice of the customer's own order, for printing from their link.
create or replace function public.os_link_invoice(p_token text, p_invoice uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.public_links;
  i public.invoices;
begin
  k := public.os_link_find(p_token);
  if k.id is null or k.kind <> 'customer' then return null; end if;
  select * into i from public.invoices where id = p_invoice and order_id = k.ref_id and status = 'issued';
  if i.id is null then return null; end if;
  return jsonb_build_object(
    'invoice', (to_jsonb(i) - 'created_by' - 'issued_by' - 'cancelled_by')
      || jsonb_build_object('order_number', (select number from public.orders where id = i.order_id),
           'brand_code', (select b.code from public.orders o join public.brands b on b.id = o.brand_id where o.id = i.order_id),
           'payments', (select coalesce(jsonb_agg(jsonb_build_object('voucher', p.voucher_number, 'amount', p.amount, 'on', p.received_on,
                          'mode', p.mode) order by p.received_on), '[]') from public.order_payments p
                        where p.order_id = i.order_id and p.status = 'verified')),
    'lines', (select coalesce(jsonb_agg(to_jsonb(l) order by l.sort), '[]') from public.invoice_lines l where l.invoice_id = i.id),
    'company', coalesce((select value from public.os_settings where key = 'company.profile'), '{}'));
end;
$$;

-- Daily: create missing installation jobs; flag planned dates that passed without sign-off (once).
create or replace function public.os_install_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  r record;
  n_new int := 0;
  n_late int := 0;
begin
  for r in select o.id from public.orders o where o.installation_needed is true and o.status in ('ready', 'dispatched', 'delivered')
             and not exists (select 1 from public.installations i where i.order_id = o.id and i.status <> 'cancelled') loop
    perform public.os_install_ensure(r.id); n_new := n_new + 1;
  end loop;
  for r in select i.id, i.scheduled_on, o.number, o.site_city from public.installations i join public.orders o on o.id = i.order_id
           where i.status in ('planned', 'on_site') and i.scheduled_on < public.os_today() and i.overdue_flagged_at is null loop
    update public.installations set overdue_flagged_at = now() where id = r.id;
    perform public.os_notify('install.overdue', 'Installation not signed off · ' || coalesce(r.number, 'order'),
      'Planned for ' || to_char(r.scheduled_on, 'DD Mon') || ' · ' || coalesce(r.site_city, ''), '/dispatch/install/' || r.id,
      null, 'installation', r.id);
    n_late := n_late + 1;
  end loop;
  return jsonb_build_object('installations_made', n_new, 'installations_late', n_late);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Lists the app reads
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace view public.install_team_list as
select t.id, t.name, t.kind, t.lead_id, lp.full_name as lead_name, t.member_ids,
       (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name) order by p.full_name), '[]')
        from public.profiles p where p.id = any (t.member_ids)) as members,
       t.contractor_id, c.name as contractor_name, t.phone, t.area, t.is_active,
       public.os_install_planner() as can_edit
from public.install_teams t
left join public.profiles lp on lp.id = t.lead_id
left join public.contacts c on c.id = t.contractor_id
where public.os_install_planner() or public.os_dispatch_viewer() or public.os_install_member(t.id)
   or coalesce(public.os_has_permission('installation', 'view'), false);

create or replace view public.installation_list as
select i.id, i.order_id, o.number as order_number, o.status as order_status, c.name as contact_name,
       o.site_address, o.site_city, o.site_pincode, o.site_contact_name,
       case when public.os_install_planner() or public.os_install_member(i.team_id) or public.os_dispatch_staff()
                 or public.os_phone_visible(o.salesperson_id) then o.site_contact_phone
            else public.os_mask_phone(o.site_contact_phone) end as site_contact_phone,
       o.site_access, o.site_notes, o.swing_hanging, o.salesperson_id, sp.full_name as salesperson_name,
       o.promised_date, o.ready_at, o.dispatched_at, o.delivered_at,
       i.status, i.site_check, i.site_check_note, i.site_check_at, i.team_id, t.name as team_name, t.kind as team_kind, t.phone as team_phone,
       i.scheduled_on, i.slot, i.plan_note, i.planned_at, i.customer_told_at, i.arrived_at, i.arrived_lat, i.arrived_lng,
       i.checklist, i.done_at, i.signed_by_name, i.photo_consent, i.done_note, i.done_by_name, i.cancel_reason, i.created_at,
       (select coalesce(jsonb_agg(jsonb_build_object('name', coalesce(p.name, l.description), 'qty', l.qty, 'note', l.customisation_note)
                order by l.sort), '[]')
        from public.order_lines l left join public.products p on p.id = l.product_id
        where l.order_id = o.id and l.line_kind = 'product') as items,
       (select count(*) from public.order_boxes b where b.order_id = o.id) as boxes,
       (select count(*) from public.customer_reports r where r.installation_id = i.id and r.status = 'open') as open_issues,
       public.os_install_planner() as can_plan,
       (public.os_install_planner() or public.os_install_member(i.team_id)) as can_act,
       public.os_install_member(i.team_id) as is_mine
from public.installations i
join public.orders o on o.id = i.order_id
left join public.contacts c on c.id = o.contact_id
left join public.profiles sp on sp.id = o.salesperson_id
left join public.install_teams t on t.id = i.team_id
where public.os_install_planner() or public.os_dispatch_viewer() or public.os_install_member(i.team_id)
   or public.os_order_money_viewer(o.id);

create or replace view public.customer_report_list as
select r.id, r.order_id, o.number as order_number, c.name as contact_name, o.site_city, o.salesperson_id, sp.full_name as salesperson_name,
       r.installation_id, r.kind, r.rating, r.body, r.source, r.reporter_name, r.status, r.handled_at, hb.full_name as handled_by_name,
       r.handled_note, r.created_at,
       (select count(*) from public.attachments a where a.status = 'ready' and
          ((a.entity_type = 'customer_report' and a.entity_id = r.id)
           or (r.kind = 'install_issue' and a.entity_type = 'installation' and a.entity_id = r.installation_id and a.label = 'Problem photo'))) as files
from public.customer_reports r
join public.orders o on o.id = r.order_id
left join public.contacts c on c.id = o.contact_id
left join public.profiles sp on sp.id = o.salesperson_id
left join public.profiles hb on hb.id = r.handled_by
where public.os_install_planner() or public.os_dispatch_viewer() or public.os_order_money_viewer(o.id)
   or coalesce(public.os_my_role_code() = 'om', false);

-- The latest open customer link of an order: when it was made and whether the customer opened it.
create or replace view public.customer_link_list as
select distinct on (k.ref_id) k.ref_id as order_id, k.created_at, cb.full_name as created_by_name, k.last_seen_at, k.seen_count
from public.public_links k
left join public.profiles cb on cb.id = k.created_by
where k.kind = 'customer' and k.closed_at is null
  and (public.os_order_money_viewer(k.ref_id) or public.os_dispatch_viewer() or public.os_install_planner())
order by k.ref_id, k.created_at desc;

create or replace view public.warranty_rule_list as
select w.id, w.component, w.brand_id, b.code as brand_code, w.series_id, s.name as series_name, w.maker_match, w.months, w.note, w.sort
from public.warranty_rules w
left join public.brands b on b.id = w.brand_id
left join public.brand_series s on s.id = w.series_id
where auth.uid() is not null;

create or replace view public.care_guide_list as
select g.family_code, g.title, g.tips, g.sort from public.care_guides g where auth.uid() is not null;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
revoke all on function
  public.os_install_ensure(uuid), public.os_orders_install_trigger(), public.os_install_do(uuid, text, jsonb, text),
  public.os_order_warranty(uuid), public.os_customer_view(uuid), public.os_install_job_view(uuid),
  public.os_link_find(text), public.os_link_view(text), public.os_link_act(text, text, jsonb),
  public.os_link_file_begin(text, text, text, text, bigint, uuid), public.os_link_file_done(text, uuid),
  public.os_link_invoice(text, uuid), public.os_install_sweep()
from public, anon, authenticated;
grant execute on function
  public.os_link_view(text), public.os_link_act(text, text, jsonb), public.os_link_file_begin(text, text, text, text, bigint, uuid),
  public.os_link_file_done(text, uuid), public.os_link_invoice(text, uuid), public.os_install_sweep()
to service_role;

revoke all on function
  public.os_install_planner(), public.os_install_member(uuid), public.os_warranty_months(text, uuid, uuid, text, text),
  public.os_install_team_save(uuid, jsonb), public.os_install_site_check(uuid, boolean, text),
  public.os_install_plan(uuid, uuid, date, text, text), public.os_install_told(uuid), public.os_install_cancel(uuid, text),
  public.os_install_act(uuid, text, jsonb), public.os_customer_report_handle(uuid, text), public.os_link_create(text, uuid)
from public, anon;
grant execute on function
  public.os_install_planner(), public.os_install_member(uuid), public.os_warranty_months(text, uuid, uuid, text, text),
  public.os_install_team_save(uuid, jsonb), public.os_install_site_check(uuid, boolean, text),
  public.os_install_plan(uuid, uuid, date, text, text), public.os_install_told(uuid), public.os_install_cancel(uuid, text),
  public.os_install_act(uuid, text, jsonb), public.os_customer_report_handle(uuid, text), public.os_link_create(text, uuid)
to authenticated;

revoke all on public.install_team_list, public.installation_list, public.customer_report_list, public.customer_link_list,
  public.warranty_rule_list, public.care_guide_list from public, anon;
grant select on public.install_team_list, public.installation_list, public.customer_report_list, public.customer_link_list,
  public.warranty_rule_list, public.care_guide_list to authenticated;

-- Orders that are already ready and need installation get their job now.
do $$
begin
  perform public.os_install_ensure(o.id) from public.orders o
  where o.installation_needed is true and o.status in ('ready', 'dispatched', 'delivered')
    and not exists (select 1 from public.installations i where i.order_id = o.id and i.status <> 'cancelled');
end;
$$;

-- People who can be put on an installation team (for the team editor).
create or replace view public.install_people_list as
select p.id, p.full_name, rt.name as role_name, rt.code as role_code
from public.profiles p
join public.user_access ua on ua.user_id = p.id and ua.is_active
join public.role_templates rt on rt.id = ua.role_template_id
where public.os_install_planner() and lower(coalesce(p.status, 'active')) = 'active'
  and (rt.code in ('installer', 'install_lead', 'helper_loader', 'logistics_manager')
       or coalesce(public.os_has_permission('installation', 'view', p.id), false));
revoke all on public.install_people_list from public, anon;
grant select on public.install_people_list to authenticated;
