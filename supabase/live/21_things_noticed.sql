-- Step 21: "Things noticed" for the MD (write down, send to people, track until fixed). Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270124190000') then raise exception 'Step already run: 20270124190000_things_noticed.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- "Things noticed" (GM request, 24 Dec 2026): the MD notices gaps, from tissues left in a washroom to a missed call
-- back or a step skipped. Instead of the gap being raised loudly with whoever is nearby, it is written down once
-- (usually by Aditya for the MD, with a photo), goes straight to the person who looks after that area, and the MD
-- can see it being handled: who has it, by when, what was done and what changes so it does not happen again.
-- The note is about the gap, not the person. Repeats in the same area show up as a pattern to fix the system.
--
-- Who logs: the MD, the GM, the Super Admin and the helpers named in os_settings 'noticed.helpers' (user ids).
-- Who sees: those people, plus the person each note is with (its owner) for their own notes.

insert into public.os_settings (key, value, description) values
  ('noticed.helpers', '[]', 'People who write down things the MD noticed, on his behalf (user ids)')
on conflict (key) do nothing;

create table if not exists public.noticed_areas (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  owner_id uuid references public.profiles(id) on delete set null,   -- who looks after this area
  sort int not null default 100,
  active boolean not null default true
);
insert into public.noticed_areas (name, sort) values
  ('Office: cleanliness and washrooms', 10), ('Office: reception and meeting rooms', 20), ('Showroom', 30),
  ('Factory floor', 40), ('Stores and dispatch', 50), ('Customer calls and messages', 60), ('Sales follow-ups', 70),
  ('Orders and delivery updates', 80), ('Accounts and payments', 90), ('Design and drawings', 100), ('Other', 999)
on conflict (name) do nothing;

create sequence if not exists public.noticed_no_seq;
create table if not exists public.noticed_items (
  id uuid primary key default gen_random_uuid(),
  no int not null default nextval('public.noticed_no_seq') unique,
  what text not null,                       -- what was noticed
  expected text,                            -- what it should be like
  kind text not null default 'upkeep' check (kind in ('upkeep', 'communication', 'process', 'quality', 'customer', 'other')),
  urgency text not null default 'today' check (urgency in ('now', 'today', 'this_week', 'when_possible')),
  area_id uuid references public.noticed_areas(id) on delete set null,
  place text,
  noticed_by text not null default 'MD',
  logged_by uuid references public.profiles(id) on delete set null,
  owner_id uuid references public.profiles(id) on delete set null,
  due_at timestamptz not null,
  photo_path text,
  voice_path text,                          -- the MD's own voice note, when recorded
  status text not null default 'open' check (status in ('open', 'fixed', 'closed')),
  fix_note text, prevent_note text, fix_photo_path text,
  fixed_by uuid references public.profiles(id) on delete set null, fixed_at timestamptz,
  closed_by uuid references public.profiles(id) on delete set null, closed_at timestamptz,
  reopened int not null default 0,
  overdue_alerted_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists noticed_items_owner on public.noticed_items (owner_id, status);
create index if not exists noticed_items_area on public.noticed_items (area_id, created_at desc);

create table if not exists public.noticed_events (
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null references public.noticed_items(id) on delete cascade,
  kind text not null,
  note text,
  by_id uuid references public.profiles(id) on delete set null,
  at timestamptz not null default now()
);

alter table public.noticed_areas enable row level security;
alter table public.noticed_items enable row level security;
alter table public.noticed_events enable row level security;
revoke all on public.noticed_areas, public.noticed_items, public.noticed_events from anon, authenticated;
grant select on public.noticed_areas to authenticated;
drop policy if exists "Read: staff" on public.noticed_areas;
create policy "Read: staff" on public.noticed_areas for select to authenticated using (public.os_is_staff_user());

-- ── Who may write things down (and confirm fixes): MD, GM, Super Admin, named helpers
create or replace function public.os_noticed_logger(p_user uuid default null)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(p_user, auth.uid()) is not null and (
    public.is_super_admin(coalesce(p_user, auth.uid()))
    or exists (select 1 from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
               where ua.user_id = coalesce(p_user, auth.uid()) and ua.is_active and rt.code in ('md', 'gm'))
    or coalesce((select value from public.os_settings where key = 'noticed.helpers'), '[]'::jsonb) ? coalesce(p_user, auth.uid())::text);
$$;
create or replace function public.os_noticed_sees(p_item uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.os_noticed_logger() or exists (select 1 from public.noticed_items where id = p_item and owner_id = auth.uid());
$$;

create or replace function public.os_noticed_event(p_item uuid, p_kind text, p_note text)
returns void language sql security definer set search_path = public as $$
  insert into public.noticed_events (item_id, kind, note, by_id) values (p_item, p_kind, p_note, auth.uid());
$$;
revoke all on function public.os_noticed_event(uuid, text, text) from public, anon, authenticated;

create or replace function public.os_noticed_due(p_urgency text)
returns timestamptz language sql stable as $$
  select case p_urgency
    when 'now' then now() + interval '2 hours'
    when 'today' then greatest(now() + interval '2 hours', (date_trunc('day', now() at time zone 'Asia/Kolkata') + interval '19 hours') at time zone 'Asia/Kolkata')
    when 'this_week' then now() + interval '3 days'
    else now() + interval '7 days' end;
$$;

-- ── Write it down. The owner is the area's person unless one is picked. Returns the new id.
create or replace function public.os_noticed_add(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_area uuid := nullif(p->>'area_id', '')::uuid; v_owner uuid := nullif(p->>'owner_id', '')::uuid;
        v_urg text := coalesce(nullif(p->>'urgency', ''), 'today'); v_what text := nullif(btrim(p->>'what'), '');
begin
  if not public.os_noticed_logger() then raise exception 'Only the MD, the GM or their helpers write things down here' using errcode = '42501'; end if;
  if v_what is null then raise exception 'Write what was noticed'; end if;
  if v_owner is null and v_area is not null then select owner_id into v_owner from public.noticed_areas where id = v_area; end if;
  if v_owner is null then raise exception 'Pick who should look at it (this area has no one set yet)'; end if;
  insert into public.noticed_items (what, expected, kind, urgency, area_id, place, noticed_by, logged_by, owner_id, due_at)
  values (left(v_what, 2000), nullif(btrim(p->>'expected'), ''), coalesce(nullif(p->>'kind', ''), 'upkeep'), v_urg, v_area,
          nullif(btrim(p->>'place'), ''), coalesce(nullif(btrim(p->>'noticed_by'), ''), 'MD'), auth.uid(), v_owner, public.os_noticed_due(v_urg))
  returning id into v_id;
  perform public.os_noticed_event(v_id, 'noticed', null);
  perform public.os_notify('noticed.new', 'Please look at: ' || left(v_what, 80),
    case v_urg when 'now' then 'Needed now' when 'today' then 'Needed today' when 'this_week' then 'Needed this week' else 'When you can' end,
    '/noticed?item=' || v_id, v_owner, 'noticed', v_id);
  return v_id;
end;
$$;

create or replace function public.os_noticed_photo(p_id uuid, p_path text, p_fix boolean default false)
returns void language plpgsql security definer set search_path = public as $$
declare it public.noticed_items;
begin
  select * into it from public.noticed_items where id = p_id;
  if not found or not public.os_noticed_sees(p_id) then raise exception 'Not found'; end if;
  if p_path is null or p_path not like 'noticed/' || p_id || '/%' then raise exception 'Bad photo'; end if;
  if p_fix then update public.noticed_items set fix_photo_path = p_path where id = p_id;
  elsif p_path ~ '\.(webm|ogg|m4a|mp4|mp3|wav|aac)$' then
    if not public.os_noticed_logger() then raise exception 'Only the person who wrote it down adds a voice note' using errcode = '42501'; end if;
    update public.noticed_items set voice_path = p_path where id = p_id;
  else
    if not public.os_noticed_logger() then raise exception 'Only the person who wrote it down adds this photo' using errcode = '42501'; end if;
    update public.noticed_items set photo_path = p_path where id = p_id;
  end if;
end;
$$;

-- ── The owner says what was done (and, for communication and process gaps, what changes so it does not repeat)
create or replace function public.os_noticed_fix(p_id uuid, p_fix text, p_prevent text default null)
returns void language plpgsql security definer set search_path = public as $$
declare it public.noticed_items;
begin
  select * into it from public.noticed_items where id = p_id for update;
  if not found then raise exception 'Not found'; end if;
  if it.owner_id is distinct from auth.uid() and not public.os_noticed_logger() then raise exception 'This is with someone else' using errcode = '42501'; end if;
  if it.status <> 'open' then raise exception 'Already marked done'; end if;
  if nullif(btrim(p_fix), '') is null then raise exception 'Say what was done'; end if;
  if it.kind in ('communication', 'process') and nullif(btrim(p_prevent), '') is null then
    raise exception 'Say what changes so this does not happen again';
  end if;
  update public.noticed_items set status = 'fixed', fix_note = btrim(p_fix), prevent_note = nullif(btrim(p_prevent), ''),
    fixed_by = auth.uid(), fixed_at = now() where id = p_id;
  perform public.os_noticed_event(p_id, 'fixed', btrim(p_fix));
  perform public.os_notify('noticed.fixed', 'Done: ' || left(it.what, 80), left(btrim(p_fix), 200), '/noticed?item=' || p_id, it.logged_by, 'noticed', p_id);
end;
$$;

-- ── MD side confirms (closed) or sends it back with a note (open again, new due time)
create or replace function public.os_noticed_close(p_id uuid, p_ok boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare it public.noticed_items;
begin
  if not public.os_noticed_logger() then raise exception 'Only the MD, the GM or their helpers confirm' using errcode = '42501'; end if;
  select * into it from public.noticed_items where id = p_id for update;
  if not found then raise exception 'Not found'; end if;
  if p_ok then
    update public.noticed_items set status = 'closed', closed_by = auth.uid(), closed_at = now() where id = p_id;
    perform public.os_noticed_event(p_id, 'closed', nullif(btrim(p_note), ''));
  else
    if nullif(btrim(p_note), '') is null then raise exception 'Say what is still not right'; end if;
    update public.noticed_items set status = 'open', reopened = reopened + 1, fixed_at = null, overdue_alerted_at = null,
      due_at = public.os_noticed_due(urgency) where id = p_id;
    perform public.os_noticed_event(p_id, 'reopened', btrim(p_note));
    perform public.os_notify('noticed.new', 'Not right yet: ' || left(it.what, 70), left(btrim(p_note), 200), '/noticed?item=' || p_id, it.owner_id, 'noticed', p_id);
  end if;
end;
$$;

-- ── Pass it to the right person (the owner, or the MD side), with a reason
create or replace function public.os_noticed_pass(p_id uuid, p_owner uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare it public.noticed_items;
begin
  select * into it from public.noticed_items where id = p_id for update;
  if not found then raise exception 'Not found'; end if;
  if it.owner_id is distinct from auth.uid() and not public.os_noticed_logger() then raise exception 'This is with someone else' using errcode = '42501'; end if;
  if p_owner is null or p_owner = it.owner_id then raise exception 'Pick someone else'; end if;
  if nullif(btrim(p_note), '') is null then raise exception 'Say why it goes to them'; end if;
  update public.noticed_items set owner_id = p_owner, overdue_alerted_at = null where id = p_id;
  perform public.os_noticed_event(p_id, 'passed', (select full_name from public.profiles where id = p_owner) || ': ' || btrim(p_note));
  perform public.os_notify('noticed.new', 'Please look at: ' || left(it.what, 80), 'Passed to you: ' || left(btrim(p_note), 150), '/noticed?item=' || p_id, p_owner, 'noticed', p_id);
end;
$$;

create or replace function public.os_noticed_area_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_noticed_logger() then raise exception 'Only the MD, the GM or their helpers change areas' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Give the area a name'; end if;
  if v_id is null then
    insert into public.noticed_areas (name, owner_id, sort) values (btrim(p->>'name'), nullif(p->>'owner_id', '')::uuid, coalesce(nullif(p->>'sort', '')::int, 500)) returning id into v_id;
  else
    update public.noticed_areas set name = btrim(p->>'name'), owner_id = nullif(p->>'owner_id', '')::uuid,
      active = coalesce((p->>'active')::boolean, active) where id = v_id;
  end if;
  return v_id;
end;
$$;

-- ── Daily: late ones go to the GM once (not the MD: the GM settles it quietly)
create or replace function public.os_noticed_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; n int := 0;
begin
  for r in select * from public.noticed_items where status = 'open' and due_at < now() and overdue_alerted_at is null loop
    perform public.os_notify('noticed.late', 'Late: ' || left(r.what, 80),
      'With ' || coalesce((select full_name from public.profiles where id = r.owner_id), 'nobody'), '/noticed?item=' || r.id, null, 'noticed', r.id);
    update public.noticed_items set overdue_alerted_at = now() where id = r.id;
    n := n + 1;
  end loop;
  return jsonb_build_object('late_alerted', n);
end;
$$;

create or replace view public.noticed_list as
select i.id, i.no, i.what, i.expected, i.kind, i.urgency, i.area_id, a.name as area_name, i.place, i.noticed_by,
       i.logged_by, lp.full_name as logged_by_name, i.owner_id, op.full_name as owner_name, i.due_at, i.photo_path,
       i.status, i.fix_note, i.prevent_note, i.fix_photo_path, i.fixed_at, fp.full_name as fixed_by_name, i.closed_at,
       i.reopened, i.created_at, i.voice_path,
       (i.status = 'open' and i.due_at < now()) as late,
       (select count(*) from public.noticed_items x where x.area_id = i.area_id and x.kind = i.kind and x.id <> i.id
          and x.created_at > i.created_at - interval '60 days' and x.created_at <= i.created_at)::int as earlier_same_60d,
       (i.owner_id = auth.uid()) as mine
from public.noticed_items i
left join public.noticed_areas a on a.id = i.area_id
left join public.profiles lp on lp.id = i.logged_by
left join public.profiles op on op.id = i.owner_id
left join public.profiles fp on fp.id = i.fixed_by
where public.os_noticed_logger() or i.owner_id = auth.uid();

create or replace view public.noticed_event_list as
select e.id, e.item_id, e.kind, e.note, e.at, p.full_name as by_name
from public.noticed_events e left join public.profiles p on p.id = e.by_id
where public.os_noticed_sees(e.item_id);

revoke all on public.noticed_list, public.noticed_event_list from anon;
grant select on public.noticed_list, public.noticed_event_list to authenticated;
revoke all on function public.os_noticed_add(jsonb), public.os_noticed_photo(uuid, text, boolean), public.os_noticed_fix(uuid, text, text),
  public.os_noticed_close(uuid, boolean, text), public.os_noticed_pass(uuid, uuid, text), public.os_noticed_area_save(jsonb),
  public.os_noticed_sweep(), public.os_noticed_logger(uuid), public.os_noticed_sees(uuid) from public, anon;
grant execute on function public.os_noticed_add(jsonb), public.os_noticed_photo(uuid, text, boolean), public.os_noticed_fix(uuid, text, text),
  public.os_noticed_close(uuid, boolean, text), public.os_noticed_pass(uuid, uuid, text), public.os_noticed_area_save(jsonb),
  public.os_noticed_logger(uuid), public.os_noticed_sees(uuid) to authenticated;
grant execute on function public.os_noticed_sweep() to service_role;

-- ── Photos: os-files under noticed/<item id>/…; open and add them when the note is yours to see
drop policy if exists "OS files: noticed photos open" on storage.objects;
create policy "OS files: noticed photos open" on storage.objects for select to authenticated
  using (bucket_id = 'os-files' and name ~ '^noticed/[0-9a-f-]{36}/' and public.os_noticed_sees(split_part(name, '/', 2)::uuid));
drop policy if exists "OS files: noticed photos add" on storage.objects;
create policy "OS files: noticed photos add" on storage.objects for insert to authenticated
  with check (bucket_id = 'os-files' and name ~ '^noticed/[0-9a-f-]{36}/' and public.os_noticed_sees(split_part(name, '/', 2)::uuid));

-- ── Alerts
insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('noticed.new', 'studio.settings', 'Something to look at', 'The MD noticed something in your area', false, 190),
  ('noticed.fixed', 'studio.settings', 'Noticed item done', 'The person it was with says it is done', false, 191),
  ('noticed.late', 'studio.settings', 'Noticed item late', 'A noticed item is past its time', false, 192)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.e, r.t, r.v, r.c::text[]
from (values ('noticed.new', 'owner', null, '{in_app,push}'), ('noticed.fixed', 'owner', null, '{in_app,push}'),
             ('noticed.late', 'role', 'gm', '{in_app,push}')) as r(e, t, v, c)
where not exists (select 1 from public.notification_rules x where x.event_key = r.e and x.audience_type = r.t);

insert into supabase_migrations.schema_migrations (version, name) values ('20270124190000', 'things_noticed');
commit;
select 'Step 21 done: Things noticed is ready' as result;
