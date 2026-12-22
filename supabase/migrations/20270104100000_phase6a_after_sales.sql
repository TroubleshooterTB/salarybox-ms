-- Phase 6a: after-sales. Service tickets for delivered orders, opened by staff, by the customer from their order link,
-- and automatically from transit damage reports, installation problems and low ratings. The salesperson who sold the
-- order owns the ticket; the system checks the warranty of the piece; the QC Supervisor confirms cover from photos and
-- Operations settles disputes. Work not covered gets a repair charge from the service rate list that the customer
-- accepts on their link. Visits, spare parts, deadlines with escalation, and yearly care reminders.
-- Additive only. SalaryBox tables are not touched.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, permissions, alerts, file types
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('service.respond_hours', '24', 'Hours within which the owner must call the customer about a new service ticket'),
  ('service.resolve_days', '{"normal": 7, "urgent": 3}', 'Days to resolve a service ticket, by priority'),
  ('service.escalate_hours', '24', 'Hours between escalation steps of a late ticket (owner, then Operations, then the GM)'),
  ('service.care_reminder', 'true', 'Remind the salesperson to call for yearly care on each delivery anniversary'),
  ('service.reopen_days', '30', 'Days after resolving during which a ticket can be reopened')
on conflict (key) do nothing;

insert into public.role_template_permissions (role_template_id, module_code, action, scope)
select rt.id, g.module_code, a.action, g.scope
from (values
  ('sales_head', 'service', array['view', 'create', 'edit'], 'team'),
  ('bdm', 'service', array['view', 'create', 'edit'], 'team'),
  ('store_manager', 'service', array['view', 'create', 'edit'], 'branch'),
  ('asst_store_manager', 'service', array['view', 'create', 'edit'], 'own'),
  ('field_sales', 'service', array['view', 'create', 'edit'], 'own'),
  ('qc_supervisor', 'service', array['view', 'edit'], 'all'),
  ('logistics_manager', 'service', array['view', 'create', 'edit'], 'all'),
  ('accountant', 'service', array['view'], 'all'),
  ('purchase_manager', 'service', array['view'], 'all'),
  ('stores_keeper', 'service', array['view'], 'all')
) as g(code, module_code, actions, scope)
join public.role_templates rt on rt.code = g.code
cross join unnest(g.actions) as a(action)
on conflict do nothing;

insert into public.attachment_entity_types (entity_type, module_code, table_name) values
  ('service_ticket', 'service', null)
on conflict (entity_type) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('service.new', 'service', 'New service ticket', 'A customer of yours needs help with a delivered order', false, 190),
  ('service.check_cover', 'service', 'Check warranty cover', 'A service ticket waits for the warranty check from its photos', false, 191),
  ('service.disputed', 'service', 'Warranty decision disputed', 'A salesperson disagrees with a warranty decision', false, 192),
  ('service.charge_accepted', 'service', 'Repair charge accepted', 'A customer accepted a repair charge; collect the payment', false, 193),
  ('service.late', 'service', 'Service ticket late', 'A service ticket missed its call-back or fix deadline', true, 194),
  ('service.care_due', 'service', 'Yearly care call', 'A customer''s order turns a year older: call about care and re-cushioning', false, 195),
  ('service.visit', 'service', 'Service visit planned', 'A service visit is planned for your team', false, 196)
on conflict (key) do nothing;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('service.new', 'owner', null, '{in_app,push}'),
  ('service.check_cover', 'role', 'qc_supervisor', '{in_app,push}'),
  ('service.disputed', 'role', 'om', '{in_app,push}'),
  ('service.charge_accepted', 'owner', null, '{in_app,push}'),
  ('service.charge_accepted', 'role', 'accountant', '{in_app}'),
  ('service.late', 'owner', null, '{in_app,push}'),
  ('service.care_due', 'owner', null, '{in_app}'),
  ('service.visit', 'owner', null, '{in_app,push}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

alter table public.order_events drop constraint if exists order_events_kind_check;
alter table public.order_events add constraint order_events_kind_check check (kind in
  ('booked', 'payment', 'payment_verified', 'payment_rejected', 'po_submitted', 'po_verified', 'po_rejected', 'materials_saved',
   'materials_approved', 'materials_reopened', 'site_saved', 'ready', 'released', 'override', 'cancelled', 'note', 'imported',
   'tasks_created', 'task_done', 'task_skipped', 'design_assigned', 'design_output', 'design_approved', 'design_declined',
   'design_frozen', 'design_reopened', 'change_requested', 'change_decided', 'bom_drafted', 'bom_checked', 'bom_locked',
   'bom_reopened', 'materials_reserved', 'materials_ready', 'materials_issued', 'jobwork_sent', 'jobwork_back', 'rework', 'scrap',
   'promise', 'delay', 'priority',
   'packed', 'invoice', 'storage_waiver', 'dispatch_release', 'shipment', 'dispatched', 'delivered',
   'install', 'installed', 'customer_link', 'customer_report',
   'credit_note', 'refund', 'service'));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- What we charge for work not covered by warranty. Prices include GST.
create table if not exists public.service_rates (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null,
  unit text not null default 'job',
  rate numeric(12,2) not null check (rate >= 0),
  gst_rate numeric(5,2) not null default 18 check (gst_rate in (0, 5, 12, 18, 28)),
  hsn text,
  active boolean not null default true,
  sort int not null default 100,
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);

insert into public.service_rates (code, name, unit, rate, gst_rate, hsn, sort) values
  ('VISIT_CITY', 'Service visit within the city', 'visit', 1000, 18, '9987', 10),
  ('VISIT_OUT', 'Service visit outside the city (per km both ways)', 'km', 15, 18, '9987', 20),
  ('LABOUR_HR', 'Repair work', 'hour', 500, 18, '9987', 30),
  ('RECUSHION', 'Re-cushioning, per seat (fabric charged separately)', 'seat', 2500, 18, '9401', 40),
  ('REWEAVE', 'Re-weaving wicker or rope', 'sq ft', 450, 18, '9401', 50),
  ('RECOAT', 'Powder coating touch-up', 'piece', 1200, 18, '9987', 60)
on conflict (code) do nothing;

create table if not exists public.service_tickets (
  id uuid primary key default gen_random_uuid(),
  number text unique,
  order_id uuid not null references public.orders(id) on delete restrict,
  order_line_id uuid references public.order_lines(id) on delete set null,
  contact_id uuid references public.contacts(id) on delete set null,
  brand_id uuid references public.brands(id) on delete set null,
  kind text not null check (kind in ('transit_damage', 'defect', 'installation', 'wear', 'care', 'low_rating', 'other')),
  source text not null check (source in ('staff', 'customer_link', 'damage_report', 'install_issue', 'rating', 'partner')),
  report_id uuid references public.customer_reports(id) on delete set null,
  title text not null,
  body text,
  priority text not null default 'normal' check (priority in ('normal', 'urgent')),
  owner_id uuid references public.profiles(id) on delete set null,
  status text not null default 'open'
    check (status in ('open', 'cover_check', 'waiting_customer', 'to_fix', 'resolved', 'cancelled')),
  -- warranty
  warranty jsonb,                       -- what the system found: pieces, parts, until dates, in_warranty
  in_warranty boolean,                  -- the system's suggestion
  cover text check (cover in ('covered', 'not_covered', 'goodwill')),
  cover_by uuid references public.profiles(id) on delete set null,
  cover_at timestamptz,
  cover_note text,
  disputed_at timestamptz,
  dispute_note text,
  -- charge for work not covered
  charge_status text not null default 'none'
    check (charge_status in ('none', 'quoted', 'accepted', 'declined', 'paid', 'waived')),
  charge_total numeric(12,2) not null default 0,
  charge_sent_at timestamptz,
  charge_reply_at timestamptz,
  charge_reply_by text,                 -- 'customer link' or the staff member who recorded it
  paid_amount numeric(12,2) not null default 0,
  paid_on date,
  paid_mode text check (paid_mode in ('upi', 'bank', 'cash', 'card', 'cheque', 'razorpay')),
  paid_ref text,
  waived_by uuid references public.profiles(id) on delete set null,
  waive_reason text,
  -- visit
  visit_on date,
  visit_slot text check (visit_slot in ('morning', 'afternoon', 'full_day')),
  visit_team_id uuid references public.install_teams(id) on delete set null,
  visit_note text,
  -- deadlines
  respond_by timestamptz not null,
  due_at timestamptz not null,
  first_response_at timestamptz,
  escalation_level int not null default 0,
  escalated_at timestamptz,
  -- end
  resolved_at timestamptz,
  resolved_by uuid references public.profiles(id) on delete set null,
  resolution text,
  cancelled_reason text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists service_tickets_order on public.service_tickets (order_id);
create index if not exists service_tickets_owner on public.service_tickets (owner_id, status);
create index if not exists service_tickets_open on public.service_tickets (status, due_at) where status not in ('resolved', 'cancelled');
create unique index if not exists service_tickets_report on public.service_tickets (report_id) where report_id is not null;

-- Charge lines (repair, visit, spare) and spare parts to arrange.
create table if not exists public.service_ticket_lines (
  id uuid primary key default gen_random_uuid(),
  ticket_id uuid not null references public.service_tickets(id) on delete cascade,
  sort int not null default 0,
  kind text not null check (kind in ('work', 'spare')),
  rate_id uuid references public.service_rates(id) on delete set null,
  product_id uuid references public.products(id) on delete set null,
  description text not null,
  shade text,                           -- fabric or rope shade code to match the original piece
  qty numeric(10,2) not null default 1 check (qty > 0),
  rate numeric(12,2) not null default 0 check (rate >= 0),   -- including GST; 0 when covered
  gst_rate numeric(5,2) not null default 18,
  amount numeric(12,2) not null default 0,
  spare_status text check (spare_status in ('to_arrange', 'ordered', 'ready', 'fitted')),
  updated_at timestamptz not null default now()
);
create index if not exists service_ticket_lines_ticket on public.service_ticket_lines (ticket_id, sort);

create table if not exists public.service_ticket_events (
  id uuid primary key default gen_random_uuid(),
  ticket_id uuid not null references public.service_tickets(id) on delete cascade,
  kind text not null,
  body text,
  by_user uuid references public.profiles(id) on delete set null,
  by_name text,
  created_at timestamptz not null default now()
);
create index if not exists service_ticket_events_ticket on public.service_ticket_events (ticket_id, created_at);

-- One yearly care reminder per order and year.
create table if not exists public.service_care_reminders (
  order_id uuid not null references public.orders(id) on delete cascade,
  year_no int not null,
  sent_at timestamptz not null default now(),
  called_at timestamptz,
  called_by uuid references public.profiles(id) on delete set null,
  note text,
  primary key (order_id, year_no)
);

do $$
declare t text;
begin
  foreach t in array array['service_rates', 'service_tickets', 'service_ticket_lines', 'service_ticket_events',
                           'service_care_reminders'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Helpers
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Operations, the GM and the MD manage every ticket.
create or replace function public.os_service_manager()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or public.os_is_ops_manager()
    or coalesce(public.os_has_permission('service', 'approve'), false));
$$;

-- Who decides warranty cover: the QC Supervisor, or a manager.
create or replace function public.os_service_cover_checker()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_service_manager() or coalesce(public.os_my_role_code() in ('qc_supervisor', 'factory_manager'), false));
$$;

create or replace function public.os_service_visible(p_ticket uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and exists (select 1 from public.service_tickets t where t.id = p_ticket and (
    t.owner_id = auth.uid() or public.os_service_manager()
    or coalesce(public.os_permission_scope('service', 'view') = 'all', false)
    or (coalesce(public.os_has_permission('service', 'view'), false) and public.os_order_money_viewer(t.order_id))
    or (t.visit_team_id is not null and public.os_install_member(t.visit_team_id))));
$$;

-- Owner or a manager may work the ticket; sales managers over the owner too.
create or replace function public.os_service_worker(p_ticket uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and exists (select 1 from public.service_tickets t join public.orders o on o.id = t.order_id
    where t.id = p_ticket and (t.owner_id = auth.uid() or public.os_service_manager()
      or coalesce(public.os_my_role_code() = 'logistics_manager', false)
      or (coalesce(public.os_has_permission('service', 'edit'), false)
          and public.os_can_see_owned('sales.orders', t.owner_id, o.brand_id))));
$$;

create or replace function public.os_service_event(p_ticket uuid, p_kind text, p_body text, p_name text default null)
returns void language sql security definer set search_path = public as $$
  insert into public.service_ticket_events (ticket_id, kind, body, by_user, by_name)
  values (p_ticket, p_kind, p_body, auth.uid(), coalesce(p_name, (select full_name from public.profiles where id = auth.uid())));
  update public.service_tickets set updated_at = now() where id = p_ticket;
$$;

-- Warranty of one ticket: the pieces of the order (or the one piece) with their parts and end dates.
create or replace function public.os_service_warranty(p_order uuid, p_line uuid, p_on date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  w jsonb := public.os_order_warranty(p_order);
  v_pieces jsonb;
begin
  if w is null then return null; end if;
  select coalesce(jsonb_agg(p), '[]') into v_pieces from jsonb_array_elements(w->'pieces') p
  where p_line is null or (p->>'line_id')::uuid = p_line;
  return jsonb_build_object('starts_on', w->'starts_on', 'pieces', v_pieces,
    'in_warranty', case when w->>'starts_on' is null then null else exists (
      select 1 from jsonb_array_elements(v_pieces) p, jsonb_array_elements(p->'parts') x
      where (x->>'until')::date >= p_on) end);
end;
$$;

-- Ticket totals from its lines.
create or replace function public.os_service_recalc(p_ticket uuid)
returns void language sql security definer set search_path = public as $$
  update public.service_ticket_lines set amount = round(qty * rate, 2) where ticket_id = p_ticket;
  update public.service_tickets t set charge_total = coalesce((select sum(amount) from public.service_ticket_lines where ticket_id = t.id), 0),
    updated_at = now() where t.id = p_ticket;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Opening tickets
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Shared by staff, the customer link and the automatic sources. No permission check here.
create or replace function public.os_service_open(p_order uuid, p_line uuid, p_kind text, p_source text, p_title text, p_body text,
                                                  p_priority text, p_report uuid, p_by_name text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  o public.orders;
  v_id uuid;
  v_pri text := coalesce(p_priority, case when p_kind = 'transit_damage' then 'urgent' else 'normal' end);
  v_days int;
  v_w jsonb;
  v_num text;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'Order not found'; end if;
  if p_line is not null and not exists (select 1 from public.order_lines where id = p_line and order_id = o.id) then
    raise exception 'That piece is not on this order';
  end if;
  v_days := coalesce((select (value->>v_pri)::int from public.os_settings where key = 'service.resolve_days'),
                     case v_pri when 'urgent' then 3 else 7 end);
  v_w := public.os_service_warranty(o.id, p_line, public.os_today());
  v_num := public.next_document_number('service_ticket', (select code from public.brands where id = o.brand_id), public.os_today());
  insert into public.service_tickets (number, order_id, order_line_id, contact_id, brand_id, kind, source, report_id, title, body,
    priority, owner_id, warranty, in_warranty, respond_by, due_at, created_by)
  values (v_num, o.id, p_line, o.contact_id, o.brand_id, p_kind, p_source, p_report, left(trim(p_title), 200),
    nullif(left(trim(coalesce(p_body, '')), 2000), ''), v_pri, o.salesperson_id, v_w, (v_w->>'in_warranty')::boolean,
    now() + make_interval(hours => public.os_setting_num('service.respond_hours', 24)::int),
    now() + make_interval(days => v_days), auth.uid())
  returning id into v_id;
  insert into public.service_ticket_events (ticket_id, kind, body, by_user, by_name)
  values (v_id, 'opened', left(trim(p_title), 200), auth.uid(),
          coalesce(p_by_name, (select full_name from public.profiles where id = auth.uid()), 'System'));
  perform public.os_order_event(o.id, 'service', 'Service ticket ' || v_num || ': ' || left(trim(p_title), 150));
  perform public.os_notify('service.new', 'Service ticket ' || v_num || ' · ' || coalesce(o.number, 'order'),
    left(trim(p_title), 200) || case when v_pri = 'urgent' then ' · urgent' else '' end, '/service/' || v_id,
    o.salesperson_id, 'service_ticket', v_id);
  return v_id;
end;
$$;

create or replace function public.os_service_create(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_order uuid := nullif(p->>'order_id', '')::uuid;
  v_kind text := coalesce(nullif(p->>'kind', ''), 'other');
begin
  if auth.uid() is null then raise exception 'Sign in first' using errcode = '42501'; end if;
  if not (public.os_service_manager() or coalesce(public.os_has_permission('service', 'create'), false)
          or public.os_order_money_viewer(v_order)) then
    raise exception 'You cannot open service tickets' using errcode = '42501';
  end if;
  if v_order is null or not exists (select 1 from public.orders where id = v_order and status <> 'cancelled') then
    raise exception 'Pick the order';
  end if;
  if not (public.os_service_manager() or public.os_order_money_viewer(v_order)
          or coalesce(public.os_permission_scope('service', 'create') = 'all', false)) then
    raise exception 'You cannot open a ticket on this order' using errcode = '42501';
  end if;
  if v_kind not in ('transit_damage', 'defect', 'installation', 'wear', 'care', 'other') then raise exception 'Pick what kind of problem'; end if;
  if nullif(trim(p->>'title'), '') is null then raise exception 'Write the problem in one line'; end if;
  return public.os_service_open(v_order, nullif(p->>'line_id', '')::uuid, v_kind, 'staff', p->>'title', p->>'body',
    case when p->>'priority' = 'urgent' then 'urgent' end, null, null);
end;
$$;

-- Customer reports from 5b (transit damage, installation problems, ratings of 3 or less) open a ticket by themselves.
create or replace function public.os_customer_report_ticket()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.kind = 'damage' then
    perform public.os_service_open(new.order_id, null, 'transit_damage', 'damage_report', 'Damage reported on delivery', new.body,
      'urgent', new.id, coalesce(new.reporter_name, 'Customer'));
  elsif new.kind = 'install_issue' then
    perform public.os_service_open(new.order_id, null, 'installation', 'install_issue', 'Problem found at installation', new.body,
      null, new.id, coalesce(new.reporter_name, 'Installer'));
  elsif new.kind = 'feedback' and new.rating is not null and new.rating <= 3 then
    perform public.os_service_open(new.order_id, null, 'low_rating', 'rating', 'Customer rated us ' || new.rating || ' of 5', new.body,
      null, new.id, coalesce(new.reporter_name, 'Customer'));
  end if;
  return new;
end;
$$;

drop trigger if exists customer_reports_ticket on public.customer_reports;
create trigger customer_reports_ticket after insert on public.customer_reports
for each row execute function public.os_customer_report_ticket();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Working a ticket
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_service_act(p_id uuid, p_action text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  t public.service_tickets;
  o public.orders;
  v_note text := nullif(trim(coalesce(p->>'note', '')), '');
  v_l jsonb;
  v_rate public.service_rates;
  v_sort int := 0;
  v_cover text;
  v_amt numeric;
begin
  p := coalesce(p, '{}');
  select * into t from public.service_tickets where id = p_id for update;
  if t.id is null or not public.os_service_visible(t.id) then raise exception 'Ticket not found'; end if;
  select * into o from public.orders where id = t.order_id;
  if t.status = 'cancelled' then raise exception 'This ticket is cancelled'; end if;
  if t.status = 'resolved' and p_action not in ('reopen', 'note', 'paid') then raise exception 'This ticket is resolved; reopen it first'; end if;

  if p_action = 'note' then
    if v_note is null then raise exception 'Write the note'; end if;
    perform public.os_service_event(t.id, 'note', v_note);

  elsif p_action = 'called' then
    if not public.os_service_worker(t.id) then raise exception 'Only the owner or Operations can do this' using errcode = '42501'; end if;
    if v_note is null then raise exception 'Write what the customer said'; end if;
    update public.service_tickets set first_response_at = coalesce(first_response_at, now()) where id = t.id;
    perform public.os_service_event(t.id, 'called', v_note);

  elsif p_action = 'to_check' then
    if not public.os_service_worker(t.id) then raise exception 'Only the owner or Operations can do this' using errcode = '42501'; end if;
    if t.cover is not null then raise exception 'Cover is already decided'; end if;
    update public.service_tickets set status = 'cover_check', first_response_at = coalesce(first_response_at, now()) where id = t.id;
    perform public.os_service_event(t.id, 'to_check', v_note);
    perform public.os_notify('service.check_cover', 'Check warranty cover · ' || t.number, left(t.title, 200),
      '/service/' || t.id, null, 'service_ticket', t.id);

  elsif p_action = 'cover' then
    -- The QC Supervisor (or a manager) decides from the photos. A disputed ticket is settled by a manager only.
    v_cover := p->>'cover';
    if v_cover not in ('covered', 'not_covered', 'goodwill') then raise exception 'Pick covered, not covered or free as goodwill'; end if;
    if t.disputed_at is not null and t.cover is not null then
      if not public.os_service_manager() then raise exception 'Operations settles a disputed decision' using errcode = '42501'; end if;
    elsif not public.os_service_cover_checker() then
      raise exception 'Only the QC Supervisor or Operations decides cover' using errcode = '42501';
    end if;
    if v_cover = 'goodwill' and not public.os_service_manager() then raise exception 'Free repair as goodwill needs Operations or the GM'; end if;
    if v_note is null then raise exception 'Write why'; end if;
    if t.charge_status in ('accepted', 'paid') then raise exception 'The customer has already accepted a charge'; end if;
    update public.service_tickets set cover = v_cover, cover_by = auth.uid(), cover_at = now(), cover_note = v_note,
      status = case when v_cover = 'not_covered' then 'waiting_customer' else 'to_fix' end,
      disputed_at = case when t.disputed_at is not null then null else disputed_at end,
      charge_status = case when v_cover <> 'not_covered' then 'none' else charge_status end
    where id = t.id;
    if v_cover <> 'not_covered' then
      update public.service_ticket_lines set rate = 0 where ticket_id = t.id;
      perform public.os_service_recalc(t.id);
    end if;
    perform public.os_service_event(t.id, 'cover',
      case v_cover when 'covered' then 'Covered by warranty' when 'goodwill' then 'Free repair as goodwill' else 'Not covered' end
      || case when t.disputed_at is not null then ' (dispute settled)' else '' end || ': ' || v_note);

  elsif p_action = 'dispute' then
    if not public.os_service_worker(t.id) then raise exception 'Only the owner can dispute' using errcode = '42501'; end if;
    if t.cover is null then raise exception 'Cover is not decided yet'; end if;
    if t.disputed_at is not null then raise exception 'Already waiting for Operations'; end if;
    if v_note is null then raise exception 'Write why you disagree'; end if;
    update public.service_tickets set disputed_at = now(), dispute_note = v_note, status = 'cover_check' where id = t.id;
    perform public.os_service_event(t.id, 'dispute', v_note);
    perform public.os_notify('service.disputed', 'Warranty decision disputed · ' || t.number, v_note, '/service/' || t.id,
      null, 'service_ticket', t.id);

  elsif p_action = 'lines' then
    -- Replace the charge and spare lines (owner or manager). Covered tickets keep every rate at 0.
    if not public.os_service_worker(t.id) then raise exception 'Only the owner or Operations can do this' using errcode = '42501'; end if;
    if t.charge_status in ('quoted', 'accepted', 'paid') then raise exception 'The charge was sent; take it back first'; end if;
    delete from public.service_ticket_lines where ticket_id = t.id;
    for v_l in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
      v_sort := v_sort + 1;
      v_rate := null;
      if nullif(v_l->>'rate_id', '') is not null then
        select * into v_rate from public.service_rates where id = (v_l->>'rate_id')::uuid;
      end if;
      if coalesce(nullif(trim(v_l->>'description'), ''), v_rate.name) is null then raise exception 'Line %: write what it is', v_sort; end if;
      insert into public.service_ticket_lines (ticket_id, sort, kind, rate_id, product_id, description, shade, qty, rate, gst_rate, spare_status)
      values (t.id, v_sort, case when v_l->>'kind' = 'spare' then 'spare' else 'work' end, v_rate.id,
        nullif(v_l->>'product_id', '')::uuid, coalesce(nullif(left(trim(v_l->>'description'), 300), ''), v_rate.name),
        nullif(left(trim(coalesce(v_l->>'shade', '')), 120), ''),
        greatest(coalesce(nullif(v_l->>'qty', '')::numeric, 1), 0.01),
        case when t.cover in ('covered', 'goodwill') then 0
             else greatest(coalesce(nullif(v_l->>'rate', '')::numeric, v_rate.rate, 0), 0) end,
        coalesce(nullif(v_l->>'gst_rate', '')::numeric, v_rate.gst_rate, 18),
        case when v_l->>'kind' = 'spare' then 'to_arrange' end);
    end loop;
    perform public.os_service_recalc(t.id);
    perform public.os_service_event(t.id, 'lines', v_sort || ' line(s) saved');

  elsif p_action = 'send_charge' then
    if not public.os_service_worker(t.id) then raise exception 'Only the owner or Operations can do this' using errcode = '42501'; end if;
    if t.cover is distinct from 'not_covered' then raise exception 'A charge is only for work not covered by warranty'; end if;
    if t.charge_total <= 0 then raise exception 'Add the charge lines first'; end if;
    if t.charge_status not in ('none', 'declined') then raise exception 'The charge is already with the customer'; end if;
    update public.service_tickets set charge_status = 'quoted', charge_sent_at = now(), charge_reply_at = null, charge_reply_by = null,
      status = 'waiting_customer' where id = t.id;
    perform public.os_service_event(t.id, 'charge_sent', 'Repair charge ₹' || to_char(t.charge_total, 'FM99,99,99,990') || ' sent to the customer');

  elsif p_action = 'charge_reply' then
    -- Recorded by staff when the customer answers by phone; the customer can also answer on their link.
    if not public.os_service_worker(t.id) then raise exception 'Only the owner or Operations can do this' using errcode = '42501'; end if;
    if t.charge_status <> 'quoted' then raise exception 'No charge is waiting for an answer'; end if;
    if p->>'answer' not in ('accepted', 'declined') then raise exception 'Pick accepted or declined'; end if;
    if v_note is null then raise exception 'Write how the customer answered'; end if;
    perform public.os_service_charge_answer(t.id, p->>'answer', (select full_name from public.profiles where id = auth.uid()), v_note);

  elsif p_action = 'take_back' then
    if not public.os_service_worker(t.id) then raise exception 'Only the owner or Operations can do this' using errcode = '42501'; end if;
    if t.charge_status not in ('quoted', 'accepted') or t.paid_amount > 0 then raise exception 'Nothing to take back'; end if;
    update public.service_tickets set charge_status = 'none', charge_sent_at = null, charge_reply_at = null, charge_reply_by = null
    where id = t.id;
    perform public.os_service_event(t.id, 'charge_back', coalesce(v_note, 'Charge taken back to change it'));

  elsif p_action = 'waive' then
    if not public.os_is_top_exec() then raise exception 'Only the GM or MD can waive a charge' using errcode = '42501'; end if;
    if t.charge_status not in ('quoted', 'accepted', 'declined') then raise exception 'There is no charge to waive'; end if;
    if v_note is null then raise exception 'Write the reason'; end if;
    update public.service_tickets set charge_status = 'waived', waived_by = auth.uid(), waive_reason = v_note, status = 'to_fix'
    where id = t.id;
    perform public.os_service_event(t.id, 'waived', 'Charge waived: ' || v_note);

  elsif p_action = 'paid' then
    if not (public.os_accounts_staff() or public.os_is_top_exec()) then
      raise exception 'Accounts records payments' using errcode = '42501';
    end if;
    if t.charge_status not in ('accepted', 'quoted') then raise exception 'There is no accepted charge to pay'; end if;
    v_amt := nullif(p->>'amount', '')::numeric;
    if v_amt is null or v_amt <= 0 then raise exception 'Enter the amount received'; end if;
    if p->>'mode' not in ('upi', 'bank', 'cash', 'card', 'cheque', 'razorpay') then raise exception 'Pick how it was paid'; end if;
    if p->>'mode' <> 'cash' and nullif(trim(p->>'ref'), '') is null then raise exception 'Enter the payment reference'; end if;
    update public.service_tickets set paid_amount = paid_amount + v_amt, paid_on = coalesce(nullif(p->>'on', '')::date, public.os_today()),
      paid_mode = p->>'mode', paid_ref = nullif(trim(p->>'ref'), ''),
      charge_status = case when paid_amount + v_amt >= charge_total then 'paid' else 'accepted' end,
      charge_reply_at = coalesce(charge_reply_at, now()),
      status = case when status = 'resolved' then status else 'to_fix' end
    where id = t.id;
    perform public.os_service_event(t.id, 'paid', '₹' || to_char(v_amt, 'FM99,99,99,990') || ' received by ' || (p->>'mode'));

  elsif p_action = 'plan' then
    if not (public.os_service_worker(t.id) or public.os_install_planner()) then
      raise exception 'Only the owner, Logistics or Operations can plan a visit' using errcode = '42501';
    end if;
    if nullif(p->>'visit_on', '') is null then raise exception 'Pick the visit date'; end if;
    if (p->>'visit_on')::date < public.os_today() then raise exception 'The visit date has passed'; end if;
    update public.service_tickets set visit_on = (p->>'visit_on')::date, visit_slot = nullif(p->>'slot', ''),
      visit_team_id = nullif(p->>'team_id', '')::uuid, visit_note = v_note,
      status = case when status in ('open', 'waiting_customer') and (cover is not null or charge_status in ('paid', 'waived')) then 'to_fix'
                    else status end
    where id = t.id;
    perform public.os_service_event(t.id, 'visit', 'Visit on ' || to_char((p->>'visit_on')::date, 'DD Mon')
      || coalesce(' (' || (p->>'slot') || ')', '')
      || coalesce(' · ' || (select name from public.install_teams where id = nullif(p->>'team_id', '')::uuid), ''));
    if nullif(p->>'team_id', '') is not null then
      perform public.os_notify('service.visit', 'Service visit · ' || to_char((p->>'visit_on')::date, 'DD Mon') || ' · ' || coalesce(o.site_city, ''),
        left(t.title, 200), '/service/' || t.id, (select lead_id from public.install_teams where id = (p->>'team_id')::uuid),
        'service_ticket', t.id);
    end if;

  elsif p_action = 'spare' then
    -- Stores, Purchase or the owner moves a spare part along.
    if not (public.os_service_worker(t.id) or coalesce(public.os_has_permission('purchase', 'edit'), false)
            or coalesce(public.os_has_permission('inventory', 'edit'), false)) then
      raise exception 'You cannot update spares' using errcode = '42501';
    end if;
    if p->>'status' not in ('to_arrange', 'ordered', 'ready', 'fitted') then raise exception 'Pick the spare part status'; end if;
    update public.service_ticket_lines set spare_status = p->>'status', updated_at = now()
    where id = nullif(p->>'line_id', '')::uuid and ticket_id = t.id and kind = 'spare';
    if not found then raise exception 'Spare part not found'; end if;
    perform public.os_service_event(t.id, 'spare', (select description from public.service_ticket_lines where id = (p->>'line_id')::uuid)
      || ': ' || case p->>'status' when 'to_arrange' then 'to arrange' when 'ordered' then 'ordered' when 'ready' then 'ready'
                     else 'fitted' end);

  elsif p_action = 'resolve' then
    if not (public.os_service_worker(t.id) or (t.visit_team_id is not null and public.os_install_member(t.visit_team_id))) then
      raise exception 'Only the owner, the visiting team or Operations can resolve' using errcode = '42501';
    end if;
    if v_note is null then raise exception 'Write what was done'; end if;
    if t.kind not in ('low_rating', 'care') and t.cover is null and t.charge_status = 'none' and coalesce(p->>'no_fix', '') <> 'true' then
      raise exception 'Decide the warranty cover first, or mark that no repair was needed';
    end if;
    if t.charge_status in ('quoted', 'accepted') and t.paid_amount < t.charge_total then
      raise exception 'The repair charge is not paid yet; collect it or ask the GM to waive it';
    end if;
    if exists (select 1 from public.service_ticket_lines where ticket_id = t.id and kind = 'spare' and spare_status <> 'fitted') then
      raise exception 'Mark every spare part fitted first';
    end if;
    update public.service_tickets set status = 'resolved', resolved_at = now(), resolved_by = auth.uid(), resolution = v_note,
      first_response_at = coalesce(first_response_at, now())
    where id = t.id;
    perform public.os_service_event(t.id, 'resolved', v_note);
    if t.report_id is not null then
      update public.customer_reports set status = 'handled', handled_by = auth.uid(), handled_at = now(),
        handled_note = 'Service ticket ' || t.number || ': ' || v_note
      where id = t.report_id and status = 'open';
    end if;
    perform public.os_order_event(t.order_id, 'service', 'Service ticket ' || t.number || ' resolved: ' || left(v_note, 150));

  elsif p_action = 'reopen' then
    if not public.os_service_worker(t.id) then raise exception 'Only the owner or Operations can reopen' using errcode = '42501'; end if;
    if t.status <> 'resolved' then raise exception 'This ticket is not resolved'; end if;
    if t.resolved_at < now() - make_interval(days => public.os_setting_num('service.reopen_days', 30)::int) then
      raise exception 'Too long since it was resolved; open a new ticket';
    end if;
    if v_note is null then raise exception 'Write why'; end if;
    update public.service_tickets set status = 'to_fix', resolved_at = null, resolved_by = null, resolution = null,
      due_at = greatest(due_at, now() + interval '3 days'), escalation_level = 0 where id = t.id;
    perform public.os_service_event(t.id, 'reopened', v_note);

  elsif p_action = 'reassign' then
    if not (public.os_service_manager() or coalesce(public.os_has_permission('sales.leads', 'approve'), false)) then
      raise exception 'Only Operations or a sales manager can hand over a ticket' using errcode = '42501';
    end if;
    if nullif(p->>'owner_id', '') is null or not exists (select 1 from public.profiles where id = (p->>'owner_id')::uuid) then
      raise exception 'Pick the new owner';
    end if;
    update public.service_tickets set owner_id = (p->>'owner_id')::uuid where id = t.id;
    perform public.os_service_event(t.id, 'reassigned', 'Now with ' || (select full_name from public.profiles where id = (p->>'owner_id')::uuid)
      || coalesce(': ' || v_note, ''));
    perform public.os_notify('service.new', 'Service ticket handed to you · ' || t.number, left(t.title, 200), '/service/' || t.id,
      (p->>'owner_id')::uuid, 'service_ticket', t.id);

  elsif p_action = 'priority' then
    if not public.os_service_worker(t.id) then raise exception 'Only the owner or Operations can do this' using errcode = '42501'; end if;
    if p->>'priority' not in ('normal', 'urgent') then raise exception 'Pick normal or urgent'; end if;
    update public.service_tickets set priority = p->>'priority',
      due_at = least(due_at, created_at + make_interval(days => coalesce((select (value->>(p->>'priority'))::int
                 from public.os_settings where key = 'service.resolve_days'), 7)))
    where id = t.id;
    perform public.os_service_event(t.id, 'priority', 'Marked ' || (p->>'priority'));

  elsif p_action = 'cancel' then
    if not public.os_service_manager() then raise exception 'Only Operations or the GM can cancel a ticket' using errcode = '42501'; end if;
    if t.paid_amount > 0 then raise exception 'Money was received on this ticket; resolve it instead'; end if;
    if v_note is null then raise exception 'Write the reason (for example: opened twice)'; end if;
    update public.service_tickets set status = 'cancelled', cancelled_reason = v_note where id = t.id;
    perform public.os_service_event(t.id, 'cancelled', v_note);

  else
    raise exception 'Unknown action';
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- The customer's answer to a repair charge (from their link, or recorded by staff).
create or replace function public.os_service_charge_answer(p_id uuid, p_answer text, p_by text, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare
  t public.service_tickets;
begin
  select * into t from public.service_tickets where id = p_id for update;
  if t.charge_status <> 'quoted' then raise exception 'No charge is waiting for an answer'; end if;
  update public.service_tickets set charge_status = p_answer, charge_reply_at = now(), charge_reply_by = p_by,
    status = case when p_answer = 'accepted' then 'to_fix' else 'waiting_customer' end
  where id = t.id;
  insert into public.service_ticket_events (ticket_id, kind, body, by_user, by_name)
  values (t.id, 'charge_' || p_answer, case when p_answer = 'accepted' then 'Customer accepted the charge' else 'Customer declined the charge' end
    || coalesce(': ' || nullif(trim(p_note), ''), ''), auth.uid(), p_by);
  if p_answer = 'accepted' then
    perform public.os_notify('service.charge_accepted', 'Repair charge accepted · ' || t.number,
      '₹' || to_char(t.charge_total, 'FM99,99,99,990') || ' to collect', '/service/' || t.id, t.owner_id, 'service_ticket', t.id);
  end if;
end;
$$;

create or replace function public.os_service_rate_save(p_id uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := p_id;
begin
  if not public.os_service_manager() then raise exception 'Only Operations or the GM can change service rates' using errcode = '42501'; end if;
  if nullif(trim(p->>'name'), '') is null then raise exception 'Write the name'; end if;
  if nullif(p->>'rate', '') is null or (p->>'rate')::numeric < 0 then raise exception 'Enter the rate'; end if;
  if coalesce(nullif(p->>'gst_rate', '')::numeric, 18) not in (0, 5, 12, 18, 28) then raise exception 'Pick a GST rate'; end if;
  if v_id is null then
    insert into public.service_rates (code, name, unit, rate, gst_rate, hsn, active, sort, updated_by)
    values (coalesce(nullif(upper(trim(p->>'code')), ''), 'R' || to_char(now(), 'YYMMDDHH24MISS')), trim(p->>'name'),
      coalesce(nullif(trim(p->>'unit'), ''), 'job'), (p->>'rate')::numeric, coalesce(nullif(p->>'gst_rate', '')::numeric, 18),
      nullif(trim(p->>'hsn'), ''), coalesce((p->>'active')::boolean, true), coalesce(nullif(p->>'sort', '')::int, 100), auth.uid())
    returning id into v_id;
  else
    update public.service_rates set name = trim(p->>'name'), unit = coalesce(nullif(trim(p->>'unit'), ''), unit),
      rate = (p->>'rate')::numeric, gst_rate = coalesce(nullif(p->>'gst_rate', '')::numeric, gst_rate),
      hsn = nullif(trim(p->>'hsn'), ''), active = coalesce((p->>'active')::boolean, active), updated_by = auth.uid(), updated_at = now()
    where id = v_id;
    if not found then raise exception 'Rate not found'; end if;
  end if;
  return v_id;
end;
$$;

-- The salesperson marks the yearly care call done.
create or replace function public.os_care_called(p_order uuid, p_year int, p_note text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.os_service_manager() or public.os_order_money_viewer(p_order)) then
    raise exception 'You cannot update this order' using errcode = '42501';
  end if;
  if nullif(trim(p_note), '') is null then raise exception 'Write what the customer said'; end if;
  update public.service_care_reminders set called_at = now(), called_by = auth.uid(), note = left(trim(p_note), 500)
  where order_id = p_order and year_no = p_year;
  if not found then raise exception 'Reminder not found'; end if;
  perform public.os_order_event(p_order, 'service', 'Yearly care call done: ' || left(trim(p_note), 150));
end;
$$;

-- Everything on one ticket page.
create or replace function public.os_service_ticket(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  t public.service_tickets;
  o public.orders;
begin
  select * into t from public.service_tickets where id = p_id;
  if t.id is null or not public.os_service_visible(t.id) then return null; end if;
  select * into o from public.orders where id = t.order_id;
  return jsonb_build_object(
    'ticket', to_jsonb(t) || jsonb_build_object(
      'order_number', o.number, 'order_status', o.status, 'delivered_at', o.delivered_at, 'installed_at', o.installed_at,
      'site_city', o.site_city, 'contact_name', (select name from public.contacts where id = t.contact_id),
      'owner_name', (select full_name from public.profiles where id = t.owner_id),
      'cover_by_name', (select full_name from public.profiles where id = t.cover_by),
      'team_name', (select name from public.install_teams where id = t.visit_team_id),
      'line_name', (select coalesce(p.name, l.description) from public.order_lines l left join public.products p on p.id = l.product_id
                    where l.id = t.order_line_id),
      'brand_code', (select code from public.brands where id = t.brand_id)),
    'lines', coalesce((select jsonb_agg(to_jsonb(l) order by l.sort) from public.service_ticket_lines l where l.ticket_id = t.id), '[]'),
    'events', coalesce((select jsonb_agg(jsonb_build_object('kind', e.kind, 'body', e.body, 'by', e.by_name, 'at', e.created_at)
                          order by e.created_at) from public.service_ticket_events e where e.ticket_id = t.id), '[]'),
    'pieces', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'name', coalesce(p.name, l.description), 'qty', l.qty) order by l.sort)
                        from public.order_lines l left join public.products p on p.id = l.product_id
                        where l.order_id = o.id and l.line_kind = 'product'), '[]'),
    'can', jsonb_build_object('work', public.os_service_worker(t.id), 'cover', public.os_service_cover_checker(),
      'manage', public.os_service_manager(), 'waive', public.os_is_top_exec(),
      'pay', public.os_accounts_staff() or public.os_is_top_exec(), 'plan', public.os_service_worker(t.id) or public.os_install_planner(),
      'spares', public.os_service_worker(t.id) or coalesce(public.os_has_permission('purchase', 'edit'), false)
                or coalesce(public.os_has_permission('inventory', 'edit'), false),
      'resolve', public.os_service_worker(t.id) or (t.visit_team_id is not null and public.os_install_member(t.visit_team_id))),
    'company', jsonb_build_object('upi', (select value->>'upi' from public.os_settings where key = 'company.profile')),
    'teams', case when public.os_service_worker(t.id) or public.os_install_planner() then
      coalesce((select jsonb_agg(jsonb_build_object('id', tm.id, 'name', tm.name, 'kind', tm.kind) order by tm.kind desc, tm.name)
                from public.install_teams tm where tm.is_active), '[]') else '[]'::jsonb end);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. The customer's order link: ask for help, see the ticket, answer a repair charge, add photos
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_link_service_view(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  k public.public_links;
  o public.orders;
begin
  k := public.os_link_find(p_token);
  if k.id is null or k.kind <> 'customer' then return null; end if;
  select * into o from public.orders where id = k.ref_id;
  return jsonb_build_object(
    'can_ask', o.delivered_at is not null,
    'pieces', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'name', coalesce(p.name, l.description)) order by l.sort)
                        from public.order_lines l left join public.products p on p.id = l.product_id
                        where l.order_id = o.id and l.line_kind = 'product'), '[]'),
    'tickets', coalesce((select jsonb_agg(jsonb_build_object(
        'id', t.id, 'number', t.number, 'title', t.title, 'status', t.status, 'opened', t.created_at, 'visit_on', t.visit_on,
        'visit_slot', t.visit_slot, 'cover', t.cover, 'resolved_at', t.resolved_at, 'resolution', t.resolution,
        'charge_status', t.charge_status, 'charge_total', t.charge_total, 'paid', t.paid_amount,
        'charge_lines', case when t.charge_status in ('quoted', 'accepted', 'paid') then
          (select coalesce(jsonb_agg(jsonb_build_object('description', l.description, 'qty', l.qty, 'amount', l.amount) order by l.sort), '[]')
           from public.service_ticket_lines l where l.ticket_id = t.id and l.amount > 0) end)
        order by t.created_at desc)
      from public.service_tickets t where t.order_id = o.id and t.status <> 'cancelled' and t.kind <> 'low_rating'), '[]'));
end;
$$;

create or replace function public.os_link_service(p_token text, p_action text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.public_links;
  o public.orders;
  t public.service_tickets;
  v_id uuid;
  v_kind text;
begin
  k := public.os_link_find(p_token);
  if k.id is null or k.kind <> 'customer' then raise exception 'This link has expired or the work is finished'; end if;
  select * into o from public.orders where id = k.ref_id;
  p := coalesce(p, '{}');
  if p_action = 'help' then
    if o.delivered_at is null then raise exception 'You can ask for help once your order is delivered'; end if;
    if nullif(trim(p->>'note'), '') is null then raise exception 'Write what is wrong'; end if;
    if (select count(*) from public.service_tickets where order_id = o.id and source = 'customer_link'
          and created_at > now() - interval '1 day') >= 3 then
      raise exception 'Too many requests today; please call us';
    end if;
    v_kind := case p->>'kind' when 'defect' then 'defect' when 'wear' then 'wear' when 'care' then 'care' else 'other' end;
    v_id := public.os_service_open(o.id,
      (select l.id from public.order_lines l where l.id = nullif(p->>'line_id', '')::uuid and l.order_id = o.id),
      v_kind, 'customer_link',
      case v_kind when 'defect' then 'Something is not working' when 'wear' then 'Wear and tear' when 'care' then 'Care or re-cushioning'
                  else 'Customer asked for help' end
        || coalesce(' · ' || (select coalesce(pr.name, l.description) from public.order_lines l left join public.products pr on pr.id = l.product_id
                              where l.id = nullif(p->>'line_id', '')::uuid and l.order_id = o.id), ''),
      left(trim(p->>'note'), 1000), null, null, 'Customer');
    return jsonb_build_object('ok', true, 'ticket_id', v_id, 'number', (select number from public.service_tickets where id = v_id));
  elsif p_action in ('accept_charge', 'decline_charge') then
    select * into t from public.service_tickets where id = nullif(p->>'ticket_id', '')::uuid and order_id = o.id;
    if t.id is null then raise exception 'Ticket not found'; end if;
    if t.charge_status <> 'quoted' then raise exception 'Thank you, your answer is already saved'; end if;
    perform public.os_service_charge_answer(t.id, case when p_action = 'accept_charge' then 'accepted' else 'declined' end, 'Customer',
      nullif(left(trim(coalesce(p->>'note', '')), 500), ''));
    return jsonb_build_object('ok', true);
  end if;
  raise exception 'Unknown action';
end;
$$;

-- Photos and videos: 5b's damage photos, plus photos for a help ticket ('help', ref = the ticket).
create or replace function public.os_link_file_begin(p_token text, p_kind text, p_filename text, p_mime text, p_size bigint, p_ref uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.public_links;
  safe text := regexp_replace(coalesce(nullif(trim(p_filename), ''), 'file'), '[^A-Za-z0-9._-]+', '-', 'g');
  v_entity text;
  v_id uuid;
  v_label text;
  a public.attachments;
begin
  k := public.os_link_find(p_token);
  if k.id is null then raise exception 'This link has expired or the work is finished'; end if;
  if p_size is null or p_size > 15 * 1024 * 1024 then raise exception 'Files can be at most 15 MB'; end if;
  if coalesce(p_mime, '') !~ '^(image/(jpeg|png|webp|heic|heif)|video/(mp4|quicktime)|application/pdf)$' then
    raise exception 'Upload a photo, a short video or a PDF';
  end if;
  if k.kind = 'customer' then
    if p_kind = 'damage' then
      select id into v_id from public.customer_reports where id = p_ref and order_id = k.ref_id and kind = 'damage'
        and created_at > now() - interval '1 day';
      if v_id is null then raise exception 'Report the damage first'; end if;
      v_entity := 'customer_report'; v_label := 'Damage photo';
    elsif p_kind = 'help' then
      select id into v_id from public.service_tickets where id = p_ref and order_id = k.ref_id and status not in ('resolved', 'cancelled');
      if v_id is null then raise exception 'Ask for help first'; end if;
      v_entity := 'service_ticket'; v_label := 'Customer photo';
    else
      raise exception 'Unknown file kind';
    end if;
  else
    v_label := case p_kind when 'before' then 'Before photo' when 'after' then 'After photo' when 'signature' then 'Customer signature'
                           when 'site' then 'Site photo' when 'issue' then 'Problem photo' end;
    if v_label is null then raise exception 'Unknown file kind'; end if;
    v_entity := 'installation'; v_id := k.ref_id;
  end if;
  if (select count(*) from public.attachments where entity_type = v_entity and entity_id = v_id and uploaded_by is null
        and created_at > now() - interval '1 day') >= 30 then
    raise exception 'Too many files today from this link';
  end if;
  insert into public.attachments (entity_type, entity_id, path, filename, mime_type, size_bytes, label, version, status, uploaded_by)
  values (v_entity, v_id, v_entity || '/' || v_id || '/link-' || gen_random_uuid() || '-' || left(safe, 100),
          p_filename, p_mime, p_size, v_label, 1, 'pending', null)
  returning * into a;
  return jsonb_build_object('id', a.id, 'bucket', a.bucket, 'path', a.path);
end;
$$;

create or replace function public.os_link_file_done(p_token text, p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  k public.public_links;
begin
  k := public.os_link_find(p_token);
  if k.id is null then raise exception 'This link has expired or the work is finished'; end if;
  update public.attachments a set status = 'ready'
  where a.id = p_id and a.status = 'pending' and a.uploaded_by is null
    and ((k.kind = 'install_job' and a.entity_type = 'installation' and a.entity_id = k.ref_id)
      or (k.kind = 'customer' and a.entity_type = 'customer_report'
          and a.entity_id in (select r.id from public.customer_reports r where r.order_id = k.ref_id))
      or (k.kind = 'customer' and a.entity_type = 'service_ticket'
          and a.entity_id in (select s.id from public.service_tickets s where s.order_id = k.ref_id)));
  if not found then raise exception 'File not found'; end if;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Daily sweep: late tickets climb the ladder (owner, then Operations, then the GM); yearly care calls
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_service_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  r record;
  v_gap interval := make_interval(hours => public.os_setting_num('service.escalate_hours', 24)::int);
  v_to uuid;
  n_late int := 0;
  n_care int := 0;
  v_years int;
begin
  for r in select t.* from public.service_tickets t
           where t.status not in ('resolved', 'cancelled')
             and ((t.first_response_at is null and t.respond_by < now()) or t.due_at < now())
             and (t.escalated_at is null or t.escalated_at < now() - v_gap)
             and t.escalation_level < 3 loop
    v_to := case r.escalation_level
      when 0 then r.owner_id
      when 1 then (select ua.user_id from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
                   where rt.code = 'om' and ua.is_active limit 1)
      else (select ua.user_id from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
            where rt.code = 'gm' and ua.is_active limit 1) end;
    update public.service_tickets set escalation_level = escalation_level + 1, escalated_at = now() where id = r.id;
    insert into public.service_ticket_events (ticket_id, kind, body, by_name)
    values (r.id, 'late', case when r.first_response_at is null then 'Customer not called back in time' else 'Not fixed by the deadline' end
      || case r.escalation_level when 0 then '' when 1 then ' · told Operations' else ' · told the GM' end, 'System');
    perform public.os_notify('service.late', 'Service ticket late · ' || r.number,
      case when r.first_response_at is null then 'Customer not called back yet' else 'Due ' || to_char(r.due_at at time zone 'Asia/Kolkata', 'DD Mon') end
      || ' · ' || left(r.title, 150), '/service/' || r.id, coalesce(v_to, r.owner_id), 'service_ticket', r.id);
    n_late := n_late + 1;
  end loop;

  if coalesce((select value #>> '{}' from public.os_settings where key = 'service.care_reminder'), 'true') = 'true' then
    for r in select o.id, o.number, o.salesperson_id, o.delivered_at, c.name as contact_name from public.orders o
             left join public.contacts c on c.id = o.contact_id
             where o.delivered_at is not null and o.status <> 'cancelled' and o.delivered_at <= now() - interval '1 year'
               and coalesce(o.imported, false) = false loop
      v_years := extract(year from age(public.os_today(), (r.delivered_at at time zone 'Asia/Kolkata')::date))::int;
      if v_years >= 1 and not exists (select 1 from public.service_care_reminders where order_id = r.id and year_no = v_years) then
        insert into public.service_care_reminders (order_id, year_no) values (r.id, v_years);
        perform public.os_notify('service.care_due', 'Yearly care call · ' || coalesce(r.contact_name, r.number),
          r.number || ' was delivered ' || v_years || ' year' || case when v_years > 1 then 's' else '' end
          || ' ago. Call about care and re-cushioning.', '/service/care', r.salesperson_id, 'order', r.id);
        n_care := n_care + 1;
      end if;
    end loop;
  end if;
  return jsonb_build_object('tickets_late', n_late, 'care_calls', n_care);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Lists the app reads
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace view public.service_ticket_list as
select t.id, t.number, t.order_id, o.number as order_number, t.order_line_id,
       (select coalesce(p.name, l.description) from public.order_lines l left join public.products p on p.id = l.product_id
        where l.id = t.order_line_id) as line_name,
       c.name as contact_name, o.site_city, b.code as brand_code, t.kind, t.source, t.title, t.priority, t.owner_id,
       op.full_name as owner_name, t.status, t.in_warranty, t.cover, t.disputed_at, t.charge_status, t.charge_total, t.paid_amount,
       t.visit_on, t.visit_slot, t.visit_team_id, tm.name as team_name, t.respond_by, t.due_at, t.first_response_at,
       t.escalation_level, t.resolved_at, t.created_at, t.updated_at,
       (t.status not in ('resolved', 'cancelled') and (t.due_at < now() or (t.first_response_at is null and t.respond_by < now()))) as late,
       (select count(*) from public.service_ticket_lines sl where sl.ticket_id = t.id and sl.kind = 'spare'
          and sl.spare_status <> 'fitted') as spares_open,
       (select count(*) from public.attachments a where a.entity_type = 'service_ticket' and a.entity_id = t.id and a.status = 'ready') as files
from public.service_tickets t
join public.orders o on o.id = t.order_id
left join public.contacts c on c.id = t.contact_id
left join public.brands b on b.id = t.brand_id
left join public.profiles op on op.id = t.owner_id
left join public.install_teams tm on tm.id = t.visit_team_id
where public.os_service_visible(t.id);

-- Spare parts waiting, for Stores and Purchase.
create or replace view public.service_spare_list as
select l.id, l.ticket_id, t.number as ticket_number, o.number as order_number, c.name as contact_name, o.site_city,
       l.description, l.shade, l.qty, l.spare_status, l.product_id, t.visit_on, t.status as ticket_status, l.updated_at
from public.service_ticket_lines l
join public.service_tickets t on t.id = l.ticket_id
join public.orders o on o.id = t.order_id
left join public.contacts c on c.id = t.contact_id
where l.kind = 'spare' and t.status not in ('cancelled') and public.os_service_visible(t.id);

create or replace view public.service_rate_list as
select r.id, r.code, r.name, r.unit, r.rate, r.gst_rate, r.hsn, r.active, r.sort, r.updated_at
from public.service_rates r
where auth.uid() is not null and (coalesce(public.os_has_permission('service', 'view'), false) or public.os_service_manager());

create or replace view public.service_care_list as
select cr.order_id, cr.year_no, cr.sent_at, cr.called_at, cr.note, o.number as order_number, c.name as contact_name, o.site_city,
       o.salesperson_id, sp.full_name as salesperson_name, o.delivered_at, cb.full_name as called_by_name
from public.service_care_reminders cr
join public.orders o on o.id = cr.order_id
left join public.contacts c on c.id = o.contact_id
left join public.profiles sp on sp.id = o.salesperson_id
left join public.profiles cb on cb.id = cr.called_by
where auth.uid() is not null and (public.os_service_manager() or public.os_order_money_viewer(o.id));

-- Picker of orders a ticket can be opened on (delivered or dispatched, the user may see them).
create or replace view public.service_order_picker as
select o.id, o.number, c.name as contact_name, o.site_city, o.delivered_at, o.status
from public.orders o left join public.contacts c on c.id = o.contact_id
where o.status <> 'cancelled' and (o.dispatched_at is not null or o.delivered_at is not null or coalesce(o.imported, false))
  and auth.uid() is not null and (public.os_service_manager() or public.os_order_money_viewer(o.id)
       or coalesce(public.os_permission_scope('service', 'create') = 'all', false));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Grants
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
do $$
declare f text;
begin
  foreach f in array array[
    'os_service_manager()', 'os_service_cover_checker()', 'os_service_visible(uuid)', 'os_service_worker(uuid)',
    'os_service_event(uuid, text, text, text)', 'os_service_warranty(uuid, uuid, date)', 'os_service_recalc(uuid)',
    'os_service_open(uuid, uuid, text, text, text, text, text, uuid, text)', 'os_service_create(jsonb)', 'os_customer_report_ticket()',
    'os_service_act(uuid, text, jsonb)', 'os_service_charge_answer(uuid, text, text, text)', 'os_service_rate_save(uuid, jsonb)',
    'os_care_called(uuid, int, text)', 'os_service_ticket(uuid)', 'os_link_service_view(text)', 'os_link_service(text, text, jsonb)',
    'os_link_file_begin(text, text, text, text, bigint, uuid)', 'os_link_file_done(text, uuid)', 'os_service_sweep()'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
  end loop;
end $$;

grant execute on function public.os_service_manager(), public.os_service_cover_checker(), public.os_service_visible(uuid),
  public.os_service_worker(uuid), public.os_service_create(jsonb), public.os_service_act(uuid, text, jsonb),
  public.os_service_rate_save(uuid, jsonb), public.os_care_called(uuid, int, text), public.os_service_ticket(uuid)
  to authenticated;
grant execute on function public.os_link_service_view(text), public.os_link_service(text, text, jsonb),
  public.os_link_file_begin(text, text, text, text, bigint, uuid), public.os_link_file_done(text, uuid), public.os_service_sweep()
  to service_role;

revoke all on public.service_ticket_list, public.service_spare_list, public.service_rate_list, public.service_care_list,
  public.service_order_picker from public, anon;
grant select on public.service_ticket_list, public.service_spare_list, public.service_rate_list, public.service_care_list,
  public.service_order_picker to authenticated;
