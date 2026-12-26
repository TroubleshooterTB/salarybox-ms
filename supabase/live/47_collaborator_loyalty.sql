-- Step 47: architect and designer loyalty, reward points and projects followed from the start. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270210100000') then raise exception 'Step already run: 20270210100000_collaborator_loyalty.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Architect and designer loyalty, and their projects followed from the start (GM, 26 Dec 2026).
--
-- Architects, interior designers, PMCs and builders bring most of the regular business. This adds:
--  1. Tiers: Silver, Gold, Platinum by the business they brought in the last 12 months (orders before GST). The
--     salesperson who owns them is told when they move up. Every tier and its perks are settings.
--  2. Reward points: earned when an order they brought is fully paid (points per ₹1 lakh, a setting), redeemed for
--     rewards from a list the GM keeps. A redemption is asked for by sales and approved by the GM or MD.
--  3. A yearly statement for each collaborator (orders, business, points, projects) to print or share.
--  4. Projects followed from the start: each site gets a stage (design, civil work, finishing, furnishing, handed
--     over), the furniture budget expected, when furnishing starts and the next follow-up. When furnishing is near
--     and no enquiry exists yet, the owner is told, so we quote before the furniture is bought elsewhere.
-- Collaborators never see costs. Additive. No SalaryBox table is touched.

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings
insert into public.os_settings (key, value, description) values
  ('loyalty.tiers', '[{"code": "platinum", "name": "Platinum", "min": 5000000, "perks": "First slot for costing and design, invite to launches, yearly gift"},
                      {"code": "gold", "name": "Gold", "min": 2500000, "perks": "Priority costing, showroom presentations for their clients"},
                      {"code": "silver", "name": "Silver", "min": 1000000, "perks": "Quarterly catch-up with the Sales Head"}]',
   'Collaborator tiers by business brought in the last 12 months (₹, before GST), highest first'),
  ('loyalty.points_per_lakh', '10', 'Reward points per ₹1 lakh of business (before GST), earned when the order is fully paid'),
  ('loyalty.rewards', '[{"name": "Dinner voucher for two", "points": 50}, {"name": "Premium gift hamper", "points": 100},
                        {"name": "Minimal Stroke accent chair", "points": 300}, {"name": "Weekend stay for two", "points": 600}]',
   'Rewards a collaborator can choose (name and points); the GM keeps this list'),
  ('loyalty.start_date', '"2026-04-01"', 'Orders from this date earn reward points'),
  ('loyalty.furnish_alert_days', '60', 'Tell the owner this many days before a project''s furnishing starts, if there is no enquiry yet')
on conflict (key) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('sales.loyalty_redeem', 'sales.leads', 'Reward to approve', 'A collaborator''s reward is waiting for approval', false, 96),
  ('sales.loyalty_tier', 'sales.leads', 'Collaborator moved up a tier', 'A collaborator you own reached a higher tier', false, 97),
  ('sales.project_furnishing', 'sales.leads', 'Project close to furnishing', 'A collaborator''s project starts furnishing soon and has no enquiry yet', false, 98)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values ('sales.loyalty_redeem', 'role', 'gm', '{in_app,push}'), ('sales.loyalty_tier', 'owner', null, '{in_app,push}'),
             ('sales.project_furnishing', 'owner', null, '{in_app,push}')) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Columns and tables
alter table public.contacts add column if not exists loyalty_tier text;
alter table public.contacts add column if not exists loyalty_tier_since date;

alter table public.client_projects add column if not exists site_stage text;
alter table public.client_projects add column if not exists expected_value numeric(14,2);
alter table public.client_projects add column if not exists furnish_from date;
alter table public.client_projects add column if not exists next_follow_on date;
alter table public.client_projects add column if not exists furnish_alerted_at timestamptz;
do $c$ begin
  alter table public.client_projects add constraint client_projects_site_stage_check
    check (site_stage is null or site_stage in ('design', 'civil', 'finishing', 'furnishing', 'handed_over', 'lost'));
exception when duplicate_object then null; end $c$;

create table if not exists public.loyalty_points (
  id uuid primary key default gen_random_uuid(),
  contact_id uuid not null references public.contacts(id) on delete cascade,
  kind text not null check (kind in ('earn', 'redeem', 'adjust')),
  points int not null,
  order_id uuid references public.orders(id) on delete set null,
  reward text,
  status text not null default 'done' check (status in ('done', 'requested', 'declined')),
  note text,
  created_by uuid references public.profiles(id) on delete set null,
  decided_by uuid references public.profiles(id) on delete set null,
  decided_at timestamptz,
  created_at timestamptz not null default now()
);
create unique index if not exists loyalty_points_earn_once on public.loyalty_points (order_id) where kind = 'earn';
create index if not exists loyalty_points_contact on public.loyalty_points (contact_id, created_at desc);
alter table public.loyalty_points enable row level security;
revoke all on public.loyalty_points from anon, authenticated;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Business, tier and points
create or replace function public.os_order_net(o public.orders)
returns numeric language sql immutable as $$
  select coalesce(o.amount_untaxed, round(o.amount_total / 1.18, 2), 0);
$$;

create or replace function public.os_collab_business(p_contact uuid, p_from date, p_to date)
returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum(public.os_order_net(o)), 0) from public.orders o
  where o.collaborator_id = p_contact and o.status <> 'cancelled' and o.order_date between p_from and p_to
    and (auth.uid() is null or public.os_sales_staff());
$$;

create or replace function public.os_loyalty_tier_for(p_value numeric)
returns jsonb language sql stable security definer set search_path = public as $$
  select t from jsonb_array_elements(coalesce((select value from public.os_settings where key = 'loyalty.tiers'), '[]')) t
  where p_value >= (t->>'min')::numeric order by (t->>'min')::numeric desc limit 1;
$$;

create or replace function public.os_loyalty_balance(p_contact uuid)
returns table (balance int, held int) language sql stable security definer set search_path = public as $$
  select coalesce(sum(points) filter (where status = 'done'), 0)::int,
         coalesce(-sum(points) filter (where status = 'requested'), 0)::int
  from public.loyalty_points where contact_id = p_contact and (auth.uid() is null or public.os_sales_staff());
$$;

-- Everything the collaborator page shows about loyalty
create or replace function public.os_collab_loyalty(p_contact uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare c public.contacts; v12 numeric; vfy numeric; t jsonb; nx jsonb; b record; v_fy date;
begin
  if not public.os_sales_staff() then raise exception 'Only the sales team sees this' using errcode = '42501'; end if;
  select * into c from public.contacts where id = p_contact;
  if c.id is null then raise exception 'Collaborator not found'; end if;
  v_fy := make_date(extract(year from public.os_today() - interval '3 months')::int, 4, 1);
  v12 := public.os_collab_business(p_contact, (public.os_today() - interval '12 months')::date, public.os_today());
  vfy := public.os_collab_business(p_contact, v_fy, public.os_today());
  t := public.os_loyalty_tier_for(v12);
  select x into nx from jsonb_array_elements(coalesce((select value from public.os_settings where key = 'loyalty.tiers'), '[]')) x
  where (x->>'min')::numeric > v12 order by (x->>'min')::numeric limit 1;
  select * into b from public.os_loyalty_balance(p_contact);
  return jsonb_build_object('business_12m', v12, 'business_fy', vfy, 'fy_from', v_fy, 'tier', t, 'next_tier', nx,
    'to_next', case when nx is not null then (nx->>'min')::numeric - v12 end, 'tier_since', c.loyalty_tier_since,
    'points', b.balance, 'held', b.held, 'points_per_lakh', public.os_setting_num('loyalty.points_per_lakh', 10),
    'rewards', coalesce((select value from public.os_settings where key = 'loyalty.rewards'), '[]'),
    'tiers', coalesce((select value from public.os_settings where key = 'loyalty.tiers'), '[]'),
    'can_decide', public.os_is_top_exec(),
    'history', coalesce((select jsonb_agg(jsonb_build_object('id', lp.id, 'kind', lp.kind, 'points', lp.points, 'status', lp.status,
        'reward', lp.reward, 'note', lp.note, 'order_number', o.number, 'created_at', lp.created_at, 'by_name', pb.full_name,
        'decided_by_name', pd.full_name) order by lp.created_at desc)
      from public.loyalty_points lp left join public.orders o on o.id = lp.order_id
      left join public.profiles pb on pb.id = lp.created_by left join public.profiles pd on pd.id = lp.decided_by
      where lp.contact_id = p_contact), '[]'));
end;
$$;

-- Tier and points for the collaborator list
create or replace view public.collaborator_loyalty_list as
select c.id, x.business_12m, t->>'code' as tier_code, t->>'name' as tier_name, b.balance as points
from public.contacts c
cross join lateral (select public.os_collab_business(c.id, (public.os_today() - interval '12 months')::date, public.os_today()) as business_12m) x
cross join lateral (select public.os_loyalty_tier_for(x.business_12m) as t) tt
cross join lateral public.os_loyalty_balance(c.id) b
where public.os_is_collaborator_kind(c.kind) and c.scope = 'main' and not c.archived and public.os_sales_staff();

create or replace function public.os_loyalty_redeem_request(p_contact uuid, p_reward text, p_note text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare r jsonb; v_pts int; b record; v_id uuid; c public.contacts;
begin
  if not public.os_sales_staff() then raise exception 'Only the sales team asks for rewards' using errcode = '42501'; end if;
  select * into c from public.contacts where id = p_contact;
  if c.id is null or not public.os_is_collaborator_kind(c.kind) then raise exception 'Collaborator not found'; end if;
  select x into r from jsonb_array_elements(coalesce((select value from public.os_settings where key = 'loyalty.rewards'), '[]')) x
  where x->>'name' = p_reward limit 1;
  if r is null then raise exception 'Pick a reward from the list'; end if;
  v_pts := (r->>'points')::int;
  select * into b from public.os_loyalty_balance(p_contact);
  if b.balance - b.held < v_pts then raise exception 'Not enough points: % available, this reward needs %', b.balance - b.held, v_pts; end if;
  insert into public.loyalty_points (contact_id, kind, points, reward, status, note, created_by)
  values (p_contact, 'redeem', -v_pts, p_reward, 'requested', nullif(btrim(p_note), ''), auth.uid()) returning id into v_id;
  perform public.os_notify('sales.loyalty_redeem', 'Reward for ' || c.name || ': ' || p_reward,
    v_pts || ' points. Approve or decline on the collaborator page.', '/sales/collaborators/' || p_contact, null, 'contact', p_contact);
  return v_id;
end;
$$;

create or replace function public.os_loyalty_redeem_decide(p_id uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare lp public.loyalty_points;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD approve rewards' using errcode = '42501'; end if;
  select * into lp from public.loyalty_points where id = p_id for update;
  if lp.id is null or lp.kind <> 'redeem' or lp.status <> 'requested' then raise exception 'This reward is not waiting for a decision'; end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Say why it is declined'; end if;
  update public.loyalty_points set status = case when p_approve then 'done' else 'declined' end,
    note = coalesce(nullif(btrim(p_note), ''), note), decided_by = auth.uid(), decided_at = now() where id = p_id;
end;
$$;

create or replace function public.os_loyalty_adjust(p_contact uuid, p_points int, p_note text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD adjust points' using errcode = '42501'; end if;
  if coalesce(p_points, 0) = 0 then raise exception 'Enter the points to add or take away'; end if;
  if nullif(btrim(p_note), '') is null then raise exception 'Say why'; end if;
  insert into public.loyalty_points (contact_id, kind, points, note, created_by, decided_by, decided_at)
  values (p_contact, 'adjust', p_points, btrim(p_note), auth.uid(), auth.uid(), now());
end;
$$;

create or replace function public.os_loyalty_settings_save(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare x jsonb;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD change loyalty settings' using errcode = '42501'; end if;
  if p ? 'tiers' then
    if jsonb_typeof(p->'tiers') <> 'array' then raise exception 'Tiers need a list'; end if;
    for x in select * from jsonb_array_elements(p->'tiers') loop
      if nullif(btrim(x->>'name'), '') is null or coalesce(nullif(x->>'min', '')::numeric, -1) < 0 then raise exception 'Each tier needs a name and a minimum'; end if;
    end loop;
    update public.os_settings set value = (select jsonb_agg(jsonb_build_object('code', coalesce(nullif(t->>'code', ''), lower(regexp_replace(t->>'name', '\W+', '_', 'g'))),
        'name', btrim(t->>'name'), 'min', (t->>'min')::numeric, 'perks', nullif(btrim(t->>'perks'), '')) order by (t->>'min')::numeric desc)
      from jsonb_array_elements(p->'tiers') t), updated_at = now(), updated_by = auth.uid() where key = 'loyalty.tiers';
  end if;
  if p ? 'rewards' then
    if jsonb_typeof(p->'rewards') <> 'array' then raise exception 'Rewards need a list'; end if;
    for x in select * from jsonb_array_elements(p->'rewards') loop
      if nullif(btrim(x->>'name'), '') is null or coalesce(nullif(x->>'points', '')::int, 0) <= 0 then raise exception 'Each reward needs a name and points'; end if;
    end loop;
    update public.os_settings set value = (select jsonb_agg(jsonb_build_object('name', btrim(r->>'name'), 'points', (r->>'points')::int) order by (r->>'points')::int)
      from jsonb_array_elements(p->'rewards') r), updated_at = now(), updated_by = auth.uid() where key = 'loyalty.rewards';
  end if;
  if p ? 'points_per_lakh' then
    if coalesce(nullif(p->>'points_per_lakh', '')::numeric, -1) < 0 then raise exception 'Enter the points per lakh'; end if;
    update public.os_settings set value = to_jsonb((p->>'points_per_lakh')::numeric), updated_at = now(), updated_by = auth.uid() where key = 'loyalty.points_per_lakh';
  end if;
  if p ? 'furnish_alert_days' then
    update public.os_settings set value = to_jsonb(greatest(coalesce(nullif(p->>'furnish_alert_days', '')::int, 60), 7)), updated_at = now(), updated_by = auth.uid()
    where key = 'loyalty.furnish_alert_days';
  end if;
end;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Projects followed from the start
create or replace function public.os_project_follow_save(p_id uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare pr public.client_projects;
begin
  if not public.os_sales_staff() then raise exception 'Only the sales team keeps projects' using errcode = '42501'; end if;
  select * into pr from public.client_projects where id = p_id for update;
  if pr.id is null then raise exception 'Project not found'; end if;
  if pr.owner_id is distinct from auth.uid() and not public.os_is_top_exec() and public.os_my_role_code() <> 'sales_head'
     and not (pr.owner_id is not null and public.os_is_manager_of(auth.uid(), pr.owner_id)) and not public.os_contact_can_edit(pr.contact_id) then
    raise exception 'Only the project''s owner or their manager can change it' using errcode = '42501';
  end if;
  if p ? 'site_stage' and nullif(p->>'site_stage', '') is not null
     and p->>'site_stage' not in ('design', 'civil', 'finishing', 'furnishing', 'handed_over', 'lost') then raise exception 'Unknown stage'; end if;
  if nullif(p->>'next_follow_on', '')::date < public.os_today() then raise exception 'The next follow-up must be today or later'; end if;
  update public.client_projects set
    site_stage = case when p ? 'site_stage' then nullif(p->>'site_stage', '') else site_stage end,
    expected_value = case when p ? 'expected_value' then nullif(p->>'expected_value', '')::numeric else expected_value end,
    furnish_from = case when p ? 'furnish_from' then nullif(p->>'furnish_from', '')::date else furnish_from end,
    next_follow_on = case when p ? 'next_follow_on' then nullif(p->>'next_follow_on', '')::date else next_follow_on end,
    furnish_alerted_at = case when p ? 'furnish_from' and nullif(p->>'furnish_from', '')::date is distinct from furnish_from then null else furnish_alerted_at end,
    status = case when p->>'site_stage' in ('handed_over', 'lost') then 'done' when p->>'site_stage' is not null and status = 'done' then 'active' else status end,
    updated_at = now()
  where id = p_id;
end;
$$;

create or replace view public.project_pipeline_list as
select pl.*, cp.site_stage, cp.expected_value, cp.furnish_from, cp.next_follow_on,
       (cp.next_follow_on is not null and cp.next_follow_on <= public.os_today()) as follow_due,
       (cp.furnish_from is not null and cp.furnish_from <= public.os_today() + public.os_setting_num('loyalty.furnish_alert_days', 60)::int
        and pl.open_enquiries = 0 and pl.orders = 0 and coalesce(cp.site_stage, '') not in ('handed_over', 'lost')) as furnishing_soon
from public.client_project_list pl join public.client_projects cp on cp.id = pl.id;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Yearly statement (financial year April–March) for one collaborator
create or replace function public.os_collab_statement(p_contact uuid, p_fy_start date default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare c public.contacts; v_from date; v_to date; v_bus numeric;
begin
  if not public.os_sales_staff() then raise exception 'Only the sales team sees this' using errcode = '42501'; end if;
  select * into c from public.contacts where id = p_contact;
  if c.id is null then raise exception 'Collaborator not found'; end if;
  v_from := coalesce(p_fy_start, make_date(extract(year from public.os_today() - interval '3 months')::int, 4, 1));
  v_to := (v_from + interval '1 year' - interval '1 day')::date;
  v_bus := public.os_collab_business(p_contact, v_from, v_to);
  return jsonb_build_object('contact', jsonb_build_object('id', c.id, 'name', c.name, 'salutation', c.salutation, 'kind', c.kind, 'city', c.city),
    'from', v_from, 'to', v_to, 'business', v_bus, 'tier', public.os_loyalty_tier_for(public.os_collab_business(p_contact, (v_to - interval '12 months')::date, v_to)),
    'orders', coalesce((select jsonb_agg(jsonb_build_object('number', o.number, 'date', o.order_date, 'client', ct.name,
        'value', public.os_order_net(o), 'paid', o.paid_verified >= o.amount_total, 'project', pr.name) order by o.order_date)
      from public.orders o left join public.contacts ct on ct.id = o.contact_id left join public.client_projects pr on pr.id = o.project_id
      where o.collaborator_id = p_contact and o.status <> 'cancelled' and o.order_date between v_from and v_to), '[]'),
    'enquiries', (select count(*) from public.leads l where l.architect_contact_id = p_contact and l.deleted_at is null and l.created_at::date between v_from and v_to),
    'projects', coalesce((select jsonb_agg(jsonb_build_object('name', pr.name, 'city', pr.city, 'stage', pr.site_stage, 'status', pr.status) order by pr.created_at)
      from public.client_projects pr where pr.contact_id = p_contact and (pr.status <> 'done' or pr.updated_at::date >= v_from)), '[]'),
    'points_earned', (select coalesce(sum(points), 0) from public.loyalty_points where contact_id = p_contact and kind = 'earn' and created_at::date between v_from and v_to),
    'points_used', (select coalesce(-sum(points), 0) from public.loyalty_points where contact_id = p_contact and kind = 'redeem' and status = 'done' and created_at::date between v_from and v_to),
    'rewards', coalesce((select jsonb_agg(jsonb_build_object('reward', reward, 'points', -points, 'date', created_at::date) order by created_at)
      from public.loyalty_points where contact_id = p_contact and kind = 'redeem' and status = 'done' and created_at::date between v_from and v_to), '[]'),
    'points_balance', (select balance from public.os_loyalty_balance(p_contact)));
end;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Daily: points for fully paid orders, tier changes, projects close to furnishing
create or replace function public.os_loyalty_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; n_pts int := 0; n_tier int := 0; n_proj int := 0; t jsonb; v_old numeric; v_new numeric;
  v_per numeric := public.os_setting_num('loyalty.points_per_lakh', 10); v_start date;
  v_days int := public.os_setting_num('loyalty.furnish_alert_days', 60)::int;
begin
  if auth.uid() is not null and not public.os_is_top_exec() then raise exception 'Not allowed' using errcode = '42501'; end if;
  v_start := coalesce((select (value #>> '{}')::date from public.os_settings where key = 'loyalty.start_date'), date '2026-04-01');
  -- points
  for r in select o.id, o.collaborator_id, o.number, public.os_order_net(o) as net from public.orders o
           join public.contacts c on c.id = o.collaborator_id and public.os_is_collaborator_kind(c.kind)
           where o.status <> 'cancelled' and o.order_date >= v_start and o.amount_total > 0 and o.paid_verified >= o.amount_total
             and not exists (select 1 from public.loyalty_points lp where lp.order_id = o.id and lp.kind = 'earn') loop
    if floor(r.net / 100000 * v_per) > 0 then
      insert into public.loyalty_points (contact_id, kind, points, order_id, note)
      values (r.collaborator_id, 'earn', floor(r.net / 100000 * v_per)::int, r.id, 'Order ' || r.number || ' fully paid')
      on conflict do nothing;
      n_pts := n_pts + 1;
    end if;
  end loop;
  -- tiers
  for r in select c.id, c.name, c.owner_id, c.loyalty_tier from public.contacts c
           where public.os_is_collaborator_kind(c.kind) and c.scope = 'main' and not c.archived loop
    t := public.os_loyalty_tier_for(public.os_collab_business(r.id, (public.os_today() - interval '12 months')::date, public.os_today()));
    if (t->>'code') is distinct from r.loyalty_tier then
      v_old := coalesce((select (x->>'min')::numeric from jsonb_array_elements((select value from public.os_settings where key = 'loyalty.tiers')) x
                         where x->>'code' = r.loyalty_tier), 0);
      v_new := coalesce((t->>'min')::numeric, 0);
      update public.contacts set loyalty_tier = t->>'code', loyalty_tier_since = public.os_today() where id = r.id;
      if v_new > v_old and r.owner_id is not null then
        perform public.os_notify('sales.loyalty_tier', r.name || ' is now ' || (t->>'name'),
          'Business in the last 12 months crossed the ' || (t->>'name') || ' level. Perks: ' || coalesce(t->>'perks', '—') || '.',
          '/sales/collaborators/' || r.id, r.owner_id, 'contact', r.id);
        n_tier := n_tier + 1;
      end if;
    end if;
  end loop;
  -- projects close to furnishing with no enquiry
  for r in select cp.id, cp.name, cp.owner_id, cp.contact_id, cp.furnish_from, c.name as collab from public.client_projects cp
           join public.contacts c on c.id = cp.contact_id
           where cp.furnish_from is not null and cp.furnish_from <= public.os_today() + v_days and cp.furnish_alerted_at is null
             and cp.status <> 'done' and coalesce(cp.site_stage, '') not in ('handed_over', 'lost')
             and not exists (select 1 from public.leads l where l.project_id = cp.id and l.deleted_at is null)
             and not exists (select 1 from public.orders o where o.project_id = cp.id and o.status <> 'cancelled') loop
    perform public.os_notify('sales.project_furnishing', r.name || ' starts furnishing ' || to_char(r.furnish_from, 'DD Mon'),
      r.collab || '''s project has no enquiry yet. Call them and open one so we quote first.',
      '/sales/collaborators/' || r.contact_id, coalesce(r.owner_id, (select owner_id from public.contacts where id = r.contact_id)), 'project', r.id);
    update public.client_projects set furnish_alerted_at = now() where id = r.id;
    n_proj := n_proj + 1;
  end loop;
  return jsonb_build_object('points', n_pts, 'tier_up', n_tier, 'projects', n_proj);
end;
$$;

revoke all on function public.os_collab_business(uuid, date, date), public.os_loyalty_balance(uuid) from public, anon;
grant execute on function public.os_collab_business(uuid, date, date), public.os_loyalty_balance(uuid) to authenticated;
revoke all on function public.os_collab_loyalty(uuid), public.os_loyalty_redeem_request(uuid, text, text), public.os_loyalty_redeem_decide(uuid, boolean, text),
  public.os_loyalty_adjust(uuid, int, text), public.os_loyalty_settings_save(jsonb), public.os_project_follow_save(uuid, jsonb),
  public.os_collab_statement(uuid, date), public.os_loyalty_sweep(), public.os_loyalty_tier_for(numeric) from public, anon;
grant execute on function public.os_collab_loyalty(uuid), public.os_loyalty_redeem_request(uuid, text, text), public.os_loyalty_redeem_decide(uuid, boolean, text),
  public.os_loyalty_adjust(uuid, int, text), public.os_loyalty_settings_save(jsonb), public.os_project_follow_save(uuid, jsonb),
  public.os_collab_statement(uuid, date), public.os_loyalty_sweep(), public.os_loyalty_tier_for(numeric) to authenticated;
grant select on public.collaborator_loyalty_list, public.project_pipeline_list to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270210100000', 'collaborator_loyalty');
commit;
-- Points for fully paid orders and tiers, worked out once now
select public.os_loyalty_sweep() as first_run;
select coalesce(loyalty_tier, 'no tier') as tier, count(*) as collaborators from public.contacts where public.os_is_collaborator_kind(kind) and scope = 'main' and not archived group by 1 order by 2 desc;
