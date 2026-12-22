-- Phase 8a: HR additions beside SalaryBox. Hiring (openings, candidates, interviews, offers with GM/MD salary approval and
-- a link the candidate accepts), joining and leaving checklists (leaving is blocked until company assets are back),
-- job description signing in order (employee, team leader, GM, MD), probation reviews, quarterly and yearly reviews with
-- an increment band, HR letters, company assets with acknowledgement, announcements with read receipts, staff purchases,
-- and monthly incentives from approved scorecards.
-- SalaryBox tables are only read: salaries, payroll adjustments and expense claims stay in SalaryBox. Approved increments,
-- incentives and staff-purchase deductions are listed here for HR to enter there. Additive only.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, numbers, alerts, who is HR
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('hr.probation_months', '6', 'Probation length for new joiners, in months'),
  ('hr.join_items', '["Documents collected (ID, address, PAN, bank, photo)","SalaryBox profile made","ERP access and role set","Company phone / laptop issued if needed","Job description shared for signing","Welcome and induction done"]', 'Joining checklist'),
  ('hr.exit_items', '["Resignation accepted","Handover of work and customers done","Company assets returned","ERP and SalaryBox access closed","Final settlement worked out","Experience and relieving letter issued"]', 'Leaving checklist'),
  ('appraisal.bands', '{"5":[12,15],"4":[8,12],"3":[5,8],"2":[0,3],"1":[0,0]}', 'Increment % range suggested for each yearly rating (1–5)'),
  ('incentive.bands', '[{"min":90,"amount":3000},{"min":75,"amount":1500}]', 'Monthly incentive (₹) by approved scorecard score, highest band first'),
  ('staff_purchase.limit', '100000', 'Yearly staff purchase limit per person (₹ at staff price)'),
  ('staff_purchase.pct_off', '30', 'Staff price: % off MRP')
on conflict (key) do nothing;

insert into public.os_feature_flags (key, name, description) values
  ('module_hr', 'HR', 'Hiring, joining and leaving, job descriptions, reviews, letters, company items, announcements')
on conflict (key) do nothing;

insert into public.number_series (code, name, format, per_brand) values
  ('hr_letter', 'HR letter', 'HR/{FY}/{SEQ}', false),
  ('company_asset', 'Company asset tag', 'AST/{SEQ}', false)
on conflict (code) do nothing;
update public.number_series set reset_every = 'never' where code = 'company_asset' and reset_every = 'fy';

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('hr.opening_to_approve', 'hr.recruitment', 'Hiring request to approve', 'A department asks to hire', false, 160),
  ('hr.offer_to_approve', 'hr.recruitment', 'Offer salary to approve', 'An offer waits for GM/MD approval of the salary', false, 161),
  ('hr.offer_answered', 'hr.recruitment', 'Offer accepted or declined', 'A candidate answered the offer', false, 162),
  ('hr.interview', 'hr.recruitment', 'Interview for you', 'You are the interviewer', false, 163),
  ('hr.jd_to_sign', 'hr.self', 'Job description to sign', 'A job description waits for your signature', false, 164),
  ('hr.probation_due', 'hr.recruitment', 'Probation review due', 'A probation ends in 15 days', false, 165),
  ('hr.review_due', 'hr.recruitment', 'Review to fill', 'A quarterly or yearly review waits for you', false, 166),
  ('hr.letter_ready', 'hr.self', 'Letter ready', 'Your letter is ready to download', false, 167),
  ('hr.asset_to_confirm', 'hr.self', 'Confirm a company item', 'Confirm you received a company item', false, 168),
  ('hr.announcement', 'hr.self', 'Announcement', 'A new announcement to read', false, 169),
  ('hr.staff_purchase', 'hr.recruitment', 'Staff purchase to approve', 'A staff purchase waits for approval', false, 170)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('hr.opening_to_approve', 'role', 'gm', '{in_app,push}'),
  ('hr.offer_to_approve', 'role', 'gm', '{in_app,push}'), ('hr.offer_to_approve', 'role', 'md', '{in_app}'),
  ('hr.offer_answered', 'role', 'hr_manager', '{in_app,push}'),
  ('hr.interview', 'owner', null, '{in_app,push}'),
  ('hr.jd_to_sign', 'owner', null, '{in_app,push}'),
  ('hr.probation_due', 'owner', null, '{in_app,push}'), ('hr.probation_due', 'role', 'hr_manager', '{in_app}'),
  ('hr.review_due', 'owner', null, '{in_app,push}'),
  ('hr.letter_ready', 'owner', null, '{in_app,push}'),
  ('hr.asset_to_confirm', 'owner', null, '{in_app,push}'),
  ('hr.announcement', 'owner', null, '{in_app,push}'),
  ('hr.staff_purchase', 'role', 'gm', '{in_app}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

create or replace function public.os_hr_staff()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_has_permission('hr.recruitment', 'edit') or public.os_is_top_exec());
$$;
-- HR, the person themself, or anyone above them in the reporting line.
create or replace function public.os_hr_can_see(p_person uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (p_person = auth.uid() or public.os_hr_staff() or public.os_is_manager_of(auth.uid(), p_person));
$$;
create or replace function public.os_is_staff_user()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') = 'staff';
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Hiring
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.job_openings (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  role_template_id uuid references public.role_templates(id) on delete set null,
  department text,
  branch text,
  positions int not null default 1 check (positions between 1 and 50),
  budget_ctc numeric(14,2),                     -- yearly, upper limit
  reason text,
  status text not null default 'to_approve' check (status in ('to_approve', 'open', 'declined', 'filled', 'closed')),
  decision_note text,
  raised_by uuid references public.profiles(id) on delete set null,
  approved_by uuid references public.profiles(id) on delete set null, approved_at timestamptz,
  created_at timestamptz not null default now()
);
create table if not exists public.candidates (
  id uuid primary key default gen_random_uuid(),
  opening_id uuid references public.job_openings(id) on delete set null,
  name text not null,
  phone text, email text, city text,
  source text not null default 'portal' check (source in ('portal', 'referral', 'walk_in', 'agency', 'campus', 'other')),
  referred_by uuid references public.profiles(id) on delete set null,
  current_ctc numeric(14,2), expected_ctc numeric(14,2), notice_days int,
  resume_path text,
  stage text not null default 'new' check (stage in ('new', 'screening', 'interview', 'offer', 'joined', 'rejected', 'withdrew')),
  stage_note text,
  profile_id uuid references public.profiles(id) on delete set null,   -- once joined
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.interviews (
  id uuid primary key default gen_random_uuid(),
  candidate_id uuid not null references public.candidates(id) on delete cascade,
  round int not null default 1,
  at timestamptz not null,
  mode text not null default 'in_person' check (mode in ('in_person', 'phone', 'video')),
  interviewer_id uuid not null references public.profiles(id) on delete restrict,
  result text not null default 'pending' check (result in ('pending', 'pass', 'fail', 'hold', 'no_show')),
  feedback text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.offers (
  id uuid primary key default gen_random_uuid(),
  candidate_id uuid not null references public.candidates(id) on delete cascade,
  title text not null,
  ctc numeric(14,2) not null check (ctc > 0),
  joining_date date not null,
  terms text,
  status text not null default 'to_approve' check (status in ('to_approve', 'approved', 'declined_internal', 'sent', 'accepted', 'declined', 'withdrawn')),
  decision_note text,
  token_hash text unique,
  answered_name text, answered_at timestamptz, answer_note text,
  approved_by uuid references public.profiles(id) on delete set null, approved_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists candidates_opening on public.candidates (opening_id);
create index if not exists interviews_when on public.interviews (at);
alter table public.job_openings enable row level security;
alter table public.candidates enable row level security;
alter table public.interviews enable row level security;
alter table public.offers enable row level security;
revoke all on public.job_openings, public.candidates, public.interviews, public.offers from anon, authenticated;

-- Department heads (anyone with a team) and HR raise; the GM or MD approve.
create or replace function public.os_opening_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not (public.os_hr_staff() or exists (select 1 from public.user_access where reports_to = auth.uid() and is_active)) then
    raise exception 'Only HR or a team leader can ask to hire' using errcode = '42501';
  end if;
  if nullif(btrim(p->>'title'), '') is null then raise exception 'Name the role'; end if;
  if v_id is null then
    insert into public.job_openings (title, role_template_id, department, branch, positions, budget_ctc, reason, raised_by)
    values (btrim(p->>'title'), nullif(p->>'role_template_id', '')::uuid, nullif(btrim(p->>'department'), ''), nullif(btrim(p->>'branch'), ''),
      coalesce(nullif(p->>'positions', '')::int, 1), nullif(p->>'budget_ctc', '')::numeric, nullif(btrim(p->>'reason'), ''), auth.uid())
    returning id into v_id;
    if public.os_is_top_exec() then
      update public.job_openings set status = 'open', approved_by = auth.uid(), approved_at = now() where id = v_id;
    else
      perform public.os_notify('hr.opening_to_approve', 'Hiring request: ' || btrim(p->>'title'), coalesce(p->>'positions', '1') || ' position(s)', '/hr/hiring', null, 'job_opening', v_id);
    end if;
  else
    update public.job_openings set title = btrim(p->>'title'), department = nullif(btrim(p->>'department'), ''), branch = nullif(btrim(p->>'branch'), ''),
      positions = coalesce(nullif(p->>'positions', '')::int, positions), budget_ctc = nullif(p->>'budget_ctc', '')::numeric, reason = nullif(btrim(p->>'reason'), ''),
      status = coalesce(nullif(p->>'status', ''), status)
    where id = v_id and (public.os_hr_staff() or raised_by = auth.uid());
  end if;
  return v_id;
end;
$$;

create or replace function public.os_opening_decide(p_id uuid, p_ok boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD approve hiring' using errcode = '42501'; end if;
  if not p_ok and nullif(btrim(p_note), '') is null then raise exception 'Say why'; end if;
  update public.job_openings set status = case when p_ok then 'open' else 'declined' end, decision_note = nullif(btrim(p_note), ''),
    approved_by = auth.uid(), approved_at = now() where id = p_id and status = 'to_approve';
  if not found then raise exception 'This request is not waiting for approval'; end if;
end;
$$;

create or replace function public.os_candidate_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_phone text := nullif(right(regexp_replace(coalesce(p->>'phone', ''), '\D', '', 'g'), 10), '');
begin
  if not public.os_hr_staff() then raise exception 'Only HR adds candidates' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Enter the name'; end if;
  if v_id is null then
    if v_phone is not null and exists (select 1 from public.candidates where right(regexp_replace(coalesce(phone, ''), '\D', '', 'g'), 10) = v_phone
         and opening_id is not distinct from nullif(p->>'opening_id', '')::uuid and stage not in ('rejected', 'withdrew')) then
      raise exception 'This person is already a candidate for this role';
    end if;
    insert into public.candidates (opening_id, name, phone, email, city, source, referred_by, current_ctc, expected_ctc, notice_days, resume_path, created_by)
    values (nullif(p->>'opening_id', '')::uuid, btrim(p->>'name'), nullif(btrim(p->>'phone'), ''), nullif(lower(btrim(p->>'email')), ''), nullif(btrim(p->>'city'), ''),
      coalesce(nullif(p->>'source', ''), 'portal'), nullif(p->>'referred_by', '')::uuid, nullif(p->>'current_ctc', '')::numeric, nullif(p->>'expected_ctc', '')::numeric,
      nullif(p->>'notice_days', '')::int, nullif(p->>'resume_path', ''), auth.uid())
    returning id into v_id;
  else
    update public.candidates set name = btrim(p->>'name'), phone = nullif(btrim(p->>'phone'), ''), email = nullif(lower(btrim(p->>'email')), ''),
      city = nullif(btrim(p->>'city'), ''), opening_id = nullif(p->>'opening_id', '')::uuid, current_ctc = nullif(p->>'current_ctc', '')::numeric,
      expected_ctc = nullif(p->>'expected_ctc', '')::numeric, notice_days = nullif(p->>'notice_days', '')::int,
      resume_path = coalesce(nullif(p->>'resume_path', ''), resume_path), updated_at = now()
    where id = v_id;
  end if;
  return v_id;
end;
$$;

create or replace function public.os_candidate_stage(p_id uuid, p_stage text, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_hr_staff() then raise exception 'Only HR moves candidates' using errcode = '42501'; end if;
  if p_stage not in ('new', 'screening', 'interview', 'rejected', 'withdrew') then raise exception 'Use the offer and joining steps for that'; end if;
  if p_stage in ('rejected', 'withdrew') and nullif(btrim(p_note), '') is null then raise exception 'Say why'; end if;
  update public.candidates set stage = p_stage, stage_note = coalesce(nullif(btrim(p_note), ''), stage_note), updated_at = now() where id = p_id and stage <> 'joined';
end;
$$;

create or replace function public.os_interview_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; i public.interviews; c public.candidates;
begin
  if v_id is null then
    if not public.os_hr_staff() then raise exception 'Only HR books interviews' using errcode = '42501'; end if;
    select * into c from public.candidates where id = (p->>'candidate_id')::uuid;
    if c.id is null then raise exception 'Candidate not found'; end if;
    if nullif(p->>'at', '') is null or nullif(p->>'interviewer_id', '') is null then raise exception 'Pick the time and the interviewer'; end if;
    insert into public.interviews (candidate_id, round, at, mode, interviewer_id, created_by)
    values (c.id, coalesce(nullif(p->>'round', '')::int, 1 + (select count(*) from public.interviews where candidate_id = c.id)), (p->>'at')::timestamptz,
      coalesce(nullif(p->>'mode', ''), 'in_person'), (p->>'interviewer_id')::uuid, auth.uid())
    returning id into v_id;
    update public.candidates set stage = 'interview', updated_at = now() where id = c.id and stage in ('new', 'screening');
    perform public.os_notify('hr.interview', 'Interview: ' || c.name, to_char((p->>'at')::timestamptz at time zone 'Asia/Kolkata', 'DD Mon, HH12:MI AM'),
      '/hr/hiring', (p->>'interviewer_id')::uuid, 'interview', v_id);
  else
    select * into i from public.interviews where id = v_id;
    if not (public.os_hr_staff() or i.interviewer_id = auth.uid()) then raise exception 'Only the interviewer or HR record the result' using errcode = '42501'; end if;
    if coalesce(p->>'result', 'pending') in ('fail', 'hold') and nullif(btrim(p->>'feedback'), '') is null then raise exception 'Add a few words of feedback'; end if;
    update public.interviews set result = coalesce(nullif(p->>'result', ''), result), feedback = coalesce(nullif(btrim(p->>'feedback'), ''), feedback),
      at = coalesce(nullif(p->>'at', '')::timestamptz, at) where id = v_id;
  end if;
  return v_id;
end;
$$;

-- An offer always needs the GM or MD to approve the salary before it goes out.
create or replace function public.os_offer_make(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; c public.candidates; v_budget numeric;
begin
  if not public.os_hr_staff() then raise exception 'Only HR makes offers' using errcode = '42501'; end if;
  select * into c from public.candidates where id = (p->>'candidate_id')::uuid;
  if c.id is null then raise exception 'Candidate not found'; end if;
  if nullif(p->>'ctc', '') is null or nullif(p->>'joining_date', '') is null then raise exception 'Enter the yearly salary and the joining date'; end if;
  update public.offers set status = 'withdrawn' where candidate_id = c.id and status in ('to_approve', 'approved', 'sent');
  insert into public.offers (candidate_id, title, ctc, joining_date, terms, created_by)
  values (c.id, coalesce(nullif(btrim(p->>'title'), ''), (select title from public.job_openings where id = c.opening_id), 'Offer'),
    (p->>'ctc')::numeric, (p->>'joining_date')::date, nullif(btrim(p->>'terms'), ''), auth.uid())
  returning id into v_id;
  update public.candidates set stage = 'offer', updated_at = now() where id = c.id;
  select budget_ctc into v_budget from public.job_openings where id = c.opening_id;
  perform public.os_notify('hr.offer_to_approve', 'Offer to approve: ' || c.name, '₹' || to_char((p->>'ctc')::numeric, 'FM99,99,99,990') || ' a year'
    || case when v_budget is not null and (p->>'ctc')::numeric > v_budget then ' (above the budget)' else '' end, '/hr/hiring', null, 'offer', v_id);
  return v_id;
end;
$$;

create or replace function public.os_offer_decide(p_id uuid, p_ok boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD approve a salary' using errcode = '42501'; end if;
  if not p_ok and nullif(btrim(p_note), '') is null then raise exception 'Say why'; end if;
  update public.offers set status = case when p_ok then 'approved' else 'declined_internal' end, decision_note = nullif(btrim(p_note), ''),
    approved_by = auth.uid(), approved_at = now() where id = p_id and status = 'to_approve';
  if not found then raise exception 'This offer is not waiting for approval'; end if;
end;
$$;

-- Approved offer → a link for the candidate (returns the token once; only its hash is kept).
create or replace function public.os_offer_send(p_id uuid)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_tok text := encode(gen_random_bytes(16), 'hex');
begin
  if not public.os_hr_staff() then raise exception 'Only HR sends offers' using errcode = '42501'; end if;
  update public.offers set status = 'sent', token_hash = encode(digest(v_tok, 'sha256'), 'hex') where id = p_id and status in ('approved', 'sent');
  if not found then raise exception 'Approve the offer first'; end if;
  return v_tok;
end;
$$;

-- Candidate's offer page (service only).
create or replace function public.os_offer_view(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public, extensions as $$
declare o public.offers; c public.candidates;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{32}$' then return null; end if;
  select * into o from public.offers where token_hash = encode(digest(p_token, 'sha256'), 'hex') and status in ('sent', 'accepted', 'declined');
  if o.id is null then return null; end if;
  select * into c from public.candidates where id = o.candidate_id;
  return jsonb_build_object('name', c.name, 'title', o.title, 'ctc', o.ctc, 'joining_date', o.joining_date, 'terms', o.terms, 'status', o.status,
    'answered_name', o.answered_name, 'answered_at', o.answered_at,
    'company', (select value->>'legal_name' from public.os_settings where key = 'company.profile'));
end;
$$;

create or replace function public.os_offer_answer(p_token text, p_accept boolean, p_name text, p_note text default null)
returns void language plpgsql security definer set search_path = public, extensions as $$
declare o public.offers; c public.candidates;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{32}$' then raise exception 'This link has expired.'; end if;
  select * into o from public.offers where token_hash = encode(digest(p_token, 'sha256'), 'hex') for update;
  if o.id is null or o.status <> 'sent' then raise exception 'This link has expired.'; end if;
  if nullif(btrim(p_name), '') is null then raise exception 'Please type your full name.'; end if;
  update public.offers set status = case when p_accept then 'accepted' else 'declined' end, answered_name = btrim(p_name), answered_at = now(),
    answer_note = nullif(btrim(p_note), '') where id = o.id;
  select * into c from public.candidates where id = o.candidate_id;
  if not p_accept then update public.candidates set stage = 'withdrew', stage_note = 'Declined the offer' || coalesce(': ' || nullif(btrim(p_note), ''), ''), updated_at = now() where id = c.id; end if;
  perform public.os_notify('hr.offer_answered', c.name || case when p_accept then ' accepted the offer' else ' declined the offer' end,
    'Joining ' || to_char(o.joining_date, 'DD Mon YYYY'), '/hr/hiring', null, 'offer', o.id);
end;
$$;

create or replace view public.job_opening_list as
select j.*, rt.name as role_name, p.full_name as raised_by_name, ap.full_name as approved_by_name,
       (select count(*) from public.candidates c where c.opening_id = j.id and c.stage not in ('rejected', 'withdrew')) as candidates,
       (select count(*) from public.candidates c where c.opening_id = j.id and c.stage = 'joined') as joined
from public.job_openings j left join public.role_templates rt on rt.id = j.role_template_id
left join public.profiles p on p.id = j.raised_by left join public.profiles ap on ap.id = j.approved_by
where public.os_hr_staff() or j.raised_by = auth.uid();

create or replace view public.candidate_list as
select c.*, j.title as opening_title, rp.full_name as referred_by_name,
       (select jsonb_agg(jsonb_build_object('id', i.id, 'round', i.round, 'at', i.at, 'mode', i.mode, 'interviewer', ip.full_name, 'interviewer_id', i.interviewer_id,
                'result', i.result, 'feedback', i.feedback) order by i.at) from public.interviews i join public.profiles ip on ip.id = i.interviewer_id where i.candidate_id = c.id) as interviews,
       (select jsonb_build_object('id', o.id, 'title', o.title, 'ctc', o.ctc, 'joining_date', o.joining_date, 'status', o.status, 'decision_note', o.decision_note,
                'answered_name', o.answered_name, 'answered_at', o.answered_at)
        from public.offers o where o.candidate_id = c.id order by o.created_at desc limit 1) as offer
from public.candidates c left join public.job_openings j on j.id = c.opening_id left join public.profiles rp on rp.id = c.referred_by
where public.os_hr_staff() or exists (select 1 from public.interviews i where i.candidate_id = c.id and i.interviewer_id = auth.uid());

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Joining and leaving, probation
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.hr_checklist_items (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('join', 'exit')),
  sort int not null default 0,
  item text not null,
  done_at timestamptz, done_by uuid references public.profiles(id) on delete set null, note text,
  created_at timestamptz not null default now()
);
create unique index if not exists hr_checklist_one on public.hr_checklist_items (profile_id, kind, item);
create table if not exists public.hr_exits (
  profile_id uuid primary key references public.profiles(id) on delete cascade,
  resigned_on date not null default current_date,
  last_day date not null,
  reason text,
  kind text not null default 'resigned' check (kind in ('resigned', 'let_go', 'retired', 'contract_end', 'absconding')),
  status text not null default 'open' check (status in ('open', 'settled', 'withdrawn')),
  settled_by uuid references public.profiles(id) on delete set null, settled_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.hr_probation (
  profile_id uuid primary key references public.profiles(id) on delete cascade,
  starts_on date not null,
  ends_on date not null,
  status text not null default 'on' check (status in ('on', 'confirmed', 'extended', 'exited')),
  manager_note text,
  decided_by uuid references public.profiles(id) on delete set null, decided_at timestamptz,
  reminded_at timestamptz
);
alter table public.hr_checklist_items enable row level security;
alter table public.hr_exits enable row level security;
alter table public.hr_probation enable row level security;
revoke all on public.hr_checklist_items, public.hr_exits, public.hr_probation from anon, authenticated;

-- Start joining for someone already in SalaryBox: checklist, probation, and their job description to sign.
create or replace function public.os_hr_start_joining(p_profile uuid, p_candidate uuid default null)
returns int language plpgsql security definer set search_path = public as $$
declare v_join date; n int; v_items jsonb := coalesce((select value from public.os_settings where key = 'hr.join_items'), '[]');
begin
  if not public.os_hr_staff() then raise exception 'Only HR starts joining' using errcode = '42501'; end if;
  select coalesce(joining_date, current_date) into v_join from public.profiles where id = p_profile;
  if not found then raise exception 'Person not found'; end if;
  insert into public.hr_checklist_items (profile_id, kind, sort, item)
  select p_profile, 'join', ord, x from jsonb_array_elements_text(v_items) with ordinality t(x, ord) on conflict do nothing;
  get diagnostics n = row_count;
  insert into public.hr_probation (profile_id, starts_on, ends_on)
  values (p_profile, v_join, (v_join + make_interval(months => public.os_setting_num('hr.probation_months', 6)::int))::date) on conflict do nothing;
  if p_candidate is not null then
    update public.candidates set stage = 'joined', profile_id = p_profile, updated_at = now() where id = p_candidate;
    update public.job_openings j set status = 'filled' where j.id = (select opening_id from public.candidates where id = p_candidate)
      and (select count(*) from public.candidates c where c.opening_id = j.id and c.stage = 'joined') >= j.positions;
  end if;
  perform public.os_jd_request(p_profile);
  return n;
end;
$$;

create or replace function public.os_hr_check(p_item uuid, p_done boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare it public.hr_checklist_items;
begin
  if not public.os_hr_staff() then raise exception 'Only HR ticks the checklist' using errcode = '42501'; end if;
  select * into it from public.hr_checklist_items where id = p_item;
  if it.id is null then raise exception 'Item not found'; end if;
  if p_done and it.kind = 'exit' and it.item ilike '%settlement%' and exists (select 1 from public.company_assets a where a.holder_id = it.profile_id and a.status = 'issued') then
    raise exception 'Company items are still with this person. Get them back (or record the recovery) before the final settlement.';
  end if;
  update public.hr_checklist_items set done_at = case when p_done then now() end, done_by = case when p_done then auth.uid() end,
    note = coalesce(nullif(btrim(p_note), ''), note) where id = p_item;
end;
$$;

create or replace function public.os_hr_start_exit(p jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare v_p uuid := (p->>'profile_id')::uuid; n int; v_items jsonb := coalesce((select value from public.os_settings where key = 'hr.exit_items'), '[]');
begin
  if not public.os_hr_staff() then raise exception 'Only HR records a leaving' using errcode = '42501'; end if;
  if nullif(p->>'last_day', '') is null then raise exception 'Enter the last working day'; end if;
  insert into public.hr_exits (profile_id, resigned_on, last_day, reason, kind, created_by)
  values (v_p, coalesce(nullif(p->>'resigned_on', '')::date, current_date), (p->>'last_day')::date, nullif(btrim(p->>'reason'), ''), coalesce(nullif(p->>'kind', ''), 'resigned'), auth.uid())
  on conflict (profile_id) do update set last_day = excluded.last_day, reason = excluded.reason, kind = excluded.kind, status = 'open';
  insert into public.hr_checklist_items (profile_id, kind, sort, item)
  select v_p, 'exit', ord, x from jsonb_array_elements_text(v_items) with ordinality t(x, ord) on conflict do nothing;
  get diagnostics n = row_count;
  return n;
end;
$$;

create or replace function public.os_hr_settle_exit(p_profile uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_hr_staff() then raise exception 'Only HR settles' using errcode = '42501'; end if;
  if exists (select 1 from public.company_assets where holder_id = p_profile and status = 'issued') then
    raise exception 'Company items are still with this person.';
  end if;
  if exists (select 1 from public.hr_checklist_items where profile_id = p_profile and kind = 'exit' and done_at is null and item not ilike '%letter%') then
    raise exception 'Finish the leaving checklist first.';
  end if;
  update public.hr_exits set status = 'settled', settled_by = auth.uid(), settled_at = now() where profile_id = p_profile and status = 'open';
end;
$$;

-- Manager or HR decide the probation: confirm, extend (new date), or exit.
create or replace function public.os_probation_decide(p_profile uuid, p_status text, p_note text, p_new_end date default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.os_hr_staff() or public.os_is_manager_of(auth.uid(), p_profile)) then raise exception 'Only the manager or HR decide' using errcode = '42501'; end if;
  if p_status not in ('confirmed', 'extended', 'exited') then raise exception 'Unknown decision'; end if;
  if nullif(btrim(p_note), '') is null then raise exception 'Add a short note on how the probation went'; end if;
  if p_status = 'extended' and (p_new_end is null or p_new_end <= current_date) then raise exception 'Pick the new end date'; end if;
  update public.hr_probation set status = p_status, manager_note = btrim(p_note), decided_by = auth.uid(), decided_at = now(),
    ends_on = coalesce(case when p_status = 'extended' then p_new_end end, ends_on), reminded_at = case when p_status = 'extended' then null else reminded_at end
  where profile_id = p_profile;
  if not found then raise exception 'No probation recorded for this person'; end if;
  if p_status = 'confirmed' then
    insert into public.hr_letters (profile_id, kind, purpose, status, requested_by) values (p_profile, 'confirmation', 'Confirmation after probation', 'requested', auth.uid());
  end if;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Job descriptions and signing (employee → team leader → GM → MD)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.jd_documents (
  id uuid primary key default gen_random_uuid(),
  role_template_id uuid references public.role_templates(id) on delete set null,
  title text not null,
  version text not null default '1.0',
  body text,
  file_path text,
  active boolean not null default true,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.jd_signatures (
  id uuid primary key default gen_random_uuid(),
  jd_id uuid not null references public.jd_documents(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,   -- whose job description
  step text not null check (step in ('employee', 'team_leader', 'gm', 'md')),
  signer_id uuid references public.profiles(id) on delete set null,
  signed_name text, signed_at timestamptz,
  unique (jd_id, profile_id, step)
);
alter table public.jd_documents enable row level security;
alter table public.jd_signatures enable row level security;
revoke all on public.jd_documents, public.jd_signatures from anon, authenticated;

create or replace function public.os_jd_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_hr_staff() then raise exception 'Only HR keeps job descriptions' using errcode = '42501'; end if;
  if nullif(btrim(p->>'title'), '') is null then raise exception 'Name the job description'; end if;
  if v_id is null then
    insert into public.jd_documents (role_template_id, title, version, body, file_path, created_by)
    values (nullif(p->>'role_template_id', '')::uuid, btrim(p->>'title'), coalesce(nullif(btrim(p->>'version'), ''), '1.0'), nullif(p->>'body', ''), nullif(p->>'file_path', ''), auth.uid())
    returning id into v_id;
    -- A new version for a role retires the old one (signatures on it stay as the record).
    update public.jd_documents set active = false where role_template_id = nullif(p->>'role_template_id', '')::uuid and id <> v_id and nullif(p->>'role_template_id', '') is not null;
  else
    update public.jd_documents set title = btrim(p->>'title'), version = coalesce(nullif(btrim(p->>'version'), ''), version), body = nullif(p->>'body', ''),
      file_path = coalesce(nullif(p->>'file_path', ''), file_path), active = coalesce((p->>'active')::boolean, active)
    where id = v_id and not exists (select 1 from public.jd_signatures s where s.jd_id = v_id and s.signed_at is not null);
    if not found then raise exception 'Someone has signed this version. Make a new version instead.'; end if;
  end if;
  return v_id;
end;
$$;

-- Ask a person to sign the job description of their role (HR, or at joining). The GM's own skips the team leader step; the MD signs only as MD.
create or replace function public.os_jd_request(p_profile uuid, p_jd uuid default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_jd uuid := p_jd; v_role uuid; v_code text;
begin
  if not public.os_hr_staff() then raise exception 'Only HR sends job descriptions' using errcode = '42501'; end if;
  select role_template_id into v_role from public.user_access where user_id = p_profile;
  select code into v_code from public.role_templates where id = v_role;
  if v_jd is null then select id into v_jd from public.jd_documents where role_template_id = v_role and active order by created_at desc limit 1; end if;
  if v_jd is null then return null; end if;
  insert into public.jd_signatures (jd_id, profile_id, step)
  select v_jd, p_profile, s from unnest(case when v_code = 'md' then array['md'] when v_code = 'gm' then array['employee', 'md'] else array['employee', 'team_leader', 'gm', 'md'] end) s
  on conflict do nothing;
  perform public.os_notify('hr.jd_to_sign', 'Please read and sign your job description', (select title from public.jd_documents where id = v_jd), '/me', p_profile, 'jd', v_jd);
  return v_jd;
end;
$$;

-- Sign the next step that is yours. Order: the employee first, then their team leader, then the GM, then the MD.
create or replace function public.os_jd_sign(p_sig uuid, p_name text)
returns void language plpgsql security definer set search_path = public as $$
declare s public.jd_signatures; v_ok boolean; v_role text := public.os_my_role_code(); v_lead uuid;
begin
  select * into s from public.jd_signatures where id = p_sig for update;
  if s.id is null or s.signed_at is not null then raise exception 'Nothing to sign here'; end if;
  if nullif(btrim(p_name), '') is null then raise exception 'Type your full name to sign'; end if;
  if exists (select 1 from public.jd_signatures x where x.jd_id = s.jd_id and x.profile_id = s.profile_id and x.signed_at is null
             and array_position(array['employee', 'team_leader', 'gm', 'md'], x.step) < array_position(array['employee', 'team_leader', 'gm', 'md'], s.step)) then
    raise exception 'The earlier signatures are not done yet';
  end if;
  select reports_to into v_lead from public.user_access where user_id = s.profile_id;
  v_ok := case s.step when 'employee' then s.profile_id = auth.uid()
                      when 'team_leader' then v_lead = auth.uid() or (v_lead is null and v_role = 'gm')
                      when 'gm' then v_role = 'gm'
                      when 'md' then v_role = 'md' end;
  if not coalesce(v_ok, false) then raise exception 'This signature is not yours' using errcode = '42501'; end if;
  update public.jd_signatures set signer_id = auth.uid(), signed_name = btrim(p_name), signed_at = now() where id = p_sig;
  -- tell the next signer
  perform public.os_notify('hr.jd_to_sign', 'Job description to sign: ' || (select full_name from public.profiles where id = s.profile_id), null, '/me',
    case n.step when 'team_leader' then coalesce(v_lead, (select ua.user_id from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id where rt.code = 'gm' and ua.is_active limit 1))
                when 'gm' then (select ua.user_id from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id where rt.code = 'gm' and ua.is_active limit 1)
                when 'md' then (select ua.user_id from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id where rt.code = 'md' and ua.is_active limit 1) end,
    'jd', s.jd_id)
  from (select step from public.jd_signatures x where x.jd_id = s.jd_id and x.profile_id = s.profile_id and x.signed_at is null
        order by array_position(array['employee', 'team_leader', 'gm', 'md'], x.step) limit 1) n;
end;
$$;

-- Is the next signature on this person's job description mine to give?
create or replace function public.os_jd_my_turn(p_person uuid, p_step text)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(case p_step
    when 'employee' then p_person = auth.uid()
    when 'team_leader' then (select reports_to from public.user_access where user_id = p_person) = auth.uid()
                            or ((select reports_to from public.user_access where user_id = p_person) is null and public.os_my_role_code() = 'gm')
    when 'gm' then public.os_my_role_code() = 'gm'
    when 'md' then public.os_my_role_code() = 'md' end, false);
$$;

-- Who has signed what; each person sees their own and the signatures waiting for them.
create or replace view public.jd_signing_list as
select j.id as jd_id, j.title, j.version, j.body, j.file_path, s.profile_id, p.full_name as person, p.department,
       jsonb_agg(jsonb_build_object('id', s.id, 'step', s.step, 'signed_name', s.signed_name, 'signed_at', s.signed_at, 'signer', sp.full_name)
                 order by array_position(array['employee', 'team_leader', 'gm', 'md'], s.step)) as steps,
       bool_and(s.signed_at is not null) as complete,
       (select x.id from public.jd_signatures x where x.jd_id = j.id and x.profile_id = s.profile_id and x.signed_at is null
        order by array_position(array['employee', 'team_leader', 'gm', 'md'], x.step) limit 1) as next_sig,
       (select x.step from public.jd_signatures x where x.jd_id = j.id and x.profile_id = s.profile_id and x.signed_at is null
        order by array_position(array['employee', 'team_leader', 'gm', 'md'], x.step) limit 1) as next_step,
       public.os_jd_my_turn(s.profile_id, (select x.step from public.jd_signatures x where x.jd_id = j.id and x.profile_id = s.profile_id and x.signed_at is null
        order by array_position(array['employee', 'team_leader', 'gm', 'md'], x.step) limit 1)) as my_turn
from public.jd_signatures s join public.jd_documents j on j.id = s.jd_id join public.profiles p on p.id = s.profile_id
left join public.profiles sp on sp.id = s.signer_id
where public.os_hr_can_see(s.profile_id) or public.os_my_role_code() in ('gm', 'md')
group by j.id, s.profile_id, p.full_name, p.department;

create or replace view public.jd_document_list as
select j.*, rt.name as role_name,
       (select count(distinct profile_id) from public.jd_signatures s where s.jd_id = j.id) as people,
       (select count(*) from (select profile_id from public.jd_signatures s where s.jd_id = j.id group by profile_id having bool_and(signed_at is not null)) x) as fully_signed
from public.jd_documents j left join public.role_templates rt on rt.id = j.role_template_id
where public.os_is_staff_user();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Reviews (quarterly and yearly) with an increment band
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.hr_reviews (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('quarter', 'year')),
  period text not null,                         -- e.g. 2026-Q3, FY 2026-27
  self_note text,
  rating int check (rating between 1 and 5),
  strengths text, improve text, training text,
  scorecard_avg numeric(5,1),
  increment_from numeric(5,2), increment_to numeric(5,2),
  increment_pct numeric(5,2),
  status text not null default 'self' check (status in ('self', 'manager', 'to_approve', 'approved', 'entered')),
  manager_id uuid references public.profiles(id) on delete set null,
  approved_by uuid references public.profiles(id) on delete set null, approved_at timestamptz,
  entered_by uuid references public.profiles(id) on delete set null, entered_at timestamptz,
  created_at timestamptz not null default now(),
  unique (profile_id, kind, period)
);
alter table public.hr_reviews enable row level security;
revoke all on public.hr_reviews from anon, authenticated;

-- HR opens a review round for a list of people (or everyone active).
create or replace function public.os_review_open(p_kind text, p_period text, p_people uuid[] default null)
returns int language plpgsql security definer set search_path = public as $$
declare n int; r record;
begin
  if not public.os_hr_staff() then raise exception 'Only HR opens reviews' using errcode = '42501'; end if;
  if p_kind not in ('quarter', 'year') or nullif(btrim(p_period), '') is null then raise exception 'Pick quarter or year, and the period'; end if;
  insert into public.hr_reviews (profile_id, kind, period, manager_id, scorecard_avg)
  select ua.user_id, p_kind, btrim(p_period), ua.reports_to,
         (select round(avg(k.score), 1) from public.kpi_scorecards k where k.user_id = ua.user_id and k.status = 'approved'
            and k.month >= (current_date - case when p_kind = 'year' then 365 else 92 end))
  from public.user_access ua join public.profiles p on p.id = ua.user_id
  where ua.is_active and ua.user_type = 'staff' and coalesce(p.is_active, true) and (p_people is null or ua.user_id = any(p_people))
  on conflict do nothing;
  get diagnostics n = row_count;
  for r in select id, profile_id from public.hr_reviews where kind = p_kind and period = btrim(p_period) and status = 'self' and created_at > now() - interval '1 minute' loop
    perform public.os_notify('hr.review_due', 'Your ' || case when p_kind = 'year' then 'yearly' else 'quarterly' end || ' review: please add your note', p_period, '/me', r.profile_id, 'review', r.id);
  end loop;
  return n;
end;
$$;

-- Self note → manager rating and notes → (year) HR sends for approval with the band → GM/MD approve the % → HR marks it entered in SalaryBox.
create or replace function public.os_review_save(p_id uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare r public.hr_reviews; v_band jsonb;
begin
  select * into r from public.hr_reviews where id = p_id for update;
  if r.id is null then raise exception 'Review not found'; end if;
  if r.status = 'self' then
    if r.profile_id <> auth.uid() and not public.os_hr_staff() then raise exception 'This step is for the person' using errcode = '42501'; end if;
    update public.hr_reviews set self_note = nullif(btrim(p->>'self_note'), ''), status = 'manager' where id = p_id;
    perform public.os_notify('hr.review_due', 'Review to fill: ' || (select full_name from public.profiles where id = r.profile_id), r.period, '/hr/reviews', r.manager_id, 'review', r.id);
  elsif r.status = 'manager' then
    if not (public.os_is_manager_of(auth.uid(), r.profile_id) or public.os_hr_staff()) then raise exception 'This step is for the manager' using errcode = '42501'; end if;
    if nullif(p->>'rating', '') is null then raise exception 'Give a rating from 1 to 5'; end if;
    if (p->>'rating')::int in (1, 5) and nullif(btrim(p->>'strengths'), '') is null and nullif(btrim(p->>'improve'), '') is null then
      raise exception 'A rating of 1 or 5 needs a reason';
    end if;
    v_band := (select value from public.os_settings where key = 'appraisal.bands')->(p->>'rating');
    update public.hr_reviews set rating = (p->>'rating')::int, strengths = nullif(btrim(p->>'strengths'), ''), improve = nullif(btrim(p->>'improve'), ''),
      training = nullif(btrim(p->>'training'), ''),
      increment_from = case when r.kind = 'year' then (v_band->>0)::numeric end, increment_to = case when r.kind = 'year' then (v_band->>1)::numeric end,
      status = case when r.kind = 'year' then 'to_approve' else 'approved' end,
      approved_at = case when r.kind = 'quarter' then now() end
    where id = p_id;
  elsif r.status = 'to_approve' then
    if not public.os_is_top_exec() then raise exception 'Only the GM or MD approve an increment' using errcode = '42501'; end if;
    if nullif(p->>'increment_pct', '') is null then raise exception 'Enter the increment %%'; end if;
    update public.hr_reviews set increment_pct = (p->>'increment_pct')::numeric, status = 'approved', approved_by = auth.uid(), approved_at = now() where id = p_id;
    insert into public.hr_letters (profile_id, kind, purpose, status, requested_by)
    values (r.profile_id, 'increment', 'Increment of ' || (p->>'increment_pct') || '% from the ' || r.period || ' review', 'requested', auth.uid());
  elsif r.status = 'approved' and r.kind = 'year' then
    if not public.os_hr_staff() then raise exception 'Only HR' using errcode = '42501'; end if;
    update public.hr_reviews set status = 'entered', entered_by = auth.uid(), entered_at = now() where id = p_id;
  else
    raise exception 'This review is closed';
  end if;
end;
$$;

create or replace view public.hr_review_list as
select r.*, p.full_name as person, p.department, p.job_title, m.full_name as manager_name, ap.full_name as approved_by_name,
       case when public.os_hr_staff() or public.os_is_top_exec() or r.profile_id = auth.uid() then case when p.salary_type = 'Monthly' then p.ctc_amount * 12 else p.ctc_amount end end as current_ctc
from public.hr_reviews r join public.profiles p on p.id = r.profile_id left join public.profiles m on m.id = r.manager_id left join public.profiles ap on ap.id = r.approved_by
where public.os_hr_can_see(r.profile_id);

create or replace view public.hr_probation_list as
select b.*, p.full_name as person, p.department, p.job_title, ua.reports_to, m.full_name as manager_name, (b.ends_on - current_date) as days_left
from public.hr_probation b join public.profiles p on p.id = b.profile_id left join public.user_access ua on ua.user_id = b.profile_id
left join public.profiles m on m.id = ua.reports_to
where public.os_hr_can_see(b.profile_id);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. HR letters
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.hr_letters (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('salary_certificate', 'experience', 'relieving', 'address_proof', 'employment', 'confirmation', 'increment', 'offer')),
  purpose text,
  status text not null default 'requested' check (status in ('requested', 'issued', 'declined')),
  number text unique,
  body text,
  decision_note text,
  requested_by uuid references public.profiles(id) on delete set null,
  issued_by uuid references public.profiles(id) on delete set null, issued_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.hr_letters enable row level security;
revoke all on public.hr_letters from anon, authenticated;

create or replace function public.os_letter_request(p_kind text, p_purpose text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if not public.os_is_staff_user() then raise exception 'Staff only' using errcode = '42501'; end if;
  if p_kind not in ('salary_certificate', 'experience', 'address_proof', 'employment') then raise exception 'HR issues that letter on its own'; end if;
  if exists (select 1 from public.hr_letters where profile_id = auth.uid() and kind = p_kind and status = 'requested') then raise exception 'You already asked for this letter'; end if;
  insert into public.hr_letters (profile_id, kind, purpose, requested_by) values (auth.uid(), p_kind, nullif(btrim(p_purpose), ''), auth.uid()) returning id into v_id;
  return v_id;
end;
$$;

-- HR raises a letter for someone (relieving, experience, …) to issue later.
create or replace function public.os_hr_letter_raise(p_profile uuid, p_kind text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if not public.os_hr_staff() then raise exception 'Only HR' using errcode = '42501'; end if;
  if p_profile is null then raise exception 'Pick the person'; end if;
  if p_kind not in ('salary_certificate', 'experience', 'relieving', 'address_proof', 'employment', 'confirmation') then raise exception 'Unknown letter'; end if;
  insert into public.hr_letters (profile_id, kind, requested_by) values (p_profile, p_kind, auth.uid()) returning id into v_id;
  return v_id;
end;
$$;

-- HR issues: the letter text is written from the person's details and frozen with a number. Experience and relieving
-- letters wait until company items are back.
create or replace function public.os_letter_issue(p_id uuid, p_body text default null, p_decline text default null)
returns text language plpgsql security definer set search_path = public as $$
declare l public.hr_letters; p public.profiles; v_co text := coalesce((select value->>'legal_name' from public.os_settings where key = 'company.profile'), 'Minimal Stroke Studio Pvt. Ltd.');
        v_body text; v_no text; v_ex public.hr_exits; v_inc text;
begin
  if not public.os_hr_staff() then raise exception 'Only HR issues letters' using errcode = '42501'; end if;
  select * into l from public.hr_letters where id = p_id for update;
  if l.id is null or l.status <> 'requested' then raise exception 'This letter is not waiting'; end if;
  if p_decline is not null then
    update public.hr_letters set status = 'declined', decision_note = btrim(p_decline), issued_by = auth.uid(), issued_at = now() where id = p_id;
    return null;
  end if;
  select * into p from public.profiles where id = l.profile_id;
  select * into v_ex from public.hr_exits where profile_id = l.profile_id;
  if l.kind in ('experience', 'relieving') and exists (select 1 from public.company_assets where holder_id = l.profile_id and status = 'issued') then
    raise exception 'Company items are still with this person.';
  end if;
  v_inc := (select increment_pct::text from public.hr_reviews where profile_id = l.profile_id and status in ('approved', 'entered') and increment_pct is not null order by approved_at desc limit 1);
  v_body := coalesce(nullif(btrim(p_body), ''), case l.kind
    when 'salary_certificate' then 'This is to certify that ' || p.full_name || ' (employee no. ' || coalesce(p.employee_id, '—') || ') is working with ' || v_co || ' as ' || coalesce(p.job_title, 'a member of staff')
         || ' since ' || coalesce(to_char(p.joining_date, 'DD Month YYYY'), '—') || ', with a yearly salary (CTC) of ₹' || coalesce(to_char(case when p.salary_type = 'Monthly' then p.ctc_amount * 12 else p.ctc_amount end, 'FM99,99,99,990'), '—') || '.'
         || coalesce(' This certificate is issued for ' || l.purpose || '.', '')
    when 'employment' then 'This is to confirm that ' || p.full_name || ' is employed with ' || v_co || ' as ' || coalesce(p.job_title, 'a member of staff') || ' since ' || coalesce(to_char(p.joining_date, 'DD Month YYYY'), '—') || '.'
         || coalesce(' Issued for ' || l.purpose || '.', '')
    when 'address_proof' then 'This is to confirm that ' || p.full_name || ' is employed with ' || v_co || ' since ' || coalesce(to_char(p.joining_date, 'DD Month YYYY'), '—') || '. Issued on request as proof of employment for address verification.'
    when 'experience' then 'This is to certify that ' || p.full_name || ' worked with ' || v_co || ' as ' || coalesce(p.job_title, 'a member of staff') || ' from ' || coalesce(to_char(p.joining_date, 'DD Month YYYY'), '—')
         || ' to ' || coalesce(to_char(coalesce(v_ex.last_day, p.date_of_leaving), 'DD Month YYYY'), '—') || '. We wish them the very best.'
    when 'relieving' then 'This is to confirm that ' || p.full_name || ' has been relieved from the services of ' || v_co || ' at the close of ' || coalesce(to_char(coalesce(v_ex.last_day, p.date_of_leaving), 'DD Month YYYY'), '—')
         || ', with all dues and company items settled.'
    when 'confirmation' then 'Dear ' || p.full_name || ', we are pleased to confirm your employment as ' || coalesce(p.job_title, 'a member of staff') || ' with ' || v_co || ' after the successful completion of your probation.'
    when 'increment' then 'Dear ' || p.full_name || ', in recognition of your work, we are pleased to revise your yearly salary by ' || coalesce(v_inc, '—') || '%. HR will share the revised breakup.'
    else coalesce(l.purpose, '') end);
  v_no := public.next_document_number('hr_letter', null);
  update public.hr_letters set status = 'issued', number = v_no, body = v_body, issued_by = auth.uid(), issued_at = now() where id = p_id;
  perform public.os_notify('hr.letter_ready', 'Your letter is ready', v_no, '/me', l.profile_id, 'hr_letter', p_id);
  return v_no;
end;
$$;

-- Letterhead for printed HR letters: company name, address, GSTIN, phone, email only (never bank details).
create or replace function public.os_hr_letterhead()
returns jsonb language sql stable security definer set search_path = public as $$
  select case when public.os_is_staff_user() then
    (select jsonb_build_object('legal_name', value->>'legal_name', 'address', value->>'address', 'gstin', value->>'gstin', 'phone', value->>'phone',
       'email', value->>'email', 'cin', value->>'cin') from public.os_settings where key = 'company.profile') end;
$$;

create or replace view public.hr_letter_list as
select l.*, p.full_name as person, p.employee_id, p.job_title, p.department, ib.full_name as issued_by_name, ib.job_title as issued_by_title
from public.hr_letters l join public.profiles p on p.id = l.profile_id left join public.profiles ib on ib.id = l.issued_by
where l.profile_id = auth.uid() or public.os_hr_staff();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Company assets
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.company_assets (
  id uuid primary key default gen_random_uuid(),
  tag text not null unique,
  kind text not null default 'phone' check (kind in ('phone', 'laptop', 'tablet', 'sim', 'tool', 'vehicle', 'furniture', 'other')),
  name text not null,
  serial text,
  value numeric(12,2),
  bought_on date,
  holder_id uuid references public.profiles(id) on delete set null,
  status text not null default 'store' check (status in ('store', 'issued', 'repair', 'lost', 'retired')),
  condition text,
  note text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.asset_moves (
  id uuid primary key default gen_random_uuid(),
  asset_id uuid not null references public.company_assets(id) on delete cascade,
  action text not null check (action in ('issue', 'return', 'repair', 'lost', 'recovered_cost', 'retire')),
  profile_id uuid references public.profiles(id) on delete set null,
  condition text, note text,
  acked_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.company_assets enable row level security;
alter table public.asset_moves enable row level security;
revoke all on public.company_assets, public.asset_moves from anon, authenticated;

create or replace function public.os_asset_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select public.os_hr_staff() or public.os_my_role_code() in ('admin_exec', 'factory_admin');
$$;

create or replace function public.os_company_asset_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_asset_admin() then raise exception 'Only HR or Admin keep the asset list' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Name the item'; end if;
  if v_id is null then
    insert into public.company_assets (tag, kind, name, serial, value, bought_on, condition, note, created_by)
    values (coalesce(nullif(upper(btrim(p->>'tag')), ''), public.next_document_number('company_asset', null)), coalesce(nullif(p->>'kind', ''), 'other'), btrim(p->>'name'),
      nullif(btrim(p->>'serial'), ''), nullif(p->>'value', '')::numeric, nullif(p->>'bought_on', '')::date, nullif(btrim(p->>'condition'), ''), nullif(btrim(p->>'note'), ''), auth.uid())
    returning id into v_id;
  else
    update public.company_assets set kind = coalesce(nullif(p->>'kind', ''), kind), name = btrim(p->>'name'), serial = nullif(btrim(p->>'serial'), ''),
      value = nullif(p->>'value', '')::numeric, condition = nullif(btrim(p->>'condition'), ''), note = nullif(btrim(p->>'note'), '') where id = v_id;
  end if;
  return v_id;
exception when unique_violation then raise exception 'That tag is already used';
end;
$$;

-- issue (to a person; they confirm in the app), return, repair, lost, recovered_cost (HR recovers the value), retire.
create or replace function public.os_company_asset_move(p_asset uuid, p_action text, p_person uuid default null, p_note text default null, p_condition text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.company_assets; v_move uuid;
begin
  if not public.os_asset_admin() then raise exception 'Only HR or Admin move company items' using errcode = '42501'; end if;
  select * into a from public.company_assets where id = p_asset for update;
  if a.id is null then raise exception 'Item not found'; end if;
  if p_action = 'issue' then
    if a.status <> 'store' then raise exception 'This item is not in the store'; end if;
    if p_person is null then raise exception 'Pick the person'; end if;
    update public.company_assets set status = 'issued', holder_id = p_person, condition = coalesce(nullif(btrim(p_condition), ''), condition) where id = p_asset;
  elsif p_action = 'return' then
    if a.status not in ('issued', 'repair') then raise exception 'This item is not out'; end if;
    update public.company_assets set status = 'store', holder_id = null, condition = coalesce(nullif(btrim(p_condition), ''), condition) where id = p_asset;
  elsif p_action = 'repair' then
    update public.company_assets set status = 'repair' where id = p_asset;
  elsif p_action in ('lost', 'recovered_cost') then
    if nullif(btrim(p_note), '') is null then raise exception 'Note what happened'; end if;
    if p_action = 'recovered_cost' and not public.os_is_top_exec() then raise exception 'Only the GM approves recovering the cost instead of the item' using errcode = '42501'; end if;
    update public.company_assets set status = 'lost', holder_id = null where id = p_asset;
  elsif p_action = 'retire' then
    update public.company_assets set status = 'retired', holder_id = null where id = p_asset and status in ('store', 'repair', 'lost');
    if not found then raise exception 'Take the item back first'; end if;
  else raise exception 'Unknown step';
  end if;
  insert into public.asset_moves (asset_id, action, profile_id, condition, note, created_by)
  values (p_asset, p_action, coalesce(p_person, a.holder_id), nullif(btrim(p_condition), ''), nullif(btrim(p_note), ''), auth.uid()) returning id into v_move;
  if p_action = 'issue' then
    perform public.os_notify('hr.asset_to_confirm', 'Please confirm you received: ' || a.name, a.tag, '/me', p_person, 'asset_move', v_move);
  end if;
end;
$$;

create or replace function public.os_company_asset_ack(p_move uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.asset_moves set acked_at = now() where id = p_move and profile_id = auth.uid() and action = 'issue' and acked_at is null;
  if not found then raise exception 'Nothing to confirm'; end if;
end;
$$;

create or replace view public.company_asset_list as
select a.*, h.full_name as holder_name, h.department as holder_department,
       (select jsonb_build_object('id', m.id, 'at', m.created_at, 'acked_at', m.acked_at) from public.asset_moves m where m.asset_id = a.id and m.action = 'issue' order by m.created_at desc limit 1) as last_issue
from public.company_assets a left join public.profiles h on h.id = a.holder_id
where public.os_asset_admin() or a.holder_id = auth.uid();

create or replace view public.hr_people_list as
select p.id, p.full_name, p.employee_id, p.department, p.job_title, p.branch, p.joining_date, p.date_of_leaving, coalesce(p.is_active, true) as active,
       ua.reports_to, m.full_name as manager_name, rt.name as role_name,
       (select jsonb_agg(jsonb_build_object('id', i.id, 'item', i.item, 'done_at', i.done_at, 'note', i.note) order by i.sort) from public.hr_checklist_items i where i.profile_id = p.id and i.kind = 'join') as joining,
       (select jsonb_agg(jsonb_build_object('id', i.id, 'item', i.item, 'done_at', i.done_at, 'note', i.note) order by i.sort) from public.hr_checklist_items i where i.profile_id = p.id and i.kind = 'exit') as leaving,
       (select row_to_json(e)::jsonb from public.hr_exits e where e.profile_id = p.id) as exit,
       (select count(*) from public.company_assets a where a.holder_id = p.id and a.status = 'issued') as assets_held
from public.profiles p left join public.user_access ua on ua.user_id = p.id left join public.profiles m on m.id = ua.reports_to
left join public.role_templates rt on rt.id = ua.role_template_id
where public.os_hr_staff() and coalesce(ua.user_type, 'staff') = 'staff';

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Announcements
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.announcements (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  body text not null,
  language text not null default 'en' check (language in ('en', 'hi', 'mr')),
  departments text[] not null default '{}',     -- empty = everyone
  branches text[] not null default '{}',
  needs_agree boolean not null default false,   -- policies: "I have read and agree"
  pinned_until date,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.announcement_reads (
  announcement_id uuid not null references public.announcements(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  read_at timestamptz not null default now(),
  agreed boolean not null default false,
  primary key (announcement_id, profile_id)
);
alter table public.announcements enable row level security;
alter table public.announcement_reads enable row level security;
revoke all on public.announcements, public.announcement_reads from anon, authenticated;

create or replace function public.os_announcement_for(a public.announcements, p_person uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles p left join public.user_access ua on ua.user_id = p.id
                 where p.id = p_person and coalesce(p.is_active, true) and coalesce(ua.user_type, 'staff') = 'staff'
                   and (cardinality(a.departments) = 0 or p.department = any(a.departments) or ua.department_code = any(a.departments))
                   and (cardinality(a.branches) = 0 or p.branch = any(a.branches)));
$$;

create or replace function public.os_announcement_post(p jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare a public.announcements; n int := 0; r record;
begin
  if not (public.os_hr_staff() or public.os_is_top_exec()) then raise exception 'Only HR or the GM post announcements' using errcode = '42501'; end if;
  if nullif(btrim(p->>'title'), '') is null or nullif(btrim(p->>'body'), '') is null then raise exception 'Write a title and the message'; end if;
  insert into public.announcements (title, body, language, departments, branches, needs_agree, pinned_until, created_by)
  values (btrim(p->>'title'), btrim(p->>'body'), coalesce(nullif(p->>'language', ''), 'en'),
    coalesce((select array_agg(x) from jsonb_array_elements_text(p->'departments') x where btrim(x) <> ''), '{}'),
    coalesce((select array_agg(x) from jsonb_array_elements_text(p->'branches') x where btrim(x) <> ''), '{}'),
    coalesce((p->>'needs_agree')::boolean, false), nullif(p->>'pinned_until', '')::date, auth.uid())
  returning * into a;
  for r in select p2.id from public.profiles p2 where public.os_announcement_for(a, p2.id) loop
    perform public.os_notify('hr.announcement', a.title, left(a.body, 140), '/me', r.id, 'announcement', a.id);
    n := n + 1;
  end loop;
  return n;
end;
$$;

create or replace function public.os_announcement_read(p_id uuid, p_agree boolean default false)
returns void language plpgsql security definer set search_path = public as $$
declare a public.announcements;
begin
  select * into a from public.announcements where id = p_id;
  if a.id is null or not public.os_announcement_for(a, auth.uid()) then raise exception 'Not for you'; end if;
  insert into public.announcement_reads (announcement_id, profile_id, agreed) values (p_id, auth.uid(), coalesce(p_agree, false))
  on conflict (announcement_id, profile_id) do update set agreed = announcement_reads.agreed or excluded.agreed;
end;
$$;

create or replace view public.announcement_list as
select a.*, p.full_name as posted_by,
       (select row_to_json(r)::jsonb from public.announcement_reads r where r.announcement_id = a.id and r.profile_id = auth.uid()) as my_read,
       case when public.os_hr_staff() then (select count(*) from public.profiles x where public.os_announcement_for(a, x.id)) end as audience,
       case when public.os_hr_staff() then (select count(*) from public.announcement_reads r where r.announcement_id = a.id) end as reads,
       case when public.os_hr_staff() then (select count(*) from public.announcement_reads r where r.announcement_id = a.id and r.agreed) end as agreed
from public.announcements a left join public.profiles p on p.id = a.created_by
where public.os_hr_staff() or public.os_announcement_for(a, auth.uid());

-- Who has not read an announcement (HR sends a reminder from here).
create or replace function public.os_announcement_unread(p_id uuid)
returns table (profile_id uuid, full_name text, department text) language plpgsql stable security definer set search_path = public as $$
declare a public.announcements;
begin
  if not public.os_hr_staff() then raise exception 'Only HR' using errcode = '42501'; end if;
  select * into a from public.announcements where id = p_id;
  return query select p.id, p.full_name, p.department from public.profiles p
    where public.os_announcement_for(a, p.id) and not exists (select 1 from public.announcement_reads r where r.announcement_id = p_id and r.profile_id = p.id
      and (r.agreed or not a.needs_agree)) order by p.full_name;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Staff purchases and incentives (lists for HR to enter in SalaryBox)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.staff_purchases (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  description text not null,
  qty int not null default 1 check (qty > 0),
  mrp numeric(12,2) not null,
  staff_price numeric(12,2) not null,
  pay_by text not null default 'link' check (pay_by in ('link', 'salary')),
  instalments int not null default 1 check (instalments between 1 and 12),
  status text not null default 'to_approve' check (status in ('to_approve', 'approved', 'declined', 'entered', 'cancelled')),
  decision_note text,
  approved_by uuid references public.profiles(id) on delete set null, approved_at timestamptz,
  entered_by uuid references public.profiles(id) on delete set null, entered_at timestamptz,
  created_at timestamptz not null default now()
);
create table if not exists public.hr_incentives (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles(id) on delete cascade,
  month date not null,
  score numeric(5,1) not null,
  amount numeric(12,2) not null,
  scorecard_id uuid references public.kpi_scorecards(id) on delete set null,
  status text not null default 'to_enter' check (status in ('to_enter', 'entered', 'cancelled')),
  entered_by uuid references public.profiles(id) on delete set null, entered_at timestamptz,
  unique (profile_id, month)
);
alter table public.staff_purchases enable row level security;
alter table public.hr_incentives enable row level security;
revoke all on public.staff_purchases, public.hr_incentives from anon, authenticated;

-- Product search for staff purchases (catalogue items, MRP only), for staff who don't otherwise see the catalogue.
create or replace function public.os_staff_product_search(p_q text)
returns table (id uuid, name text, code text, mrp numeric) language sql stable security definer set search_path = public as $$
  select p.id, p.name, p.code, p.mrp from public.products p
  where public.os_is_staff_user() and p.is_catalogue and not p.archived and p.mrp > 0 and length(btrim(coalesce(p_q, ''))) >= 2
    and (p.name ilike '%' || btrim(p_q) || '%' or p.code ilike '%' || btrim(p_q) || '%')
  order by p.name limit 20;
$$;

create or replace function public.os_staff_purchase_ask(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_mrp numeric; v_name text; v_qty int := greatest(coalesce(nullif(p->>'qty', '')::int, 1), 1);
        v_price numeric; v_used numeric; v_limit numeric := public.os_setting_num('staff_purchase.limit', 100000);
begin
  if not public.os_is_staff_user() then raise exception 'Staff only' using errcode = '42501'; end if;
  if nullif(p->>'product_id', '') is not null then
    select mrp, name into v_mrp, v_name from public.products where id = (p->>'product_id')::uuid;
  else
    v_mrp := nullif(p->>'mrp', '')::numeric; v_name := nullif(btrim(p->>'description'), '');
  end if;
  if v_mrp is null or v_mrp <= 0 or v_name is null then raise exception 'Pick the product (or describe it with its MRP)'; end if;
  v_price := round(v_mrp * v_qty * (1 - public.os_setting_num('staff_purchase.pct_off', 30) / 100.0), 0);
  select coalesce(sum(staff_price), 0) into v_used from public.staff_purchases
  where profile_id = auth.uid() and status in ('to_approve', 'approved', 'entered') and created_at >= date_trunc('year', now() - interval '3 months') + interval '3 months';
  if v_used + v_price > v_limit then raise exception 'This goes over your yearly staff purchase limit (₹% used of ₹%)', to_char(v_used, 'FM99,99,990'), to_char(v_limit, 'FM99,99,990'); end if;
  insert into public.staff_purchases (profile_id, product_id, description, qty, mrp, staff_price, pay_by, instalments)
  values (auth.uid(), nullif(p->>'product_id', '')::uuid, v_name, v_qty, v_mrp * v_qty, v_price, coalesce(nullif(p->>'pay_by', ''), 'link'),
    case when p->>'pay_by' = 'salary' then least(greatest(coalesce(nullif(p->>'instalments', '')::int, 1), 1), 12) else 1 end)
  returning id into v_id;
  perform public.os_notify('hr.staff_purchase', 'Staff purchase: ' || (select full_name from public.profiles where id = auth.uid()), v_name || ' · ₹' || to_char(v_price, 'FM99,99,990'), '/hr/purchases', null, 'staff_purchase', v_id);
  return v_id;
end;
$$;

create or replace function public.os_staff_purchase_decide(p_id uuid, p_step text, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_step in ('approved', 'declined') then
    if not public.os_is_top_exec() then raise exception 'Only the GM approves staff purchases' using errcode = '42501'; end if;
    if p_step = 'declined' and nullif(btrim(p_note), '') is null then raise exception 'Say why'; end if;
    update public.staff_purchases set status = p_step, decision_note = nullif(btrim(p_note), ''), approved_by = auth.uid(), approved_at = now() where id = p_id and status = 'to_approve';
  elsif p_step = 'entered' then
    if not public.os_hr_staff() then raise exception 'Only HR' using errcode = '42501'; end if;
    update public.staff_purchases set status = 'entered', entered_by = auth.uid(), entered_at = now() where id = p_id and status = 'approved';
  elsif p_step = 'cancelled' then
    update public.staff_purchases set status = 'cancelled' where id = p_id and status = 'to_approve' and (profile_id = auth.uid() or public.os_hr_staff());
  else raise exception 'Unknown step';
  end if;
  if not found then raise exception 'This purchase cannot move to that step'; end if;
end;
$$;

-- On the 3rd (sweep) or by HR: incentives for last month from approved scorecards.
create or replace function public.os_incentive_run(p_month date default null)
returns int language plpgsql security definer set search_path = public as $$
declare m date := coalesce(date_trunc('month', p_month)::date, (date_trunc('month', public.os_today()) - interval '1 month')::date); n int;
        v_bands jsonb := coalesce((select value from public.os_settings where key = 'incentive.bands'), '[]');
begin
  if auth.uid() is not null and not public.os_hr_staff() then raise exception 'Only HR' using errcode = '42501'; end if;
  insert into public.hr_incentives (profile_id, month, score, amount, scorecard_id)
  select k.user_id, m, k.score,
         (select (b->>'amount')::numeric from jsonb_array_elements(v_bands) b where k.score >= (b->>'min')::numeric order by (b->>'min')::numeric desc limit 1), k.id
  from public.kpi_scorecards k
  where k.month = m and k.status = 'approved' and k.score is not null
    and exists (select 1 from jsonb_array_elements(v_bands) b where k.score >= (b->>'min')::numeric)
  on conflict (profile_id, month) do nothing;
  get diagnostics n = row_count;
  return n;
end;
$$;

create or replace function public.os_incentive_entered(p_ids uuid[])
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not public.os_hr_staff() then raise exception 'Only HR' using errcode = '42501'; end if;
  update public.hr_incentives set status = 'entered', entered_by = auth.uid(), entered_at = now() where id = any(p_ids) and status = 'to_enter';
  get diagnostics n = row_count;
  return n;
end;
$$;

create or replace view public.staff_purchase_list as
select s.*, p.full_name as person, p.department, ap.full_name as approved_by_name
from public.staff_purchases s join public.profiles p on p.id = s.profile_id left join public.profiles ap on ap.id = s.approved_by
where s.profile_id = auth.uid() or public.os_hr_staff();

create or replace view public.hr_incentive_list as
select i.*, p.full_name as person, p.department, p.employee_id
from public.hr_incentives i join public.profiles p on p.id = i.profile_id
where i.profile_id = auth.uid() or public.os_hr_staff();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 10. Sweep and grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_hr_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare n_prob int := 0; n_inc int := 0; r record;
begin
  for r in select b.profile_id, b.ends_on, p.full_name, ua.reports_to from public.hr_probation b join public.profiles p on p.id = b.profile_id
           left join public.user_access ua on ua.user_id = b.profile_id
           where b.status in ('on', 'extended') and b.ends_on <= public.os_today() + 15 and b.reminded_at is null loop
    perform public.os_notify('hr.probation_due', 'Probation review due: ' || r.full_name, 'Ends ' || to_char(r.ends_on, 'DD Mon'), '/hr/people', r.reports_to, 'probation', r.profile_id);
    update public.hr_probation set reminded_at = now() where profile_id = r.profile_id;
    n_prob := n_prob + 1;
  end loop;
  if extract(day from public.os_today()) = 3 then n_inc := public.os_incentive_run(null); end if;
  return jsonb_build_object('probation', n_prob, 'incentives', n_inc);
end;
$$;

do $$
declare f text;
begin
  foreach f in array array['os_hr_staff()', 'os_hr_can_see(uuid)', 'os_hr_letterhead()', 'os_is_staff_user()', 'os_asset_admin()',
    'os_opening_save(jsonb)', 'os_opening_decide(uuid, boolean, text)', 'os_candidate_save(jsonb)', 'os_candidate_stage(uuid, text, text)',
    'os_interview_save(jsonb)', 'os_offer_make(jsonb)', 'os_offer_decide(uuid, boolean, text)', 'os_offer_send(uuid)',
    'os_hr_start_joining(uuid, uuid)', 'os_hr_check(uuid, boolean, text)', 'os_hr_start_exit(jsonb)', 'os_hr_settle_exit(uuid)',
    'os_probation_decide(uuid, text, text, date)', 'os_jd_save(jsonb)', 'os_jd_request(uuid, uuid)', 'os_jd_sign(uuid, text)', 'os_jd_my_turn(uuid, text)',
    'os_review_open(text, text, uuid[])', 'os_review_save(uuid, jsonb)', 'os_letter_request(text, text)', 'os_hr_letter_raise(uuid, text)', 'os_letter_issue(uuid, text, text)',
    'os_company_asset_save(jsonb)', 'os_company_asset_move(uuid, text, uuid, text, text)', 'os_company_asset_ack(uuid)',
    'os_announcement_post(jsonb)', 'os_announcement_read(uuid, boolean)', 'os_announcement_unread(uuid)',
    'os_staff_purchase_ask(jsonb)', 'os_staff_product_search(text)', 'os_staff_purchase_decide(uuid, text, text)', 'os_incentive_run(date)', 'os_incentive_entered(uuid[])'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
  foreach f in array array['os_offer_view(text)', 'os_offer_answer(text, boolean, text, text)', 'os_hr_sweep()'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;
revoke all on function public.os_announcement_for(public.announcements, uuid) from public, anon;
grant execute on function public.os_announcement_for(public.announcements, uuid) to authenticated;
grant execute on function public.os_incentive_run(date) to service_role;

revoke all on public.job_opening_list, public.candidate_list, public.jd_signing_list, public.jd_document_list, public.hr_review_list,
  public.hr_probation_list, public.hr_people_list, public.hr_letter_list, public.company_asset_list, public.announcement_list,
  public.staff_purchase_list, public.hr_incentive_list from public, anon;
grant select on public.job_opening_list, public.candidate_list, public.jd_signing_list, public.jd_document_list, public.hr_review_list,
  public.hr_probation_list, public.hr_people_list, public.hr_letter_list, public.company_asset_list, public.announcement_list,
  public.staff_purchase_list, public.hr_incentive_list to authenticated;

-- Résumés go to the private os-files bucket under hr/; HR alone may upload and open them.
drop policy if exists "OS files: HR resumes" on storage.objects;
create policy "OS files: HR resumes" on storage.objects for select to authenticated using (bucket_id = 'os-files' and name like 'hr/%' and public.os_hr_staff());
drop policy if exists "OS files: HR resumes upload" on storage.objects;
create policy "OS files: HR resumes upload" on storage.objects for insert to authenticated with check (bucket_id = 'os-files' and name like 'hr/%' and public.os_hr_staff());
