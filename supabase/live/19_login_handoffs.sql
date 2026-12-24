-- Step 19: "Open Minimal Stroke OS" from SalaryBox (one-time sign-in codes). Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270124170000') then raise exception 'Step already run: 20270124170000_login_handoffs.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- "Open Minimal Stroke OS" from SalaryBox (GM request, 24 Dec 2026): someone already signed in to SalaryBox opens
-- the OS without typing their ID and password again. SalaryBox asks the OS server for a one-time code with the
-- person's current sign-in; the OS server keeps only a hash of the code, which works once, within 60 seconds,
-- and gives the person their own new OS sign-in. Only the OS server (service role) reads or writes this table.
create table if not exists public.os_login_handoffs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  code_hash text not null unique,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  used_at timestamptz,
  user_agent text
);
create index if not exists os_login_handoffs_user on public.os_login_handoffs (user_id, created_at desc);
alter table public.os_login_handoffs enable row level security;
revoke all on public.os_login_handoffs from anon, authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270124170000', 'login_handoffs');
commit;
select 'Step 19 done: sign-in handoff table ready' as result;
