-- Step 20: "My role" pages (job role, duties, KRAs, KPIs and the order journey). Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270124180000') then raise exception 'Step already run: 20270124180000_role_guides.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- "My role" (GM request, 24 Dec 2026): every staff member can read their job role, duties, KRAs and KPIs and see
-- where they fit in the order journey (lifecycle A–N), with their own steps marked. The content is the signed
-- JD pack v1.0; it is loaded by the OS team (service role) and is read-only for everyone else.
create table if not exists public.role_guides (
  role_code text primary key,
  no int,
  title text not null,
  dept text, reports_to text, direct_reports text, indirect_reports text, escalation text, systems text,
  purpose text,
  steps jsonb not null default '[]',        -- lifecycle work in words, as in the JD
  duties jsonb not null default '{}',       -- { daily: [], weekly: [], monthly: [], quarterly: [] }
  kpis jsonb not null default '[]',         -- [{ kra, kpi, target, already_set, measured_by }]
  reports text, authority text, team_leader text,
  does_steps text[] not null default '{}',  -- lifecycle step codes this role does
  checks_steps text[] not null default '{}',-- lifecycle step codes this role checks or approves
  version text not null default '1.0',
  updated_at timestamptz not null default now()
);
create table if not exists public.lifecycle_steps (
  code text primary key,
  stage text not null, stage_name text not null, sort int not null,
  step text not null, done_by text, checks text,
  does_roles text[] not null default '{}', checks_roles text[] not null default '{}'
);
alter table public.role_guides enable row level security;
alter table public.lifecycle_steps enable row level security;
revoke all on public.role_guides, public.lifecycle_steps from anon, authenticated;
grant select on public.role_guides, public.lifecycle_steps to authenticated;
drop policy if exists "Read: staff" on public.role_guides;
create policy "Read: staff" on public.role_guides for select to authenticated using (public.os_is_staff_user());
drop policy if exists "Read: staff" on public.lifecycle_steps;
create policy "Read: staff" on public.lifecycle_steps for select to authenticated using (public.os_is_staff_user());

insert into supabase_migrations.schema_migrations (version, name) values ('20270124180000', 'role_guides');
commit;
select 'Step 20 done: My role tables ready' as result;
