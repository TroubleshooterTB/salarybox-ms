-- Partner logins are a separate type of user (dealer, franchise, architect) kept out of SalaryBox: the SalaryBox screens
-- ask this list and leave these people out of staff, attendance, leave, loans and payroll. Ids only. Additive only.
create or replace function public.os_non_staff_ids()
returns uuid[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(user_id), '{}') from public.user_access where user_type is distinct from 'staff' and user_type is not null;
$$;
revoke all on function public.os_non_staff_ids() from public, anon;
grant execute on function public.os_non_staff_ids() to authenticated;
