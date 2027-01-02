-- Step 62: Round 1 of the SOP manual. Adds approval by value (GM above ₹1 lakh, MD above ₹5 lakh), monthly budgets with green/yellow/red zones, the issue ladder, the MD red zone, the MD limit for credit notes (₹50,000) and quality checklists where a work centre has none. Changes no existing data.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270225100000') then raise exception 'Step already run: Step 62 is on live already. Nothing was changed.'; end if;
if not exists (select 1 from supabase_migrations.schema_migrations where version = '20270224100000') then raise exception 'Run Step 60 first. Nothing was changed.'; end if; end $guard$;

-- Round 1 from the old SOP manual ("Holy Grail"): control items that keep routine work away from the MD.
--  1. Approval by value: POs and bills above the GM limit need the GM, above the MD limit the MD.
--  2. Department budgets per month (by spending head), with spend worked out from POs, bills and marketing spend.
--  3. Green / yellow / red zones: within budget goes through; up to 10% over needs the GM; more needs the MD.
--  4. Issue ladder: raise a business problem; level 1 the person's head, 2 the GM, 3 the MD, 4 the Board.
--  5. MD red zone: five rules checked daily; the MD and GM are told when one turns red; an MD "only red zone" switch.
--  6. Credit notes and refunds above the MD limit need the MD.
--  7. Quality checklists from the manual, added only where a work centre has none.
-- Additive only. SalaryBox tables are only read.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 0. Settings and helpers
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('approval.gm_above', '100000', 'POs and bills above this need the GM to sign off (₹)'),
  ('approval.md_above', '500000', 'POs and bills above this need the MD to sign off (₹)'),
  ('budget.yellow_pct', '10', 'Up to this % over a monthly budget needs the GM; more needs the MD'),
  ('credit_note.md_above', '50000', 'Credit notes above this need the MD (₹)'),
  ('redzone.sales_pct', '60', 'Red zone: bookings in the last N days under this % of target'),
  ('redzone.sales_days', '14', 'Red zone: days of bookings looked at'),
  ('redzone.late_orders', '5', 'Red zone: more than this many high-value orders past their promised date'),
  ('redzone.high_value_order', '500000', 'Red zone: an order of this value or more counts as high value (₹)'),
  ('redzone.overspend_pct', '15', 'Red zone: this month''s spend over budget by more than this %'),
  ('redzone.reject_pct', '2', 'Red zone: pieces failing the quality check above this %'),
  ('redzone.reject_days', '30', 'Red zone: days of quality checks looked at'),
  ('md.only_red_zone', 'false', 'The MD gets only red-zone alerts, approvals that need the MD, and the briefs'),
  ('md.allowed_alerts', '["signoff.%", "redzone.%", "issue.%", "sales.discount_approval", "sales.pricing_approval", "sales.terms_approval", "sales.help_asked", "npd.signoff_needed", "hr.offer_to_approve", "hr.opening_to_approve", "credit_note.to_approve", "costing.to_approve", "catalogue.price_to_approve", "mis.morning_brief", "mis.weekly_pack", "marketing.post_to_approve", "marketing.broadcast_to_approve", "sales.campaign_to_approve", "office.cover"]',
   'Alerts the MD still gets when "only red zone" is on (a % matches any ending)'),
  ('issues.escalate_hours', '{"1": 48, "2": 48}', 'An issue not solved at a level in this many hours moves up by itself')
on conflict (key) do nothing;

create or replace function public.os_is_md(p_user uuid default null)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(p_user, auth.uid()) is not null and exists (
    select 1 from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
    where ua.user_id = coalesce(p_user, auth.uid()) and ua.is_active and rt.code = 'md');
$$;
revoke all on function public.os_is_md(uuid) from public, anon;
grant execute on function public.os_is_md(uuid) to authenticated, service_role;

create or replace function public.os_rupees(p numeric)
returns text language sql immutable as $$ select '₹' || to_char(round(coalesce(p, 0)), 'FM99,99,99,99,990'); $$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Budgets by spending head and month
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.budget_heads (
  code text primary key check (code ~ '^[a-z_]+$'),
  name text not null,
  owner_role text,
  note text,
  sort int not null default 100,
  is_active boolean not null default true
);
insert into public.budget_heads (code, name, owner_role, note, sort) values
  ('materials', 'Raw materials and bought items', 'purchase_manager', 'Purchase orders, by the month they are approved', 10),
  ('job_work', 'Job work', 'factory_manager', 'Job work bills, by bill date', 20),
  ('installation', 'Installation contractors', 'logistics_manager', 'Contractor bills, by bill date', 30),
  ('marketing', 'Marketing', 'digital_marketer', 'Campaign spend, by date', 40),
  ('overheads', 'Office and other bills', 'accountant', 'Other vendor bills, by bill date', 50)
on conflict (code) do nothing;

create table if not exists public.budgets (
  head_code text not null references public.budget_heads(code) on delete cascade,
  month date not null check (extract(day from month) = 1),
  amount numeric(14,2) not null check (amount >= 0),
  note text,
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now(),
  primary key (head_code, month)
);
alter table public.budget_heads enable row level security;
alter table public.budgets enable row level security;
revoke all on public.budget_heads, public.budgets from anon, authenticated;

alter table public.purchase_orders add column if not exists budget_head text references public.budget_heads(code);
alter table public.vendor_bills add column if not exists budget_head text references public.budget_heads(code);

-- Which head a bill counts against. Purchase bills follow their POs, which were already counted: none.
create or replace function public.os_bill_head(p_kind text, p_head text)
returns text language sql immutable as $$
  select coalesce(p_head, case p_kind when 'purchase' then null when 'job_work' then 'job_work'
                                      when 'contractor' then 'installation' else 'overheads' end);
$$;

-- Spend against a head in a month (committed POs, approved bills, campaign spend).
create or replace function public.os_budget_spent(p_head text, p_month date)
returns numeric language sql stable security definer set search_path = public as $$
  select coalesce((select sum(po.total) from public.purchase_orders po
                   where coalesce(po.budget_head, 'materials') = p_head
                     and po.status in ('approved', 'sent', 'partial', 'received')
                     and date_trunc('month', coalesce(po.approved_at, po.created_at) at time zone 'Asia/Kolkata')::date = p_month), 0)
       + coalesce((select sum(b.total) from public.vendor_bills b
                   where b.status in ('approved', 'part_paid', 'paid') and b.kind <> 'purchase'
                     and public.os_bill_head(b.kind, b.budget_head) = p_head
                     and date_trunc('month', b.bill_date)::date = p_month), 0)
       + case when p_head = 'marketing' then
           coalesce((select sum(s.amount) from public.marketing_spend s where date_trunc('month', s.spent_on)::date = p_month), 0)
         else 0 end;
$$;

create or replace function public.os_can_see_budgets()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or public.os_accounts_staff() or public.os_is_ops_manager()
    or coalesce(public.os_has_permission('purchase', 'approve'), false));
$$;

-- Budget against spend for a month, one row per head.
create or replace function public.os_budget_month(p_month date default null)
returns table (head_code text, name text, owner_role text, note text, budget numeric, spent numeric, left_amount numeric,
               used_pct numeric, zone text, budget_note text)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare v_month date := date_trunc('month', coalesce(p_month, public.os_today()))::date;
        v_yellow numeric := public.os_setting_num('budget.yellow_pct', 10);
begin
  if not public.os_can_see_budgets() then raise exception 'Budgets are for the GM, MD, Accounts and Purchase' using errcode = '42501'; end if;
  return query
  select h.code, h.name, h.owner_role, h.note, bu.amount, s.spent, bu.amount - s.spent,
         case when bu.amount > 0 then round(s.spent * 100 / bu.amount, 1) end,
         case when bu.amount is null then 'none' when s.spent <= bu.amount then 'green'
              when s.spent <= bu.amount * (1 + v_yellow / 100) then 'yellow' else 'red' end,
         bu.note
  from public.budget_heads h
  left join public.budgets bu on bu.head_code = h.code and bu.month = v_month
  cross join lateral (select public.os_budget_spent(h.code, v_month) as spent) s
  where h.is_active order by h.sort;
end;
$$;

-- Set a month's budgets: [{head_code, amount, note}]. GM or MD only. An empty amount removes the budget.
create or replace function public.os_budget_save(p_month date, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare v_month date := date_trunc('month', p_month)::date; r jsonb;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD set budgets' using errcode = '42501'; end if;
  if v_month is null then raise exception 'Pick the month'; end if;
  for r in select * from jsonb_array_elements(coalesce(p, '[]')) loop
    if not exists (select 1 from public.budget_heads where code = r->>'head_code') then raise exception 'Unknown budget head'; end if;
    if nullif(r->>'amount', '') is null then
      delete from public.budgets where head_code = r->>'head_code' and month = v_month;
    else
      if (r->>'amount')::numeric < 0 then raise exception 'A budget cannot be below zero'; end if;
      insert into public.budgets (head_code, month, amount, note, updated_by)
      values (r->>'head_code', v_month, round((r->>'amount')::numeric, 2), nullif(btrim(r->>'note'), ''), auth.uid())
      on conflict (head_code, month) do update set amount = excluded.amount, note = excluded.note,
        updated_by = auth.uid(), updated_at = now();
    end if;
  end loop;
end;
$$;

-- Copy last month's budgets into a month that has none.
create or replace function public.os_budget_copy_last(p_month date)
returns int language plpgsql security definer set search_path = public as $$
declare v_month date := date_trunc('month', p_month)::date; n int;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD set budgets' using errcode = '42501'; end if;
  insert into public.budgets (head_code, month, amount, note, updated_by)
  select head_code, v_month, amount, note, auth.uid() from public.budgets where month = (v_month - interval '1 month')::date
  on conflict (head_code, month) do nothing;
  get diagnostics n = row_count;
  return n;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Zones and sign-offs
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- What an amount needs: {level: null|gm|md, zone: green|yellow|red, reasons: [..], budget, spent, after}.
create or replace function public.os_signoff_need(p_amount numeric, p_head text, p_on date default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_month date := date_trunc('month', coalesce(p_on, public.os_today()))::date;
  v_gm numeric := public.os_setting_num('approval.gm_above', 100000);
  v_md numeric := public.os_setting_num('approval.md_above', 500000);
  v_yellow numeric := public.os_setting_num('budget.yellow_pct', 10);
  v_budget numeric; v_spent numeric; v_after numeric;
  v_level text; v_zone text := 'green'; v_reasons text[] := '{}'; v_name text;
begin
  if p_amount > v_md then v_level := 'md'; v_reasons := v_reasons || ('Over ' || public.os_rupees(v_md) || ', the MD''s limit');
  elsif p_amount > v_gm then v_level := 'gm'; v_reasons := v_reasons || ('Over ' || public.os_rupees(v_gm) || ', the GM''s limit');
  end if;
  if p_head is not null then
    select amount into v_budget from public.budgets where head_code = p_head and month = v_month;
    if v_budget is not null then
      select name into v_name from public.budget_heads where code = p_head;
      v_spent := public.os_budget_spent(p_head, v_month);
      v_after := v_spent + p_amount;
      if v_after > v_budget * (1 + v_yellow / 100) then
        v_zone := 'red'; v_level := 'md';
      elsif v_after > v_budget then
        v_zone := 'yellow'; if v_level is null then v_level := 'gm'; end if;
      end if;
      if v_zone <> 'green' then
        v_reasons := v_reasons || (v_name || ' goes to ' || public.os_rupees(v_after) || ' of its ' || public.os_rupees(v_budget)
          || ' budget for ' || to_char(v_month, 'FMMonth') || ' (' ||
          case when v_budget > 0 then round((v_after / v_budget - 1) * 100)::text || '% over)' else 'no money set aside)' end);
      end if;
    end if;
  end if;
  if v_level is not null and v_zone = 'green' then v_zone := case when v_level = 'md' then 'red' else 'yellow' end; end if;
  return jsonb_build_object('level', v_level, 'zone', v_zone, 'reasons', to_jsonb(v_reasons),
    'budget', v_budget, 'spent', v_spent, 'after', v_after, 'over_budget', v_budget is not null and v_after > v_budget);
end;
$$;

-- Does the signed-in person cover a level themselves?
create or replace function public.os_signoff_covers(p_level text)
returns boolean language sql stable security definer set search_path = public as $$
  select case p_level when 'gm' then public.os_is_top_exec() when 'md' then public.os_is_md() else true end;
$$;

create table if not exists public.signoffs (
  id uuid primary key default gen_random_uuid(),
  doc_type text not null check (doc_type in ('purchase_order', 'vendor_bill')),
  doc_id uuid not null,
  doc_number text,
  title text not null,
  amount numeric(14,2) not null,
  head_code text references public.budget_heads(code),
  level text not null check (level in ('gm', 'md')),
  zone text not null check (zone in ('yellow', 'red')),
  reasons text[] not null default '{}',
  justification text,
  status text not null default 'pending' check (status in ('pending', 'approved', 'declined', 'cancelled')),
  asked_by uuid references public.profiles(id) on delete set null,
  asked_at timestamptz not null default now(),
  decided_by uuid references public.profiles(id) on delete set null,
  decided_at timestamptz,
  decision_note text
);
create unique index if not exists signoffs_one_pending on public.signoffs (doc_type, doc_id) where status = 'pending';
create index if not exists signoffs_doc on public.signoffs (doc_type, doc_id, asked_at desc);
alter table public.signoffs enable row level security;
revoke all on public.signoffs from anon, authenticated;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('signoff.to_approve_gm', 'purchase', 'Sign-off needed from the GM', 'A PO or bill is over the GM limit or over budget', false, 900),
  ('signoff.to_approve_md', 'purchase', 'Sign-off needed from the MD', 'A PO or bill is over the MD limit or well over budget', false, 901),
  ('signoff.decided', 'purchase', 'Sign-off given or refused', 'The GM or MD decided a sign-off you asked for', false, 902),
  ('issue.new', 'office', 'Issue raised to you', 'Someone raised a problem for you to solve', false, 910),
  ('issue.escalated', 'office', 'Issue moved up to you', 'A problem was not solved at the level below', false, 911),
  ('issue.resolved', 'office', 'Your issue is solved', 'A problem you raised was marked solved', false, 912),
  ('issue.comment', 'office', 'New note on an issue', 'Someone added a note to an issue you are on', false, 913),
  ('redzone.alert', 'mis.reports', 'Red zone', 'A red-zone rule for the MD has turned red', true, 920),
  ('redzone.cleared', 'mis.reports', 'Red zone cleared', 'A red-zone rule is back in the green', false, 921)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select v.e, v.t, v.v, '{in_app,push}'::text[] from (values
  ('signoff.to_approve_gm', 'role', 'gm'), ('signoff.to_approve_md', 'role', 'md'), ('signoff.decided', 'owner', null),
  ('issue.new', 'owner', null), ('issue.escalated', 'owner', null), ('issue.resolved', 'owner', null), ('issue.comment', 'owner', null),
  ('redzone.alert', 'role', 'md'), ('redzone.alert', 'role', 'gm'), ('redzone.cleared', 'role', 'md'), ('redzone.cleared', 'role', 'gm')
) v(e, t, v)
where not exists (select 1 from public.notification_rules r where r.event_key = v.e and r.audience_type = v.t
                  and coalesce(r.audience_value, '') = coalesce(v.v, ''));

-- Ask for a sign-off (or record one the approver covered themselves).
create or replace function public.os_signoff_record(p_type text, p_doc uuid, p_number text, p_title text, p_amount numeric,
  p_head text, p_need jsonb, p_justification text, p_done boolean)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_reasons text[];
begin
  select coalesce(array_agg(x), '{}') into v_reasons from jsonb_array_elements_text(coalesce(p_need->'reasons', '[]')) x;
  insert into public.signoffs (doc_type, doc_id, doc_number, title, amount, head_code, level, zone, reasons, justification,
                               status, asked_by, decided_by, decided_at)
  values (p_type, p_doc, p_number, p_title, p_amount, p_head, p_need->>'level', p_need->>'zone', v_reasons,
          nullif(btrim(p_justification), ''), case when p_done then 'approved' else 'pending' end, auth.uid(),
          case when p_done then auth.uid() end, case when p_done then now() end)
  returning id into v_id;
  if not p_done then
    perform public.os_notify(case when p_need->>'level' = 'md' then 'signoff.to_approve_md' else 'signoff.to_approve_gm' end,
      'Sign-off needed · ' || p_title || ' · ' || public.os_rupees(p_amount), array_to_string(v_reasons, '; '),
      '/approvals', null, 'signoff', v_id);
  end if;
  return v_id;
end;
$$;

-- The guard: nothing reaches "approved" while a sign-off is waiting, unless the sign-off itself does it.
create or replace function public.os_trg_signoff_guard()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_type text := case tg_table_name when 'purchase_orders' then 'purchase_order' else 'vendor_bill' end;
begin
  if new.status = 'approved' and old.status = 'to_approve'
     and coalesce(current_setting('os.signoff_ok', true), '') <> '1'
     and exists (select 1 from public.signoffs where doc_type = v_type and doc_id = new.id and status = 'pending') then
    raise exception 'This waits for the % to sign off',
      (select case level when 'md' then 'MD' else 'GM' end from public.signoffs where doc_type = v_type and doc_id = new.id and status = 'pending');
  end if;
  if new.status in ('draft', 'cancelled') and old.status is distinct from new.status then
    update public.signoffs set status = 'cancelled', decided_at = now(), decision_note = coalesce(decision_note, 'Sent back or cancelled')
    where doc_type = v_type and doc_id = new.id and status = 'pending';
  end if;
  return new;
end;
$$;
drop trigger if exists os_signoff_guard on public.purchase_orders;
create trigger os_signoff_guard before update of status on public.purchase_orders for each row execute function public.os_trg_signoff_guard();
drop trigger if exists os_signoff_guard on public.vendor_bills;
create trigger os_signoff_guard before update of status on public.vendor_bills for each row execute function public.os_trg_signoff_guard();

-- Who can see sign-offs: the GM and MD, whoever asked, and Purchase / Accounts.
create or replace view public.signoff_list as
select s.id, s.doc_type, s.doc_id, s.doc_number, s.title, s.amount, s.head_code, h.name as head_name, s.level, s.zone, s.reasons,
       s.justification, s.status, s.asked_by, ap.full_name as asked_by_name, s.asked_at, s.decided_by, dp.full_name as decided_by_name,
       s.decided_at, s.decision_note,
       case s.doc_type when 'purchase_order' then '/purchase/orders/' || s.doc_id else '/accounts/bills/' || s.doc_id end as href,
       (s.status = 'pending' and public.os_signoff_covers(s.level)) as can_decide
from public.signoffs s
left join public.budget_heads h on h.code = s.head_code
left join public.profiles ap on ap.id = s.asked_by
left join public.profiles dp on dp.id = s.decided_by
where public.os_is_top_exec() or s.asked_by = auth.uid() or public.os_accounts_staff()
   or coalesce(public.os_has_permission('purchase', 'approve'), false);
revoke all on public.signoff_list from anon;
grant select on public.signoff_list to authenticated;

create or replace function public.os_signoff_decide(p_id uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare s public.signoffs; v_owner uuid;
begin
  select * into s from public.signoffs where id = p_id for update;
  if s.id is null then raise exception 'Sign-off not found'; end if;
  if s.status <> 'pending' then raise exception 'This sign-off was already decided'; end if;
  if not public.os_signoff_covers(s.level) then
    raise exception 'Only the % can sign this off', case s.level when 'md' then 'MD' else 'GM or MD' end using errcode = '42501';
  end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Say why it is refused'; end if;
  update public.signoffs set status = case when p_approve then 'approved' else 'declined' end, decided_by = auth.uid(),
    decided_at = now(), decision_note = nullif(btrim(p_note), '') where id = s.id;
  perform set_config('os.signoff_ok', '1', true);
  if s.doc_type = 'purchase_order' then
    update public.purchase_orders set status = case when p_approve then 'approved' else 'draft' end,
      approved_by = case when p_approve then auth.uid() end, approved_at = case when p_approve then now() end,
      approval_note = coalesce(nullif(btrim(p_note), ''), approval_note)
    where id = s.doc_id and status = 'to_approve' returning coalesce(submitted_by, created_by) into v_owner;
    if not found then raise exception 'This purchase order is no longer waiting for approval'; end if;
    perform public.os_notify('purchase.po_decided', case when p_approve then 'PO approved · ' else 'PO sent back · ' end || coalesce(s.doc_number, ''),
      nullif(btrim(p_note), ''), '/purchase/orders/' || s.doc_id, v_owner, 'purchase_order', s.doc_id);
  else
    update public.vendor_bills set status = case when p_approve then 'approved' else 'draft' end,
      approved_by = case when p_approve then auth.uid() end, approved_at = case when p_approve then now() end,
      approval_note = coalesce(nullif(btrim(p_note), ''), approval_note)
    where id = s.doc_id and status = 'to_approve';
    if not found then raise exception 'This bill is no longer waiting for approval'; end if;
  end if;
  perform set_config('os.signoff_ok', '', true);
  if s.asked_by is not null and s.asked_by is distinct from auth.uid() then
    perform public.os_notify('signoff.decided', case when p_approve then 'Signed off · ' else 'Sign-off refused · ' end || s.title,
      nullif(btrim(p_note), ''), case s.doc_type when 'purchase_order' then '/purchase/orders/' else '/accounts/bills/' end || s.doc_id,
      s.asked_by, 'signoff', s.id);
  end if;
end;
$$;

-- ── Purchase orders ─────────────────────────────────────────────────────────────────────────────────────────────
create or replace function public.os_po_can_decide(p_po uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select case when exists (select 1 from public.signoffs s where s.doc_type = 'purchase_order' and s.doc_id = po.id and s.status = 'pending')
              then false
              when po.auto_drafted then public.os_is_ops_manager() else public.os_purchase_approver() end
  from public.purchase_orders po where po.id = p_po;
$$;

-- Redefines the auto-PO version: after the normal approval, a PO over a limit or over budget waits for the GM or MD.
create or replace function public.os_po_decide(p_po uuid, p_approve boolean, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  po public.purchase_orders;
  v_need jsonb;
  v_head text;
  v_title text;
begin
  select * into po from public.purchase_orders where id = p_po for update;
  if po.id is null then raise exception 'Purchase order not found'; end if;
  if exists (select 1 from public.signoffs where doc_type = 'purchase_order' and doc_id = po.id and status = 'pending') then
    raise exception 'This PO was checked and now waits for the % to sign off',
      (select case level when 'md' then 'MD' else 'GM' end from public.signoffs where doc_type = 'purchase_order' and doc_id = po.id and status = 'pending');
  end if;
  if po.auto_drafted and not public.os_is_ops_manager() then
    raise exception 'Purchase orders drafted automatically are approved by the Operations Manager' using errcode = '42501';
  end if;
  if not po.auto_drafted and not public.os_purchase_approver() then
    raise exception 'Only the Purchase Manager approves POs' using errcode = '42501';
  end if;
  if po.status <> 'to_approve' then raise exception 'This PO is not waiting for approval'; end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Say what to change'; end if;
  if p_approve and cardinality(po.flags) > 0 and nullif(btrim(p_note), '') is null then
    raise exception 'This PO has flags (%); add a note to approve it anyway', array_to_string(po.flags, '; ');
  end if;
  if p_approve then
    v_head := coalesce(po.budget_head, 'materials');
    v_need := public.os_signoff_need(po.total, v_head, public.os_today());
    if v_need->>'level' is not null then
      v_title := coalesce(po.number, 'PO') || ' · ' || coalesce((select name from public.contacts where id = po.vendor_id), '');
      if not public.os_signoff_covers(v_need->>'level') then
        if (v_need->>'over_budget')::boolean and nullif(btrim(p_note), '') is null then
          raise exception 'This PO goes over the monthly budget (%). Write why it is needed; the % reads it',
            array_to_string(array(select jsonb_array_elements_text(v_need->'reasons')), '; '),
            case v_need->>'level' when 'md' then 'MD' else 'GM' end;
        end if;
        update public.purchase_orders set approval_note = nullif(btrim(p_note), '') where id = p_po;
        perform public.os_signoff_record('purchase_order', po.id, po.number, v_title, po.total, v_head, v_need, p_note, false);
        return;
      end if;
      perform public.os_signoff_record('purchase_order', po.id, po.number, v_title, po.total, v_head, v_need, p_note, true);
    end if;
  end if;
  update public.purchase_orders set status = case when p_approve then 'approved' else 'draft' end,
         approved_by = case when p_approve then auth.uid() end, approved_at = case when p_approve then now() end,
         approval_note = nullif(btrim(p_note), '')
  where id = p_po;
  perform public.os_notify('purchase.po_decided', case when p_approve then 'PO approved · ' else 'PO sent back · ' end || po.number,
    nullif(btrim(p_note), ''), '/purchase/orders/' || p_po, coalesce(po.submitted_by, po.created_by), 'purchase_order', p_po);
end;
$$;

-- ── Vendor bills ────────────────────────────────────────────────────────────────────────────────────────────────
-- Purchase bills follow an approved PO, so they need no second sign-off; other bills are checked here.
create or replace function public.os_bill_need(b public.vendor_bills)
returns jsonb language sql stable security definer set search_path = public as $$
  select case when b.kind = 'purchase' then jsonb_build_object('level', null)
              else public.os_signoff_need(b.total, public.os_bill_head(b.kind, b.budget_head), coalesce(b.bill_date, public.os_today())) end;
$$;

-- Redefines 5c: a clean bill over a limit or budget waits for the GM or MD instead of being approved at once.
create or replace function public.os_bill_submit(p_bill uuid)
returns text language plpgsql security definer set search_path = public as $$
declare
  b public.vendor_bills;
  v_owner uuid;
  v_role text;
  v_need jsonb;
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can submit bills' using errcode = '42501'; end if;
  perform public.os_bill_recalc(p_bill);
  select * into b from public.vendor_bills where id = p_bill for update;
  if b.status <> 'draft' then raise exception 'This bill is not a draft'; end if;
  if b.vendor_bill_no is null or b.bill_date is null then raise exception 'Enter the vendor''s bill number and date'; end if;
  if b.bill_date > public.os_today() then raise exception 'The bill date cannot be in the future'; end if;
  if not exists (select 1 from public.vendor_bill_lines where bill_id = b.id) then raise exception 'The bill has no lines'; end if;
  if b.number is null then
    update public.vendor_bills set number = public.next_document_number('vendor_bill', null, public.os_today()) where id = b.id;
    select * into b from public.vendor_bills where id = p_bill;
  end if;
  if cardinality(b.flags) = 0 then
    v_need := public.os_bill_need(b);
    if v_need->>'level' is not null and not public.os_signoff_covers(v_need->>'level') then
      update public.vendor_bills set status = 'to_approve', submitted_by = auth.uid(), submitted_at = now() where id = b.id;
      perform public.os_signoff_record('vendor_bill', b.id, b.number,
        (select name from public.contacts where id = b.vendor_id) || ' · bill ' || coalesce(b.vendor_bill_no, b.number), b.total,
        public.os_bill_head(b.kind, b.budget_head), v_need, b.note, false);
      return 'to_approve';
    end if;
    if v_need->>'level' is not null then
      perform public.os_signoff_record('vendor_bill', b.id, b.number,
        (select name from public.contacts where id = b.vendor_id) || ' · bill ' || coalesce(b.vendor_bill_no, b.number), b.total,
        public.os_bill_head(b.kind, b.budget_head), v_need, b.note, true);
    end if;
    update public.vendor_bills set status = 'approved', submitted_by = auth.uid(), submitted_at = now(),
      approved_by = auth.uid(), approved_at = now() where id = b.id;
    return 'approved';
  end if;
  update public.vendor_bills set status = 'to_approve', submitted_by = auth.uid(), submitted_at = now() where id = b.id;
  v_role := case b.kind when 'contractor' then 'logistics_manager' else 'purchase_manager' end;
  for v_owner in select ua.user_id from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
                 where rt.code = v_role and ua.is_active loop
    perform public.os_notify('bill.to_approve', 'Bill to approve: ' || (select name from public.contacts where id = b.vendor_id),
      array_to_string(b.flags, '; '), '/accounts/bills/' || b.id, v_owner, 'vendor_bill', b.id);
  end loop;
  return 'to_approve';
end;
$$;

create or replace function public.os_bill_decide(p_bill uuid, p_approve boolean, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare b public.vendor_bills; v_need jsonb; v_title text;
begin
  select * into b from public.vendor_bills where id = p_bill for update;
  if b.id is null then raise exception 'Bill not found'; end if;
  if exists (select 1 from public.signoffs where doc_type = 'vendor_bill' and doc_id = b.id and status = 'pending') then
    raise exception 'This bill waits for the % to sign off',
      (select case level when 'md' then 'MD' else 'GM' end from public.signoffs where doc_type = 'vendor_bill' and doc_id = b.id and status = 'pending');
  end if;
  if not public.os_bill_approver(b.kind) then raise exception 'You cannot approve this bill' using errcode = '42501'; end if;
  if b.status <> 'to_approve' then raise exception 'This bill is not waiting for approval'; end if;
  if not p_approve and nullif(trim(p_note), '') is null then raise exception 'Say why it is sent back'; end if;
  if p_approve then
    v_need := public.os_bill_need(b);
    if v_need->>'level' is not null then
      v_title := (select name from public.contacts where id = b.vendor_id) || ' · bill ' || coalesce(b.vendor_bill_no, b.number);
      if not public.os_signoff_covers(v_need->>'level') then
        update public.vendor_bills set approval_note = nullif(trim(p_note), '') where id = b.id;
        perform public.os_signoff_record('vendor_bill', b.id, b.number, v_title, b.total, public.os_bill_head(b.kind, b.budget_head),
          v_need, p_note, false);
        return;
      end if;
      perform public.os_signoff_record('vendor_bill', b.id, b.number, v_title, b.total, public.os_bill_head(b.kind, b.budget_head),
        v_need, p_note, true);
    end if;
  end if;
  update public.vendor_bills set status = case when p_approve then 'approved' else 'draft' end,
    approved_by = case when p_approve then auth.uid() end, approved_at = case when p_approve then now() end,
    approval_note = nullif(trim(p_note), '') where id = b.id;
end;
$$;

-- Set or change which budget a PO or bill counts against (while it can still change).
create or replace function public.os_set_budget_head(p_type text, p_id uuid, p_head text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_head is not null and not exists (select 1 from public.budget_heads where code = p_head and is_active) then
    raise exception 'Unknown budget head';
  end if;
  if p_type = 'purchase_order' then
    if not public.os_purchase_editor() then raise exception 'Only Purchase can change this' using errcode = '42501'; end if;
    update public.purchase_orders set budget_head = p_head where id = p_id and status in ('draft', 'to_approve');
  elsif p_type = 'vendor_bill' then
    if not public.os_accounts_staff() then raise exception 'Only Accounts can change this' using errcode = '42501'; end if;
    update public.vendor_bills set budget_head = p_head where id = p_id and status in ('draft', 'to_approve');
  else raise exception 'Unknown document';
  end if;
  if not found then raise exception 'It can only change before it is approved'; end if;
  if exists (select 1 from public.signoffs where doc_type = p_type and doc_id = p_id and status = 'pending') then
    raise exception 'A sign-off is already waiting; send it back first to change the budget';
  end if;
end;
$$;

-- The budget head of a PO or bill for its page: the one set, the usual one, and whether this person may change it.
create or replace function public.os_doc_budget_head(p_type text, p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_head text; v_kind text; v_status text;
begin
  if p_type = 'purchase_order' then
    select budget_head, status into v_head, v_status from public.purchase_orders where id = p_id;
    if not found then return null; end if;
    return jsonb_build_object('head', v_head, 'usual', 'materials', 'can_set', public.os_purchase_editor() and v_status in ('draft', 'to_approve'));
  elsif p_type = 'vendor_bill' then
    select budget_head, kind, status into v_head, v_kind, v_status from public.vendor_bills where id = p_id;
    if not found then return null; end if;
    return jsonb_build_object('head', v_head, 'usual', public.os_bill_head(v_kind, null),
                              'can_set', public.os_accounts_staff() and v_status in ('draft', 'to_approve'));
  end if;
  return null;
end;
$$;
revoke all on function public.os_doc_budget_head(text, uuid) from public, anon;
grant execute on function public.os_doc_budget_head(text, uuid) to authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Credit notes above the MD limit need the MD (redefines 5c submit and decide)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_credit_note_submit(p_note uuid)
returns text language plpgsql security definer set search_path = public as $$
declare c public.credit_notes; v_md numeric := public.os_setting_num('credit_note.md_above', 50000);
begin
  if not public.os_accounts_staff() then raise exception 'Only Accounts can issue credit notes' using errcode = '42501'; end if;
  select * into c from public.credit_notes where id = p_note for update;
  if c.id is null or c.status <> 'draft' then raise exception 'Only a draft credit note can be issued'; end if;
  update public.credit_notes set submitted_by = auth.uid(), submitted_at = now() where id = c.id;
  if c.total <= public.os_setting_num('credit_note.self_limit', 5000)
     or (public.os_is_top_exec() and c.total <= v_md) or public.os_is_md() then
    update public.credit_notes set approved_by = auth.uid(), approved_at = now() where id = c.id;
    perform public.os_credit_note_do_issue(c.id);
    return 'issued';
  end if;
  update public.credit_notes set status = 'to_approve' where id = c.id;
  perform public.os_notify('credit_note.to_approve',
    'Credit note of ' || public.os_rupees(c.total) || ' to approve' || case when c.total > v_md then ' (needs the MD)' else '' end,
    (select number from public.orders where id = c.order_id) || ': ' || c.note, '/accounts/credit-notes', null, 'credit_note', c.id);
  return 'to_approve';
end;
$$;

create or replace function public.os_credit_note_decide(p_note uuid, p_approve boolean, p_note_text text)
returns void language plpgsql security definer set search_path = public as $$
declare c public.credit_notes;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD can approve this credit note' using errcode = '42501'; end if;
  select * into c from public.credit_notes where id = p_note for update;
  if c.id is null or c.status <> 'to_approve' then raise exception 'This credit note is not waiting for approval'; end if;
  if p_approve and c.total > public.os_setting_num('credit_note.md_above', 50000) and not public.os_is_md() then
    raise exception 'Credit notes above % need the MD', public.os_rupees(public.os_setting_num('credit_note.md_above', 50000)) using errcode = '42501';
  end if;
  if p_approve then
    update public.credit_notes set approved_by = auth.uid(), approved_at = now(), approval_note = nullif(trim(p_note_text), '') where id = c.id;
    perform public.os_credit_note_do_issue(c.id);
  else
    if nullif(trim(p_note_text), '') is null then raise exception 'Say why it is declined'; end if;
    update public.credit_notes set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(), cancel_reason = trim(p_note_text)
    where id = c.id;
  end if;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Issue ladder
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.number_series (code, name, format, per_brand) values ('issue', 'Issue', 'ISS/{FY}/{SEQ}', false)
on conflict (code) do nothing;

create table if not exists public.issues (
  id uuid primary key default gen_random_uuid(),
  number text unique,
  title text not null,
  body text,
  area text not null default 'other' check (area in ('sales', 'design', 'costing', 'factory', 'purchase', 'stores', 'dispatch',
    'installation', 'after_sales', 'accounts', 'hr', 'marketing', 'office', 'other')),
  level int not null default 1 check (level between 1 and 4),
  level_since timestamptz not null default now(),
  owner_id uuid references public.profiles(id) on delete set null,      -- the head who handles level 1
  order_id uuid references public.orders(id) on delete set null,
  status text not null default 'open' check (status in ('open', 'resolved')),
  raised_by uuid references public.profiles(id) on delete set null,
  raised_at timestamptz not null default now(),
  resolved_by uuid references public.profiles(id) on delete set null,
  resolved_at timestamptz,
  resolved_level int,
  resolution text
);
create index if not exists issues_open on public.issues (status, level);
create index if not exists issues_raised on public.issues (raised_by);

create table if not exists public.issue_events (
  id uuid primary key default gen_random_uuid(),
  issue_id uuid not null references public.issues(id) on delete cascade,
  kind text not null check (kind in ('raised', 'escalated', 'comment', 'resolved', 'reopened')),
  body text,
  level int,
  auto boolean not null default false,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists issue_events_issue on public.issue_events (issue_id, created_at);
alter table public.issues enable row level security;
alter table public.issue_events enable row level security;
revoke all on public.issues, public.issue_events from anon, authenticated;

create or replace function public.os_issue_can_handle(i public.issues, p_user uuid default null)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(p_user, auth.uid()) is not null and i.status = 'open' and case i.level
    when 1 then i.owner_id = coalesce(p_user, auth.uid()) or public.os_is_top_exec(p_user)
    when 2 then public.os_is_top_exec(p_user)
    else public.os_is_md(p_user) end;
$$;

create or replace function public.os_issue_can_see(i public.issues)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (i.raised_by = auth.uid() or i.owner_id = auth.uid() or public.os_is_top_exec()
    or public.os_is_manager_of(auth.uid(), i.raised_by));
$$;

create or replace view public.issue_list as
select i.id, i.number, i.title, i.body, i.area, i.level, i.level_since, i.status, i.order_id, o.number as order_number,
       i.raised_by, rp.full_name as raised_by_name, i.raised_at, i.owner_id, op.full_name as owner_name,
       i.resolved_by, sp.full_name as resolved_by_name, i.resolved_at, i.resolved_level, i.resolution,
       case i.level when 1 then coalesce(op.full_name, 'Their head') when 2 then 'GM' when 3 then 'MD' else 'Board (MD)' end as handler_label,
       public.os_issue_can_handle(i) as can_handle,
       (i.status = 'open' and i.level < 4 and (public.os_issue_can_handle(i)
         or (i.raised_by = auth.uid() and now() > i.level_since + make_interval(hours =>
             coalesce((select (value ->> i.level::text)::int from public.os_settings where key = 'issues.escalate_hours'), 48))))) as can_escalate,
       (i.status = 'resolved' and i.raised_by = auth.uid() and i.resolved_at > now() - interval '14 days') as can_reopen,
       (select count(*)::int from public.issue_events e where e.issue_id = i.id and e.kind = 'comment') as comments
from public.issues i
left join public.orders o on o.id = i.order_id
left join public.profiles rp on rp.id = i.raised_by
left join public.profiles op on op.id = i.owner_id
left join public.profiles sp on sp.id = i.resolved_by
where public.os_issue_can_see(i);
revoke all on public.issue_list from anon;
grant select on public.issue_list to authenticated;

create or replace view public.issue_event_list as
select e.id, e.issue_id, e.kind, e.body, e.level, e.auto, e.created_by, p.full_name as created_by_name, e.created_at
from public.issue_events e join public.issues i on i.id = e.issue_id
left join public.profiles p on p.id = e.created_by
where public.os_issue_can_see(i);
revoke all on public.issue_event_list from anon;
grant select on public.issue_event_list to authenticated;

-- Tell whoever handles the issue now.
create or replace function public.os_issue_tell(i public.issues, p_event text, p_title text, p_body text)
returns void language plpgsql security definer set search_path = public as $$
declare v_uid uuid;
begin
  if i.level = 1 and i.owner_id is not null then
    perform public.os_notify(p_event, p_title, p_body, '/issues/' || i.id, i.owner_id, 'issue', i.id);
    return;
  end if;
  for v_uid in select ua.user_id from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
               where ua.is_active and rt.code = any (case when i.level <= 2 then array['gm'] else array['md'] end) loop
    perform public.os_notify(p_event, p_title, p_body, '/issues/' || i.id, v_uid, 'issue', i.id);
  end loop;
end;
$$;

-- p: {title, body, area, order_id, level (1 or 2)}
create or replace function public.os_issue_raise(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare i public.issues; v_head uuid; v_level int := coalesce((p->>'level')::int, 1);
begin
  if auth.uid() is null or not public.os_is_staff() then raise exception 'Only staff can raise issues' using errcode = '42501'; end if;
  if nullif(btrim(p->>'title'), '') is null then raise exception 'Say what the problem is in a line'; end if;
  if v_level not in (1, 2) and not public.os_is_top_exec() then raise exception 'Start at your head (level 1) or the GM (level 2)'; end if;
  if v_level not between 1 and 4 then raise exception 'Pick a level from 1 to 4'; end if;
  select reports_to into v_head from public.user_access where user_id = auth.uid();
  if v_level = 1 and (v_head is null or v_head = auth.uid()) then v_level := 2; end if;
  insert into public.issues (number, title, body, area, level, owner_id, order_id, raised_by)
  values (public.next_document_number('issue', null, public.os_today()), btrim(p->>'title'), nullif(btrim(p->>'body'), ''),
          coalesce(nullif(p->>'area', ''), 'other'), v_level, case when v_level = 1 then v_head end,
          nullif(p->>'order_id', '')::uuid, auth.uid())
  returning * into i;
  insert into public.issue_events (issue_id, kind, body, level, created_by) values (i.id, 'raised', i.body, i.level, auth.uid());
  perform public.os_issue_tell(i, 'issue.new', 'Issue ' || i.number || ' · ' || i.title,
    (select full_name from public.profiles where id = auth.uid()));
  return i.id;
end;
$$;

create or replace function public.os_issue_escalate(p_id uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare i public.issues; v_ok boolean;
begin
  select * into i from public.issues where id = p_id for update;
  if i.id is null or i.status <> 'open' then raise exception 'This issue is not open'; end if;
  if i.level >= 4 then raise exception 'This issue is already with the Board'; end if;
  select can_escalate into v_ok from public.issue_list where id = p_id;
  if not coalesce(v_ok, false) then
    raise exception 'The person handling it can move it up; you can once its time at this level has passed' using errcode = '42501';
  end if;
  if nullif(btrim(p_note), '') is null then raise exception 'Say why it needs the next level'; end if;
  update public.issues set level = level + 1, level_since = now() where id = p_id returning * into i;
  insert into public.issue_events (issue_id, kind, body, level, created_by) values (i.id, 'escalated', btrim(p_note), i.level, auth.uid());
  perform public.os_issue_tell(i, 'issue.escalated', 'Issue moved up to you · ' || i.number || ' · ' || i.title, btrim(p_note));
end;
$$;

create or replace function public.os_issue_comment(p_id uuid, p_body text)
returns void language plpgsql security definer set search_path = public as $$
declare i public.issues; v_uid uuid;
begin
  select * into i from public.issues where id = p_id;
  if i.id is null or not public.os_issue_can_see(i) then raise exception 'Issue not found'; end if;
  if nullif(btrim(p_body), '') is null then raise exception 'Write the note'; end if;
  insert into public.issue_events (issue_id, kind, body, level, created_by) values (i.id, 'comment', btrim(p_body), i.level, auth.uid());
  for v_uid in select distinct x from unnest(array[i.raised_by, case when i.level = 1 then i.owner_id end]) x
               where x is not null and x <> auth.uid() loop
    perform public.os_notify('issue.comment', 'Note on ' || i.number || ' · ' || i.title, left(btrim(p_body), 200),
      '/issues/' || i.id, v_uid, 'issue', i.id);
  end loop;
end;
$$;

create or replace function public.os_issue_resolve(p_id uuid, p_resolution text)
returns void language plpgsql security definer set search_path = public as $$
declare i public.issues;
begin
  select * into i from public.issues where id = p_id for update;
  if i.id is null then raise exception 'Issue not found'; end if;
  if not public.os_issue_can_handle(i) then raise exception 'Only the person handling it at this level can mark it solved' using errcode = '42501'; end if;
  if nullif(btrim(p_resolution), '') is null then raise exception 'Say how it was solved'; end if;
  update public.issues set status = 'resolved', resolved_by = auth.uid(), resolved_at = now(), resolved_level = level,
    resolution = btrim(p_resolution) where id = p_id returning * into i;
  insert into public.issue_events (issue_id, kind, body, level, created_by) values (i.id, 'resolved', i.resolution, i.level, auth.uid());
  if i.raised_by is distinct from auth.uid() then
    perform public.os_notify('issue.resolved', 'Solved · ' || i.number || ' · ' || i.title, i.resolution,
      '/issues/' || i.id, i.raised_by, 'issue', i.id);
  end if;
end;
$$;

create or replace function public.os_issue_reopen(p_id uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare i public.issues;
begin
  select * into i from public.issues where id = p_id for update;
  if i.id is null or i.status <> 'resolved' then raise exception 'Only a solved issue can be reopened'; end if;
  if i.raised_by <> auth.uid() or i.resolved_at < now() - interval '14 days' then
    raise exception 'The person who raised it can reopen it within 14 days' using errcode = '42501';
  end if;
  if nullif(btrim(p_note), '') is null then raise exception 'Say what is still wrong'; end if;
  update public.issues set status = 'open', level_since = now(), resolved_by = null, resolved_at = null, resolved_level = null,
    resolution = null where id = p_id returning * into i;
  insert into public.issue_events (issue_id, kind, body, level, created_by) values (i.id, 'reopened', btrim(p_note), i.level, auth.uid());
  perform public.os_issue_tell(i, 'issue.new', 'Issue reopened · ' || i.number || ' · ' || i.title, btrim(p_note));
end;
$$;

-- How well problems are solved below the MD, per month: by the head who handled level 1 and overall.
create or replace function public.os_issue_scores(p_month date default null)
returns table (owner_id uuid, owner_name text, raised int, solved_l1 int, solved_l2 int, reached_md int, open_now int, buffer_pct numeric)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare v_from date := date_trunc('month', coalesce(p_month, public.os_today()))::date;
begin
  if not public.os_is_top_exec() then raise exception 'Issue scores are for the GM and MD' using errcode = '42501'; end if;
  return query
  with x as (
    select coalesce(i.owner_id, '00000000-0000-0000-0000-000000000000'::uuid) as oid, i.*,
           exists (select 1 from public.issue_events e where e.issue_id = i.id and e.level >= 3) as hit_md
    from public.issues i where i.raised_at >= v_from and i.raised_at < (v_from + interval '1 month'))
  select nullif(x.oid, '00000000-0000-0000-0000-000000000000'::uuid), coalesce(p.full_name, 'Raised straight to the GM'),
         count(*)::int, count(*) filter (where x.resolved_level = 1)::int, count(*) filter (where x.resolved_level = 2)::int,
         count(*) filter (where x.hit_md)::int, count(*) filter (where x.status = 'open')::int,
         case when count(*) filter (where x.status = 'resolved') > 0 then
           round(count(*) filter (where x.resolved_level in (1, 2)) * 100.0 / count(*) filter (where x.status = 'resolved'), 0) end
  from x left join public.profiles p on p.id = x.oid
  group by x.oid, p.full_name order by count(*) desc;
end;
$$;

-- Move up issues that sat too long at level 1 or 2 (daily run).
create or replace function public.os_issue_sweep()
returns int language plpgsql security definer set search_path = public as $$
declare i public.issues; n int := 0; v_hours jsonb;
begin
  select value into v_hours from public.os_settings where key = 'issues.escalate_hours';
  for i in select * from public.issues where status = 'open' and level < 3 and v_hours ? level::text
             and now() > level_since + make_interval(hours => (v_hours ->> level::text)::int) for update skip locked loop
    update public.issues set level = level + 1, level_since = now() where id = i.id returning * into i;
    insert into public.issue_events (issue_id, kind, body, level, auto)
    values (i.id, 'escalated', 'Moved up by itself: not solved in ' || (v_hours ->> (i.level - 1)::text) || ' hours', i.level, true);
    perform public.os_issue_tell(i, 'issue.escalated', 'Issue moved up to you · ' || i.number || ' · ' || i.title,
      'Not solved at the level below in time');
    n := n + 1;
  end loop;
  return n;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. MD red zone
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.redzone_state (
  rule_key text primary key,
  status text not null,
  value numeric,
  detail text,
  since timestamptz not null default now(),
  checked_at timestamptz not null default now()
);
alter table public.redzone_state enable row level security;
revoke all on public.redzone_state from anon, authenticated;

create or replace function public.os_redzone_rules()
returns table (rule_key text, label text, area text, value numeric, threshold numeric, unit text, status text, detail text, link text, since timestamptz)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare
  v_today date := public.os_today();
  v_month date := date_trunc('month', public.os_today())::date;
  v_days numeric := public.os_setting_num('redzone.sales_days', 14);
  v_target numeric; v_book numeric; v_pct numeric;
  v_hv numeric := public.os_setting_num('redzone.high_value_order', 500000);
  v_late int; v_budget numeric; v_spent numeric; v_checked numeric; v_failed numeric; v_open int;
begin
  if auth.uid() is not null and not public.os_is_top_exec() then raise exception 'The red zone is for the GM and MD' using errcode = '42501'; end if;
  -- Sales: bookings in the last N days against the month's target for those days.
  select coalesce(max(amount) filter (where user_id is null and brand_id is null and segment_code is null), 0) into v_target
  from public.sales_targets where month = v_month;
  if v_target = 0 then
    select coalesce(sum(amount), 0) into v_target from public.sales_targets
    where month = v_month and user_id is not null and brand_id is null and segment_code is null;
  end if;
  select coalesce(sum(amount_untaxed), 0) into v_book from public.orders
  where order_kind = 'customer' and not coalesce(imported, false) and status <> 'cancelled' and order_date > v_today - v_days::int;
  v_target := v_target * v_days / extract(day from (v_month + interval '1 month' - interval '1 day'));
  v_pct := case when v_target > 0 then round(v_book * 100 / v_target, 0) end;
  rule_key := 'sales'; label := 'Bookings against target'; area := 'Sales'; value := v_pct;
  threshold := public.os_setting_num('redzone.sales_pct', 60); unit := '%';
  status := case when v_pct is null then 'no_data' when v_pct < threshold then 'red' else 'green' end;
  detail := case when v_pct is null then 'No sales target set for this month'
    else public.os_rupees(v_book) || ' booked in the last ' || v_days || ' days, ' || v_pct || '% of target for those days' end;
  link := '/mis/sales'; since := (select s.since from public.redzone_state s where s.rule_key = 'sales' and s.status = 'red');
  return next;
  -- Production: high-value orders past their promised date.
  select count(*) into v_late from public.orders
  where order_kind = 'customer' and status not in ('delivered', 'closed', 'cancelled') and amount_total >= v_hv
    and promised_date < v_today;
  rule_key := 'late_orders'; label := 'High-value orders late'; area := 'Factory'; value := v_late;
  threshold := public.os_setting_num('redzone.late_orders', 5); unit := 'orders';
  status := case when v_late > threshold then 'red' else 'green' end;
  detail := v_late || ' order' || case when v_late = 1 then '' else 's' end || ' of ' || public.os_rupees(v_hv) || ' or more past the date we gave';
  link := '/orders'; since := (select s.since from public.redzone_state s where s.rule_key = 'late_orders' and s.status = 'red');
  return next;
  -- Spending: this month against the budgets set.
  select coalesce(sum(b.amount), 0), coalesce(sum(public.os_budget_spent(b.head_code, v_month)), 0) into v_budget, v_spent
  from public.budgets b where b.month = v_month;
  rule_key := 'spend'; label := 'Spending against budget'; area := 'Money';
  value := case when v_budget > 0 then round((v_spent / v_budget - 1) * 100, 0) end;
  threshold := public.os_setting_num('redzone.overspend_pct', 15); unit := '% over';
  status := case when v_budget = 0 then 'no_data' when value > threshold then 'red' else 'green' end;
  detail := case when v_budget = 0 then 'No budgets set for this month'
    else public.os_rupees(v_spent) || ' spent of ' || public.os_rupees(v_budget) || ' budgeted this month' end;
  link := '/control/budgets'; since := (select s.since from public.redzone_state s where s.rule_key = 'spend' and s.status = 'red');
  return next;
  -- Quality: pieces failing the check.
  select coalesce(sum(qty_checked), 0), coalesce(sum(qty_failed), 0) into v_checked, v_failed
  from public.qc_inspections where created_at > now() - make_interval(days => public.os_setting_num('redzone.reject_days', 30)::int);
  rule_key := 'rejects'; label := 'Pieces failing the quality check'; area := 'Quality';
  value := case when v_checked > 0 then round(v_failed * 100 / v_checked, 1) end;
  threshold := public.os_setting_num('redzone.reject_pct', 2); unit := '%';
  status := case when v_checked = 0 then 'no_data' when value > threshold then 'red' else 'green' end;
  detail := case when v_checked = 0 then 'No pieces checked in the period'
    else v_failed::int || ' of ' || v_checked::int || ' pieces failed in the last ' || public.os_setting_num('redzone.reject_days', 30) || ' days' end;
  link := '/production/checks'; since := (select s.since from public.redzone_state s where s.rule_key = 'rejects' and s.status = 'red');
  return next;
  -- Issues at the MD or Board.
  select count(*) into v_open from public.issues where status = 'open' and level >= 3;
  rule_key := 'issues'; label := 'Problems with the MD or Board'; area := 'Escalation'; value := v_open; threshold := 0; unit := 'open';
  status := case when v_open > 0 then 'red' else 'green' end;
  detail := v_open || ' open issue' || case when v_open = 1 then '' else 's' end || ' at level 3 or 4';
  link := '/issues'; since := (select s.since from public.redzone_state s where s.rule_key = 'issues' and s.status = 'red');
  return next;
end;
$$;

-- Daily: issue ladder, then the red zone; the MD and GM are told when a rule changes colour.
create or replace function public.os_control_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; v_old text; n_alert int := 0; n_issue int;
begin
  n_issue := public.os_issue_sweep();
  for r in select * from public.os_redzone_rules() loop
    select status into v_old from public.redzone_state where rule_key = r.rule_key;
    insert into public.redzone_state (rule_key, status, value, detail, since, checked_at)
    values (r.rule_key, r.status, r.value, r.detail, now(), now())
    on conflict (rule_key) do update set value = excluded.value, detail = excluded.detail, checked_at = now(),
      status = excluded.status, since = case when redzone_state.status = excluded.status then redzone_state.since else now() end;
    if r.status = 'red' and v_old is distinct from 'red' then
      perform public.os_notify('redzone.alert', 'Red zone · ' || r.label, r.detail, r.link, null, 'redzone', null);
      n_alert := n_alert + 1;
    elsif r.status = 'green' and v_old = 'red' then
      perform public.os_notify('redzone.cleared', 'Back in the green · ' || r.label, r.detail, r.link, null, 'redzone', null);
    end if;
  end loop;
  return jsonb_build_object('issues_moved_up', n_issue, 'red_alerts', n_alert);
end;
$$;

-- The MD's "only red zone" switch.
create or replace function public.os_notify_md_skip(p_uid uuid, p_event text, p_urgent boolean)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select value::text = 'true' from public.os_settings where key = 'md.only_red_zone'), false)
     and not coalesce(p_urgent, false)
     and public.os_is_md(p_uid)
     and not exists (select 1 from jsonb_array_elements_text(coalesce((select value from public.os_settings where key = 'md.allowed_alerts'), '[]')) a
                     where p_event like a);
$$;

-- Redefines os_notify (own alerts version) with the MD switch; nothing else changes.
create or replace function public.os_notify(
  p_event text, p_title text, p_body text default null, p_link text default null,
  p_owner uuid default null, p_entity_type text default null, p_entity_id uuid default null,
  p_only_rule uuid default null)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  ev public.notification_events;
  rule public.notification_rules;
  uid uuid;
  ch text;
  st record;
  prefs public.notification_prefs;
  n int := 0;
  seen text[] := '{}';
begin
  select * into ev from public.notification_events where key = p_event;
  if not found then
    raise exception 'Unknown notification event %', p_event using errcode = '22023';
  end if;
  for rule in select * from public.notification_rules
              where event_key = p_event and is_active and (p_only_rule is null or id = p_only_rule)
  loop
    for uid in select * from public.os_notify_recipients(rule, p_owner)
    loop
      continue when public.os_notify_md_skip(uid, p_event, ev.urgent);
      select * into prefs from public.notification_prefs where user_id = uid;
      foreach ch in array rule.channels
      loop
        continue when (uid::text || ch) = any (seen);           -- one alert per person per channel
        seen := seen || (uid::text || ch);
        if ch = 'in_app' then
          -- SalaryBox's own bell stays as it is unless the GM switches this on (notify.salarybox_bell).
          if coalesce((select (value)::text = 'true' from public.os_settings where key = 'notify.salarybox_bell'), false) then
            insert into public.notifications (user_id, title, message, type)
            values (uid, p_title, coalesce(p_body, ''), case when ev.urgent then 'Urgent' else 'Info' end);
          end if;
          insert into public.notification_outbox (event_key, user_id, channel, title, body, link, entity_type,
                                                  entity_id, urgent, status, sent_at)
          values (p_event, uid, 'in_app', p_title, p_body, p_link, p_entity_type, p_entity_id, ev.urgent, 'sent', now());
        else
          if (ch = 'push' and prefs.push_enabled is false) or (ch = 'email' and prefs.email_enabled is false) then
            continue;
          end if;
          select * into st from public.os_notify_send_time(uid, ev.urgent, now() + make_interval(mins => rule.delay_minutes));
          insert into public.notification_outbox (event_key, user_id, channel, title, body, link, entity_type,
                                                  entity_id, urgent, digest, scheduled_for)
          values (p_event, uid, ch, p_title, p_body, p_link, p_entity_type, p_entity_id, ev.urgent,
                  st.is_digest, st.send_at);
        end if;
        n := n + 1;
      end loop;
    end loop;
  end loop;
  return n;
end;
$$;

-- Control settings the GM/MD can change from the screen.
create or replace function public.os_control_settings()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.os_is_top_exec() then raise exception 'These settings are for the GM and MD' using errcode = '42501'; end if;
  return (select jsonb_object_agg(key, value) from public.os_settings
          where key in ('approval.gm_above', 'approval.md_above', 'budget.yellow_pct', 'credit_note.md_above', 'credit_note.self_limit',
                        'redzone.sales_pct', 'redzone.sales_days', 'redzone.late_orders', 'redzone.high_value_order',
                        'redzone.overspend_pct', 'redzone.reject_pct', 'redzone.reject_days', 'md.only_red_zone', 'issues.escalate_hours'));
end;
$$;

create or replace function public.os_control_settings_save(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare k text; v jsonb;
begin
  if not public.os_is_top_exec() then raise exception 'These settings are for the GM and MD' using errcode = '42501'; end if;
  for k, v in select * from jsonb_each(coalesce(p, '{}')) loop
    if k not in ('approval.gm_above', 'approval.md_above', 'budget.yellow_pct', 'credit_note.md_above', 'credit_note.self_limit',
                 'redzone.sales_pct', 'redzone.sales_days', 'redzone.late_orders', 'redzone.high_value_order',
                 'redzone.overspend_pct', 'redzone.reject_pct', 'redzone.reject_days', 'md.only_red_zone', 'issues.escalate_hours') then
      raise exception 'Unknown setting %', k;
    end if;
    if k = 'md.only_red_zone' then
      if jsonb_typeof(v) <> 'boolean' then raise exception 'Pick on or off'; end if;
      if not public.os_is_md() and not public.os_is_super_admin(auth.uid()) then raise exception 'The MD switches this on or off' using errcode = '42501'; end if;
    elsif k = 'issues.escalate_hours' then
      if jsonb_typeof(v) <> 'object' then raise exception 'Give hours for levels 1 and 2'; end if;
    elsif jsonb_typeof(v) <> 'number' or (v #>> '{}')::numeric < 0 then
      raise exception 'Give a number of zero or more for %', k;
    end if;
    insert into public.os_settings (key, value, updated_by) values (k, v, auth.uid())
    on conflict (key) do update set value = excluded.value, updated_by = auth.uid(), updated_at = now();
  end loop;
  if public.os_setting_num('approval.md_above', 500000) < public.os_setting_num('approval.gm_above', 100000) then
    raise exception 'The MD limit must be at or above the GM limit';
  end if;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Quality checklists from the manual (only where a work centre has no checklist of its own)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$
declare v_list uuid; r record; it record;
begin
  for r in select * from (values
    ('fabrication', 'Frame check'), ('weaving', 'Weaving check'), ('assembly', 'Finishing check'),
    ('qc', 'Final 12-point check'), ('packing', 'Packing check')) v(code, name)
  loop
    continue when not exists (select 1 from public.work_centres where code = r.code);
    continue when exists (select 1 from public.qc_checklists c join public.work_centres w on w.id = c.work_centre_id
                          where w.code = r.code and c.is_active);
    insert into public.qc_checklists (name, work_centre_id, note)
    values (r.name, (select id from public.work_centres where code = r.code), 'From the SOP manual (chapter 7.2)')
    returning id into v_list;
    for it in select * from (values
      ('fabrication', 10, 'Frame is square and true (no twist)', 'pass', null::numeric, null::numeric, null::text),
      ('fabrication', 20, 'Welds are full and strong, no cracks or holes', 'pass', null, null, null),
      ('fabrication', 30, 'No sharp edges or weld spatter', 'pass', null, null, null),
      ('fabrication', 40, 'Photo of the frame', 'photo', null, null, null),
      ('weaving', 10, 'Tension is even across the weave', 'pass', null, null, null),
      ('weaving', 20, 'No visible knots in rope or wicker', 'pass', null, null, null),
      ('weaving', 30, 'Pattern and shade as approved', 'pass', null, null, null),
      ('weaving', 40, 'Photo of the weave', 'photo', null, null, null),
      ('assembly', 10, 'Wood polish is even, no patches', 'pass', null, null, null),
      ('assembly', 20, 'Cushion zips open and close smoothly', 'pass', null, null, null),
      ('assembly', 30, 'Cushions fit the frame', 'pass', null, null, null),
      ('assembly', 40, 'Fasteners tight, stainless where specified', 'pass', null, null, null),
      ('qc', 10, 'Frame is square and true', 'pass', null, null, null),
      ('qc', 20, 'Weld joints sound', 'pass', null, null, null),
      ('qc', 30, 'Powder coating thickness', 'measure', 70, null, 'micron'),
      ('qc', 40, 'Coating free of scratches and bare patches', 'pass', null, null, null),
      ('qc', 50, 'Weave tension even', 'pass', null, null, null),
      ('qc', 60, 'No visible knots', 'pass', null, null, null),
      ('qc', 70, 'Wood polish even', 'pass', null, null, null),
      ('qc', 80, 'Cushion zips work', 'pass', null, null, null),
      ('qc', 90, 'Cushions and foam fit', 'pass', null, null, null),
      ('qc', 100, 'Size matches the drawing', 'pass', null, null, null),
      ('qc', 110, 'Fasteners tight and rust-free', 'pass', null, null, null),
      ('qc', 120, 'Photo of the finished piece', 'photo', null, null, null),
      ('packing', 10, 'Branded protective layers on every face', 'pass', null, null, null),
      ('packing', 20, 'Reusable cover included', 'pass', null, null, null),
      ('packing', 30, 'Photo of the packed boxes', 'photo', null, null, null)
    ) x(code, sort, label, kind, mn, mx, unit) where x.code = r.code loop
      insert into public.qc_checklist_items (checklist_id, sort, label, kind, min_value, max_value, unit)
      values (v_list, it.sort, it.label, it.kind, it.mn, it.mx, it.unit);
    end loop;
  end loop;
end $$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
revoke all on function public.os_rupees(numeric), public.os_bill_head(text, text), public.os_budget_spent(text, date),
  public.os_can_see_budgets(), public.os_budget_month(date), public.os_budget_save(date, jsonb), public.os_budget_copy_last(date),
  public.os_signoff_need(numeric, text, date), public.os_signoff_covers(text),
  public.os_signoff_record(text, uuid, text, text, numeric, text, jsonb, text, boolean), public.os_signoff_decide(uuid, boolean, text),
  public.os_bill_need(public.vendor_bills), public.os_set_budget_head(text, uuid, text),
  public.os_issue_can_handle(public.issues, uuid), public.os_issue_can_see(public.issues), public.os_issue_tell(public.issues, text, text, text),
  public.os_issue_raise(jsonb), public.os_issue_escalate(uuid, text), public.os_issue_comment(uuid, text),
  public.os_issue_resolve(uuid, text), public.os_issue_reopen(uuid, text), public.os_issue_scores(date), public.os_issue_sweep(),
  public.os_redzone_rules(), public.os_control_sweep(), public.os_notify_md_skip(uuid, text, boolean),
  public.os_control_settings(), public.os_control_settings_save(jsonb) from public, anon;
grant execute on function public.os_rupees(numeric), public.os_budget_month(date), public.os_budget_save(date, jsonb),
  public.os_budget_copy_last(date), public.os_signoff_need(numeric, text, date), public.os_signoff_decide(uuid, boolean, text),
  public.os_set_budget_head(text, uuid, text), public.os_issue_raise(jsonb), public.os_issue_escalate(uuid, text),
  public.os_issue_comment(uuid, text), public.os_issue_resolve(uuid, text), public.os_issue_reopen(uuid, text),
  public.os_issue_scores(date), public.os_redzone_rules(), public.os_control_settings(), public.os_control_settings_save(jsonb)
  to authenticated;
grant execute on function public.os_signoff_covers(text), public.os_issue_can_handle(public.issues, uuid),
  public.os_issue_can_see(public.issues), public.os_can_see_budgets() to authenticated;
grant execute on function public.os_control_sweep(), public.os_issue_sweep(), public.os_redzone_rules() to service_role;
revoke all on function public.os_po_can_decide(uuid) from public, anon;
grant execute on function public.os_po_can_decide(uuid) to authenticated;
revoke all on function public.os_po_decide(uuid, boolean, text) from public, anon;
grant execute on function public.os_po_decide(uuid, boolean, text) to authenticated;


insert into supabase_migrations.schema_migrations (version, name) values ('20270225100000', 'round1_control');
commit;

select 'Step 62 done' as result,
       (select count(*) from pg_proc where proname in ('os_signoff_decide', 'os_budget_month', 'os_issue_raise', 'os_redzone_rules', 'os_control_sweep')) as new_functions,
       (select count(*) from public.qc_checklists where note = 'From the SOP manual (chapter 7.2)') as checklists_added,
       (select count(*) from public.purchase_orders where status = 'to_approve') as pos_waiting_now;
