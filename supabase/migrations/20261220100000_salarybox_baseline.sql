-- Baseline: the structure of the live SalaryBox database on 20 Dec 2026 (no data).
-- Exported read-only from the live project with supabase/tools/export_live_schema.sql
-- (summary: tables 35 | functions 9 | views 0 | triggers 4 | policies 62 | indexes 4 | buckets 2).
-- This mirrors live exactly, including its current security rules, so staging behaves like live.
-- Applied to STAGING only, by .github/workflows/staging-migrate.yml. Never run on live.

set check_function_bodies = false;

create extension if not exists pg_stat_statements with schema extensions;
create extension if not exists pgcrypto with schema extensions;
create extension if not exists supabase_vault with schema vault;
create extension if not exists "uuid-ossp" with schema extensions;

create sequence if not exists public.audit_logs_id_seq as bigint increment by 1 minvalue 1 maxvalue 9223372036854775807 start with 1;

-- ───────────────────────── Functions ─────────────────────────

CREATE OR REPLACE FUNCTION public.apply_attendance_correction()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    IF (NEW.status = 'Approved') THEN
        -- Insert Punch In
        IF (NEW.requested_punch_in IS NOT NULL) THEN
            INSERT INTO public.attendance (user_id, employee_name, employee_id, timestamp, type, status, address_string)
            VALUES (
                NEW.user_id,
                NEW.employee_name,
                NEW.employee_id,
                (NEW.date::text || ' ' || NEW.requested_punch_in)::timestamp AT TIME ZONE 'Asia/Kolkata',
                'In',
                'Present',
                'Regularized: ' || NEW.reason
            );
        END IF;

        -- Insert Punch Out
        IF (NEW.requested_punch_out IS NOT NULL) THEN
            INSERT INTO public.attendance (user_id, employee_name, employee_id, timestamp, type, status, address_string)
            VALUES (
                NEW.user_id,
                NEW.employee_name,
                NEW.employee_id,
                (NEW.date::text || ' ' || NEW.requested_punch_out)::timestamp AT TIME ZONE 'Asia/Kolkata',
                'Out',
                'Present',
                'Regularized: ' || NEW.reason
            );
        END IF;
    END IF;
    RETURN NEW;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.check_leave_clashes(target_start_date date, target_end_date date, target_dept text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
    RETURN (
        SELECT COUNT(*)::INTEGER
        FROM leave_requests lr
        JOIN profiles p ON lr.user_id = p.id
        WHERE p.department = target_dept
        AND lr.status = 'Approved'
        AND (
            (lr.start_date, lr.end_date) OVERLAPS (target_start_date, target_end_date)
        )
    );
END;
$function$
;

CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin  INSERT INTO public.profiles (id, full_name, role, status)
  VALUES (
      new.id,
          COALESCE(new.raw_user_meta_data->>'full_name', split_part(new.email, '@', 1)),
              'Employee',
                  'Active'
  );
    RETURN new;
    END;
    $function$
;

CREATE OR REPLACE FUNCTION public.increment_leave_usage(target_user_id uuid, target_year integer, column_name text, increment_by integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
    EXECUTE format('UPDATE leave_quotas SET %I = %I + $1 WHERE user_id = $2 AND year = $3', column_name, column_name)
    USING increment_by, target_user_id, target_year;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.is_admin(user_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  RETURN EXISTS (
      SELECT 1 FROM public.profiles    WHERE id = user_id AND role IN ('Super Admin', 'Branch Admin', 'Admin', 'Manager')
        );
        END;
        $function$
;

CREATE OR REPLACE FUNCTION public.notify_admin_on_date_note()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    author_name TEXT;
    target_branch TEXT;
    admin_id UUID;
BEGIN
    -- Only notify if an employee is writing to their own or another record (not admin writing to employee)
    -- Actually, the requirement is "note should be sent to all admin as notification".
    -- Let's get author name
    SELECT full_name, branch INTO author_name, target_branch FROM public.profiles WHERE id = NEW.author_id;

    -- Notify all admins/super-admins
    INSERT INTO public.notifications (user_id, title, message, type)
    SELECT id, 'New Member Note', author_name || ' added a note for ' || NEW.date || '.', 'Info'
    FROM public.profiles
    WHERE role IN ('Super Admin', 'Admin') AND id != NEW.author_id;

    RETURN NEW;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.notify_admin_on_new_request()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    user_name TEXT;
    req_type TEXT;
BEGIN
    SELECT full_name INTO user_name FROM public.profiles WHERE id = NEW.user_id;

    req_type := CASE
        WHEN TG_TABLE_NAME = 'leave_requests' THEN 'Leave Request'
        WHEN TG_TABLE_NAME = 'attendance_corrections' THEN 'Correction Request'
        WHEN TG_TABLE_NAME = 'profile_update_requests' THEN 'Profile Update'
        ELSE 'New Request'
    END;

    INSERT INTO public.notifications (user_id, title, message, type)
    SELECT id, 'New ' || req_type, user_name || ' has submitted a new ' || LOWER(req_type) || '.', 'Info'
    FROM public.profiles
    WHERE role IN ('Super Admin', 'Admin', 'Branch Admin');

    RETURN NEW;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.notify_user_on_status_change()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    req_type TEXT;
BEGIN
    req_type := CASE
        WHEN TG_TABLE_NAME = 'leave_requests' THEN 'Leave Request'
        WHEN TG_TABLE_NAME = 'attendance_corrections' THEN 'Correction Request'
        WHEN TG_TABLE_NAME = 'profile_update_requests' THEN 'Profile Update'
        ELSE 'Request'
    END;

    IF (NEW.status != OLD.status) THEN
        INSERT INTO public.notifications (user_id, title, message, type)
        VALUES (
            NEW.user_id,
            req_type || ' ' || NEW.status,
            'Your ' || LOWER(req_type) || ' has been ' || LOWER(NEW.status) || '.',
            (CASE WHEN NEW.status = 'Approved' THEN 'Success' ELSE 'Error' END)
        );
    END IF;

    RETURN NEW;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.sync_attendance_correction()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  IF NEW.status = 'approved' THEN
    UPDATE public.attendance
    SET status = NEW.requested_status
    WHERE id = NEW.attendance_id;
  END IF;
  RETURN NEW;
END;
$function$
;

-- ───────────────────────── Tables ─────────────────────────

create table public.attendance (
  id uuid default gen_random_uuid() not null,
  user_id uuid,
  type text,
  "timestamp" timestamp with time zone default now(),
  latitude numeric(10,7),
  longitude numeric(10,7),
  address_string text,
  selfie_url text,
  status text,
  created_at timestamp with time zone default now(),
  branch text,
  employee_name text,
  employee_id text
);

create table public.attendance_corrections (
  id uuid default uuid_generate_v4() not null,
  attendance_id uuid,
  user_id uuid,
  requested_date date not null,
  original_status text,
  requested_status text not null,
  reason text,
  status text default 'pending'::text,
  admin_remarks text,
  branch text,
  created_at timestamp with time zone default now(),
  employee_name text,
  employee_id text
);

create table public.audit_logs (
  id bigint default nextval('audit_logs_id_seq'::regclass) not null,
  event_tag text not null,
  message text,
  symbol text,
  meta jsonb default '{}'::jsonb,
  created_at timestamp with time zone default now() not null,
  action_type text default 'UNKNOWN'::text,
  old_value jsonb,
  new_value jsonb,
  reason text,
  admin_id uuid,
  employee_id uuid,
  "timestamp" timestamp with time zone default now(),
  log_id uuid default gen_random_uuid()
);

create table public.branches (
  id uuid default gen_random_uuid() not null,
  name text not null,
  latitude double precision not null,
  longitude double precision not null,
  radius_meters integer default 100 not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  is_active boolean default true,
  shift_start time without time zone default '09:00:00'::time without time zone,
  shift_end time without time zone default '18:00:00'::time without time zone,
  geofence_enabled boolean default true,
  overtime_rate numeric(5,2) default 1.5,
  geofence_radius_meters integer default 100,
  overtime_applicable boolean default false,
  overtime_hourly_rate numeric(10,2) default 0,
  buffer_minutes integer default 0
);

create table public.company_settings (
  id integer default 1 not null,
  global_geofence_radius integer default 150,
  updated_at timestamp with time zone default now(),
  late_half_day_threshold_mins integer default 180
);

create table public.date_notes (
  id uuid default gen_random_uuid() not null,
  user_id uuid not null,
  author_id uuid not null,
  date date not null,
  note text not null,
  branch text,
  created_at timestamp with time zone default now(),
  updated_at timestamp with time zone default now()
);

create table public.employee_notes (
  id uuid default uuid_generate_v4() not null,
  user_id uuid,
  content text not null,
  created_at timestamp with time zone default now()
);

create table public.engine_state (
  id smallint default 1 not null,
  active_entries jsonb default '{}'::jsonb not null,
  updated_at timestamp with time zone default now() not null
);

create table public.field_expenses (
  id uuid default uuid_generate_v4() not null,
  user_id uuid,
  visit_id uuid,
  amount numeric(10,2) not null,
  category text not null,
  receipt_url text,
  status text default 'Pending'::text,
  admin_note text,
  created_at timestamp with time zone default now()
);

create table public.field_visit_logs (
  id uuid default uuid_generate_v4() not null,
  visit_id uuid,
  "timestamp" timestamp with time zone default now(),
  latitude numeric(10,8),
  longitude numeric(10,8),
  action text,
  selfie_url text,
  odoo_lead_id text,
  audio_url text,
  type text
);

create table public.field_visits (
  id uuid default uuid_generate_v4() not null,
  user_id uuid,
  date date default CURRENT_DATE,
  start_time timestamp with time zone default now(),
  end_time timestamp with time zone,
  total_km numeric(10,2) default 0,
  status text default 'Running'::text,
  created_at timestamp with time zone default now()
);

create table public.franchise_leads (
  id uuid default gen_random_uuid() not null,
  entity_name character varying(255) not null,
  target_zone character varying(255),
  contact_email character varying(255) not null,
  contact_phone character varying(50),
  application_status character varying(100) default 'New'::character varying,
  created_at timestamp with time zone default now()
);

create table public.holiday_requests (
  id uuid default gen_random_uuid() not null,
  name text not null,
  date date not null,
  type text,
  branch text,
  admin_id uuid,
  status text default 'Pending'::text,
  created_at timestamp with time zone default now(),
  updated_at timestamp with time zone default now()
);

create table public.holidays (
  id uuid default gen_random_uuid() not null,
  name text not null,
  date date not null,
  type text,
  branch text,
  created_at timestamp with time zone default now()
);

create table public.leave_balances (
  id uuid default uuid_generate_v4() not null,
  user_id uuid,
  year integer not null,
  privileged_leave_total numeric(5,2) default 15,
  privileged_leave_used numeric(5,2) default 0,
  sick_leave_total numeric(5,2) default 12,
  sick_leave_used numeric(5,2) default 0,
  casual_leave_total numeric(5,2) default 10,
  casual_leave_used numeric(5,2) default 0
);

create table public.leave_quotas (
  id uuid default gen_random_uuid() not null,
  user_id uuid,
  year integer not null,
  pl_total numeric(5,1) default 15,
  pl_used numeric(5,1) default 0,
  sl_total numeric(5,1) default 12,
  sl_used numeric(5,1) default 0,
  cl_total numeric(5,1) default 10,
  cl_used numeric(5,1) default 0,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table public.leave_quotas_backup_20261212_v3 (
  id uuid,
  user_id uuid,
  year integer,
  pl_total numeric(5,1),
  pl_used numeric(5,1),
  sl_total numeric(5,1),
  sl_used numeric(5,1),
  cl_total numeric(5,1),
  cl_used numeric(5,1),
  created_at timestamp with time zone
);

create table public.leave_requests (
  id uuid default uuid_generate_v4() not null,
  user_id uuid not null,
  leave_type text not null,
  start_date date not null,
  end_date date not null,
  reason text,
  status text default 'Pending'::text not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  is_half_day boolean default false
);

create table public.leaves (
  id uuid default gen_random_uuid() not null,
  user_id uuid,
  privilege_balance numeric(5,2) default 0,
  sick_balance numeric(5,2) default 0,
  casual_balance numeric(5,2) default 0,
  last_carried_forward_year integer
);

create table public.loan_schedules (
  id uuid default gen_random_uuid() not null,
  user_id uuid,
  target_month text not null,
  deduction_amount numeric(12,2) default 0,
  is_processed boolean default false,
  created_at timestamp with time zone default now(),
  updated_at timestamp with time zone default now(),
  is_skipped boolean default false,
  skip_reason text
);

create table public.loans (
  id uuid default gen_random_uuid() not null,
  user_id uuid,
  loan_amount numeric(12,2) not null,
  type text,
  transaction_date date default CURRENT_DATE,
  remaining_balance numeric(12,2),
  created_at timestamp with time zone default now()
);

create table public.manual_punch_requests (
  id uuid default gen_random_uuid() not null,
  user_id uuid,
  admin_id uuid,
  action_type text,
  target_attendance_id uuid,
  date date not null,
  punch_in timestamp with time zone,
  punch_out timestamp with time zone,
  new_status text,
  reason text,
  status text default 'Pending'::text,
  created_at timestamp with time zone default now(),
  updated_at timestamp with time zone default now()
);

create table public.manufacturing_orders (
  id uuid default gen_random_uuid() not null,
  mo_id character varying(50) not null,
  client_name character varying(255) not null,
  priority character varying(50) default 'Standard'::character varying not null,
  status integer default 1 not null,
  sla_deadline timestamp with time zone,
  current_owner character varying(255),
  order_date timestamp with time zone default now(),
  created_at timestamp with time zone default now()
);

create table public.notifications (
  id uuid default gen_random_uuid() not null,
  user_id uuid,
  title text not null,
  message text not null,
  type text default 'Info'::text,
  is_read boolean default false,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table public.odoo_settings (
  id uuid default uuid_generate_v4() not null,
  url text not null,
  db text not null,
  username text not null,
  api_key text not null,
  updated_at timestamp with time zone default now()
);

create table public.password_reset_requests (
  id uuid default gen_random_uuid() not null,
  employee_id text not null,
  full_name text,
  status text default 'pending'::text,
  created_at timestamp with time zone default now(),
  updated_at timestamp with time zone default now()
);

create table public.payroll_adjustments (
  id uuid default uuid_generate_v4() not null,
  profile_id uuid,
  month_year text not null,
  bonus numeric default 0,
  incentive numeric default 0,
  fines numeric default 0,
  other_deductions numeric default 0,
  remarks text,
  branch text,
  created_at timestamp with time zone default now()
);

create table public.payroll_lockdown (
  id uuid default uuid_generate_v4() not null,
  month_year text not null,
  locked_at timestamp with time zone default now(),
  locked_by uuid
);

create table public.payroll_runs (
  id uuid default gen_random_uuid() not null,
  month_year text not null,
  is_locked boolean default false,
  data jsonb not null,
  created_at timestamp with time zone default now()
);

create table public.profile_update_requests (
  id uuid default gen_random_uuid() not null,
  user_id uuid,
  employee_name text,
  employee_id text,
  request_data jsonb not null,
  reason text,
  status text default 'Pending'::text,
  created_at timestamp with time zone default now()
);

create table public.profiles (
  id uuid not null,
  full_name text not null,
  phone_number text,
  employee_id text,
  job_title text,
  branch text,
  department text,
  joining_date date,
  ctc_amount numeric(12,2),
  bank_account text,
  ifsc_code text,
  device_fingerprint text,
  created_at timestamp with time zone default now(),
  updated_at timestamp with time zone default now(),
  role text default 'Employee'::text,
  allow_remote_punch boolean default false,
  status text default 'active'::text,
  background_verified boolean default false,
  bank_account_details text,
  pan_no text,
  uan_no text,
  pf_no text,
  esi_no text,
  pf_enabled boolean default false,
  esi_enabled boolean default false,
  bank_name text,
  bank_ifsc text,
  salary_type text default 'Monthly'::text,
  professional_tax_applicable boolean default true,
  multiple_branches text[] default '{}'::text[],
  needs_password_reset boolean default true,
  employee_categories text[] default '{}'::text[],
  weekly_off_day integer default 0,
  opening_leave_balance numeric default 0,
  opening_leave_balance_date date,
  overtime_applicable boolean default false,
  overtime_hourly_rate numeric(10,2) default 0,
  weekly_off_day_2 integer default '-1'::integer,
  petrol_allowance_rate numeric(10,2) default 3.75,
  field_visit_enabled boolean default false,
  field_visit_allowance_eligible boolean default false,
  field_visit_start_lat double precision,
  field_visit_start_lng double precision,
  current_latitude double precision,
  current_longitude double precision,
  last_location_update timestamp with time zone,
  date_of_leaving date,
  is_active boolean default true
);

create table public.punch_override_requests (
  id uuid default gen_random_uuid() not null,
  attendance_id uuid,
  requested_by uuid,
  new_timestamp timestamp with time zone not null,
  new_status text not null,
  reason text,
  status text default 'Pending'::text,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  resolved_at timestamp with time zone,
  resolved_by uuid
);

create table public.qc_logs (
  id uuid default gen_random_uuid() not null,
  mo_id character varying(50) not null,
  stage character varying(100) not null,
  decision character varying(50) not null,
  image_url text,
  deviation_notes text,
  logged_by uuid,
  created_at timestamp with time zone default now()
);

create table public.reimbursements (
  id uuid default uuid_generate_v4() not null,
  user_id uuid,
  visit_id uuid,
  title text not null,
  amount numeric(10,2) not null,
  category text not null,
  description text,
  receipt_url text,
  status text default 'Pending'::text,
  admin_note text,
  approved_at timestamp with time zone,
  created_at timestamp with time zone default now()
);

create table public.user_odoo_settings (
  user_id uuid not null,
  odoo_username text not null,
  odoo_api_key text not null,
  updated_at timestamp with time zone default now()
);

alter sequence public.audit_logs_id_seq owned by public.audit_logs.id;

-- ───────────────────────── Keys and checks ─────────────────────────

alter table only public.attendance add constraint attendance_pkey PRIMARY KEY (id);
alter table only public.attendance add constraint attendance_status_check CHECK ((status = ANY (ARRAY['Present'::text, 'Late'::text, 'Early Leaving'::text, 'Half Day'::text, 'Absent'::text])));
alter table only public.attendance add constraint attendance_type_check CHECK ((type = ANY (ARRAY['In'::text, 'Out'::text])));
alter table only public.attendance_corrections add constraint attendance_corrections_pkey PRIMARY KEY (id);
alter table only public.attendance_corrections add constraint attendance_corrections_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'approved'::text, 'rejected'::text])));
alter table only public.audit_logs add constraint audit_logs_pkey PRIMARY KEY (id);
alter table only public.branches add constraint branches_name_key UNIQUE (name);
alter table only public.branches add constraint branches_pkey PRIMARY KEY (id);
alter table only public.company_settings add constraint company_settings_pkey PRIMARY KEY (id);
alter table only public.date_notes add constraint date_notes_pkey PRIMARY KEY (id);
alter table only public.employee_notes add constraint employee_notes_pkey PRIMARY KEY (id);
alter table only public.engine_state add constraint engine_state_id_check CHECK ((id = 1));
alter table only public.engine_state add constraint engine_state_pkey PRIMARY KEY (id);
alter table only public.field_expenses add constraint field_expenses_pkey PRIMARY KEY (id);
alter table only public.field_visit_logs add constraint field_visit_logs_pkey PRIMARY KEY (id);
alter table only public.field_visits add constraint field_visits_pkey PRIMARY KEY (id);
alter table only public.franchise_leads add constraint franchise_leads_pkey PRIMARY KEY (id);
alter table only public.holiday_requests add constraint holiday_requests_pkey PRIMARY KEY (id);
alter table only public.holiday_requests add constraint holiday_requests_status_check CHECK ((status = ANY (ARRAY['Pending'::text, 'Approved'::text, 'Rejected'::text])));
alter table only public.holiday_requests add constraint holiday_requests_type_check CHECK ((type = ANY (ARRAY['National'::text, 'Regional'::text, 'Optional'::text])));
alter table only public.holidays add constraint holidays_date_key UNIQUE (date);
alter table only public.holidays add constraint holidays_pkey PRIMARY KEY (id);
alter table only public.holidays add constraint holidays_type_check CHECK ((type = ANY (ARRAY['National'::text, 'Regional'::text, 'Optional'::text])));
alter table only public.leave_balances add constraint leave_balances_pkey PRIMARY KEY (id);
alter table only public.leave_balances add constraint leave_balances_user_id_year_key UNIQUE (user_id, year);
alter table only public.leave_quotas add constraint leave_quotas_pkey PRIMARY KEY (id);
alter table only public.leave_quotas add constraint leave_quotas_user_id_year_key UNIQUE (user_id, year);
alter table only public.leave_requests add constraint leave_requests_leave_type_check CHECK ((leave_type = ANY (ARRAY['PL'::text, 'SL'::text, 'CL'::text, 'Unpaid'::text, 'Sick Leave'::text, 'Privileged Leave'::text, 'Casual Leave'::text, 'Statutory'::text, 'Medical'::text])));
alter table only public.leave_requests add constraint leave_requests_pkey PRIMARY KEY (id);
alter table only public.leave_requests add constraint leave_requests_status_check CHECK ((status = ANY (ARRAY['Pending'::text, 'Approved'::text, 'Rejected'::text])));
alter table only public.leaves add constraint leaves_pkey PRIMARY KEY (id);
alter table only public.leaves add constraint leaves_user_id_key UNIQUE (user_id);
alter table only public.loan_schedules add constraint loan_schedules_pkey PRIMARY KEY (id);
alter table only public.loans add constraint loans_pkey PRIMARY KEY (id);
alter table only public.loans add constraint loans_type_check CHECK ((type = ANY (ARRAY['Disbursement'::text, 'Credit'::text, 'Balance Correction'::text, 'EMI'::text, 'Loan'::text])));
alter table only public.manual_punch_requests add constraint manual_punch_requests_action_type_check CHECK ((action_type = ANY (ARRAY['ADD'::text, 'UPDATE'::text, 'DELETE'::text])));
alter table only public.manual_punch_requests add constraint manual_punch_requests_pkey PRIMARY KEY (id);
alter table only public.manual_punch_requests add constraint manual_punch_requests_status_check CHECK ((status = ANY (ARRAY['Pending'::text, 'Approved'::text, 'Rejected'::text])));
alter table only public.manufacturing_orders add constraint manufacturing_orders_mo_id_key UNIQUE (mo_id);
alter table only public.manufacturing_orders add constraint manufacturing_orders_pkey PRIMARY KEY (id);
alter table only public.notifications add constraint notifications_pkey PRIMARY KEY (id);
alter table only public.odoo_settings add constraint odoo_settings_pkey PRIMARY KEY (id);
alter table only public.password_reset_requests add constraint password_reset_requests_pkey PRIMARY KEY (id);
alter table only public.password_reset_requests add constraint password_reset_requests_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'approved'::text, 'rejected'::text])));
alter table only public.payroll_adjustments add constraint payroll_adjustments_pkey PRIMARY KEY (id);
alter table only public.payroll_adjustments add constraint payroll_adjustments_profile_id_month_year_key UNIQUE (profile_id, month_year);
alter table only public.payroll_lockdown add constraint payroll_lockdown_month_year_key UNIQUE (month_year);
alter table only public.payroll_lockdown add constraint payroll_lockdown_pkey PRIMARY KEY (id);
alter table only public.payroll_runs add constraint payroll_runs_month_year_key UNIQUE (month_year);
alter table only public.payroll_runs add constraint payroll_runs_pkey PRIMARY KEY (id);
alter table only public.profile_update_requests add constraint profile_update_requests_pkey PRIMARY KEY (id);
alter table only public.profile_update_requests add constraint profile_update_requests_status_check CHECK ((status = ANY (ARRAY['Pending'::text, 'Approved'::text, 'Rejected'::text])));
alter table only public.profiles add constraint profiles_employee_id_key UNIQUE (employee_id);
alter table only public.profiles add constraint profiles_pkey PRIMARY KEY (id);
alter table only public.punch_override_requests add constraint punch_override_requests_pkey PRIMARY KEY (id);
alter table only public.qc_logs add constraint qc_logs_pkey PRIMARY KEY (id);
alter table only public.reimbursements add constraint reimbursements_pkey PRIMARY KEY (id);
alter table only public.user_odoo_settings add constraint user_odoo_settings_pkey PRIMARY KEY (user_id);

-- ───────────────────────── Foreign keys ─────────────────────────

alter table only public.attendance add constraint attendance_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
alter table only public.attendance_corrections add constraint attendance_corrections_attendance_id_fkey FOREIGN KEY (attendance_id) REFERENCES attendance(id) ON DELETE CASCADE;
alter table only public.attendance_corrections add constraint attendance_corrections_profile_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
alter table only public.audit_logs add constraint audit_logs_admin_id_fkey FOREIGN KEY (admin_id) REFERENCES auth.users(id);
alter table only public.audit_logs add constraint audit_logs_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES auth.users(id);
alter table only public.date_notes add constraint date_notes_author_id_fkey FOREIGN KEY (author_id) REFERENCES profiles(id);
alter table only public.date_notes add constraint date_notes_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
alter table only public.employee_notes add constraint employee_notes_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id);
alter table only public.field_expenses add constraint field_expenses_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id);
alter table only public.field_expenses add constraint field_expenses_visit_id_fkey FOREIGN KEY (visit_id) REFERENCES field_visits(id);
alter table only public.field_visit_logs add constraint field_visit_logs_visit_id_fkey FOREIGN KEY (visit_id) REFERENCES field_visits(id) ON DELETE CASCADE;
alter table only public.field_visits add constraint field_visits_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id);
alter table only public.holiday_requests add constraint holiday_requests_admin_id_fkey FOREIGN KEY (admin_id) REFERENCES auth.users(id);
alter table only public.leave_balances add constraint leave_balances_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id);
alter table only public.leave_quotas add constraint leave_quotas_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
alter table only public.leave_requests add constraint leave_requests_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
alter table only public.leaves add constraint leaves_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
alter table only public.loan_schedules add constraint loan_schedules_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
alter table only public.loans add constraint loans_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
alter table only public.manual_punch_requests add constraint manual_punch_requests_admin_id_fkey FOREIGN KEY (admin_id) REFERENCES auth.users(id);
alter table only public.manual_punch_requests add constraint manual_punch_requests_target_attendance_id_fkey FOREIGN KEY (target_attendance_id) REFERENCES attendance(id) ON DELETE SET NULL;
alter table only public.manual_punch_requests add constraint manual_punch_requests_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
alter table only public.notifications add constraint notifications_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
alter table only public.payroll_adjustments add constraint payroll_adjustments_profile_id_fkey FOREIGN KEY (profile_id) REFERENCES profiles(id) ON DELETE CASCADE;
alter table only public.payroll_lockdown add constraint payroll_lockdown_locked_by_fkey FOREIGN KEY (locked_by) REFERENCES auth.users(id);
alter table only public.profile_update_requests add constraint profile_update_requests_user_id_fkey FOREIGN KEY (user_id) REFERENCES profiles(id) ON DELETE CASCADE;
alter table only public.profiles add constraint profiles_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE;
alter table only public.punch_override_requests add constraint punch_override_requests_attendance_id_fkey FOREIGN KEY (attendance_id) REFERENCES attendance(id) ON DELETE CASCADE;
alter table only public.punch_override_requests add constraint punch_override_requests_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES profiles(id) ON DELETE SET NULL;
alter table only public.punch_override_requests add constraint punch_override_requests_resolved_by_fkey FOREIGN KEY (resolved_by) REFERENCES profiles(id) ON DELETE SET NULL;
alter table only public.qc_logs add constraint qc_logs_logged_by_fkey FOREIGN KEY (logged_by) REFERENCES auth.users(id);
alter table only public.qc_logs add constraint qc_logs_mo_id_fkey FOREIGN KEY (mo_id) REFERENCES manufacturing_orders(mo_id) ON DELETE CASCADE;
alter table only public.reimbursements add constraint reimbursements_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id);
alter table only public.reimbursements add constraint reimbursements_visit_id_fkey FOREIGN KEY (visit_id) REFERENCES field_visits(id);
alter table only public.user_odoo_settings add constraint user_odoo_settings_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;

-- ───────────────────────── Indexes ─────────────────────────

CREATE INDEX idx_audit_logs_admin ON public.audit_logs USING btree (admin_id);
CREATE INDEX idx_audit_logs_tag_time ON public.audit_logs USING btree (event_tag, created_at DESC);
CREATE INDEX idx_audit_logs_timestamp ON public.audit_logs USING btree ("timestamp" DESC);
CREATE INDEX idx_profiles_employee_categories ON public.profiles USING gin (employee_categories);

-- ───────────────────────── Triggers ─────────────────────────

CREATE TRIGGER on_correction_approved AFTER UPDATE OF status ON public.attendance_corrections FOR EACH ROW EXECUTE FUNCTION sync_attendance_correction();
CREATE TRIGGER trigger_apply_correction AFTER UPDATE OF status ON public.attendance_corrections FOR EACH ROW WHEN (((old.status = 'Pending'::text) AND (new.status = 'Approved'::text))) EXECUTE FUNCTION apply_attendance_correction();
CREATE TRIGGER tr_notify_date_note AFTER INSERT ON public.date_notes FOR EACH ROW EXECUTE FUNCTION notify_admin_on_date_note();
CREATE TRIGGER on_auth_user_created AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION handle_new_user();

-- ───────────────────────── Row level security (as on live) ─────────────────────────
-- Note: live has RLS OFF on engine_state, odoo_settings, payroll_runs, profile_update_requests.
-- Mirrored here unchanged; to be fixed separately (see security notes).

alter table public.attendance enable row level security;
alter table public.attendance_corrections enable row level security;
alter table public.audit_logs enable row level security;
alter table public.branches enable row level security;
alter table public.company_settings enable row level security;
alter table public.date_notes enable row level security;
alter table public.employee_notes enable row level security;
alter table public.field_expenses enable row level security;
alter table public.field_visit_logs enable row level security;
alter table public.field_visits enable row level security;
alter table public.franchise_leads enable row level security;
alter table public.holiday_requests enable row level security;
alter table public.holidays enable row level security;
alter table public.leave_balances enable row level security;
alter table public.leave_quotas enable row level security;
alter table public.leave_quotas_backup_20261212_v3 enable row level security;
alter table public.leave_requests enable row level security;
alter table public.leaves enable row level security;
alter table public.loan_schedules enable row level security;
alter table public.loans enable row level security;
alter table public.manual_punch_requests enable row level security;
alter table public.manufacturing_orders enable row level security;
alter table public.notifications enable row level security;
alter table public.password_reset_requests enable row level security;
alter table public.payroll_adjustments enable row level security;
alter table public.payroll_lockdown enable row level security;
alter table public.punch_override_requests enable row level security;
alter table public.qc_logs enable row level security;
alter table public.reimbursements enable row level security;
alter table public.user_odoo_settings enable row level security;

-- ───────────────────────── Policies ─────────────────────────

create policy "Attendance Insert Ownership" on public.attendance as permissive for insert to public with check ((auth.uid() = user_id));
create policy "Attendance Select All" on public.attendance as permissive for select to public using ((auth.role() = 'authenticated'::text));
create policy "Attendance Update Admin" on public.attendance as permissive for update to public using ((auth.role() = 'authenticated'::text));
create policy "Admins have full access to corrections" on public.attendance_corrections as permissive for all to authenticated using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'Admin'::text)))));
create policy "Admins can read audit_logs" on public.audit_logs as permissive for select to public using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = ANY (ARRAY['Admin'::text, 'Super Admin'::text]))))));
create policy "Branches Admin Manage" on public.branches as permissive for all to public using (is_admin(auth.uid()));
create policy "Branches Staff Read" on public.branches as permissive for select to public using ((auth.role() = 'authenticated'::text));
create policy "Admins can manage settings" on public.company_settings as permissive for all to public using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = ANY (ARRAY['Super Admin'::text, 'Admin'::text]))))));
create policy "Everyone can view settings" on public.company_settings as permissive for select to public using (true);
create policy "Authors can update their own notes" on public.date_notes as permissive for update to public using ((auth.uid() = author_id));
create policy "Users can view their own date notes" on public.date_notes as permissive for select to public using (((auth.uid() = user_id) OR is_admin(auth.uid())));
create policy "Users/Admins can insert date notes" on public.date_notes as permissive for insert to public with check ((auth.uid() = author_id));
create policy "Users manage own notes" on public.employee_notes as permissive for all to public using ((auth.uid() = user_id));
create policy "Admins view all logs" on public.field_visit_logs as permissive for select to public using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = ANY (ARRAY['Admin'::text, 'Super Admin'::text]))))));
create policy "Users can add own visit logs" on public.field_visit_logs as permissive for insert to public with check ((EXISTS ( SELECT 1
   FROM field_visits
  WHERE ((field_visits.id = field_visit_logs.visit_id) AND (field_visits.user_id = auth.uid())))));
create policy "Users can view own visit logs" on public.field_visit_logs as permissive for select to public using ((EXISTS ( SELECT 1
   FROM field_visits
  WHERE ((field_visits.id = field_visit_logs.visit_id) AND (field_visits.user_id = auth.uid())))));
create policy "Admins view all field data" on public.field_visits as permissive for select to public using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = ANY (ARRAY['Admin'::text, 'Super Admin'::text]))))));
create policy "Users can manage own visits" on public.field_visits as permissive for all to public using ((auth.uid() = user_id));
create policy "Users can view own visits" on public.field_visits as permissive for select to public using ((auth.uid() = user_id));
create policy "Allow anonymous inserts to franchise leads" on public.franchise_leads as permissive for insert to public with check (true);
create policy "Allow authenticated to read franchise leads" on public.franchise_leads as permissive for select to authenticated using (true);
create policy "Admins can manage holiday requests" on public.holiday_requests as permissive for all to public using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = ANY (ARRAY['Admin'::text, 'Super Admin'::text]))))));
create policy "Anyone can view holidays" on public.holidays as permissive for select to public using (true);
create policy "Super Admins can manage holidays" on public.holidays as permissive for all to public using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'Super Admin'::text)))));
create policy "Admins manage balances" on public.leave_balances as permissive for all to public using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = ANY (ARRAY['Admin'::text, 'Super Admin'::text]))))));
create policy "Users can view own balances" on public.leave_balances as permissive for select to public using ((auth.uid() = user_id));
create policy "Admins can manage all quotas" on public.leave_quotas as permissive for all to public using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = ANY (ARRAY['Super Admin'::text, 'Branch Admin'::text, 'Admin'::text])))))) with check ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = ANY (ARRAY['Super Admin'::text, 'Branch Admin'::text, 'Admin'::text]))))));
create policy "Users can view their own quotas" on public.leave_quotas as permissive for select to public using ((auth.uid() = user_id));
create policy "Admins can manage all leave requests" on public.leave_requests as permissive for all to public using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = ANY (ARRAY['Super Admin'::text, 'Branch Admin'::text, 'Attendance Manager'::text, 'Advanced Attendance Manager'::text]))))));
create policy "Employees can insert own leave requests" on public.leave_requests as permissive for insert to public with check ((auth.uid() = user_id));
create policy "Employees can view own leave requests" on public.leave_requests as permissive for select to public using ((auth.uid() = user_id));
create policy "Global Access for Authenticated" on public.leave_requests as permissive for all to public using ((auth.role() = 'authenticated'::text));
create policy "Leave Requests Access" on public.leave_requests as permissive for all to public using (((auth.uid() = user_id) OR is_admin(auth.uid())));
create policy "Global Access for Authenticated" on public.leaves as permissive for all to public using ((auth.role() = 'authenticated'::text));
create policy "Leaves Read Access" on public.leaves as permissive for select to public using (((auth.uid() = user_id) OR is_admin(auth.uid())));
create policy "Admins can manage loan schedules" on public.loan_schedules as permissive for all to public using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = ANY (ARRAY['Admin'::text, 'Super Admin'::text]))))));
create policy "Users can view their own loan schedules" on public.loan_schedules as permissive for select to public using ((auth.uid() = user_id));
create policy "Admins can manage loans" on public.loans as permissive for all to public using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = ANY (ARRAY['Admin'::text, 'Super Admin'::text]))))));
create policy "Loans Access" on public.loans as permissive for all to public using (((auth.uid() = user_id) OR is_admin(auth.uid())));
create policy "Users can view their own loans" on public.loans as permissive for select to public using ((auth.uid() = user_id));
create policy "Admins can manage manual punch requests" on public.manual_punch_requests as permissive for all to public using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = ANY (ARRAY['Admin'::text, 'Super Admin'::text]))))));
create policy "Users can view their own manual punch requests" on public.manual_punch_requests as permissive for select to public using ((auth.uid() = user_id));
create policy "Allow authenticated users full access to MOs" on public.manufacturing_orders as permissive for all to authenticated using (true) with check (true);
create policy "Users can manage their own notifications" on public.notifications as permissive for all to public using ((auth.uid() = user_id));
create policy "Users can update own notifications" on public.notifications as permissive for update to public using ((auth.uid() = user_id));
create policy "Users can view own notifications" on public.notifications as permissive for select to public using ((auth.uid() = user_id));
create policy "Admins can update reset requests" on public.password_reset_requests as permissive for update to public using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = ANY (ARRAY['Admin'::text, 'Super Admin'::text]))))));
create policy "Admins can view reset requests" on public.password_reset_requests as permissive for select to public using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = ANY (ARRAY['Admin'::text, 'Super Admin'::text]))))));
create policy "Public can insert reset requests" on public.password_reset_requests as permissive for insert to public with check (true);
create policy "Admins have full access to payroll adjustments" on public.payroll_adjustments as permissive for all to authenticated using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'Admin'::text)))));
create policy "Admins manage lockdown" on public.payroll_lockdown as permissive for all to public using ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = ANY (ARRAY['Admin'::text, 'Super Admin'::text]))))));
create policy "Anyone can view lockdown" on public.payroll_lockdown as permissive for select to public using (true);
create policy "Profiles Admin Insert" on public.profiles as permissive for insert to public with check (is_admin(auth.uid()));
create policy "Profiles Manage Access" on public.profiles as permissive for all to public using (((auth.uid() = id) OR is_admin(auth.uid())));
create policy "Profiles Read Access" on public.profiles as permissive for select to public using ((auth.role() = 'authenticated'::text));
create policy "Allow authenticated users to insert punch override requests" on public.punch_override_requests as permissive for insert to public with check ((auth.role() = 'authenticated'::text));
create policy "Allow authenticated users to read punch override requests" on public.punch_override_requests as permissive for select to public using ((auth.role() = 'authenticated'::text));
create policy "Allow authenticated users to update punch override requests" on public.punch_override_requests as permissive for update to public using ((auth.role() = 'authenticated'::text));
create policy "Allow authenticated users to read/insert QC logs" on public.qc_logs as permissive for all to authenticated using (true) with check (true);
create policy "Users can manage their own Odoo settings" on public.user_odoo_settings as permissive for all to public using ((auth.uid() = user_id));
create policy "Auth Upload" on storage.objects as permissive for insert to public with check (((bucket_id = 'selfies'::text) AND (auth.role() = 'authenticated'::text)));
create policy "Public Access" on storage.objects as permissive for select to public using ((bucket_id = 'selfies'::text));

-- ───────────────────────── Grants (as on live) ─────────────────────────
-- Live grants every privilege on every public table and sequence, and EXECUTE on every
-- public function, to anon, authenticated and service_role (the Supabase default).
-- Written as one loop instead of 216 identical lines; the result is the same.

do $$
declare r record;
begin
  for r in select c.relname, c.relkind from pg_class c
           where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'S') loop
    if r.relkind = 'S' then
      execute format('revoke all on sequence public.%I from anon, authenticated, service_role', r.relname);
      execute format('grant select, update, usage on sequence public.%I to anon, authenticated, service_role', r.relname);
    else
      execute format('revoke all on table public.%I from anon, authenticated, service_role', r.relname);
      execute format('grant all on table public.%I to anon, authenticated, service_role', r.relname);
    end if;
  end loop;
  for r in select p.oid::regprocedure as sig from pg_proc p
           where p.pronamespace = 'public'::regnamespace and p.prokind in ('f', 'p') loop
    execute format('grant execute on function %s to anon, authenticated, service_role', r.sig);
  end loop;
end $$;

-- ───────────────────────── Storage buckets (settings only, no files) ─────────────────────────

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values ('attendance-photos', 'attendance-photos', true, null, null) on conflict (id) do nothing;
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values ('selfies', 'selfies', true, null, null) on conflict (id) do nothing;
