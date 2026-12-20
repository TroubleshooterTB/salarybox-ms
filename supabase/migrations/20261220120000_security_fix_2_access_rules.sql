-- Security fix 2 (20 Dec 2026): logged-in employees could see or change other people's data.
--
-- Applied to STAGING by the migration workflow, then run once on LIVE in the SQL Editor after review.
-- Safe to run more than once. Works with the current live app: no app change is needed for this file.
-- Needs security fix 1 first (it uses public.is_staff_admin).
--
-- "Admin roles" below = Super Admin, Admin, Branch Admin, Manager, Attendance Manager, Advanced Attendance Manager
--   (public.is_staff_admin: everyone who can open the admin dashboard).
-- "Admins" = Super Admin, Admin, Branch Admin, Manager (public.is_admin, unchanged).
--
-- What changes:
--   profiles                 Row-level security switched ON. It was OFF on live, so anyone with the public app key,
--                            even without logging in, could read and change every profile (bank, PAN, salary).
--                            Employees read only their own row (bank, PAN, CTC no longer visible to colleagues).
--                            Admin roles read all. Admins edit and delete as before.
--                            Employees may change only these fields on their own row: needs_password_reset and live
--                            location (current_latitude, current_longitude, last_location_update). Role, salary, bank
--                            and every other field now need an admin (before: anyone could make themselves Super Admin).
--                            Employees can no longer delete their own profile.
--   attendance               Employees read only their own punches. Admin roles read all and correct them.
--                            Direct inserts are admin roles only; employee punches keep going through the punch API.
--   leave_requests           Employees create their own (as Pending) and see their own; they can no longer approve
--                            or edit requests. Admin roles see and decide all.
--   leaves                   Employees read their own; admin roles read and manage all.
--   loans                    Employees read their own; they can no longer add or change loan entries. Admins manage.
--   punch_override_requests  Employees create and see their own; admin roles see and decide all.
--   my_payslips()            New function returning only the caller's finalised payslips. The app switches to it in a
--                            separate app change; after that, fix 3 stops employees reading whole payroll runs.
--
-- Not changed here: public photo links (needs an app change, planned with the payslip change).

-- 1. profiles -------------------------------------------------------------------------------------------------------
alter table public.profiles enable row level security;
drop policy if exists "Profiles Read Access" on public.profiles;
drop policy if exists "Profiles Manage Access" on public.profiles;

drop policy if exists "Profiles: own or admin roles read" on public.profiles;
create policy "Profiles: own or admin roles read" on public.profiles
  for select to authenticated
  using (id = auth.uid() or public.is_staff_admin(auth.uid()));

drop policy if exists "Profiles: own or admins update" on public.profiles;
create policy "Profiles: own or admins update" on public.profiles
  for update to authenticated
  using (id = auth.uid() or public.is_admin(auth.uid()))
  with check (id = auth.uid() or public.is_admin(auth.uid()));

drop policy if exists "Profiles: admins delete" on public.profiles;
create policy "Profiles: admins delete" on public.profiles
  for delete to authenticated
  using (public.is_admin(auth.uid()));
-- "Profiles Admin Insert" (admins only) stays as it is.

-- Non-admins may change only a few fields on their own profile.
create or replace function public.guard_profile_self_update()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  allowed text[] := array['needs_password_reset', 'current_latitude', 'current_longitude',
                          'last_location_update', 'updated_at'];
begin
  -- Server code (service role), the SQL Editor and database jobs have no logged-in user: allowed.
  if auth.uid() is null or public.is_admin(auth.uid()) then
    return new;
  end if;
  if (to_jsonb(new) - allowed) is distinct from (to_jsonb(old) - allowed) then
    raise exception 'Only an admin can change these profile details'
      using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function public.guard_profile_self_update() from public, anon, authenticated;

drop trigger if exists guard_profile_self_update on public.profiles;
create trigger guard_profile_self_update
  before update on public.profiles
  for each row execute function public.guard_profile_self_update();

-- 2. attendance -----------------------------------------------------------------------------------------------------
drop policy if exists "Attendance Select All" on public.attendance;
drop policy if exists "Attendance Update Admin" on public.attendance;
drop policy if exists "Attendance Insert Ownership" on public.attendance;

drop policy if exists "Attendance: own or admin roles read" on public.attendance;
create policy "Attendance: own or admin roles read" on public.attendance
  for select to authenticated
  using (user_id = auth.uid() or public.is_staff_admin(auth.uid()));

drop policy if exists "Attendance: admin roles add" on public.attendance;
create policy "Attendance: admin roles add" on public.attendance
  for insert to authenticated
  with check (public.is_staff_admin(auth.uid()));

drop policy if exists "Attendance: admin roles correct" on public.attendance;
create policy "Attendance: admin roles correct" on public.attendance
  for update to authenticated
  using (public.is_staff_admin(auth.uid()))
  with check (public.is_staff_admin(auth.uid()));

-- 3. leave_requests -------------------------------------------------------------------------------------------------
drop policy if exists "Global Access for Authenticated" on public.leave_requests;
drop policy if exists "Leave Requests Access" on public.leave_requests;
drop policy if exists "Admins can manage all leave requests" on public.leave_requests;
drop policy if exists "Employees can insert own leave requests" on public.leave_requests;
drop policy if exists "Employees can view own leave requests" on public.leave_requests;

drop policy if exists "Leave requests: own or admin roles read" on public.leave_requests;
create policy "Leave requests: own or admin roles read" on public.leave_requests
  for select to authenticated
  using (user_id = auth.uid() or public.is_staff_admin(auth.uid()));

drop policy if exists "Leave requests: employee applies" on public.leave_requests;
create policy "Leave requests: employee applies" on public.leave_requests
  for insert to authenticated
  with check (
    (user_id = auth.uid() and coalesce(status, 'Pending') = 'Pending')
    or public.is_staff_admin(auth.uid())
  );

drop policy if exists "Leave requests: admin roles decide" on public.leave_requests;
create policy "Leave requests: admin roles decide" on public.leave_requests
  for update to authenticated
  using (public.is_staff_admin(auth.uid()))
  with check (public.is_staff_admin(auth.uid()));

drop policy if exists "Leave requests: admin roles delete" on public.leave_requests;
create policy "Leave requests: admin roles delete" on public.leave_requests
  for delete to authenticated
  using (public.is_staff_admin(auth.uid()));

-- 4. leaves ---------------------------------------------------------------------------------------------------------
drop policy if exists "Global Access for Authenticated" on public.leaves;
drop policy if exists "Leaves Read Access" on public.leaves;

drop policy if exists "Leaves: own or admin roles read" on public.leaves;
create policy "Leaves: own or admin roles read" on public.leaves
  for select to authenticated
  using (user_id = auth.uid() or public.is_staff_admin(auth.uid()));

drop policy if exists "Leaves: admin roles manage" on public.leaves;
create policy "Leaves: admin roles manage" on public.leaves
  for all to authenticated
  using (public.is_staff_admin(auth.uid()))
  with check (public.is_staff_admin(auth.uid()));

-- 5. loans ----------------------------------------------------------------------------------------------------------
drop policy if exists "Loans Access" on public.loans;

drop policy if exists "Loans: admins manage" on public.loans;
create policy "Loans: admins manage" on public.loans
  for all to authenticated
  using (public.is_admin(auth.uid()))
  with check (public.is_admin(auth.uid()));
-- "Users can view their own loans" and "Admins can manage loans" stay as they are.

-- 6. punch_override_requests ----------------------------------------------------------------------------------------
drop policy if exists "Allow authenticated users to insert punch override requests" on public.punch_override_requests;
drop policy if exists "Allow authenticated users to read punch override requests" on public.punch_override_requests;
drop policy if exists "Allow authenticated users to update punch override requests" on public.punch_override_requests;

drop policy if exists "Punch overrides: own or admin roles read" on public.punch_override_requests;
create policy "Punch overrides: own or admin roles read" on public.punch_override_requests
  for select to authenticated
  using (requested_by = auth.uid() or public.is_staff_admin(auth.uid()));

drop policy if exists "Punch overrides: employee requests" on public.punch_override_requests;
create policy "Punch overrides: employee requests" on public.punch_override_requests
  for insert to authenticated
  with check (
    (requested_by = auth.uid() and coalesce(status, 'Pending') = 'Pending')
    or public.is_staff_admin(auth.uid())
  );

drop policy if exists "Punch overrides: admin roles decide" on public.punch_override_requests;
create policy "Punch overrides: admin roles decide" on public.punch_override_requests
  for update to authenticated
  using (public.is_staff_admin(auth.uid()))
  with check (public.is_staff_admin(auth.uid()));

-- 7. my_payslips(): only the caller's own finalised payslips ---------------------------------------------------------
create or replace function public.my_payslips()
returns table (month_year text, payroll jsonb)
language sql
stable
security definer
set search_path = public
as $$
  select r.month_year, e -> 'payroll'
  from public.payroll_runs r
  cross join lateral jsonb_array_elements(
    case when jsonb_typeof(r.data) = 'array' then r.data else '[]'::jsonb end
  ) e
  where r.is_locked
    and auth.uid() is not null
    and e ->> 'id' = auth.uid()::text
  order by r.month_year desc;
$$;
revoke all on function public.my_payslips() from public, anon;
grant execute on function public.my_payslips() to authenticated, service_role;
