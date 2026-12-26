-- Step 51: OS usage view and training library. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270214100000') then raise exception 'Step already run: 20270214100000_usage_training.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Usage view and training library (GM, Phase 4, 26 Dec 2026).
--
-- Usage: every OS screen a person opens is counted once per screen per day (no clicks or typing are recorded). The GM,
-- MD and HR see everyone; a manager sees the people who report to them. It shows who uses the OS, how often, which
-- areas, and who has access but has not opened it. A Monday note goes to the GM, MD and HR.
-- Training: short videos, written how-tos and links, each for some roles (or everyone), some marked "must watch".
-- Each person sees the ones for their role on My training and ticks them done; the usage view shows who has finished.
-- The help videos already set per screen are copied in as the first items. Additive; SalaryBox untouched.

create table if not exists public.os_usage (
  user_id uuid not null references public.profiles(id) on delete cascade,
  day date not null,
  screen text not null,
  area text not null,
  views int not null default 1,
  first_at timestamptz not null default now(),
  last_at timestamptz not null default now(),
  primary key (user_id, day, screen)
);
create index if not exists os_usage_day on public.os_usage (day);
alter table public.os_usage enable row level security;
revoke all on public.os_usage from anon, authenticated;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('os.usage_weekly', 'hr.self', 'OS use this week', 'Monday note: how many people used the OS last week and who has not opened it', false, 90),
  ('training.pending', 'hr.self', 'Training to finish', 'Monday reminder to a person with must-watch training not done yet', false, 91)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values ('os.usage_weekly', 'role', 'gm', '{in_app}'), ('os.usage_weekly', 'role', 'md', '{in_app}'),
             ('os.usage_weekly', 'role', 'hr_manager', '{in_app}'), ('training.pending', 'owner', null, '{in_app,push}'))
  as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

-- Record one screen visit. The screen is the path with record ids replaced, so /sales/leads/<id> counts as one screen.
create or replace function public.os_usage_ping(p_path text)
returns void language plpgsql security definer set search_path = public as $$
declare v_screen text; v_area text;
begin
  if auth.uid() is null or p_path is null then return; end if;
  v_screen := left(regexp_replace(regexp_replace(split_part(p_path, '?', 1),
    '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}', '/:id', 'gi'), '/[0-9]+(?=/|$)', '/:n', 'g'), 120);
  if v_screen !~ '^/' then return; end if;
  -- public customer/vendor/partner links are not staff use
  if v_screen ~ '^/(c|d|j|k|o|p|s|u|v)(/|$)' then return; end if;
  v_area := coalesce(nullif(split_part(v_screen, '/', 2), ''), 'home');
  insert into public.os_usage (user_id, day, screen, area) values (auth.uid(), public.os_today(), v_screen, v_area)
  on conflict (user_id, day, screen) do update set views = os_usage.views + 1, last_at = now();
end;
$$;

-- ── Training library ───────────────────────────────────────────────────────────────────────────────────
create table if not exists public.training_items (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  kind text not null default 'video' check (kind in ('video', 'guide', 'link')),
  url text,
  body text,
  area text,
  roles text[] not null default '{}',
  must boolean not null default false,
  minutes int,
  sort int not null default 100,
  active boolean not null default true,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.training_done (
  item_id uuid not null references public.training_items(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  done_at timestamptz not null default now(),
  primary key (item_id, user_id)
);
alter table public.training_items enable row level security;
alter table public.training_done enable row level security;
revoke all on public.training_items, public.training_done from anon, authenticated;

create or replace function public.os_training_editor()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or coalesce(public.os_hr_staff(), false));
$$;

-- People with an active staff OS login: the audience for usage and training
create or replace function public.os_usage_people()
returns table (user_id uuid, full_name text, role_code text, role_name text, department text, reports_to uuid)
language sql stable security definer set search_path = public as $$
  select ua.user_id, p.full_name, rt.code, rt.name, coalesce(p.department, ua.department_code), ua.reports_to
  from public.user_access ua
  join public.profiles p on p.id = ua.user_id
  left join public.role_templates rt on rt.id = ua.role_template_id
  where ua.is_active and coalesce(ua.user_type, 'staff') = 'staff' and p.date_of_leaving is null
    and coalesce(lower(p.status), 'active') = 'active';
$$;
revoke all on function public.os_usage_people() from public, anon, authenticated;

create or replace function public.os_training_for(p_role text)
returns setof public.training_items language sql stable security definer set search_path = public as $$
  select * from public.training_items where active and (roles = '{}' or p_role = any (roles));
$$;
revoke all on function public.os_training_for(text) from public, anon, authenticated;

create or replace function public.os_training_mine()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_role text := public.os_my_role_code();
begin
  if auth.uid() is null then raise exception 'Sign in first' using errcode = '42501'; end if;
  return jsonb_build_object('role', v_role,
    'role_name', (select name from public.role_templates where code = v_role),
    'has_role_guide', exists (select 1 from public.role_guides where role_code = v_role),
    'can_edit', public.os_training_editor(),
    'items', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'title', t.title, 'kind', t.kind, 'url', t.url, 'body', t.body,
        'area', t.area, 'must', t.must, 'minutes', t.minutes, 'done_at', d.done_at) order by t.must desc, t.sort, t.title)
      from public.os_training_for(v_role) t left join public.training_done d on d.item_id = t.id and d.user_id = auth.uid()), '[]'));
end;
$$;

create or replace function public.os_training_done_set(p_item uuid, p_done boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Sign in first' using errcode = '42501'; end if;
  if not exists (select 1 from public.os_training_for(public.os_my_role_code()) where id = p_item) then raise exception 'This training is not for your role'; end if;
  if p_done then
    insert into public.training_done (item_id, user_id) values (p_item, auth.uid()) on conflict do nothing;
  else
    delete from public.training_done where item_id = p_item and user_id = auth.uid();
  end if;
end;
$$;

create or replace function public.os_training_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_roles text[];
begin
  if not public.os_training_editor() then raise exception 'Only HR, the GM or MD edit the training library' using errcode = '42501'; end if;
  if v_id is not null and coalesce(p->>'remove', '') = 'true' then
    update public.training_items set active = false, updated_at = now() where id = v_id; return v_id;
  end if;
  if coalesce(btrim(p->>'title'), '') = '' then raise exception 'Give it a title'; end if;
  if coalesce(p->>'kind', 'video') in ('video', 'link') and coalesce(p->>'url', '') !~ '^https?://' then raise exception 'Paste the full link, starting with https://'; end if;
  if coalesce(p->>'kind', '') = 'guide' and coalesce(btrim(p->>'body'), '') = '' and coalesce(p->>'url', '') = '' then raise exception 'Write the steps or paste a link'; end if;
  v_roles := coalesce((select array_agg(x) from jsonb_array_elements_text(coalesce(p->'roles', '[]')) x where x <> ''), '{}');
  if exists (select 1 from unnest(v_roles) r where not exists (select 1 from public.role_templates where code = r)) then raise exception 'Unknown role'; end if;
  if v_id is null then
    insert into public.training_items (title, kind, url, body, area, roles, must, minutes, sort)
    values (btrim(p->>'title'), coalesce(p->>'kind', 'video'), nullif(btrim(p->>'url'), ''), nullif(btrim(p->>'body'), ''), nullif(btrim(p->>'area'), ''),
            v_roles, coalesce((p->>'must')::boolean, false), nullif(p->>'minutes', '')::int, coalesce(nullif(p->>'sort', '')::int, 100))
    returning id into v_id;
  else
    update public.training_items set title = btrim(p->>'title'), kind = coalesce(p->>'kind', kind), url = nullif(btrim(p->>'url'), ''),
      body = nullif(btrim(p->>'body'), ''), area = nullif(btrim(p->>'area'), ''), roles = v_roles, must = coalesce((p->>'must')::boolean, must),
      minutes = nullif(p->>'minutes', '')::int, sort = coalesce(nullif(p->>'sort', '')::int, sort), active = true, updated_at = now()
    where id = v_id;
    if not found then raise exception 'Training item not found'; end if;
  end if;
  return v_id;
end;
$$;

create or replace function public.os_training_library()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.os_training_editor() then raise exception 'Only HR, the GM or MD edit the training library' using errcode = '42501'; end if;
  return jsonb_build_object(
    'roles', (select jsonb_agg(jsonb_build_object('code', code, 'name', name) order by name) from public.role_templates where code not in ('partner_owner', 'partner_staff', 'architect')),
    'items', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'title', t.title, 'kind', t.kind, 'url', t.url, 'body', t.body, 'area', t.area,
        'roles', t.roles, 'must', t.must, 'minutes', t.minutes, 'sort', t.sort,
        'audience', (select count(*) from public.os_usage_people() u where t.roles = '{}' or u.role_code = any (t.roles)),
        'done', (select count(*) from public.training_done d join public.os_usage_people() u on u.user_id = d.user_id
                 where d.item_id = t.id and (t.roles = '{}' or u.role_code = any (t.roles))))
      order by t.sort, t.title) from public.training_items t where t.active), '[]'));
end;
$$;

-- ── Usage report ───────────────────────────────────────────────────────────────────────────────────────
create or replace function public.os_usage_report(p_days int default 30)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_all boolean := public.os_is_top_exec() or coalesce(public.os_hr_staff(), false);
        v_from date := public.os_today() - greatest(1, least(coalesce(p_days, 30), 180)) + 1;
begin
  if auth.uid() is null then raise exception 'Sign in first' using errcode = '42501'; end if;
  if not v_all and not exists (select 1 from public.os_usage_people() u where public.os_is_manager_of(auth.uid(), u.user_id) and u.user_id <> auth.uid()) then
    raise exception 'Only the GM, MD, HR or a team leader see OS use' using errcode = '42501';
  end if;
  return (
    with ppl as (
      select u.* from public.os_usage_people() u
      where v_all or (u.user_id <> auth.uid() and public.os_is_manager_of(auth.uid(), u.user_id))
    ), use as (
      select x.* from public.os_usage x join ppl on ppl.user_id = x.user_id where x.day >= v_from
    ), lastseen as (
      select x.user_id, max(x.last_at) as last_at from public.os_usage x join ppl on ppl.user_id = x.user_id group by x.user_id
    ), must as (
      select ppl.user_id, count(t.id) as total, count(d.item_id) as done
      from ppl left join public.training_items t on t.active and t.must and (t.roles = '{}' or ppl.role_code = any (t.roles))
      left join public.training_done d on d.item_id = t.id and d.user_id = ppl.user_id
      group by ppl.user_id
    )
    select jsonb_build_object(
      'from', v_from, 'to', public.os_today(), 'days', public.os_today() - v_from + 1, 'all', v_all,
      'summary', jsonb_build_object(
        'people', (select count(*) from ppl),
        'active_7', (select count(distinct user_id) from public.os_usage x where x.user_id in (select user_id from ppl) and x.day > public.os_today() - 7),
        'active_period', (select count(distinct user_id) from use),
        'never', (select count(*) from ppl where not exists (select 1 from lastseen l where l.user_id = ppl.user_id)),
        'views', (select coalesce(sum(views), 0) from use)),
      'people', coalesce((select jsonb_agg(jsonb_build_object('user_id', ppl.user_id, 'name', ppl.full_name, 'role', ppl.role_name, 'department', ppl.department,
          'last_at', l.last_at,
          'active_days', (select count(distinct day) from use where use.user_id = ppl.user_id),
          'views', (select coalesce(sum(views), 0) from use where use.user_id = ppl.user_id),
          'areas', (select jsonb_agg(a.area order by a.v desc) from (select area, sum(views) v from use where use.user_id = ppl.user_id group by area order by 2 desc limit 3) a),
          'must_total', m.total, 'must_done', m.done)
        order by l.last_at desc nulls last, ppl.full_name) from ppl left join lastseen l on l.user_id = ppl.user_id left join must m on m.user_id = ppl.user_id), '[]'),
      'areas', coalesce((select jsonb_agg(jsonb_build_object('area', area, 'people', n, 'views', v) order by v desc)
        from (select area, count(distinct user_id) n, sum(views) v from use group by area) a), '[]'),
      'screens', coalesce((select jsonb_agg(jsonb_build_object('screen', screen, 'people', n, 'views', v) order by v desc)
        from (select screen, count(distinct user_id) n, sum(views) v from use group by screen order by 3 desc limit 25) s), '[]'),
      'daily', coalesce((select jsonb_agg(jsonb_build_object('day', d::date, 'people', (select count(distinct user_id) from use where use.day = d::date)) order by d)
        from generate_series(v_from, public.os_today(), interval '1 day') d), '[]'))
  );
end;
$$;

-- Monday: a note to the GM, MD and HR, and a reminder to each person with must-watch training left. Old rows go after 180 days.
create or replace function public.os_usage_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_people int; v_active int; v_never int; v_people_left int := 0; r record;
begin
  delete from public.os_usage where day < public.os_today() - 180;
  if extract(isodow from public.os_today()) <> 1 then return jsonb_build_object('skipped', 'not Monday'); end if;
  if exists (select 1 from public.notification_outbox o where o.event_key = 'os.usage_weekly' and o.created_at > now() - interval '20 hours') then
    return jsonb_build_object('skipped', 'already sent today');
  end if;
  select count(*) into v_people from public.os_usage_people();
  select count(distinct x.user_id) into v_active from public.os_usage x where x.user_id in (select user_id from public.os_usage_people()) and x.day > public.os_today() - 7;
  select count(*) into v_never from public.os_usage_people() u where not exists (select 1 from public.os_usage x where x.user_id = u.user_id);
  if v_people > 0 then
    perform public.os_notify('os.usage_weekly', format('OS use last week: %s of %s people', v_active, v_people),
      case when v_people - v_active > 0 then format('%s did not open it in the last 7 days%s.', v_people - v_active,
        case when v_never > 0 then format(', %s have never opened it', v_never) else '' end) else 'Everyone with access used it.' end,
      '/team/usage');
  end if;
  for r in
    select u.user_id, count(*) as n from public.os_usage_people() u
    join public.training_items t on t.active and t.must and (t.roles = '{}' or u.role_code = any (t.roles))
    where not exists (select 1 from public.training_done d where d.item_id = t.id and d.user_id = u.user_id)
    group by u.user_id
  loop
    perform public.os_notify('training.pending', format('%s training item%s to finish', r.n, case when r.n = 1 then '' else 's' end),
      'Short videos and how-tos for your role. Tick each one when done.', '/me/training', r.user_id);
    v_people_left := v_people_left + 1;
  end loop;
  return jsonb_build_object('people', v_people, 'active_7', v_active, 'never', v_never, 'training_reminders', v_people_left);
end;
$$;

-- First items: the help videos already set per screen
insert into public.training_items (title, kind, url, area, sort)
select coalesce(nullif(v.value->>'title', ''), 'How to use ' || v.key), 'video', v.value->>'url', v.key, 50
from public.os_settings s, jsonb_each(case when jsonb_typeof(s.value) = 'object' then s.value else '{}' end) v
where s.key = 'help.videos' and coalesce(v.value->>'url', '') ~ '^https?://'
  and not exists (select 1 from public.training_items);

revoke all on function public.os_usage_ping(text), public.os_training_editor(), public.os_training_mine(), public.os_training_done_set(uuid, boolean),
  public.os_training_save(jsonb), public.os_training_library(), public.os_usage_report(int), public.os_usage_sweep() from public, anon;
revoke all on function public.os_usage_sweep() from authenticated;
grant execute on function public.os_usage_ping(text), public.os_training_editor(), public.os_training_mine(), public.os_training_done_set(uuid, boolean),
  public.os_training_save(jsonb), public.os_training_library(), public.os_usage_report(int) to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270214100000', 'usage_training');
commit;
-- What it found (counts only)
select (select count(*) from public.os_usage_people()) as people_with_os_login, (select count(*) from public.training_items) as training_items_from_help_videos;
