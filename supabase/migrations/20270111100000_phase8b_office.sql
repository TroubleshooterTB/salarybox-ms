-- Phase 8b: Office and admin. Filing and renewal deadlines with proof, a document store with renewal reminders,
-- insurance policies and claims (alert when stock is worth more than the stock policy covers), the factory gate log,
-- approval cover while someone is away (their deputy gets exactly their approval rights, for those dates only),
-- the year-end checklist and year lock, problem reports from any screen, devices, the system health page, and a log
-- for "Ask the ERP". Additive only; SalaryBox tables are only read.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Module, role, settings, alerts, who is office staff
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_modules (code, department_code, name, description, sort) values
  ('office', 'management', 'Office and admin', 'Deadlines, documents, insurance, gate log, year end', 95)
on conflict (code) do nothing;

insert into public.role_templates (code, name, department_code, user_type) values ('security_guard', 'Security Guard', 'operations', 'staff')
on conflict (code) do nothing;

insert into public.role_template_permissions (role_template_id, module_code, action, scope)
select rt.id, 'office', a.action, a.scope
from public.role_templates rt
join (values
  ('admin_exec', 'view', 'all'), ('admin_exec', 'create', 'all'), ('admin_exec', 'edit', 'all'),
  ('factory_admin', 'view', 'all'), ('factory_admin', 'create', 'all'), ('factory_admin', 'edit', 'all'),
  ('accountant', 'view', 'all'), ('accountant', 'edit', 'all'),
  ('hr_manager', 'view', 'all'), ('hr_manager', 'edit', 'all'),
  ('om', 'view', 'all'),
  ('security_guard', 'create', 'plant'), ('stores_keeper', 'create', 'plant'), ('factory_manager', 'create', 'plant'),
  ('gm', 'view', 'all'), ('gm', 'create', 'all'), ('gm', 'edit', 'all'), ('gm', 'approve', 'all'),
  ('md', 'view', 'all'), ('md', 'approve', 'all')
) as a(code, action, scope) on a.code = rt.code
on conflict do nothing;

insert into public.os_feature_flags (key, name, description) values
  ('module_office', 'Office and admin', 'Deadlines, documents, insurance, gate log, approval cover, year end')
on conflict (key) do nothing;

insert into public.os_settings (key, value, description) values
  ('office.remind_days', '[7, 3, 1]', 'Days before a filing deadline to remind its owner'),
  ('office.renew_days', '[30, 15, 7]', 'Days before a document or policy expires to remind its owner'),
  ('office.year_end_items', '["Full physical stock count done and differences posted","Balance confirmations sent to partners and vendors","Replies to balance confirmations checked","Open orders and goods on the way listed at 31 March","Delivered but not invoiced list sent to the CA","Received but not billed list sent to the CA","Fixed assets and company items checked","CA has signed off the year"]', 'Year-end checklist'),
  ('devices.required', 'false', 'When true, staff can use the ERP only on devices the Super Admin has approved'),
  ('ai.ask', '{"model": "claude-opus-5-5", "effort": "low", "enabled": true, "daily_limit": 200, "per_user_daily": 30}', 'Ask the ERP: model and daily limits'),
  ('help.articles', '[{"q":"How do I ask for a letter?","a":"Open My page, choose the letter under Letters, write what it is for and tap Ask HR."},{"q":"How do I report a problem?","a":"Tap Report a problem at the bottom of the menu, write what went wrong and add a screenshot if you can."},{"q":"Who approves when my manager is away?","a":"Their deputy, for the days they are away. You will see who in the alert."}]', 'Short how-to answers used by Ask the ERP')
on conflict (key) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('office.deadline', 'office', 'Filing deadline', 'A filing or payment deadline is coming up', false, 180),
  ('office.deadline_missed', 'office', 'Filing deadline missed', 'A filing or payment deadline has passed without being marked done', true, 181),
  ('office.renewal', 'office', 'Renewal due', 'A document or insurance policy expires soon', false, 182),
  ('office.underinsured', 'office', 'Stock worth more than insured', 'Stock value is above the stock policy''s sum insured', true, 183),
  ('office.returnable_late', 'office', 'Returnable item not back', 'An item that left the gate on a returnable pass is past its return date', false, 184),
  ('office.cover', 'office', 'Approval cover', 'You are covering someone''s approvals', false, 185),
  ('office.problem', 'studio.settings', 'Problem reported', 'Someone reported a problem from a screen', false, 186),
  ('office.device', 'studio.users', 'Device to approve', 'A new device is waiting for approval', false, 187),
  ('office.problem_reply', 'studio.settings', 'Reply to your problem report', 'Your problem report was fixed or answered', false, 188)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('office.deadline', 'owner', null, '{in_app,push}'),
  ('office.deadline_missed', 'owner', null, '{in_app,push}'), ('office.deadline_missed', 'role', 'gm', '{in_app,push,email}'),
  ('office.renewal', 'owner', null, '{in_app,push}'), ('office.renewal', 'role', 'admin_exec', '{in_app}'),
  ('office.underinsured', 'role', 'gm', '{in_app,push}'), ('office.underinsured', 'role', 'accountant', '{in_app}'),
  ('office.returnable_late', 'role', 'admin_exec', '{in_app}'), ('office.returnable_late', 'role', 'factory_admin', '{in_app}'),
  ('office.cover', 'owner', null, '{in_app,push}'),
  ('office.problem', 'role', 'gm', '{in_app}'), ('office.problem', 'role', 'developer', '{in_app}'),
  ('office.device', 'role', 'gm', '{in_app}'), ('office.problem_reply', 'owner', null, '{in_app,push}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

create or replace function public.os_office_staff()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_has_permission('office', 'edit') or public.os_is_top_exec());
$$;
create or replace function public.os_office_viewer()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_has_permission('office', 'view') or public.os_is_top_exec() or public.os_my_role_code() = 'ca_readonly');
$$;
create or replace function public.os_super_or_dev()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.is_super_admin(auth.uid()) or public.os_my_role_code() in ('gm', 'developer'));
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Filing and payment deadlines
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.compliance_rules (
  id uuid primary key default gen_random_uuid(),
  code text unique,
  title text not null,
  kind text not null default 'other' check (kind in ('gst', 'tds', 'pf', 'esi', 'pt', 'job_work', 'roc', 'income_tax', 'licence', 'other')),
  repeat text not null check (repeat in ('monthly', 'quarterly', 'half_yearly', 'yearly', 'once')),
  due_day int not null default 1 check (due_day between 1 and 31),    -- day of the month it falls due
  due_months int[] not null default '{}',                             -- for quarterly / half-yearly / yearly: which months (1–12)
  once_on date,
  owner_role text,                                                    -- role code (accountant, hr_manager, …)
  owner_id uuid references public.profiles(id) on delete set null,    -- a named person instead
  note text,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create table if not exists public.compliance_tasks (
  id uuid primary key default gen_random_uuid(),
  rule_id uuid references public.compliance_rules(id) on delete cascade,
  title text not null,
  period text,                                                        -- e.g. Nov 2026, Q3 2026-27
  due_on date not null,
  owner_id uuid references public.profiles(id) on delete set null,
  status text not null default 'open' check (status in ('open', 'done', 'not_needed')),
  done_at timestamptz, done_by uuid references public.profiles(id) on delete set null,
  reference text, proof_path text, note text,
  reminded int[] not null default '{}',
  created_at timestamptz not null default now(),
  unique (rule_id, due_on)
);
alter table public.compliance_rules enable row level security;
alter table public.compliance_tasks enable row level security;
revoke all on public.compliance_rules, public.compliance_tasks from anon, authenticated;

insert into public.compliance_rules (code, title, kind, repeat, due_day, due_months, owner_role, note) values
  ('gstr1', 'GSTR-1 (sales return)', 'gst', 'monthly', 11, '{}', 'accountant', 'From the CA pack sales register'),
  ('gstr3b', 'GSTR-3B and GST payment', 'gst', 'monthly', 20, '{}', 'accountant', null),
  ('tds_pay', 'TDS payment (challan 281)', 'tds', 'monthly', 7, '{}', 'accountant', 'TDS deducted on bills last month'),
  ('pf', 'PF payment and ECR', 'pf', 'monthly', 15, '{}', 'hr_manager', 'From SalaryBox payroll'),
  ('esi', 'ESI payment', 'esi', 'monthly', 15, '{}', 'hr_manager', 'From SalaryBox payroll'),
  ('pt', 'Professional tax (Maharashtra)', 'pt', 'monthly', 30, '{}', 'hr_manager', null),
  ('tds_q', 'TDS return (24Q / 26Q)', 'tds', 'quarterly', 31, '{1,5,7,10}', 'accountant', 'Q4 is due 31 May'),
  ('itc04', 'ITC-04 (goods sent for job work)', 'job_work', 'half_yearly', 25, '{4,10}', 'accountant', 'From the outside-work challans'),
  ('aoc4', 'AOC-4 (financial statements to ROC)', 'roc', 'yearly', 29, '{10}', 'accountant', 'With the CA'),
  ('mgt7', 'MGT-7 (annual return to ROC)', 'roc', 'yearly', 28, '{11}', 'accountant', 'With the CA'),
  ('itr', 'Company income tax return', 'income_tax', 'yearly', 31, '{10}', 'accountant', 'With the CA')
on conflict (code) do nothing;

-- Next due date of a rule on or after a day (due day capped at the month's last day).
create or replace function public.os_compliance_next(r public.compliance_rules, p_from date)
returns date language plpgsql immutable as $$
declare m date := date_trunc('month', p_from)::date; d date; i int := 0;
begin
  if r.repeat = 'once' then return case when r.once_on >= p_from then r.once_on end; end if;
  while i < 25 loop
    if r.repeat = 'monthly' or extract(month from m)::int = any(r.due_months) then
      d := least(m + (r.due_day - 1), (m + interval '1 month' - interval '1 day')::date);
      if d >= p_from then return d; end if;
    end if;
    m := (m + interval '1 month')::date; i := i + 1;
  end loop;
  return null;
end;
$$;

create or replace function public.os_compliance_owner(r public.compliance_rules)
returns uuid language sql stable security definer set search_path = public as $$
  select coalesce(r.owner_id, (select ua.user_id from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
                               where rt.code = r.owner_role and ua.is_active order by ua.user_id limit 1));
$$;

-- Make the tasks for the next 45 days (sweep, or on saving a rule).
create or replace function public.os_compliance_plan()
returns int language plpgsql security definer set search_path = public as $$
declare r public.compliance_rules; d date; n int := 0; c int;
begin
  for r in select * from public.compliance_rules where active loop
    d := public.os_compliance_next(r, public.os_today() - 31);
    while d is not null and d <= public.os_today() + 45 loop
      insert into public.compliance_tasks (rule_id, title, period, due_on, owner_id)
      values (r.id, r.title, case when r.repeat = 'monthly' then to_char(d - interval '1 month', 'Mon YYYY') when r.repeat = 'yearly' then 'FY ' || public.os_fy_of((d - interval '8 months')::date) else 'due ' || to_char(d, 'Mon YYYY') end, d, public.os_compliance_owner(r))
      on conflict (rule_id, due_on) do nothing;
      get diagnostics c = row_count; n := n + c;
      d := public.os_compliance_next(r, d + 1);
    end loop;
  end loop;
  return n;
end;
$$;

create or replace function public.os_compliance_rule_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_office_staff() then raise exception 'Only office staff keep the deadlines' using errcode = '42501'; end if;
  if nullif(btrim(p->>'title'), '') is null then raise exception 'Name the deadline'; end if;
  if coalesce(p->>'repeat', '') not in ('monthly', 'quarterly', 'half_yearly', 'yearly', 'once') then raise exception 'Pick how often'; end if;
  if p->>'repeat' = 'once' and nullif(p->>'once_on', '') is null then raise exception 'Pick the date'; end if;
  if p->>'repeat' in ('quarterly', 'half_yearly', 'yearly') and coalesce(jsonb_array_length(p->'due_months'), 0) = 0 then raise exception 'Pick the months it falls due'; end if;
  if v_id is null then
    insert into public.compliance_rules (title, kind, repeat, due_day, due_months, once_on, owner_role, owner_id, note)
    values (btrim(p->>'title'), coalesce(nullif(p->>'kind', ''), 'other'), p->>'repeat', coalesce(nullif(p->>'due_day', '')::int, 1),
      coalesce((select array_agg(x::int) from jsonb_array_elements_text(p->'due_months') x), '{}'), nullif(p->>'once_on', '')::date,
      nullif(p->>'owner_role', ''), nullif(p->>'owner_id', '')::uuid, nullif(btrim(p->>'note'), ''))
    returning id into v_id;
  else
    update public.compliance_rules set title = btrim(p->>'title'), kind = coalesce(nullif(p->>'kind', ''), kind), repeat = p->>'repeat',
      due_day = coalesce(nullif(p->>'due_day', '')::int, due_day), due_months = coalesce((select array_agg(x::int) from jsonb_array_elements_text(p->'due_months') x), '{}'),
      once_on = nullif(p->>'once_on', '')::date, owner_role = nullif(p->>'owner_role', ''), owner_id = nullif(p->>'owner_id', '')::uuid,
      note = nullif(btrim(p->>'note'), ''), active = coalesce((p->>'active')::boolean, active)
    where id = v_id;
    delete from public.compliance_tasks where rule_id = v_id and status = 'open' and due_on > public.os_today();
  end if;
  perform public.os_compliance_plan();
  return v_id;
end;
$$;

-- Mark done (with the challan / acknowledgement number or a file) or not needed this time.
create or replace function public.os_compliance_done(p_id uuid, p_status text, p_reference text default null, p_proof text default null, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare t public.compliance_tasks;
begin
  select * into t from public.compliance_tasks where id = p_id;
  if t.id is null then raise exception 'Not found'; end if;
  if not (public.os_office_staff() or t.owner_id = auth.uid()) then raise exception 'Only the owner or office staff' using errcode = '42501'; end if;
  if p_status = 'done' and nullif(btrim(p_reference), '') is null and nullif(p_proof, '') is null then
    raise exception 'Add the challan or acknowledgement number, or attach the proof';
  end if;
  if p_status = 'not_needed' and nullif(btrim(p_note), '') is null then raise exception 'Say why it is not needed'; end if;
  if p_status not in ('done', 'not_needed', 'open') then raise exception 'Unknown status'; end if;
  update public.compliance_tasks set status = p_status, done_at = case when p_status = 'open' then null else now() end,
    done_by = case when p_status = 'open' then null else auth.uid() end, reference = coalesce(nullif(btrim(p_reference), ''), reference),
    proof_path = coalesce(nullif(p_proof, ''), proof_path), note = coalesce(nullif(btrim(p_note), ''), note)
  where id = p_id;
end;
$$;

create or replace view public.compliance_task_list as
select t.*, r.kind, r.repeat, r.note as rule_note, o.full_name as owner_name, d.full_name as done_by_name, (t.due_on - public.os_today()) as days_left
from public.compliance_tasks t left join public.compliance_rules r on r.id = t.rule_id
left join public.profiles o on o.id = t.owner_id left join public.profiles d on d.id = t.done_by
where public.os_office_viewer() or t.owner_id = auth.uid();

create or replace view public.compliance_rule_list as
select r.*, o.full_name as owner_name, rt.name as owner_role_name
from public.compliance_rules r left join public.profiles o on o.id = r.owner_id left join public.role_templates rt on rt.code = r.owner_role
where public.os_office_viewer();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Document store and insurance
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.vault_documents (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  kind text not null default 'other' check (kind in ('lease', 'licence', 'registration', 'agreement', 'amc', 'trademark', 'certificate', 'other')),
  party text,
  number text,
  starts_on date, expires_on date,
  owner_id uuid references public.profiles(id) on delete set null,
  access text not null default 'office' check (access in ('office', 'management')),   -- management = GM/MD only
  file_path text,
  note text,
  reminded int[] not null default '{}',
  archived boolean not null default false,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.insurance_policies (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('fire', 'stock', 'transit', 'staff_accident', 'machinery', 'vehicle', 'liability', 'other')),
  insurer text not null,
  policy_no text not null,
  covers text,
  sum_insured numeric(14,2) not null check (sum_insured >= 0),
  premium numeric(12,2),
  starts_on date not null, ends_on date not null check (ends_on > starts_on),
  agent text,
  file_path text,
  owner_id uuid references public.profiles(id) on delete set null,
  reminded int[] not null default '{}',
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (insurer, policy_no)
);
create table if not exists public.insurance_claims (
  id uuid primary key default gen_random_uuid(),
  policy_id uuid not null references public.insurance_policies(id) on delete restrict,
  incident_on date not null,
  what text not null,
  loss_amount numeric(14,2) not null check (loss_amount >= 0),
  ticket_id uuid,                                    -- after-sales ticket for transit damage, when there is one
  order_id uuid references public.orders(id) on delete set null,
  status text not null default 'intimated' check (status in ('intimated', 'survey', 'documents', 'settled', 'rejected', 'withdrawn')),
  claim_no text,
  settled_amount numeric(14,2),
  note text,
  updated_at timestamptz not null default now(),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.vault_documents enable row level security;
alter table public.insurance_policies enable row level security;
alter table public.insurance_claims enable row level security;
revoke all on public.vault_documents, public.insurance_policies, public.insurance_claims from anon, authenticated;

create or replace function public.os_vault_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_office_staff() then raise exception 'Only office staff keep documents' using errcode = '42501'; end if;
  if nullif(btrim(p->>'title'), '') is null then raise exception 'Name the document'; end if;
  if coalesce(p->>'access', 'office') = 'management' and not public.os_is_top_exec() then raise exception 'Only the GM or MD can keep a management-only document' using errcode = '42501'; end if;
  if v_id is null then
    insert into public.vault_documents (title, kind, party, number, starts_on, expires_on, owner_id, access, file_path, note, created_by)
    values (btrim(p->>'title'), coalesce(nullif(p->>'kind', ''), 'other'), nullif(btrim(p->>'party'), ''), nullif(btrim(p->>'number'), ''),
      nullif(p->>'starts_on', '')::date, nullif(p->>'expires_on', '')::date, coalesce(nullif(p->>'owner_id', '')::uuid, auth.uid()),
      coalesce(nullif(p->>'access', ''), 'office'), nullif(p->>'file_path', ''), nullif(btrim(p->>'note'), ''), auth.uid())
    returning id into v_id;
  else
    update public.vault_documents set title = btrim(p->>'title'), kind = coalesce(nullif(p->>'kind', ''), kind), party = nullif(btrim(p->>'party'), ''),
      number = nullif(btrim(p->>'number'), ''), starts_on = nullif(p->>'starts_on', '')::date, expires_on = nullif(p->>'expires_on', '')::date,
      owner_id = coalesce(nullif(p->>'owner_id', '')::uuid, owner_id), file_path = coalesce(nullif(p->>'file_path', ''), file_path),
      note = nullif(btrim(p->>'note'), ''), archived = coalesce((p->>'archived')::boolean, archived),
      reminded = case when expires_on is distinct from nullif(p->>'expires_on', '')::date then '{}' else reminded end
    where id = v_id and (access = 'office' or public.os_is_top_exec());
  end if;
  return v_id;
end;
$$;

create or replace function public.os_policy_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_office_staff() then raise exception 'Only office staff keep policies' using errcode = '42501'; end if;
  if nullif(btrim(p->>'insurer'), '') is null or nullif(btrim(p->>'policy_no'), '') is null then raise exception 'Enter the insurer and policy number'; end if;
  if nullif(p->>'starts_on', '') is null or nullif(p->>'ends_on', '') is null or nullif(p->>'sum_insured', '') is null then raise exception 'Enter the dates and the sum insured'; end if;
  if v_id is null then
    insert into public.insurance_policies (kind, insurer, policy_no, covers, sum_insured, premium, starts_on, ends_on, agent, file_path, owner_id, created_by)
    values (coalesce(nullif(p->>'kind', ''), 'other'), btrim(p->>'insurer'), btrim(p->>'policy_no'), nullif(btrim(p->>'covers'), ''), (p->>'sum_insured')::numeric,
      nullif(p->>'premium', '')::numeric, (p->>'starts_on')::date, (p->>'ends_on')::date, nullif(btrim(p->>'agent'), ''), nullif(p->>'file_path', ''),
      coalesce(nullif(p->>'owner_id', '')::uuid, auth.uid()), auth.uid())
    returning id into v_id;
  else
    update public.insurance_policies set kind = coalesce(nullif(p->>'kind', ''), kind), insurer = btrim(p->>'insurer'), policy_no = btrim(p->>'policy_no'),
      covers = nullif(btrim(p->>'covers'), ''), sum_insured = (p->>'sum_insured')::numeric, premium = nullif(p->>'premium', '')::numeric,
      starts_on = (p->>'starts_on')::date, reminded = case when ends_on <> (p->>'ends_on')::date then '{}' else reminded end, ends_on = (p->>'ends_on')::date,
      agent = nullif(btrim(p->>'agent'), ''), file_path = coalesce(nullif(p->>'file_path', ''), file_path)
    where id = v_id;
  end if;
  return v_id;
exception when unique_violation then raise exception 'This policy number is already recorded';
end;
$$;

create or replace function public.os_claim_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_status text := coalesce(nullif(p->>'status', ''), 'intimated');
begin
  if not public.os_office_staff() then raise exception 'Only office staff handle claims' using errcode = '42501'; end if;
  if v_status = 'settled' and nullif(p->>'settled_amount', '') is null then raise exception 'Enter the amount the insurer paid'; end if;
  if v_id is null then
    if nullif(p->>'policy_id', '') is null or nullif(btrim(p->>'what'), '') is null or nullif(p->>'incident_on', '') is null then raise exception 'Pick the policy, the date and what happened'; end if;
    if not exists (select 1 from public.insurance_policies where id = (p->>'policy_id')::uuid and (p->>'incident_on')::date between starts_on and ends_on) then
      raise exception 'The policy was not running on that date';
    end if;
    insert into public.insurance_claims (policy_id, incident_on, what, loss_amount, ticket_id, order_id, status, claim_no, note, created_by)
    values ((p->>'policy_id')::uuid, (p->>'incident_on')::date, btrim(p->>'what'), coalesce(nullif(p->>'loss_amount', '')::numeric, 0),
      nullif(p->>'ticket_id', '')::uuid, nullif(p->>'order_id', '')::uuid, v_status, nullif(btrim(p->>'claim_no'), ''), nullif(btrim(p->>'note'), ''), auth.uid())
    returning id into v_id;
  else
    update public.insurance_claims set status = v_status, claim_no = coalesce(nullif(btrim(p->>'claim_no'), ''), claim_no),
      settled_amount = coalesce(nullif(p->>'settled_amount', '')::numeric, settled_amount), note = coalesce(nullif(btrim(p->>'note'), ''), note), updated_at = now()
    where id = v_id;
  end if;
  return v_id;
end;
$$;

-- Stock at average buying price against the running stock policies.
create or replace function public.os_stock_cover()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'stock_value', (select round(coalesce(sum(s.qty * coalesce(c.avg_cost, 0)), 0)) from public.stock_on_hand s left join public.stock_item_costs c on c.item_id = s.item_id),
    'sum_insured', (select coalesce(sum(sum_insured), 0) from public.insurance_policies where kind = 'stock' and public.os_today() between starts_on and ends_on));
$$;

create or replace view public.vault_document_list as
select d.*, o.full_name as owner_name, (d.expires_on - public.os_today()) as days_left
from public.vault_documents d left join public.profiles o on o.id = d.owner_id
where public.os_office_viewer() and (d.access = 'office' or public.os_is_top_exec());

create or replace view public.insurance_policy_list as
select p.*, o.full_name as owner_name, (p.ends_on - public.os_today()) as days_left,
       public.os_today() between p.starts_on and p.ends_on as running,
       (select count(*) from public.insurance_claims c where c.policy_id = p.id and c.status not in ('settled', 'rejected', 'withdrawn')) as open_claims
from public.insurance_policies p left join public.profiles o on o.id = p.owner_id
where public.os_office_viewer();

create or replace view public.insurance_claim_list as
select c.*, p.insurer, p.policy_no, p.kind as policy_kind, o.number as order_number
from public.insurance_claims c join public.insurance_policies p on p.id = c.policy_id left join public.orders o on o.id = c.order_id
where public.os_office_viewer();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Factory gate log
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.gate_entries (
  id uuid primary key default gen_random_uuid(),
  plant_id uuid references public.plants(id) on delete set null,
  direction text not null check (direction in ('in', 'out')),
  kind text not null check (kind in ('visitor', 'vendor_vehicle', 'transporter', 'material', 'other')),
  name text not null,
  phone text,
  company text,
  vehicle_no text,
  meeting text,                                      -- whom they meet
  purpose text,
  reference text,                                    -- PO, challan, dispatch or gate pass number
  items text,
  returnable boolean not null default false,
  return_due date,
  returned_at timestamptz,
  photo_path text,
  at timestamptz not null default now(),
  left_at timestamptz,
  reminded_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null
);
create index if not exists gate_entries_at on public.gate_entries (at desc);
alter table public.gate_entries enable row level security;
revoke all on public.gate_entries from anon, authenticated;

create or replace function public.os_gate_can()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_has_permission('office', 'create') or public.os_is_top_exec());
$$;

create or replace function public.os_gate_add(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if not public.os_gate_can() then raise exception 'Only security, stores or admin record the gate' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Enter the name'; end if;
  if coalesce((p->>'returnable')::boolean, false) and nullif(p->>'return_due', '') is null then raise exception 'Enter when it comes back'; end if;
  insert into public.gate_entries (plant_id, direction, kind, name, phone, company, vehicle_no, meeting, purpose, reference, items, returnable, return_due, photo_path, created_by)
  values (coalesce(nullif(p->>'plant_id', '')::uuid, (select plant_ids[1] from public.user_access where user_id = auth.uid()), (select id from public.plants order by code limit 1)),
    coalesce(nullif(p->>'direction', ''), 'in'), coalesce(nullif(p->>'kind', ''), 'visitor'), btrim(p->>'name'), nullif(btrim(p->>'phone'), ''),
    nullif(btrim(p->>'company'), ''), nullif(upper(regexp_replace(coalesce(p->>'vehicle_no', ''), '\s', '', 'g')), ''), nullif(btrim(p->>'meeting'), ''),
    nullif(btrim(p->>'purpose'), ''), nullif(btrim(p->>'reference'), ''), nullif(btrim(p->>'items'), ''),
    coalesce((p->>'returnable')::boolean, false), nullif(p->>'return_due', '')::date, nullif(p->>'photo_path', ''), auth.uid())
  returning id into v_id;
  return v_id;
end;
$$;

-- left (visitor or vehicle went out) / returned (returnable item came back)
create or replace function public.os_gate_mark(p_id uuid, p_what text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_gate_can() then raise exception 'Only security, stores or admin' using errcode = '42501'; end if;
  if p_what = 'left' then update public.gate_entries set left_at = now() where id = p_id and left_at is null;
  elsif p_what = 'returned' then update public.gate_entries set returned_at = now() where id = p_id and returnable and returned_at is null;
  else raise exception 'Unknown step'; end if;
  if not found then raise exception 'Already marked'; end if;
end;
$$;

-- The guard sees today's entries; office staff see everything. Phone numbers only for office staff.
create or replace view public.gate_entry_list as
select g.id, g.plant_id, pl.name as plant_name, g.direction, g.kind, g.name,
       case when public.os_office_viewer() then g.phone else regexp_replace(coalesce(g.phone, ''), '\d(?=\d{4})', '•', 'g') end as phone,
       g.company, g.vehicle_no, g.meeting, g.purpose, g.reference, g.items, g.returnable, g.return_due, g.returned_at, g.photo_path, g.at, g.left_at,
       c.full_name as recorded_by
from public.gate_entries g left join public.plants pl on pl.id = g.plant_id left join public.profiles c on c.id = g.created_by
where public.os_office_viewer() or (public.os_gate_can() and (g.at >= public.os_today() - 1 or (g.returnable and g.returned_at is null)));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Approval cover
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.approval_deputies (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  deputy_id uuid not null references public.profiles(id) on delete cascade,
  auto_on_leave boolean not null default true,
  updated_at timestamptz not null default now(),
  check (user_id <> deputy_id)
);
create table if not exists public.approval_covers (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,      -- who is away
  deputy_id uuid not null references public.profiles(id) on delete cascade,
  starts_on date not null, ends_on date not null check (ends_on >= starts_on),
  reason text,
  source text not null default 'manual' check (source in ('manual', 'leave')),
  leave_id uuid,
  status text not null default 'active' check (status in ('active', 'ended', 'cancelled')),
  override_ids uuid[] not null default '{}',
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  check (user_id <> deputy_id)
);
create unique index if not exists approval_covers_leave on public.approval_covers (leave_id) where leave_id is not null;
alter table public.approval_deputies enable row level security;
alter table public.approval_covers enable row level security;
revoke all on public.approval_deputies, public.approval_covers from anon, authenticated;

-- Give the deputy the away person's approval rights as expiring overrides (never more than that person has).
create or replace function public.os_cover_apply(p_cover uuid)
returns int language plpgsql security definer set search_path = public as $$
declare c public.approval_covers; ids uuid[] := '{}'; v uuid; r record;
begin
  select * into c from public.approval_covers where id = p_cover;
  if c.id is null or c.status <> 'active' then return 0; end if;
  for r in
    select p.module_code, p.scope from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id and rt.is_active
    join public.role_template_permissions p on p.role_template_id = rt.id
    where ua.user_id = c.user_id and ua.is_active and p.action = 'approve'
      and not public.os_has_permission(p.module_code, 'approve', c.deputy_id)
  loop
    insert into public.user_permission_overrides (user_id, module_code, action, effect, scope, reason, expires_at, created_by)
    values (c.deputy_id, r.module_code, 'approve', 'grant', r.scope,
      'Covering approvals for ' || (select full_name from public.profiles where id = c.user_id) || ' until ' || to_char(c.ends_on, 'DD Mon'),
      (c.ends_on + 1)::timestamp at time zone 'Asia/Kolkata', coalesce(auth.uid(), c.created_by))
    returning id into v;
    ids := ids || v;
  end loop;
  update public.approval_covers set override_ids = override_ids || ids where id = c.id;
  return coalesce(array_length(ids, 1), 0);
end;
$$;

create or replace function public.os_cover_add(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_user uuid := coalesce(nullif(p->>'user_id', '')::uuid, auth.uid()); v_dep uuid := nullif(p->>'deputy_id', '')::uuid;
        v_role text; v_dep_role text; v_from date := coalesce(nullif(p->>'starts_on', '')::date, public.os_today()); v_to date := nullif(p->>'ends_on', '')::date;
begin
  if auth.uid() is not null and v_user <> auth.uid() and not (public.os_is_top_exec() or public.os_has_permission('studio.users', 'edit')) then
    raise exception 'Set cover for yourself, or ask the GM' using errcode = '42501';
  end if;
  if v_dep is null or v_to is null then raise exception 'Pick the deputy and the last day'; end if;
  if v_dep = v_user then raise exception 'Pick someone else'; end if;
  if v_to < v_from or v_to > v_from + 60 then raise exception 'Cover can run up to 60 days'; end if;
  v_role := public.os_my_role_code(v_user); v_dep_role := public.os_my_role_code(v_dep);
  if v_role = 'md' and coalesce(v_dep_role, '') <> 'gm' then raise exception 'Only the GM can cover the MD''s approvals'; end if;
  if v_role = 'gm' and coalesce(v_dep_role, '') <> 'md' then raise exception 'Only the MD can cover the GM''s approvals'; end if;
  if coalesce((select user_type from public.user_access where user_id = v_dep), 'staff') <> 'staff' then raise exception 'The deputy must be staff'; end if;
  insert into public.approval_covers (user_id, deputy_id, starts_on, ends_on, reason, source, leave_id, created_by)
  values (v_user, v_dep, v_from, v_to, nullif(btrim(p->>'reason'), ''), coalesce(nullif(p->>'source', ''), 'manual'), nullif(p->>'leave_id', '')::uuid, coalesce(auth.uid(), v_user))
  returning id into v_id;
  if v_from <= public.os_today() then perform public.os_cover_apply(v_id); end if;
  perform public.os_notify('office.cover', 'You are covering approvals for ' || (select full_name from public.profiles where id = v_user),
    to_char(v_from, 'DD Mon') || ' to ' || to_char(v_to, 'DD Mon'), '/office/cover', v_dep, 'approval_cover', v_id);
  return v_id;
end;
$$;

create or replace function public.os_cover_cancel(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare c public.approval_covers;
begin
  select * into c from public.approval_covers where id = p_id;
  if c.id is null or c.status <> 'active' then raise exception 'Not active'; end if;
  if not (c.user_id = auth.uid() or c.created_by = auth.uid() or public.os_is_top_exec()) then raise exception 'Not yours' using errcode = '42501'; end if;
  delete from public.user_permission_overrides where id = any(c.override_ids);
  update public.approval_covers set status = 'cancelled' where id = p_id;
end;
$$;

create or replace function public.os_deputy_set(p_deputy uuid, p_auto boolean default true)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_deputy is null then delete from public.approval_deputies where user_id = auth.uid(); return; end if;
  if p_deputy = auth.uid() then raise exception 'Pick someone else'; end if;
  insert into public.approval_deputies (user_id, deputy_id, auto_on_leave) values (auth.uid(), p_deputy, coalesce(p_auto, true))
  on conflict (user_id) do update set deputy_id = excluded.deputy_id, auto_on_leave = excluded.auto_on_leave, updated_at = now();
end;
$$;

-- Daily: start covers whose day has come, end finished ones, and make covers from approved leave in SalaryBox.
create or replace function public.os_cover_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; n_new int := 0; n_start int := 0; n_end int := 0;
begin
  for r in select l.id, l.user_id, l.start_date, l.end_date, d.deputy_id from public.leave_requests l
           join public.approval_deputies d on d.user_id = l.user_id and d.auto_on_leave
           where l.status = 'Approved' and l.end_date >= public.os_today() and l.start_date <= public.os_today() + 7
             and exists (select 1 from public.user_access ua join public.role_template_permissions p on p.role_template_id = ua.role_template_id
                         where ua.user_id = l.user_id and ua.is_active and p.action = 'approve')
             and not exists (select 1 from public.approval_covers c where c.leave_id = l.id) loop
    begin
      perform public.os_cover_add(jsonb_build_object('user_id', r.user_id, 'deputy_id', r.deputy_id, 'starts_on', greatest(r.start_date, public.os_today()),
        'ends_on', r.end_date, 'reason', 'On leave', 'source', 'leave', 'leave_id', r.id));
      n_new := n_new + 1;
    exception when others then null;   -- e.g. a GM whose deputy is not the MD: skipped, they set cover by hand
    end;
  end loop;
  for r in select id from public.approval_covers where status = 'active' and starts_on <= public.os_today() and override_ids = '{}' loop
    if public.os_cover_apply(r.id) > 0 then n_start := n_start + 1; end if;
  end loop;
  for r in select id, override_ids from public.approval_covers where status = 'active' and ends_on < public.os_today() loop
    delete from public.user_permission_overrides where id = any(r.override_ids);
    update public.approval_covers set status = 'ended' where id = r.id;
    n_end := n_end + 1;
  end loop;
  return jsonb_build_object('new', n_new, 'started', n_start, 'ended', n_end);
end;
$$;

create or replace view public.approval_cover_list as
select c.id, c.user_id, u.full_name as person, c.deputy_id, d.full_name as deputy, c.starts_on, c.ends_on, c.reason, c.source, c.status,
       coalesce(array_length(c.override_ids, 1), 0) as rights, c.created_at
from public.approval_covers c join public.profiles u on u.id = c.user_id join public.profiles d on d.id = c.deputy_id
where c.user_id = auth.uid() or c.deputy_id = auth.uid() or public.os_is_top_exec() or public.os_has_permission('studio.users', 'edit');

create or replace view public.my_deputy as
select d.user_id, d.deputy_id, p.full_name as deputy, d.auto_on_leave from public.approval_deputies d join public.profiles p on p.id = d.deputy_id
where d.user_id = auth.uid();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Year end and year lock
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.year_end_items (
  id uuid primary key default gen_random_uuid(),
  fy text not null,                                  -- 2026-27
  sort int not null default 0,
  item text not null,
  done_at timestamptz, done_by uuid references public.profiles(id) on delete set null, note text,
  unique (fy, item)
);
create table if not exists public.fy_locks (
  fy text primary key,
  ends_on date not null,
  locked_at timestamptz, locked_by uuid references public.profiles(id) on delete set null,
  reopened_at timestamptz, reopened_by uuid references public.profiles(id) on delete set null, reopen_reason text
);
alter table public.year_end_items enable row level security;
alter table public.fy_locks enable row level security;
revoke all on public.year_end_items, public.fy_locks from anon, authenticated;

create or replace function public.os_fy_of(d date)
returns text language sql immutable as $$
  select case when extract(month from d) >= 4 then extract(year from d)::int || '-' || lpad(((extract(year from d)::int + 1) % 100)::text, 2, '0')
              else (extract(year from d)::int - 1) || '-' || lpad((extract(year from d)::int % 100)::text, 2, '0') end;
$$;

create or replace function public.os_year_end_start(p_fy text)
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not (public.os_has_permission('accounts', 'edit') or public.os_is_top_exec()) then raise exception 'Accounts or the GM' using errcode = '42501'; end if;
  if p_fy !~ '^\d{4}-\d{2}$' then raise exception 'Write the year like 2026-27'; end if;
  insert into public.year_end_items (fy, sort, item)
  select p_fy, ord, x from jsonb_array_elements_text((select value from public.os_settings where key = 'office.year_end_items')) with ordinality t(x, ord)
  on conflict do nothing;
  get diagnostics n = row_count;
  insert into public.fy_locks (fy, ends_on) values (p_fy, make_date(left(p_fy, 4)::int + 1, 3, 31)) on conflict do nothing;
  return n;
end;
$$;

create or replace function public.os_year_end_tick(p_id uuid, p_done boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.os_has_permission('accounts', 'edit') or public.os_is_top_exec()) then raise exception 'Accounts or the GM' using errcode = '42501'; end if;
  update public.year_end_items set done_at = case when p_done then now() end, done_by = case when p_done then auth.uid() end,
    note = coalesce(nullif(btrim(p_note), ''), note) where id = p_id
    and not exists (select 1 from public.fy_locks l where l.fy = year_end_items.fy and l.locked_at is not null and l.reopened_at is null);
end;
$$;

-- Lock: only after every item is ticked (the last one is the CA's sign-off). Super Admin can reopen with a reason.
create or replace function public.os_year_lock(p_fy text, p_lock boolean, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_lock then
    if not public.os_is_top_exec() then raise exception 'Only the GM or MD lock the year' using errcode = '42501'; end if;
    if exists (select 1 from public.year_end_items where fy = p_fy and done_at is null) or not exists (select 1 from public.year_end_items where fy = p_fy) then
      raise exception 'Finish the year-end checklist first';
    end if;
    update public.fy_locks set locked_at = now(), locked_by = auth.uid(), reopened_at = null, reopened_by = null, reopen_reason = null where fy = p_fy;
  else
    if not public.is_super_admin(auth.uid()) then raise exception 'Only the Super Admin reopens a year' using errcode = '42501'; end if;
    if nullif(btrim(p_reason), '') is null then raise exception 'Say why'; end if;
    update public.fy_locks set reopened_at = now(), reopened_by = auth.uid(), reopen_reason = btrim(p_reason) where fy = p_fy and locked_at is not null;
  end if;
end;
$$;

create or replace function public.os_date_locked(d date)
returns boolean language sql stable security definer set search_path = public as $$
  select d is not null and exists (select 1 from public.fy_locks l where l.fy = public.os_fy_of(d) and l.locked_at is not null and l.reopened_at is null);
$$;

-- Guard money documents dated in a locked year (new rows, or changes to rows dated there).
create or replace function public.os_fy_guard()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_new date; v_old date; col text := tg_argv[0];
begin
  v_new := (to_jsonb(new) ->> col)::date;
  if tg_op = 'UPDATE' then v_old := (to_jsonb(old) ->> col)::date; end if;
  if public.os_date_locked(v_new) or public.os_date_locked(v_old) then
    raise exception 'That date is in a closed year (%). Ask the Super Admin to reopen it.', public.os_fy_of(coalesce(v_new, v_old));
  end if;
  return new;
end;
$$;
do $$
declare t record;
begin
  for t in select * from (values ('invoices', 'invoice_date'), ('vendor_bills', 'bill_date'), ('vendor_payments', 'paid_on'),
                                 ('credit_notes', 'note_date'), ('debit_notes', 'note_date'), ('order_payments', 'received_on'), ('cash_closings', 'day')) v(tbl, col) loop
    execute format('drop trigger if exists fy_guard on public.%I', t.tbl);
    execute format('create trigger fy_guard before insert or update on public.%I for each row execute function public.os_fy_guard(%L)', t.tbl, t.col);
  end loop;
end $$;

create or replace view public.year_end_list as
select i.*, d.full_name as done_by_name, l.locked_at, l.reopened_at, l.reopen_reason, lb.full_name as locked_by_name
from public.year_end_items i left join public.profiles d on d.id = i.done_by left join public.fy_locks l on l.fy = i.fy left join public.profiles lb on lb.id = l.locked_by
where public.os_has_permission('accounts', 'view') or public.os_is_top_exec() or public.os_my_role_code() = 'ca_readonly';

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Problem reports, devices, job runs, Ask the ERP log, system health
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.problem_reports (
  id uuid primary key default gen_random_uuid(),
  reported_by uuid references public.profiles(id) on delete set null,
  page text,
  note text not null,
  screenshot_path text,
  device text,
  status text not null default 'new' check (status in ('new', 'seen', 'fixed', 'wont_fix')),
  reply text,
  handled_by uuid references public.profiles(id) on delete set null, handled_at timestamptz,
  created_at timestamptz not null default now()
);
create table if not exists public.os_devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  device_hash text not null,
  label text,
  user_agent text,
  status text not null default 'pending' check (status in ('pending', 'approved', 'blocked')),
  first_seen timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  decided_by uuid references public.profiles(id) on delete set null, decided_at timestamptz,
  unique (user_id, device_hash)
);
create table if not exists public.os_job_runs (
  id bigserial primary key,
  job text not null,
  ran_at timestamptz not null default now(),
  ok boolean not null,
  result jsonb
);
create index if not exists os_job_runs_job on public.os_job_runs (job, ran_at desc);
create table if not exists public.ask_log (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references public.profiles(id) on delete set null,
  question text not null,
  answer text,
  views_used text[] not null default '{}',
  ok boolean not null default true,
  helpful boolean,
  created_at timestamptz not null default now()
);
alter table public.problem_reports enable row level security;
alter table public.os_devices enable row level security;
alter table public.os_job_runs enable row level security;
alter table public.ask_log enable row level security;
revoke all on public.problem_reports, public.os_devices, public.os_job_runs, public.ask_log from anon, authenticated;

create or replace function public.os_problem_report(p_page text, p_note text, p_screenshot text default null, p_device text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if auth.uid() is null then raise exception 'Sign in first' using errcode = '42501'; end if;
  if nullif(btrim(p_note), '') is null then raise exception 'Write what went wrong'; end if;
  if (select count(*) from public.problem_reports where reported_by = auth.uid() and created_at > now() - interval '1 hour') >= 10 then
    raise exception 'Too many reports in an hour; please wait a little';
  end if;
  insert into public.problem_reports (reported_by, page, note, screenshot_path, device)
  values (auth.uid(), left(p_page, 300), left(btrim(p_note), 4000), nullif(p_screenshot, ''), left(p_device, 300)) returning id into v_id;
  perform public.os_notify('office.problem', 'Problem reported: ' || coalesce((select full_name from public.profiles where id = auth.uid()), ''),
    left(btrim(p_note), 140), '/studio/health', null, 'problem_report', v_id);
  return v_id;
end;
$$;

create or replace function public.os_problem_handle(p_id uuid, p_status text, p_reply text default null)
returns void language plpgsql security definer set search_path = public as $$
declare r public.problem_reports;
begin
  if not public.os_super_or_dev() then raise exception 'Only the Super Admin or developer' using errcode = '42501'; end if;
  if p_status not in ('seen', 'fixed', 'wont_fix') then raise exception 'Unknown status'; end if;
  update public.problem_reports set status = p_status, reply = coalesce(nullif(btrim(p_reply), ''), reply), handled_by = auth.uid(), handled_at = now()
  where id = p_id returning * into r;
  if r.id is null then raise exception 'Not found'; end if;
  if p_status in ('fixed', 'wont_fix') and r.reported_by is not null then
    perform public.os_notify('office.problem_reply', case when p_status = 'fixed' then 'Your problem report is fixed' else 'About your problem report' end,
      coalesce(nullif(btrim(p_reply), ''), left(r.note, 140)), null, r.reported_by, 'problem_report', r.id);
  end if;
end;
$$;

-- The app calls this on start with a random id kept on the device. Returns approved / pending / blocked,
-- and whether approval is required at all.
create or replace function public.os_device_checkin(p_device text, p_label text default null, p_agent text default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_hash text; d public.os_devices; v_req boolean := coalesce((select value::text = 'true' from public.os_settings where key = 'devices.required'), false); v_new boolean := false;
begin
  if auth.uid() is null then return null; end if;
  if p_device is null or length(p_device) < 16 or length(p_device) > 100 then raise exception 'Bad device id'; end if;
  v_hash := encode(digest(p_device, 'sha256'), 'hex');
  select * into d from public.os_devices where user_id = auth.uid() and device_hash = v_hash;
  if d.id is null then
    insert into public.os_devices (user_id, device_hash, label, user_agent, status)
    values (auth.uid(), v_hash, left(p_label, 100), left(p_agent, 300),
      case when not v_req or not exists (select 1 from public.os_devices where user_id = auth.uid()) then 'approved' else 'pending' end)
    returning * into d;
    v_new := true;
    if d.status = 'pending' then
      perform public.os_notify('office.device', 'New device for ' || coalesce((select full_name from public.profiles where id = auth.uid()), ''), left(p_label, 100), '/studio/devices', null, 'device', d.id);
    end if;
  else
    update public.os_devices set last_seen = now(), user_agent = coalesce(left(p_agent, 300), user_agent) where id = d.id;
  end if;
  return jsonb_build_object('status', d.status, 'required', v_req, 'new', v_new);
end;
$$;

create or replace function public.os_device_decide(p_id uuid, p_status text, p_label text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.is_super_admin(auth.uid()) or public.os_has_permission('studio.users', 'edit')) then raise exception 'Only the Super Admin' using errcode = '42501'; end if;
  if p_status not in ('approved', 'blocked', 'pending') then raise exception 'Unknown status'; end if;
  update public.os_devices set status = p_status, label = coalesce(nullif(btrim(p_label), ''), label), decided_by = auth.uid(), decided_at = now() where id = p_id;
end;
$$;

create or replace view public.os_device_list as
select d.id, d.user_id, p.full_name as person, d.label, d.user_agent, d.status, d.first_seen, d.last_seen, b.full_name as decided_by_name, d.decided_at
from public.os_devices d join public.profiles p on p.id = d.user_id left join public.profiles b on b.id = d.decided_by
where d.user_id = auth.uid() or public.is_super_admin(auth.uid()) or public.os_has_permission('studio.users', 'edit');

create or replace view public.problem_report_list as
select r.*, p.full_name as reported_by_name, h.full_name as handled_by_name
from public.problem_reports r left join public.profiles p on p.id = r.reported_by left join public.profiles h on h.id = r.handled_by
where r.reported_by = auth.uid() or public.os_super_or_dev();

-- Recorded by the daily alert run (service): one row per run with each part's result.
create or replace function public.os_job_record(p_job text, p_ok boolean, p_result jsonb)
returns void language sql security definer set search_path = public as $$
  insert into public.os_job_runs (job, ok, result) values (p_job, p_ok, p_result);
  delete from public.os_job_runs where ran_at < now() - interval '90 days';
$$;

create or replace function public.os_system_health()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare last_run public.os_job_runs;
begin
  if not public.os_super_or_dev() then raise exception 'Only the Super Admin or developer' using errcode = '42501'; end if;
  select * into last_run from public.os_job_runs where job = 'daily' order by ran_at desc limit 1;
  return jsonb_build_object(
    'daily_run', case when last_run.id is null then null else jsonb_build_object('at', last_run.ran_at, 'ok', last_run.ok,
        'failed_parts', (select coalesce(jsonb_agg(k), '[]') from jsonb_each(coalesce(last_run.result, '{}')) e(k, v) where jsonb_typeof(v) = 'object' and v ? 'error')) end,
    'alerts', jsonb_build_object(
        'waiting', (select count(*) from public.notification_outbox where status = 'pending' and scheduled_for <= now()),
        'oldest_waiting', (select min(scheduled_for) from public.notification_outbox where status = 'pending' and scheduled_for <= now()),
        'failed_7d', (select count(*) from public.notification_outbox where status = 'failed' and created_at > now() - interval '7 days')),
    'ai', jsonb_build_object(
        'calls_today', (select count(*) from public.ai_calls where created_at >= public.os_today()),
        'failed_today', (select count(*) from public.ai_calls where created_at >= public.os_today() and not ok)),
    'inbox', jsonb_build_object('waiting_review', (select count(*) from public.inbox_items where status = 'needs_review')),
    'problems', jsonb_build_object('new', (select count(*) from public.problem_reports where status = 'new'),
        'open', (select count(*) from public.problem_reports where status in ('new', 'seen'))),
    'devices_pending', (select count(*) from public.os_devices where status = 'pending'),
    'imports', (select jsonb_agg(x) from (select source, status, started_at from public.import_runs order by started_at desc limit 3) x),
    'storage_mb', (select round(coalesce(sum((metadata->>'size')::bigint), 0) / 1048576.0) from storage.objects),
    'database_mb', round(pg_database_size(current_database()) / 1048576.0)
  );
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Sweep
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_office_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; d int; n_rem int := 0; n_miss int := 0; n_ren int := 0; n_ret int := 0; cov jsonb; sc jsonb;
        rem int[] := coalesce((select array_agg(x::int) from jsonb_array_elements_text((select value from public.os_settings where key = 'office.remind_days')) x), '{7,3,1}');
        ren int[] := coalesce((select array_agg(x::int) from jsonb_array_elements_text((select value from public.os_settings where key = 'office.renew_days')) x), '{30,15,7}');
begin
  perform public.os_compliance_plan();
  for r in select * from public.compliance_tasks where status = 'open' and due_on >= public.os_today() loop
    d := r.due_on - public.os_today();
    if d = any(rem) and not (d = any(r.reminded)) then
      perform public.os_notify('office.deadline', r.title || ' due ' || to_char(r.due_on, 'DD Mon'), coalesce(r.period, ''), '/office', r.owner_id, 'compliance_task', r.id);
      update public.compliance_tasks set reminded = reminded || d where id = r.id; n_rem := n_rem + 1;
    end if;
  end loop;
  for r in select * from public.compliance_tasks where status = 'open' and due_on < public.os_today() and not (-1 = any(reminded)) loop
    perform public.os_notify('office.deadline_missed', 'Missed: ' || r.title, 'Was due ' || to_char(r.due_on, 'DD Mon'), '/office', r.owner_id, 'compliance_task', r.id);
    update public.compliance_tasks set reminded = reminded || -1 where id = r.id; n_miss := n_miss + 1;
  end loop;
  for r in select id, title, expires_on, owner_id, reminded from public.vault_documents where not archived and expires_on >= public.os_today() loop
    d := r.expires_on - public.os_today();
    if d = any(ren) and not (d = any(r.reminded)) then
      perform public.os_notify('office.renewal', 'Renew: ' || r.title, 'Expires ' || to_char(r.expires_on, 'DD Mon YYYY'), '/office/documents', r.owner_id, 'vault_document', r.id);
      update public.vault_documents set reminded = reminded || d where id = r.id; n_ren := n_ren + 1;
    end if;
  end loop;
  for r in select id, insurer, policy_no, kind, ends_on, owner_id, reminded from public.insurance_policies where ends_on >= public.os_today() loop
    d := r.ends_on - public.os_today();
    if d = any(ren) and not (d = any(r.reminded)) then
      perform public.os_notify('office.renewal', 'Renew insurance: ' || r.insurer || ' ' || r.policy_no, 'Ends ' || to_char(r.ends_on, 'DD Mon YYYY'), '/office/insurance', r.owner_id, 'insurance_policy', r.id);
      update public.insurance_policies set reminded = reminded || d where id = r.id; n_ren := n_ren + 1;
    end if;
  end loop;
  for r in select id, name, items, return_due from public.gate_entries where returnable and returned_at is null and return_due < public.os_today() and reminded_at is null loop
    perform public.os_notify('office.returnable_late', 'Not back yet: ' || coalesce(r.items, r.name), 'Was due ' || to_char(r.return_due, 'DD Mon'), '/office/gate', null, 'gate_entry', r.id);
    update public.gate_entries set reminded_at = now() where id = r.id; n_ret := n_ret + 1;
  end loop;
  sc := public.os_stock_cover();
  if extract(isodow from public.os_today()) = 1 and (sc->>'sum_insured')::numeric > 0 and (sc->>'stock_value')::numeric > (sc->>'sum_insured')::numeric then
    perform public.os_notify('office.underinsured', 'Stock is worth more than the stock insurance',
      '₹' || to_char((sc->>'stock_value')::numeric, 'FM99,99,99,990') || ' in stock against ₹' || to_char((sc->>'sum_insured')::numeric, 'FM99,99,99,990') || ' insured',
      '/office/insurance', null, 'insurance', null);
  end if;
  cov := public.os_cover_sweep();
  return jsonb_build_object('reminders', n_rem, 'missed', n_miss, 'renewals', n_ren, 'returnables', n_ret, 'cover', cov);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Grants and storage
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$
declare f text;
begin
  foreach f in array array['os_office_staff()', 'os_office_viewer()', 'os_super_or_dev()', 'os_gate_can()',
    'os_compliance_rule_save(jsonb)', 'os_compliance_done(uuid, text, text, text, text)', 'os_vault_save(jsonb)', 'os_policy_save(jsonb)',
    'os_claim_save(jsonb)', 'os_stock_cover()', 'os_gate_add(jsonb)', 'os_gate_mark(uuid, text)', 'os_cover_add(jsonb)', 'os_cover_cancel(uuid)',
    'os_deputy_set(uuid, boolean)', 'os_year_end_start(text)', 'os_year_end_tick(uuid, boolean, text)', 'os_year_lock(text, boolean, text)',
    'os_date_locked(date)', 'os_problem_report(text, text, text, text)', 'os_problem_handle(uuid, text, text)', 'os_device_checkin(text, text, text)',
    'os_device_decide(uuid, text, text)', 'os_system_health()'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
  foreach f in array array['os_compliance_plan()', 'os_cover_apply(uuid)', 'os_cover_sweep()', 'os_office_sweep()', 'os_job_record(text, boolean, jsonb)',
    'os_compliance_owner(public.compliance_rules)', 'os_fy_guard()'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;

revoke all on public.compliance_task_list, public.compliance_rule_list, public.vault_document_list, public.insurance_policy_list, public.insurance_claim_list,
  public.gate_entry_list, public.approval_cover_list, public.my_deputy, public.year_end_list, public.os_device_list, public.problem_report_list from public, anon;
grant select on public.compliance_task_list, public.compliance_rule_list, public.vault_document_list, public.insurance_policy_list, public.insurance_claim_list,
  public.gate_entry_list, public.approval_cover_list, public.my_deputy, public.year_end_list, public.os_device_list, public.problem_report_list to authenticated;

-- Files: office documents and proofs under os-files office/ (office staff); problem screenshots under problems/<user>/ (the reporter and the Super Admin/developer).
drop policy if exists "OS files: office read" on storage.objects;
create policy "OS files: office read" on storage.objects for select to authenticated using (bucket_id = 'os-files' and name like 'office/%' and public.os_office_viewer());
drop policy if exists "OS files: office upload" on storage.objects;
create policy "OS files: office upload" on storage.objects for insert to authenticated with check (bucket_id = 'os-files' and name like 'office/%' and (public.os_office_staff() or public.os_gate_can()));
drop policy if exists "OS files: problem screenshots read" on storage.objects;
create policy "OS files: problem screenshots read" on storage.objects for select to authenticated
  using (bucket_id = 'os-files' and name like 'problems/%' and (split_part(name, '/', 2) = auth.uid()::text or public.os_super_or_dev()));
drop policy if exists "OS files: problem screenshots upload" on storage.objects;
create policy "OS files: problem screenshots upload" on storage.objects for insert to authenticated
  with check (bucket_id = 'os-files' and name like ('problems/' || auth.uid()::text || '/%'));
