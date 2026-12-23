-- STEP 00 (short) · READ-ONLY. Changes nothing. Lists anything on live that is not part of SalaryBox.
-- Expected result: one row "Nothing extra found", then the counts.
with sb(name) as (select unnest(string_to_array('apply_attendance_correction,attendance,attendance_corrections,audit_logs,audit_logs_id_seq,branches,check_leave_clashes,company_settings,date_notes,employee_notes,engine_state,field_expenses,field_visit_logs,field_visits,franchise_leads,guard_profile_self_update,handle_new_user,holiday_requests,holidays,increment_leave_usage,is_admin,is_staff_admin,leave_balances,leave_quotas,leave_quotas_backup_20261212_v3,leave_requests,leaves,loan_schedules,loans,manual_punch_requests,manufacturing_orders,my_payslips,notifications,notify_admin_on_date_note,notify_admin_on_new_request,notify_user_on_status_change,odoo_settings,password_reset_requests,payroll_adjustments,payroll_lockdown,payroll_runs,profile_update_requests,profiles,punch_override_requests,qc_logs,reimbursements,sync_attendance_correction,user_odoo_settings', ','))),
extra as (
  select 'table/view' as kind, c.relname as name from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind in ('r','v','m','S','p') and c.relname not in (select name from sb) and c.relname not like '%\_seq'
  union all
  select 'function', p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname not in (select name from sb)
     and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
  union all
  select 'file store', id from storage.buckets where id like 'os-%')
select kind, name from extra
union all select 'OK', 'Nothing extra found' where not exists (select 1 from extra)
union all select 'SalaryBox tables found (expect 35)', count(*)::text from pg_tables t join sb on sb.name = t.tablename where t.schemaname = 'public'
union all select 'People (logins)', count(*)::text from public.profiles
order by 1, 2;
