-- Step 24: forget a customer on request. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270125100000') then raise exception 'Step already run: 20270125100000_forget_customer.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Forget a customer on request (GM request, 24 Dec 2026; plan: "Privacy: delete on request").
-- Anyone in sales can ask, with the reason; only a Super Admin (GM) approves. Approval wipes the person's name, phone,
-- email, address and free-text notes from contacts, leads, enquiries, quotes, orders, visits, reports, alerts and the
-- Odoo archive. GST tax invoices and repair invoices keep the bill-to details: they must be kept for 8 years by law.
-- Customers with an order still running (not delivered, closed or cancelled) cannot be forgotten until it finishes.
-- The audit trail is append-only; the only change ever allowed is blanking these personal fields during a request.

alter table public.contacts add column if not exists forgotten_at timestamptz;

create table if not exists public.privacy_requests (
  id uuid primary key default gen_random_uuid(),
  contact_id uuid not null references public.contacts(id),
  label text not null,                                   -- "Forgotten customer F-1a2b3c" after approval, name before
  reason text not null,
  status text not null default 'pending' check (status in ('pending', 'done', 'declined')),
  requested_by uuid not null default auth.uid(),
  requested_at timestamptz not null default now(),
  decided_by uuid,
  decided_at timestamptz,
  decline_note text,
  summary jsonb
);
create unique index if not exists privacy_requests_one_open on public.privacy_requests (contact_id) where status = 'pending';
alter table public.privacy_requests enable row level security;
revoke all on public.privacy_requests from anon, authenticated, public;

-- The audit trail stays append-only, except blanking personal fields inside an approved request.
create or replace function public.os_audit_log_is_append_only()
returns trigger language plpgsql as $$
begin
  if tg_op = 'UPDATE' and current_setting('os.privacy_redact', true) = 'on'
     and new.id = old.id and new.at = old.at and new.actor is not distinct from old.actor and new.table_name = old.table_name
     and new.record_id is not distinct from old.record_id and new.action = old.action
     and new.changed_fields is not distinct from old.changed_fields and new.reason is not distinct from old.reason then
    return new;
  end if;
  raise exception 'The audit trail cannot be changed or deleted' using errcode = '42501';
end;
$$;

-- What would be wiped, and what blocks it.
create or replace function public.os_forget_preview(p_contact uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare c public.contacts; v_open int;
begin
  if not (public.os_has_permission('sales.leads', 'view') or public.os_am_super_admin()) then
    raise exception 'You do not have permission' using errcode = '42501';
  end if;
  select * into c from public.contacts where id = p_contact;
  if not found then raise exception 'Customer not found'; end if;
  select count(*) into v_open from public.orders
    where contact_id = p_contact and status not in ('delivered', 'closed', 'cancelled');
  return jsonb_build_object(
    'name', c.name, 'kind', c.kind, 'forgotten', c.forgotten_at is not null,
    'blocked', case when c.forgotten_at is not null then 'Already forgotten.'
                    when c.kind in ('vendor', 'partner') or exists (select 1 from public.partner_profiles where contact_id = p_contact)
                      then 'This is a partner or vendor, not a customer.'
                    when v_open > 0 then v_open || ' order(s) still running. Finish or cancel them first.' end,
    'leads', (select count(*) from public.leads where contact_id = p_contact),
    'quotes', (select count(*) from public.quotes where contact_id = p_contact),
    'orders', (select count(*) from public.orders where contact_id = p_contact),
    'invoices', (select count(*) from public.invoices i join public.orders o on o.id = i.order_id where o.contact_id = p_contact)
              + (select count(*) from public.service_invoices s join public.service_tickets t on t.id = s.ticket_id where t.contact_id = p_contact),
    'pending', (select jsonb_build_object('id', id, 'reason', reason, 'requested_at', requested_at)
                from public.privacy_requests where contact_id = p_contact and status = 'pending'));
end;
$$;

create or replace function public.os_forget_request(p_contact uuid, p_reason text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v jsonb; v_id uuid;
begin
  v := public.os_forget_preview(p_contact);
  if v->>'blocked' is not null then raise exception '%', v->>'blocked'; end if;
  if v->'pending' is not null and v->>'pending' <> 'null' then raise exception 'Already asked. Waiting for the GM.'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 5 then raise exception 'Write how the customer asked (call, email, letter) and when'; end if;
  insert into public.privacy_requests (contact_id, label, reason) values (p_contact, v->>'name', btrim(p_reason)) returning id into v_id;
  perform public.os_notify('privacy.request', 'Customer asks to be forgotten', 'Approve or decline in Studio → Forget a customer',
                           '/studio/privacy', null, 'privacy_request', v_id);
  return v_id;
end;
$$;

-- Approve (wipe) or decline. Super Admin only.
create or replace function public.os_forget_decide(p_id uuid, p_approve boolean, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  r public.privacy_requests; v jsonb; v_label text; v_ids uuid[]; v_leads uuid[]; v_orders uuid[]; v_tickets uuid[];
  n_leads int; n_acts int; n_inbox int; n_orders int; n_files int; n_audit int; n_alerts int;
begin
  if not public.os_am_super_admin() then raise exception 'Only the Super Admin can decide this' using errcode = '42501'; end if;
  select * into r from public.privacy_requests where id = p_id for update;
  if not found or r.status <> 'pending' then raise exception 'This request is already decided'; end if;
  if not p_approve then
    if length(btrim(coalesce(p_note, ''))) < 3 then raise exception 'Write why it is declined'; end if;
    update public.privacy_requests set status = 'declined', decided_by = auth.uid(), decided_at = now(), decline_note = btrim(p_note) where id = p_id;
    perform public.os_notify('privacy.decided', 'Forget request declined', btrim(p_note), '/studio/privacy', r.requested_by, 'privacy_request', p_id);
    return jsonb_build_object('status', 'declined');
  end if;
  v := public.os_forget_preview(r.contact_id);
  if v->>'blocked' is not null then raise exception '%', v->>'blocked'; end if;

  v_label := 'Forgotten customer F-' || left(replace(r.contact_id::text, '-', ''), 6);
  v_ids := array(select id from public.contacts where id = r.contact_id or parent_id = r.contact_id);
  v_leads := array(select id from public.leads where contact_id = any(v_ids));
  v_orders := array(select id from public.orders where contact_id = any(v_ids));
  v_tickets := array(select id from public.service_tickets where contact_id = any(v_ids) or order_id = any(v_orders));

  update public.contacts set
    name = case when id = r.contact_id then v_label else 'Forgotten person' end,
    phone = null, email = null, street = null, pincode = null, gstin = null, notes = null, job_title = null,
    site_supervisor = null, salutation = null, marketing_opt_in = false, opt_out_at = coalesce(opt_out_at, now()),
    forgotten_at = now(), updated_at = now(), updated_by = auth.uid()
  where id = any(v_ids);
  delete from public.contact_people where contact_id = any(v_ids);
  delete from public.contact_reveals where contact_id = any(v_ids) or lead_id = any(v_leads);

  update public.leads set title = v_label, site_supervisor_name = null, site_supervisor_phone = null,
    partner_note = null, lost_note = null, updated_at = now() where id = any(v_leads);
  get diagnostics n_leads = row_count;
  update public.lead_activities set body = '(removed on the customer''s request)', meta = null
    where lead_id = any(v_leads) and (body is not null or meta is not null);
  get diagnostics n_acts = row_count;
  update public.inbox_items set from_name = v_label, from_phone = null, from_email = null, subject = null,
    body = '(removed on the customer''s request)', raw = '{}'::jsonb, parsed = null, ai = null, note = null
    where contact_id = any(v_ids) or lead_id = any(v_leads);
  get diagnostics n_inbox = row_count;
  update public.visit_bookings set address = null, outcome = null where lead_id = any(v_leads);
  update public.quotes set customer_ref = null, notes = null where contact_id = any(v_ids) or lead_id = any(v_leads);

  update public.orders set site_contact_name = null, site_contact_phone = null, site_address = null where id = any(v_orders);
  get diagnostics n_orders = row_count;
  update public.installations set signed_by_name = null where order_id = any(v_orders);
  update public.customer_reports set reporter_name = null where order_id = any(v_orders);
  update public.service_tickets set body = null where id = any(v_tickets);
  update public.public_links set closed_at = coalesce(closed_at, now()) where ref_id = any(v_orders) and closed_at is null;
  update public.broadcast_recipients set address = null where contact_id = any(v_ids);
  update public.google_reviews set contact_id = null where contact_id = any(v_ids);
  update public.odoo_archive set body = null, people = null where contact_id = any(v_ids) or lead_id = any(v_leads);
  update public.client_projects set site_supervisor_phone = null, site_address = null where contact_id = any(v_ids);

  -- Photos and files kept against the person or their enquiries (order drawings and invoices stay).
  update public.attachments set status = 'deleted'
    where status <> 'deleted' and entity_type in ('contact', 'lead') and entity_id = any(v_ids || v_leads);
  get diagnostics n_files = row_count;

  update public.notification_outbox set title = 'Customer details removed', body = null
    where entity_id = any(v_ids || v_leads || v_orders || v_tickets);
  get diagnostics n_alerts = row_count;

  -- Blank the same personal fields in the audit trail of their orders.
  perform set_config('os.privacy_redact', 'on', true);
  update public.os_audit_log set
    old_values = case when old_values is null then null else old_values - 'site_contact_name' - 'site_contact_phone' - 'site_address' end,
    new_values = case when new_values is null then null else new_values - 'site_contact_name' - 'site_contact_phone' - 'site_address' end
  where table_name = 'orders' and record_id = any(array(select x::text from unnest(v_orders) x))
    and (old_values ?| array['site_contact_name', 'site_contact_phone', 'site_address']
         or new_values ?| array['site_contact_name', 'site_contact_phone', 'site_address']);
  get diagnostics n_audit = row_count;
  perform set_config('os.privacy_redact', 'off', true);

  update public.privacy_requests set status = 'done', decided_by = auth.uid(), decided_at = now(), label = v_label,
    summary = jsonb_build_object('people', cardinality(v_ids), 'leads', n_leads, 'notes', n_acts, 'enquiries', n_inbox,
      'orders', n_orders, 'files', n_files, 'alerts', n_alerts, 'audit_entries', n_audit,
      'invoices_kept', (v->>'invoices')::int)
  where id = p_id;
  perform public.os_notify('privacy.decided', 'Customer forgotten', v_label || '. GST invoices are kept as the law requires.',
                           '/studio/privacy', r.requested_by, 'privacy_request', p_id);
  return (select summary from public.privacy_requests where id = p_id) || jsonb_build_object('status', 'done', 'label', v_label);
end;
$$;

create or replace view public.privacy_request_list with (security_invoker = false) as
select r.id, r.contact_id, r.label, r.reason, r.status, r.requested_at, r.decided_at, r.decline_note, r.summary,
       pq.full_name as requested_by_name, pd.full_name as decided_by_name
from public.privacy_requests r
left join public.profiles pq on pq.id = r.requested_by
left join public.profiles pd on pd.id = r.decided_by
where public.os_am_super_admin() or r.requested_by = auth.uid();

revoke all on public.privacy_request_list from anon, public;
grant select on public.privacy_request_list to authenticated;
revoke all on function public.os_forget_preview(uuid), public.os_forget_request(uuid, text), public.os_forget_decide(uuid, boolean, text) from public, anon;
grant execute on function public.os_forget_preview(uuid), public.os_forget_request(uuid, text), public.os_forget_decide(uuid, boolean, text) to authenticated;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('privacy.request', 'studio.settings', 'Customer asks to be forgotten', 'Someone asked to wipe a customer''s details', false, 200),
  ('privacy.decided', 'studio.settings', 'Forget request decided', 'The GM approved or declined your request', false, 201)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.e, r.t, r.v, r.c::text[]
from (values ('privacy.request', 'role', 'gm', '{in_app,push}'), ('privacy.decided', 'owner', null, '{in_app,push}')) as r(e, t, v, c)
where not exists (select 1 from public.notification_rules x where x.event_key = r.e and x.audience_type = r.t);
insert into supabase_migrations.schema_migrations (version, name) values ('20270125100000', 'forget_customer');
commit;
select 'Step 24 done: forget-a-customer requests are on' as result;
