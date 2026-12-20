-- Security fix 1 (20 Dec 2026): close tables and functions that anyone with the public app key
-- could read or change without logging in.
--
-- Applied to STAGING by the migration workflow, then run once on LIVE in the SQL Editor after review.
-- Safe to run more than once. In the SQL Editor the whole script runs as one transaction.
--
-- What changes:
--   payroll_runs            RLS on. Admin roles manage; employees can read finalised (locked) runs only,
--                           which is what the Documents / payslips screen needs today.
--   odoo_settings           RLS on. Admins only (it holds the company Odoo API key).
--   profile_update_requests RLS on. Employees create and see their own; admin roles see and decide all.
--   engine_state            RLS on, no access through the app key (not used by the app).
--   increment_leave_usage   no longer callable through the app key (not used by the app).
--   check_leave_clashes     callable by logged-in users only (used by the approvals screen).
--
-- Not changed here (separate, careful fix): profile visibility, attendance/leave edit rules, public photo buckets.

-- Helper: any role that can open the admin dashboard (everyone except plain employees).
create or replace function public.is_staff_admin(uid uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles p
    where p.id = uid
      and p.role in ('Super Admin', 'Admin', 'Branch Admin', 'Manager', 'Attendance Manager', 'Advanced Attendance Manager')
  );
$$;
revoke all on function public.is_staff_admin(uuid) from public, anon;
grant execute on function public.is_staff_admin(uuid) to authenticated, service_role;

-- payroll_runs
alter table public.payroll_runs enable row level security;
drop policy if exists "Payroll runs: admin roles manage" on public.payroll_runs;
create policy "Payroll runs: admin roles manage" on public.payroll_runs
  for all to authenticated
  using (public.is_staff_admin(auth.uid()))
  with check (public.is_staff_admin(auth.uid()));
drop policy if exists "Payroll runs: staff read finalised" on public.payroll_runs;
create policy "Payroll runs: staff read finalised" on public.payroll_runs
  for select to authenticated
  using (is_locked);

-- odoo_settings
alter table public.odoo_settings enable row level security;
drop policy if exists "Odoo settings: admins only" on public.odoo_settings;
create policy "Odoo settings: admins only" on public.odoo_settings
  for all to authenticated
  using (public.is_admin(auth.uid()))
  with check (public.is_admin(auth.uid()));

-- profile_update_requests
alter table public.profile_update_requests enable row level security;
drop policy if exists "Profile requests: employee creates own" on public.profile_update_requests;
create policy "Profile requests: employee creates own" on public.profile_update_requests
  for insert to authenticated
  with check (user_id = auth.uid());
drop policy if exists "Profile requests: own or admin roles read" on public.profile_update_requests;
create policy "Profile requests: own or admin roles read" on public.profile_update_requests
  for select to authenticated
  using (user_id = auth.uid() or public.is_staff_admin(auth.uid()));
drop policy if exists "Profile requests: admin roles decide" on public.profile_update_requests;
create policy "Profile requests: admin roles decide" on public.profile_update_requests
  for update to authenticated
  using (public.is_staff_admin(auth.uid()))
  with check (public.is_staff_admin(auth.uid()));

-- engine_state: not used by the app; server-side (service role) only
alter table public.engine_state enable row level security;

-- functions
revoke execute on function public.increment_leave_usage(uuid, integer, text, integer) from public, anon, authenticated;
revoke execute on function public.check_leave_clashes(date, date, text) from public, anon;
grant execute on function public.check_leave_clashes(date, date, text) to authenticated;
