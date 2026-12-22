-- Phase 5c follow-up: alert links open the page each person can reach.
-- Bills waiting for approval open in Purchase (goods, outside work, other) or Dispatch (installation contractors);
-- the keeper's "close yesterday's cash" alert opens the keeper's cash page in Sales.
-- Function bodies are otherwise unchanged from 20270103100000_phase5c_accounts.sql.

create or replace function public.os_bill_submit(p_bill uuid)
returns text language plpgsql security definer set search_path = public as $$
declare
  b public.vendor_bills;
  v_owner uuid;
  v_role text;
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
  end if;
  if cardinality(b.flags) = 0 then
    update public.vendor_bills set status = 'approved', submitted_by = auth.uid(), submitted_at = now(),
      approved_by = auth.uid(), approved_at = now() where id = b.id;
    return 'approved';
  end if;
  update public.vendor_bills set status = 'to_approve', submitted_by = auth.uid(), submitted_at = now() where id = b.id;
  v_role := case b.kind when 'contractor' then 'logistics_manager' else 'purchase_manager' end;
  for v_owner in select ua.user_id from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
                 where rt.code = v_role and ua.is_active loop
    perform public.os_notify('bill.to_approve', 'Bill to approve: ' || (select name from public.contacts where id = b.vendor_id),
      array_to_string(b.flags, '; '), case when b.kind = 'contractor' then '/dispatch/bills/' else '/purchase/bills/' end || b.id, v_owner, 'vendor_bill', b.id);
  end loop;
  return 'to_approve';
end;
$$;

create or replace function public.os_accounts_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_due int := 0;
  v_cash int := 0;
  v_ca boolean := false;
  r record;
  v_today date := public.os_today();
  v_month text;
begin
  select count(*), coalesce(sum(payable - paid - debited), 0) as amt, count(*) filter (where is_msme) as msme into r
  from public.vendor_bills where status in ('approved', 'part_paid') and due_date <= v_today + public.os_setting_num('bill.due_alert_days', 7)::int
    and due_notified_at is null;
  if r.count > 0 then
    perform public.os_notify('bill.due_soon', r.count || ' bill' || case when r.count = 1 then '' else 's' end || ' to pay this week: ₹' || r.amt,
      case when r.msme > 0 then r.msme || ' from MSME vendors (45-day rule)' end, '/accounts/payables');
    update public.vendor_bills set due_notified_at = now()
    where status in ('approved', 'part_paid') and due_date <= v_today + public.os_setting_num('bill.due_alert_days', 7)::int and due_notified_at is null;
    v_due := r.count;
  end if;

  for r in select cp.* from public.cash_points cp
           where cp.is_active and cp.missing_alert_on is distinct from v_today
             and exists (select 1 from public.order_payments p where p.cash_point_id = cp.id and p.mode = 'cash' and p.status <> 'rejected'
                         and p.received_on = v_today - 1)
             and not exists (select 1 from public.cash_closings x where x.cash_point_id = cp.id and x.day = v_today - 1) loop
    perform public.os_notify('cash.not_closed', r.name || ': close yesterday''s cash', 'Cash was taken on ' || to_char(v_today - 1, 'DD Mon') ||
      ' and the day is not closed.', '/sales/cash', u, 'cash_point', r.id) from unnest(r.keeper_ids) u;
    perform public.os_notify('cash.not_closed', r.name || ': cash day not closed', to_char(v_today - 1, 'DD Mon'), '/accounts/cash', null, 'cash_point', r.id);
    update public.cash_points set missing_alert_on = v_today where id = r.id;
    v_cash := v_cash + 1;
  end loop;

  v_month := to_char(v_today - interval '1 month', 'YYYY-MM');
  if extract(day from v_today) >= 3 and coalesce((select value #>> '{}' from public.os_settings where key = 'accounts.ca_pack_notified'), '') <> v_month then
    perform public.os_notify('accounts.ca_pack_ready', 'CA pack for ' || to_char(v_today - interval '1 month', 'Mon YYYY') || ' is ready',
      'Download it from Accounts and send it to the CA.', '/accounts/ca-pack');
    insert into public.os_settings (key, value, description) values ('accounts.ca_pack_notified', to_jsonb(v_month), 'Last month the CA pack alert went out')
    on conflict (key) do update set value = excluded.value, updated_at = now();
    v_ca := true;
  end if;
  return jsonb_build_object('bills_due', v_due, 'cash_not_closed', v_cash, 'ca_pack', v_ca);
end;
$$;
