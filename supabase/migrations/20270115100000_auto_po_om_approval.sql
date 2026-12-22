-- Answers from the question round (22 Dec 2026):
-- 1. Purchase orders drafted by the daily run are approved by the Operations Manager, not the Purchase Manager.
--    POs made by hand still go to the Purchase Manager.
-- 2. Manufacturing orders carry on from the last paper number: this year's series continues after 270.
-- Additive only.

-- 1. Who approves an automatic PO -------------------------------------------------------------------------------
alter table public.purchase_orders add column if not exists auto_drafted boolean not null default false;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('purchase.auto_po_to_approve', 'purchase', 'Automatic purchase order to approve',
   'A purchase order drafted by the daily run waits for the Operations Manager', false, 102)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select 'purchase.auto_po_to_approve', 'role', 'om', '{in_app,push}'
where not exists (select 1 from public.notification_rules where event_key = 'purchase.auto_po_to_approve');

-- The daily run notes its POs "Drafted automatically"; mark them when they go for approval and tell the OM.
create or replace function public.os_trg_po_auto()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' and new.status = 'to_approve' and old.status = 'draft' then
    if not new.auto_drafted and coalesce(new.notes, '') like '%Drafted automatically%' then new.auto_drafted := true; end if;
    if new.auto_drafted then
      perform public.os_notify('purchase.auto_po_to_approve', 'Automatic PO to approve · ' || coalesce(new.number, ''),
        (select name from public.contacts where id = new.vendor_id) || ' · ₹' || to_char(new.total, 'FM99,99,99,990'),
        '/purchase/orders/' || new.id, null, 'purchase_order', new.id);
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists os_po_auto on public.purchase_orders;
create trigger os_po_auto before update of status on public.purchase_orders for each row execute function public.os_trg_po_auto();

create or replace function public.os_po_can_decide(p_po uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select case when po.auto_drafted then public.os_is_ops_manager() else public.os_purchase_approver() end
  from public.purchase_orders po where po.id = p_po;
$$;

create or replace function public.os_po_decide(p_po uuid, p_approve boolean, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  po public.purchase_orders;
begin
  select * into po from public.purchase_orders where id = p_po for update;
  if po.id is null then raise exception 'Purchase order not found'; end if;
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
  update public.purchase_orders set status = case when p_approve then 'approved' else 'draft' end,
         approved_by = case when p_approve then auth.uid() end, approved_at = case when p_approve then now() end,
         approval_note = nullif(btrim(p_note), '')
  where id = p_po;
  perform public.os_notify('purchase.po_decided', case when p_approve then 'PO approved · ' else 'PO sent back · ' end || po.number,
    nullif(btrim(p_note), ''), '/purchase/orders/' || p_po, coalesce(po.submitted_by, po.created_by), 'purchase_order', p_po);
end;
$$;

revoke all on function public.os_po_can_decide(uuid) from public, anon;
grant execute on function public.os_po_can_decide(uuid) to authenticated;
revoke all on function public.os_po_decide(uuid, boolean, text) from public, anon;
grant execute on function public.os_po_decide(uuid, boolean, text) to authenticated;

-- 2. MO numbers carry on after 270 for 2026-27 -------------------------------------------------------------------
insert into public.number_series_counters as c (series_code, brand_code, period, last_value)
values ('manufacturing_order', '', public.financial_year_label(date '2026-12-01'), 270)
on conflict (series_code, brand_code, period) do update set last_value = greatest(c.last_value, 270), updated_at = now();
