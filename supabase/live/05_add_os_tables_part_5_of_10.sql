-- STEP 05 of 10 · adds Minimal Stroke OS tables (new tables only; SalaryBox tables are not changed).
-- Paste ALL of this file into a NEW query in the LIVE SQL Editor and press Run. It is all-or-nothing: if anything fails,
-- nothing from this step stays. Then run the next step. Files: 20261230100000_phase3c_transfers_counts_rfq.sql, 20261230110000_phase3c_screens.sql, 20261231100000_phase4a_floor.sql, 20261231110000_phase4a_fix_card_list.sql

begin;

create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text);

-- ═════ 20261230100000_phase3c_transfers_counts_rfq.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261230100000') then raise exception 'Step already run: 20261230100000_phase3c_transfers_counts_rfq.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 3c · Transfers, stock counts, automatic minimum levels, quote comparison
-- Stock moves between plants, showrooms and partners on a delivery challan, through an "On the way" place.
-- Every day the system picks a few items for a blind count; small differences post at once, big ones wait for the
-- Purchase Manager. Minimum and maximum levels follow the last 90 days' usage unless someone sets them by hand.
-- Purchase asks 2–3 vendors for a quote (by their link or typed in), compares them and chooses one.
-- Additive only: no SalaryBox table is touched.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, numbering, files, reasons, places
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('stock.count_auto', 'true', 'Pick items for a stock count every day'),
  ('stock.count_items_per_day', '10', 'Items picked for each day''s stock count, per plant'),
  ('stock.count_days_a', '30', 'Fast movers (top 80% of usage value) are counted every so many days'),
  ('stock.count_days_b', '60', 'Middle items (next 15% of usage value) are counted every so many days'),
  ('stock.count_days_c', '90', 'Slow items are counted every so many days'),
  ('stock.count_limit_value', '5000', 'A count difference above this many rupees waits for the Purchase Manager'),
  ('stock.count_limit_pct', '5', 'A count difference above this % of the system quantity waits for the Purchase Manager'),
  ('stock.reorder_usage_days', '90', 'Days of usage the automatic minimum is worked out from'),
  ('stock.reorder_safety_days', '7', 'Extra days of usage kept on top of the vendor''s delivery days'),
  ('stock.reorder_cover_days', '30', 'Days of usage between the minimum and the maximum'),
  ('stock.reorder_every_days', '7', 'How often the automatic minimum and maximum are worked out again'),
  ('stock.reorder_last_at', 'null', 'When the minimum and maximum were last worked out (set by the system)'),
  ('stock.transfer_terms', '["Stock transfer between our own places. Not a sale.", "Check the goods on arrival and note any shortage on this challan."]', 'Lines printed at the foot of the stock transfer challan')
on conflict (key) do nothing;

insert into public.number_series (code, name, format, per_brand) values
  ('delivery_challan', 'Delivery challan', 'DC/{FY}/{SEQ}', false),
  ('rfq', 'Quote request', 'RFQ/{FY}/{SEQ}', false)
on conflict (code) do nothing;

insert into public.attachment_entity_types (entity_type, module_code, table_name) values
  ('stock_transfer', 'inventory', null),
  ('rfq', 'purchase', null),
  ('rfq_vendor', 'purchase', null)
on conflict (entity_type) do nothing;

alter table public.stock_moves drop constraint if exists stock_moves_reason_check;
alter table public.stock_moves add constraint stock_moves_reason_check check (reason in
  ('receipt', 'qc_pass', 'qc_reject', 'issue', 'return', 'adjust', 'opening', 'transfer', 'scrap',
   'job_work_out', 'job_work_back', 'job_work_used', 'count'));

alter table public.stock_locations drop constraint if exists stock_locations_kind_check;
alter table public.stock_locations add constraint stock_locations_kind_check check (kind in
  ('store', 'qc', 'wip', 'fg', 'vendor', 'return', 'scrap', 'adjust', 'showroom', 'partner', 'job_work', 'transit'));
alter table public.stock_locations add column if not exists branch_id uuid references public.branches(id);
alter table public.stock_locations add column if not exists contact_id uuid references public.contacts(id);
alter table public.stock_locations add column if not exists address text;
insert into public.stock_locations (code, name, kind, sort) values ('TRANSIT', 'On the way', 'transit', 905)
on conflict (code) do nothing;

alter table public.purchase_requests drop constraint if exists purchase_requests_source_check;
alter table public.purchase_requests add constraint purchase_requests_source_check check (source in ('mrp', 'reorder', 'manual', 'quote'));

alter table public.vendor_links drop constraint if exists vendor_links_ref_type_check;
alter table public.vendor_links add constraint vendor_links_ref_type_check check (ref_type in ('purchase_order', 'job_work_challan', 'rfq_vendor'));

-- Automatic minimum and maximum on stock items
alter table public.cost_materials add column if not exists reorder_manual boolean not null default false;
alter table public.cost_materials add column if not exists reorder_auto_min numeric(14,3);
alter table public.cost_materials add column if not exists reorder_auto_max numeric(14,3);
alter table public.cost_materials add column if not exists usage_90d numeric(14,3);
alter table public.cost_materials add column if not exists usage_value_90d numeric(14,2);
alter table public.cost_materials add column if not exists abc_class text check (abc_class in ('A', 'B', 'C'));
alter table public.cost_materials add column if not exists reorder_calc_at timestamptz;
-- Levels typed in before this phase were set by hand: keep them
update public.cost_materials set reorder_manual = true
where not reorder_manual and (reorder_min is not null or reorder_max is not null) and reorder_calc_at is null;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.stock_transfers (
  id uuid primary key default gen_random_uuid(),
  number text unique,                                              -- given when sent
  from_location uuid not null references public.stock_locations(id),
  to_location uuid not null references public.stock_locations(id),
  status text not null default 'draft' check (status in ('draft', 'sent', 'received', 'cancelled')),
  transfer_date date not null default current_date,
  vehicle_no text,
  transporter text,
  note text,
  sent_at timestamptz,
  sent_by uuid,
  received_at timestamptz,
  received_by uuid,
  receive_note text,
  cancelled_at timestamptz,
  cancel_reason text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (from_location <> to_location)
);
create index if not exists stock_transfers_status on public.stock_transfers (status, transfer_date desc);

create table if not exists public.stock_transfer_lines (
  id uuid primary key default gen_random_uuid(),
  transfer_id uuid not null references public.stock_transfers(id) on delete cascade,
  item_id uuid not null references public.cost_materials(id),
  lot_id uuid references public.stock_lots(id),
  qty numeric(14,3) not null check (qty > 0),
  received_qty numeric(14,3) check (received_qty >= 0),
  short_reason text,
  unit_cost numeric(14,4),
  note text,
  sort int not null default 0
);
create index if not exists stock_transfer_lines_transfer on public.stock_transfer_lines (transfer_id);

create table if not exists public.stock_counts (
  id uuid primary key default gen_random_uuid(),
  number text not null,
  kind text not null check (kind in ('rolling', 'full')),
  plant_id uuid references public.plants(id),
  location_id uuid not null references public.stock_locations(id),
  count_date date not null default current_date,
  status text not null default 'open' check (status in ('open', 'to_approve', 'done', 'cancelled')),
  submitted_at timestamptz,
  submitted_by uuid,
  note text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create unique index if not exists stock_counts_one_rolling on public.stock_counts (location_id, count_date)
  where kind = 'rolling' and status <> 'cancelled';
create index if not exists stock_counts_status on public.stock_counts (status, count_date desc);

create table if not exists public.stock_count_lines (
  id uuid primary key default gen_random_uuid(),
  count_id uuid not null references public.stock_counts(id) on delete cascade,
  item_id uuid not null references public.cost_materials(id),
  lot_id uuid references public.stock_lots(id),
  location_id uuid not null references public.stock_locations(id),
  state text not null default 'to_count' check (state in ('to_count', 'counted', 'to_approve', 'recount', 'posted')),
  counted_qty numeric(14,3) check (counted_qty >= 0),
  counted_by uuid,
  counted_at timestamptz,
  system_qty numeric(14,3),
  diff_qty numeric(14,3),
  unit_cost numeric(14,4),
  diff_value numeric(14,2),
  recounts int not null default 0,
  added boolean not null default false,                            -- found by the counter, not on the list
  note text,
  decided_by uuid,
  decided_at timestamptz,
  posted_at timestamptz,
  sort int not null default 0
);
create index if not exists stock_count_lines_count on public.stock_count_lines (count_id);
create index if not exists stock_count_lines_item on public.stock_count_lines (item_id, location_id, state);

create table if not exists public.rfqs (
  id uuid primary key default gen_random_uuid(),
  number text not null unique,
  item_id uuid references public.cost_materials(id),
  finish_option_id uuid references public.finish_options(id),
  description text,
  qty numeric(14,3) not null check (qty > 0),
  unit text,
  need_by date,
  status text not null default 'open' check (status in ('open', 'decided', 'cancelled')),
  chosen_quote_id uuid,
  decision_reason text,
  decided_by uuid,
  decided_at timestamptz,
  request_id uuid references public.purchase_requests(id) on delete set null,
  note text,
  cancel_reason text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (item_id is not null or description is not null)
);

create table if not exists public.rfq_vendors (
  id uuid primary key default gen_random_uuid(),
  rfq_id uuid not null references public.rfqs(id) on delete cascade,
  vendor_id uuid not null references public.contacts(id),
  status text not null default 'asked' check (status in ('asked', 'quoted', 'declined')),
  rate numeric(14,2) check (rate > 0),
  lead_days int check (lead_days >= 0),
  min_qty numeric(14,3) check (min_qty >= 0),
  valid_until date,
  note text,
  quoted_at timestamptz,
  quoted_via text check (quoted_via in ('link', 'staff')),
  entered_by uuid,
  created_at timestamptz not null default now(),
  unique (rfq_id, vendor_id)
);

alter table public.stock_transfers enable row level security;
alter table public.stock_transfer_lines enable row level security;
alter table public.stock_counts enable row level security;
alter table public.stock_count_lines enable row level security;
alter table public.rfqs enable row level security;
alter table public.rfq_vendors enable row level security;
revoke all on public.stock_transfers, public.stock_transfer_lines, public.stock_counts, public.stock_count_lines,
  public.rfqs, public.rfq_vendors from anon, authenticated;

drop trigger if exists os_touch on public.stock_transfers;
create trigger os_touch before update on public.stock_transfers for each row execute function public.os_touch_updated();
drop trigger if exists os_touch on public.stock_counts;
create trigger os_touch before update on public.stock_counts for each row execute function public.os_touch_updated();
drop trigger if exists os_touch on public.rfqs;
create trigger os_touch before update on public.rfqs for each row execute function public.os_touch_updated();
drop trigger if exists os_audit on public.stock_transfers;
create trigger os_audit after insert or delete or update on public.stock_transfers for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_audit on public.stock_count_lines;
create trigger os_audit after update on public.stock_count_lines for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_audit on public.rfqs;
create trigger os_audit after insert or delete or update on public.rfqs for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_audit on public.rfq_vendors;
create trigger os_audit after insert or delete or update on public.rfq_vendors for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_audit on public.stock_locations;
create trigger os_audit after insert or delete or update on public.stock_locations for each row execute function public.os_audit_trigger('id');

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Notifications
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('stock.transfer_sent', 'inventory', 'Stock on the way to you', 'A stock transfer has been sent to your place', false, 120),
  ('stock.count_to_approve', 'inventory', 'Count difference to approve', 'A stock count found a difference above the limit', false, 121),
  ('purchase.quote_received', 'purchase', 'Quote received', 'A vendor sent a quote by their link', false, 122)
on conflict (key) do nothing;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('stock.transfer_sent', 'role', 'stores_keeper', '{in_app,push}'),
  ('stock.transfer_sent', 'role', 'store_manager', '{in_app,push}'),
  ('stock.count_to_approve', 'role', 'purchase_manager', '{in_app,push}'),
  ('purchase.quote_received', 'role', 'purchase_manager', '{in_app,push}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Helpers and stock places
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Purchase Manager / GM: approve count differences, manage stock places
create or replace function public.os_stock_approver()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and (coalesce(public.os_has_permission('inventory', 'approve'), false) or public.os_is_top_exec());
$$;
revoke all on function public.os_stock_approver() from public, anon;
grant execute on function public.os_stock_approver() to authenticated, service_role;

-- Add or change a showroom, partner or extra store place
create or replace function public.os_location_save(p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
  l public.stock_locations;
  v_kind text := coalesce(nullif(p->>'kind', ''), 'showroom');
  v_contact uuid := nullif(p->>'contact_id', '')::uuid;
  v_branch uuid := nullif(p->>'branch_id', '')::uuid;
  v_plant uuid := nullif(p->>'plant_id', '')::uuid;
  v_active boolean := coalesce((p->>'is_active')::boolean, true);
begin
  if not public.os_stock_approver() then raise exception 'Only the Purchase Manager or GM can change stock places' using errcode = '42501'; end if;
  if v_id is not null then
    select * into l from public.stock_locations where id = v_id;
    if not found then raise exception 'Place not found'; end if;
    if l.kind not in ('store', 'fg', 'showroom', 'partner') then raise exception 'This place is set by the system'; end if;
    v_kind := l.kind;
  end if;
  if v_kind not in ('store', 'fg', 'showroom', 'partner') then raise exception 'Pick showroom, partner, store or finished goods'; end if;
  if nullif(btrim(p->>'name'), '') is null and v_id is null then raise exception 'Name the place'; end if;
  if v_kind = 'partner' and v_contact is null and v_id is null then raise exception 'Pick the partner'; end if;
  if v_contact is not null and not exists (select 1 from public.contacts where id = v_contact) then raise exception 'Partner not found'; end if;
  if v_kind in ('store', 'fg') and v_plant is null and v_id is null then raise exception 'Pick the plant'; end if;
  if v_id is not null and not v_active and l.is_active
     and exists (select 1 from public.stock_on_hand h where h.location_id = v_id) then
    raise exception 'Move the stock out before closing this place';
  end if;
  if v_id is null then
    insert into public.stock_locations (code, name, kind, plant_id, branch_id, contact_id, address, is_active, sort)
    values (upper(coalesce(nullif(btrim(p->>'code'), ''), left(regexp_replace(upper(p->>'name'), '[^A-Z0-9]+', '-', 'g'), 20))),
            btrim(p->>'name'), v_kind, v_plant, v_branch, v_contact, nullif(btrim(p->>'address'), ''), v_active,
            coalesce(nullif(p->>'sort', '')::int, case v_kind when 'showroom' then 500 when 'partner' then 600 else 50 end))
    returning id into v_id;
  else
    update public.stock_locations set
      name = coalesce(nullif(btrim(p->>'name'), ''), name),
      branch_id = case when p ? 'branch_id' then v_branch else branch_id end,
      contact_id = case when p ? 'contact_id' then v_contact else contact_id end,
      address = case when p ? 'address' then nullif(btrim(p->>'address'), '') else address end,
      is_active = v_active
    where id = v_id;
  end if;
  return v_id;
exception when unique_violation then
  raise exception 'That short code is already used by another place';
end;
$$;
revoke all on function public.os_location_save(jsonb) from public, anon;
grant execute on function public.os_location_save(jsonb) to authenticated, service_role;

-- Release the newest holds when a store has less of a lot than is kept aside for orders
create or replace function public.os_stock_release_excess(p_item uuid, p_lot uuid)
returns numeric
language plpgsql
security definer
set search_path = public
as $$
declare
  v_short numeric := -public.os_stock_free(p_item, p_lot);
  v_left numeric;
  r record;
  v_take numeric;
begin
  if v_short <= 0 then return 0; end if;
  v_left := v_short;
  for r in select * from public.stock_reservations
           where item_id = p_item and lot_id is not distinct from p_lot and status = 'active' and qty > 0
           order by created_at desc loop
    exit when v_left <= 0;
    v_take := least(r.qty, v_left);
    update public.stock_reservations
      set qty = qty - v_take,
          status = case when qty - v_take > 0 then 'active' when issued_qty > 0 then 'done' else 'released' end,
          updated_at = now()
    where id = r.id;
    v_left := v_left - v_take;
  end loop;
  return v_short - greatest(v_left, 0);
end;
$$;
revoke all on function public.os_stock_release_excess(uuid, uuid) from public, anon, authenticated;
grant execute on function public.os_stock_release_excess(uuid, uuid) to service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Transfers
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_transfer_save(p_id uuid, p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  t public.stock_transfers;
  v_from uuid := nullif(p->>'from_location', '')::uuid;
  v_to uuid := nullif(p->>'to_location', '')::uuid;
  lf public.stock_locations;
  lt public.stock_locations;
  ln jsonb;
  m public.cost_materials;
  i int := 0;
begin
  if not public.os_stock_handler() then raise exception 'Only stores can make transfers' using errcode = '42501'; end if;
  if p_id is not null then
    select * into t from public.stock_transfers where id = p_id for update;
    if not found then raise exception 'Transfer not found'; end if;
    if t.status <> 'draft' then raise exception 'Only a draft transfer can be changed'; end if;
    v_from := coalesce(v_from, t.from_location);
    v_to := coalesce(v_to, t.to_location);
  end if;
  select * into lf from public.stock_locations where id = v_from;
  select * into lt from public.stock_locations where id = v_to;
  if lf.id is null then raise exception 'Pick where the stock goes from'; end if;
  if lt.id is null then raise exception 'Pick where the stock goes to'; end if;
  if lf.id = lt.id then raise exception 'From and to must be different places'; end if;
  if lf.kind not in ('store', 'fg', 'showroom', 'partner') or not lf.is_active then raise exception 'Stock cannot be sent from %', lf.name; end if;
  if lt.kind not in ('store', 'fg', 'showroom', 'partner') or not lt.is_active then raise exception 'Stock cannot be sent to %', lt.name; end if;
  if p_id is null then
    insert into public.stock_transfers (from_location, to_location, transfer_date, vehicle_no, transporter, note, created_by)
    values (v_from, v_to, coalesce(nullif(p->>'transfer_date', '')::date, current_date), nullif(btrim(p->>'vehicle_no'), ''),
            nullif(btrim(p->>'transporter'), ''), nullif(btrim(p->>'note'), ''), auth.uid())
    returning * into t;
  else
    update public.stock_transfers set from_location = v_from, to_location = v_to,
      transfer_date = coalesce(nullif(p->>'transfer_date', '')::date, transfer_date),
      vehicle_no = case when p ? 'vehicle_no' then nullif(btrim(p->>'vehicle_no'), '') else vehicle_no end,
      transporter = case when p ? 'transporter' then nullif(btrim(p->>'transporter'), '') else transporter end,
      note = case when p ? 'note' then nullif(btrim(p->>'note'), '') else note end
    where id = t.id;
  end if;
  if p ? 'lines' then
    delete from public.stock_transfer_lines where transfer_id = t.id;
    for ln in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
      i := i + 1;
      select * into m from public.cost_materials where id = nullif(ln->>'item_id', '')::uuid;
      if not found then raise exception 'Line %: pick an item', i; end if;
      if coalesce(nullif(ln->>'qty', '')::numeric, 0) <= 0 then raise exception 'Line %: enter the quantity', i; end if;
      if m.track_lots and nullif(ln->>'lot_id', '') is null then raise exception 'Line %: pick the batch of %', i, m.name; end if;
      insert into public.stock_transfer_lines (transfer_id, item_id, lot_id, qty, note, sort)
      values (t.id, m.id, nullif(ln->>'lot_id', '')::uuid, (ln->>'qty')::numeric, nullif(btrim(ln->>'note'), ''), i);
    end loop;
  end if;
  return t.id;
end;
$$;

-- Send: only free stock goes (what is kept aside for orders stays), into "On the way"
create or replace function public.os_transfer_send(p_id uuid)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  t public.stock_transfers;
  lf public.stock_locations;
  lt public.stock_locations;
  ln record;
  v_have numeric;
  v_free numeric;
  v_transit uuid := public.os_location('TRANSIT');
  v_number text;
begin
  if not public.os_stock_handler() then raise exception 'Only stores can send transfers' using errcode = '42501'; end if;
  select * into t from public.stock_transfers where id = p_id for update;
  if not found then raise exception 'Transfer not found'; end if;
  if t.status <> 'draft' then raise exception 'This transfer has already gone'; end if;
  if not exists (select 1 from public.stock_transfer_lines where transfer_id = t.id) then raise exception 'Add what to send'; end if;
  select * into lf from public.stock_locations where id = t.from_location;
  select * into lt from public.stock_locations where id = t.to_location;
  for ln in select l.*, m.name as item_name from public.stock_transfer_lines l join public.cost_materials m on m.id = l.item_id
            where l.transfer_id = t.id order by l.sort loop
    v_have := public.os_stock_qty(ln.item_id, ln.lot_id, t.from_location);
    if lf.kind = 'store' then
      v_free := least(v_have, public.os_stock_free(ln.item_id, ln.lot_id));
      if v_free < ln.qty then
        raise exception '% : only % free in % (the rest is kept aside for orders)', ln.item_name, round(greatest(v_free, 0), 3), lf.name;
      end if;
    elsif v_have < ln.qty then
      raise exception '% : only % in %', ln.item_name, round(v_have, 3), lf.name;
    end if;
    perform public.os_stock_move(ln.item_id, ln.lot_id, ln.qty, t.from_location, v_transit, 'transfer', null, null,
                                 'stock_transfer', t.id, 'To ' || lt.name);
    update public.stock_transfer_lines
      set unit_cost = (select avg_cost from public.stock_item_costs where item_id = ln.item_id) where id = ln.id;
  end loop;
  v_number := public.next_document_number('delivery_challan');
  update public.stock_transfers set status = 'sent', number = v_number, sent_at = now(), sent_by = auth.uid(),
    transfer_date = current_date where id = t.id;
  perform public.os_notify('stock.transfer_sent', 'On the way to ' || lt.name || ' · ' || v_number,
    'From ' || lf.name || coalesce(' · vehicle ' || t.vehicle_no, ''), '/stores/transfers/' || t.id, null, 'stock_transfer', t.id);
  return v_number;
end;
$$;

-- Receive: what arrived goes in; a shortage needs a reason and is written off as a stock adjustment
create or replace function public.os_transfer_receive(p_id uuid, p jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  t public.stock_transfers;
  lt public.stock_locations;
  ln record;
  v_in jsonb;
  v_got numeric;
  v_reason text;
  v_transit uuid := public.os_location('TRANSIT');
begin
  if not public.os_stock_handler() then raise exception 'Only stores can receive transfers' using errcode = '42501'; end if;
  select * into t from public.stock_transfers where id = p_id for update;
  if not found then raise exception 'Transfer not found'; end if;
  if t.status <> 'sent' then raise exception 'Only a transfer on the way can be received'; end if;
  select * into lt from public.stock_locations where id = t.to_location;
  for ln in select l.*, m.name as item_name from public.stock_transfer_lines l join public.cost_materials m on m.id = l.item_id
            where l.transfer_id = t.id order by l.sort loop
    select x into v_in from jsonb_array_elements(coalesce(p->'lines', '[]')) x where x->>'id' = ln.id::text;
    v_got := coalesce(nullif(v_in->>'received_qty', '')::numeric, ln.qty);
    v_reason := nullif(btrim(v_in->>'short_reason'), '');
    if v_got < 0 or v_got > ln.qty then raise exception '% : received must be between 0 and %', ln.item_name, ln.qty; end if;
    if v_got < ln.qty and v_reason is null then raise exception '% : say why % is short', ln.item_name, ln.qty - v_got; end if;
    if v_got > 0 then
      perform public.os_stock_move(ln.item_id, ln.lot_id, v_got, v_transit, t.to_location, 'transfer', null, null,
                                   'stock_transfer', t.id, coalesce(t.number, ''));
    end if;
    if v_got < ln.qty then
      perform public.os_stock_move(ln.item_id, ln.lot_id, ln.qty - v_got, v_transit, public.os_location('ADJUST'), 'adjust', null, null,
                                   'stock_transfer', t.id, 'Short on ' || coalesce(t.number, 'transfer') || ': ' || v_reason);
    end if;
    update public.stock_transfer_lines set received_qty = v_got, short_reason = case when v_got < ln.qty then v_reason end where id = ln.id;
    if lt.kind = 'store' and v_got > 0 then perform public.os_stock_reserve_waiting(ln.item_id); end if;
  end loop;
  update public.stock_transfers set status = 'received', received_at = now(), received_by = auth.uid(),
    receive_note = nullif(btrim(p->>'note'), '') where id = t.id;
end;
$$;

create or replace function public.os_transfer_cancel(p_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_stock_handler() then raise exception 'Only stores can cancel transfers' using errcode = '42501'; end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'Say why it is cancelled'; end if;
  update public.stock_transfers set status = 'cancelled', cancelled_at = now(), cancel_reason = btrim(p_reason)
  where id = p_id and status = 'draft';
  if not found then raise exception 'Only a draft transfer can be cancelled; one on the way is received (with any shortage)'; end if;
end;
$$;

create or replace function public.os_stock_print_settings()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select case when public.os_stock_viewer() then jsonb_build_object(
    'company', (select value from public.os_settings where key = 'company.profile'),
    'terms', (select value from public.os_settings where key = 'stock.transfer_terms')) end;
$$;

revoke all on function public.os_transfer_save(uuid, jsonb), public.os_transfer_send(uuid), public.os_transfer_receive(uuid, jsonb),
  public.os_transfer_cancel(uuid, text), public.os_stock_print_settings() from public, anon;
grant execute on function public.os_transfer_save(uuid, jsonb), public.os_transfer_send(uuid), public.os_transfer_receive(uuid, jsonb),
  public.os_transfer_cancel(uuid, text), public.os_stock_print_settings() to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Stock counts
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Today's rolling count for a plant's store: the items most overdue for a count
create or replace function public.os_count_make_rolling(p_plant uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_loc uuid := public.os_plant_location(p_plant, 'store');
  v_id uuid;
  v_n int := coalesce((select (value #>> '{}')::int from public.os_settings where key = 'stock.count_items_per_day'), 10);
  v_a int := coalesce((select (value #>> '{}')::int from public.os_settings where key = 'stock.count_days_a'), 30);
  v_b int := coalesce((select (value #>> '{}')::int from public.os_settings where key = 'stock.count_days_b'), 60);
  v_c int := coalesce((select (value #>> '{}')::int from public.os_settings where key = 'stock.count_days_c'), 90);
  it record;
  lt record;
  i int := 0;
  v_any boolean;
begin
  if v_loc is null then return null; end if;
  select id into v_id from public.stock_counts
  where location_id = v_loc and count_date = current_date and kind = 'rolling' and status <> 'cancelled';
  if v_id is not null then return v_id; end if;
  -- Yesterday's untouched lists are dropped; their items stay due
  update public.stock_counts c set status = 'cancelled', note = coalesce(c.note || ' · ', '') || 'Not counted'
  where c.location_id = v_loc and c.kind = 'rolling' and c.status = 'open' and c.count_date < current_date
    and not exists (select 1 from public.stock_count_lines l where l.count_id = c.id and l.state <> 'to_count');
  insert into public.stock_counts (number, kind, plant_id, location_id, created_by)
  values ('CNT-' || to_char(current_date, 'YYMMDD') || '-' || (select code from public.plants where id = p_plant),
          'rolling', p_plant, v_loc, auth.uid())
  returning id into v_id;
  for it in
    select m.id, m.track_lots
    from public.cost_materials m
    where m.is_stocked and m.is_active and m.kind not in ('process', 'labour')
      and (m.reorder_min is not null
           or exists (select 1 from public.stock_moves mv where mv.item_id = m.id and (mv.to_location = v_loc or mv.from_location = v_loc)))
      and not exists (select 1 from public.stock_count_lines l join public.stock_counts c on c.id = l.count_id
                      where l.item_id = m.id and l.location_id = v_loc and c.status in ('open', 'to_approve') and c.id <> v_id)
    order by coalesce((select max(l.counted_at)::date from public.stock_count_lines l
                       where l.item_id = m.id and l.location_id = v_loc and l.state = 'posted'), date '2000-01-01')
             + case m.abc_class when 'A' then v_a when 'B' then v_b else v_c end,
             m.usage_value_90d desc nulls last, m.code
    limit v_n
  loop
    v_any := false;
    for lt in select mv.lot_id, sum(case when mv.to_location = v_loc then mv.qty else -mv.qty end) as q
              from public.stock_moves mv
              where mv.item_id = it.id and (mv.to_location = v_loc or mv.from_location = v_loc)
              group by mv.lot_id having sum(case when mv.to_location = v_loc then mv.qty else -mv.qty end) <> 0 loop
      i := i + 1; v_any := true;
      insert into public.stock_count_lines (count_id, item_id, lot_id, location_id, sort) values (v_id, it.id, lt.lot_id, v_loc, i);
    end loop;
    if not v_any then
      i := i + 1;
      insert into public.stock_count_lines (count_id, item_id, lot_id, location_id, sort) values (v_id, it.id, null, v_loc, i);
    end if;
  end loop;
  if i = 0 then
    delete from public.stock_counts where id = v_id;
    return null;
  end if;
  return v_id;
end;
$$;

-- Stores: open today's count (made if missing)
create or replace function public.os_count_today(p_plant uuid default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_stock_handler() then raise exception 'Only stores can count stock' using errcode = '42501'; end if;
  return public.os_count_make_rolling(coalesce(p_plant, public.os_default_plant()));
end;
$$;

-- Purchase Manager / GM: count everything in one place (e.g. year end)
create or replace function public.os_count_full(p_location uuid, p_note text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  l public.stock_locations;
  v_id uuid;
  r record;
  i int := 0;
begin
  if not public.os_stock_approver() then raise exception 'Only the Purchase Manager or GM can start a full count' using errcode = '42501'; end if;
  select * into l from public.stock_locations where id = p_location;
  if not found or l.kind not in ('store', 'fg', 'showroom', 'partner', 'qc', 'wip') then raise exception 'Pick a place that holds stock'; end if;
  if exists (select 1 from public.stock_counts where location_id = p_location and kind = 'full' and status in ('open', 'to_approve')) then
    raise exception 'A full count of % is already open', l.name;
  end if;
  insert into public.stock_counts (number, kind, plant_id, location_id, note, created_by)
  values ('FULL-' || to_char(current_date, 'YYMMDD') || '-' || l.code, 'full', l.plant_id, l.id, nullif(btrim(p_note), ''), auth.uid())
  returning id into v_id;
  for r in select mv.item_id, mv.lot_id
           from public.stock_moves mv join public.cost_materials m on m.id = mv.item_id
           where mv.to_location = l.id or mv.from_location = l.id
           group by mv.item_id, mv.lot_id, m.code
           having sum(case when mv.to_location = l.id then mv.qty else -mv.qty end) <> 0
           order by m.code loop
    i := i + 1;
    insert into public.stock_count_lines (count_id, item_id, lot_id, location_id, sort) values (v_id, r.item_id, r.lot_id, l.id, i);
  end loop;
  return v_id;
end;
$$;

-- Enter what is on the shelf (blind: the counter is not shown the system quantity)
create or replace function public.os_count_line_set(p_line uuid, p_counted numeric, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  ln public.stock_count_lines;
  v_status text;
begin
  if not public.os_stock_handler() then raise exception 'Only stores can count stock' using errcode = '42501'; end if;
  select * into ln from public.stock_count_lines where id = p_line for update;
  if not found then raise exception 'Line not found'; end if;
  select status into v_status from public.stock_counts where id = ln.count_id;
  if v_status not in ('open', 'to_approve') or ln.state not in ('to_count', 'counted', 'recount') then
    raise exception 'This line is already done';
  end if;
  if p_counted is not null and p_counted < 0 then raise exception 'The count cannot be below zero'; end if;
  update public.stock_count_lines set counted_qty = round(p_counted, 3),
    state = case when p_counted is null then case when recounts > 0 then 'recount' else 'to_count' end else 'counted' end,
    counted_by = case when p_counted is null then null else auth.uid() end,
    counted_at = case when p_counted is null then null else now() end,
    note = coalesce(nullif(btrim(p_note), ''), note)
  where id = p_line;
end;
$$;

-- Something on the shelf that is not on the list
create or replace function public.os_count_line_add(p_count uuid, p_item uuid, p_lot uuid, p_counted numeric, p_note text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  c public.stock_counts;
  v_id uuid;
begin
  if not public.os_stock_handler() then raise exception 'Only stores can count stock' using errcode = '42501'; end if;
  select * into c from public.stock_counts where id = p_count;
  if not found or c.status not in ('open', 'to_approve') then raise exception 'This count is closed'; end if;
  if not exists (select 1 from public.cost_materials where id = p_item and is_stocked) then raise exception 'Pick a stock item'; end if;
  if p_lot is not null and not exists (select 1 from public.stock_lots where id = p_lot and item_id = p_item) then
    raise exception 'That batch is not of this item';
  end if;
  if exists (select 1 from public.stock_count_lines where count_id = p_count and item_id = p_item and lot_id is not distinct from p_lot) then
    raise exception 'This item and batch are already on the list';
  end if;
  if coalesce(p_counted, -1) < 0 then raise exception 'Enter the quantity found'; end if;
  insert into public.stock_count_lines (count_id, item_id, lot_id, location_id, state, counted_qty, counted_by, counted_at, added, note, sort)
  values (p_count, p_item, p_lot, c.location_id, 'counted', round(p_counted, 3), auth.uid(), now(), true, nullif(btrim(p_note), ''),
          coalesce((select max(sort) from public.stock_count_lines where count_id = p_count), 0) + 1)
  returning id into v_id;
  return v_id;
end;
$$;

-- Post one counted line to the ledger at average cost
create or replace function public.os_count_post_line(p_line uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  ln public.stock_count_lines;
  m public.cost_materials;
  c public.stock_counts;
  v_lot uuid;
  l public.stock_locations;
begin
  select * into ln from public.stock_count_lines where id = p_line for update;
  select * into c from public.stock_counts where id = ln.count_id;
  select * into m from public.cost_materials where id = ln.item_id;
  select * into l from public.stock_locations where id = ln.location_id;
  v_lot := ln.lot_id;
  if ln.diff_qty > 0 then
    if v_lot is null and m.track_lots then
      insert into public.stock_lots (item_id, lot_no, note)
      values (m.id, 'CNT-' || to_char(now(), 'YYMMDD') || '-' || substr(md5(random()::text), 1, 4), 'Found in count ' || c.number)
      returning id into v_lot;
      update public.stock_count_lines set lot_id = v_lot where id = ln.id;
    end if;
    perform public.os_stock_move(ln.item_id, v_lot, ln.diff_qty, public.os_location('ADJUST'), ln.location_id, 'count', null, null,
                                 'stock_count', c.id, 'Count ' || c.number);
    if l.kind = 'store' then perform public.os_stock_reserve_waiting(ln.item_id); end if;
  elsif ln.diff_qty < 0 then
    perform public.os_stock_move(ln.item_id, v_lot, -ln.diff_qty, ln.location_id, public.os_location('ADJUST'), 'count', null, null,
                                 'stock_count', c.id, 'Count ' || c.number);
    if l.kind = 'store' then perform public.os_stock_release_excess(ln.item_id, v_lot); end if;
  end if;
  update public.stock_count_lines set state = 'posted', posted_at = now() where id = ln.id;
end;
$$;
revoke all on function public.os_count_make_rolling(uuid), public.os_count_post_line(uuid) from public, anon, authenticated;
grant execute on function public.os_count_make_rolling(uuid), public.os_count_post_line(uuid) to service_role;

create or replace function public.os_count_refresh(p_count uuid)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_status text;
begin
  select case
    when exists (select 1 from public.stock_count_lines where count_id = p_count and state = 'to_approve') then 'to_approve'
    when exists (select 1 from public.stock_count_lines where count_id = p_count and state in ('to_count', 'counted', 'recount')) then 'open'
    else 'done' end into v_status;
  update public.stock_counts set status = v_status where id = p_count and status <> 'cancelled';
  return v_status;
end;
$$;
revoke all on function public.os_count_refresh(uuid) from public, anon, authenticated;
grant execute on function public.os_count_refresh(uuid) to service_role;

-- Hand in the count: small differences post at once, big ones wait for the Purchase Manager
create or replace function public.os_count_submit(p_count uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  c public.stock_counts;
  ln record;
  v_lim_value numeric := coalesce((select (value #>> '{}')::numeric from public.os_settings where key = 'stock.count_limit_value'), 5000);
  v_lim_pct numeric := coalesce((select (value #>> '{}')::numeric from public.os_settings where key = 'stock.count_limit_pct'), 5);
  v_sys numeric;
  v_cost numeric;
  v_diff numeric;
  v_value numeric;
  v_posted int := 0;
  v_wait int := 0;
  v_status text;
begin
  if not public.os_stock_handler() then raise exception 'Only stores can count stock' using errcode = '42501'; end if;
  select * into c from public.stock_counts where id = p_count for update;
  if not found then raise exception 'Count not found'; end if;
  if c.status not in ('open', 'to_approve') then raise exception 'This count is closed'; end if;
  if exists (select 1 from public.stock_count_lines where count_id = c.id and state in ('to_count', 'recount')) then
    raise exception 'Count every line first (enter 0 when none is found)';
  end if;
  if not exists (select 1 from public.stock_count_lines where count_id = c.id and state = 'counted') then
    raise exception 'Nothing new to hand in';
  end if;
  for ln in select * from public.stock_count_lines where count_id = c.id and state = 'counted' order by sort loop
    perform pg_advisory_xact_lock(hashtext('stock:' || ln.item_id::text));
    v_sys := public.os_stock_qty(ln.item_id, ln.lot_id, ln.location_id);
    v_cost := coalesce((select avg_cost from public.stock_item_costs where item_id = ln.item_id), 0);
    v_diff := round(ln.counted_qty - v_sys, 3);
    v_value := round(v_diff * v_cost, 2);
    update public.stock_count_lines set system_qty = v_sys, diff_qty = v_diff, unit_cost = v_cost, diff_value = v_value where id = ln.id;
    if v_diff = 0 or (abs(v_value) <= v_lim_value and (v_sys = 0 or abs(v_diff) / v_sys * 100 <= v_lim_pct)) then
      perform public.os_count_post_line(ln.id);
      v_posted := v_posted + 1;
    else
      update public.stock_count_lines set state = 'to_approve' where id = ln.id;
      v_wait := v_wait + 1;
    end if;
  end loop;
  update public.stock_counts set submitted_at = now(), submitted_by = auth.uid() where id = c.id;
  v_status := public.os_count_refresh(c.id);
  if v_wait > 0 then
    perform public.os_notify('stock.count_to_approve', 'Count difference to approve · ' || c.number,
      v_wait || case when v_wait = 1 then ' line differs' else ' lines differ' end || ' by more than the limit',
      '/purchase/counts/' || c.id, null, 'stock_count', c.id);
  end if;
  return jsonb_build_object('posted', v_posted, 'to_approve', v_wait, 'status', v_status);
end;
$$;

-- Purchase Manager / GM: accept a big difference, or ask stores to count again
create or replace function public.os_count_decide(p_line uuid, p_action text, p_note text default null)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  ln public.stock_count_lines;
begin
  if not public.os_stock_approver() then raise exception 'Only the Purchase Manager or GM can approve count differences' using errcode = '42501'; end if;
  select * into ln from public.stock_count_lines where id = p_line for update;
  if not found then raise exception 'Line not found'; end if;
  if ln.state <> 'to_approve' then raise exception 'This line is not waiting for approval'; end if;
  if p_action = 'approve' then
    -- Stock may have moved since the count: re-check the difference against the ledger now
    update public.stock_count_lines set system_qty = public.os_stock_qty(item_id, lot_id, location_id) where id = ln.id;
    update public.stock_count_lines set diff_qty = round(counted_qty - system_qty, 3),
      diff_value = round((counted_qty - system_qty) * coalesce(unit_cost, 0), 2),
      decided_by = auth.uid(), decided_at = now(), note = coalesce(nullif(btrim(p_note), ''), note)
    where id = ln.id;
    perform public.os_count_post_line(ln.id);
  elsif p_action = 'recount' then
    update public.stock_count_lines set state = 'recount', counted_qty = null, counted_by = null, counted_at = null,
      system_qty = null, diff_qty = null, diff_value = null, recounts = recounts + 1,
      decided_by = auth.uid(), decided_at = now(), note = coalesce(nullif(btrim(p_note), ''), note)
    where id = ln.id;
  else
    raise exception 'Pick approve or count again';
  end if;
  return public.os_count_refresh(ln.count_id);
end;
$$;

create or replace function public.os_count_cancel(p_count uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_stock_approver() then raise exception 'Only the Purchase Manager or GM can cancel a count' using errcode = '42501'; end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'Say why it is cancelled'; end if;
  update public.stock_counts set status = 'cancelled', note = coalesce(note || ' · ', '') || btrim(p_reason)
  where id = p_count and status in ('open', 'to_approve');
  if not found then raise exception 'This count is already closed'; end if;
end;
$$;

revoke all on function public.os_count_today(uuid), public.os_count_full(uuid, text), public.os_count_line_set(uuid, numeric, text),
  public.os_count_line_add(uuid, uuid, uuid, numeric, text), public.os_count_submit(uuid), public.os_count_decide(uuid, text, text),
  public.os_count_cancel(uuid, text) from public, anon;
grant execute on function public.os_count_today(uuid), public.os_count_full(uuid, text), public.os_count_line_set(uuid, numeric, text),
  public.os_count_line_add(uuid, uuid, uuid, numeric, text), public.os_count_submit(uuid), public.os_count_decide(uuid, text, text),
  public.os_count_cancel(uuid, text) to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Automatic minimum and maximum
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Editing the levels by hand marks the item as set by hand (the weekly recalculation then leaves it alone)
create or replace function public.os_trg_reorder_manual()
returns trigger
language plpgsql
as $$
begin
  if (new.reorder_min is distinct from old.reorder_min or new.reorder_max is distinct from old.reorder_max)
     and coalesce(current_setting('os.reorder_auto', true), '') <> '1' then
    new.reorder_manual := true;
  end if;
  return new;
end;
$$;
drop trigger if exists os_reorder_manual on public.cost_materials;
create trigger os_reorder_manual before update of reorder_min, reorder_max on public.cost_materials
  for each row execute function public.os_trg_reorder_manual();

-- Daily usage over 90 days × (preferred vendor's delivery days + safety days) = minimum; + 30 days' usage = maximum
create or replace function public.os_reorder_recalc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_days int := coalesce((select (value #>> '{}')::int from public.os_settings where key = 'stock.reorder_usage_days'), 90);
  v_safety int := coalesce((select (value #>> '{}')::int from public.os_settings where key = 'stock.reorder_safety_days'), 7);
  v_cover int := coalesce((select (value #>> '{}')::int from public.os_settings where key = 'stock.reorder_cover_days'), 30);
  v_items int;
  v_changed int;
begin
  if auth.uid() is not null and not (public.os_purchase_editor() or public.os_stock_approver()) then
    raise exception 'Only purchase can work out minimum levels' using errcode = '42501';
  end if;
  perform set_config('os.reorder_auto', '1', true);
  create temporary table if not exists _reorder (item_id uuid primary key, usage numeric, value numeric, lead int, cls text,
                                                 amin numeric, amax numeric) on commit drop;
  truncate _reorder;
  insert into _reorder (item_id, usage, value, lead)
  select m.id,
         greatest(coalesce(u.used, 0), 0),
         greatest(coalesce(u.used, 0), 0) * coalesce(sc.avg_cost, 0),
         coalesce((select coalesce(vi.lead_days, vp.lead_days) from public.vendor_items vi
                   left join public.vendor_profiles vp on vp.contact_id = vi.vendor_id
                   where vi.item_id = m.id order by vi.preferred desc, vi.rate nulls last limit 1), 7)
  from public.cost_materials m
  left join (select mv.item_id,
                    sum(case when mv.reason in ('issue', 'job_work_out') then mv.qty
                             when mv.reason in ('return', 'job_work_back') then -mv.qty else 0 end) as used
             from public.stock_moves mv where mv.moved_at > now() - make_interval(days => v_days)
             group by mv.item_id) u on u.item_id = m.id
  left join public.stock_item_costs sc on sc.item_id = m.id
  where m.is_stocked and m.kind not in ('process', 'labour');
  -- Fast, middle, slow by share of usage value
  update _reorder r set cls = case when x.cum_before < 0.80 then 'A' when x.cum_before < 0.95 then 'B' else 'C' end
  from (select item_id, coalesce(sum(value) over (order by value desc, item_id rows between unbounded preceding and 1 preceding), 0)
                        / nullif(sum(value) over (), 0) as cum_before
        from _reorder where value > 0) x
  where x.item_id = r.item_id;
  update _reorder set cls = 'C' where cls is null;
  update _reorder set amin = case when usage > 0 then ceil(usage / v_days * (lead + v_safety) * 100) / 100 end,
                      amax = case when usage > 0 then ceil(usage / v_days * (lead + v_safety + v_cover) * 100) / 100 end;
  select count(*) into v_items from _reorder;
  update public.cost_materials m set
    usage_90d = round(r.usage, 3), usage_value_90d = round(r.value, 2), abc_class = r.cls,
    reorder_auto_min = r.amin, reorder_auto_max = r.amax, reorder_calc_at = now(),
    reorder_min = case when m.reorder_manual then m.reorder_min else r.amin end,
    reorder_max = case when m.reorder_manual then m.reorder_max else r.amax end
  from _reorder r where r.item_id = m.id;
  select count(*) into v_changed from public.cost_materials where reorder_calc_at is not null and not reorder_manual
    and reorder_min is not null;
  update public.os_settings set value = to_jsonb(now()) where key = 'stock.reorder_last_at';
  perform set_config('os.reorder_auto', '', true);
  return jsonb_build_object('items', v_items, 'automatic', v_changed);
end;
$$;

-- Back to automatic levels for one item
create or replace function public.os_item_reorder_auto(p_item uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not (public.os_purchase_editor() or public.os_stock_approver()) then
    raise exception 'Only purchase can change minimum levels' using errcode = '42501';
  end if;
  perform set_config('os.reorder_auto', '1', true);
  update public.cost_materials set reorder_manual = false, reorder_min = reorder_auto_min, reorder_max = reorder_auto_max
  where id = p_item;
  if not found then raise exception 'Item not found'; end if;
  perform set_config('os.reorder_auto', '', true);
end;
$$;

revoke all on function public.os_reorder_recalc(), public.os_item_reorder_auto(uuid) from public, anon;
grant execute on function public.os_reorder_recalc(), public.os_item_reorder_auto(uuid) to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Quote requests
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_rfq_save(p_id uuid, p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  q public.rfqs;
  m public.cost_materials;
  v uuid;
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can ask for quotes' using errcode = '42501'; end if;
  if nullif(p->>'item_id', '') is not null then
    select * into m from public.cost_materials where id = (p->>'item_id')::uuid;
    if not found then raise exception 'Item not found'; end if;
  end if;
  if p_id is null then
    if m.id is null and nullif(btrim(p->>'description'), '') is null then raise exception 'Pick an item or describe what to buy'; end if;
    if coalesce(nullif(p->>'qty', '')::numeric, 0) <= 0 then raise exception 'Enter the quantity'; end if;
    insert into public.rfqs (number, item_id, finish_option_id, description, qty, unit, need_by, note, created_by)
    values (public.next_document_number('rfq'), m.id, nullif(p->>'finish_option_id', '')::uuid, nullif(btrim(p->>'description'), ''),
            (p->>'qty')::numeric, coalesce(m.unit, nullif(btrim(p->>'unit'), ''), 'nos'), nullif(p->>'need_by', '')::date,
            nullif(btrim(p->>'note'), ''), auth.uid())
    returning * into q;
  else
    select * into q from public.rfqs where id = p_id for update;
    if not found then raise exception 'Quote request not found'; end if;
    if q.status <> 'open' then raise exception 'This quote request is closed'; end if;
    update public.rfqs set
      description = case when p ? 'description' then nullif(btrim(p->>'description'), '') else description end,
      qty = coalesce(nullif(p->>'qty', '')::numeric, qty),
      unit = coalesce(nullif(btrim(p->>'unit'), ''), unit),
      need_by = case when p ? 'need_by' then nullif(p->>'need_by', '')::date else need_by end,
      finish_option_id = case when p ? 'finish_option_id' then nullif(p->>'finish_option_id', '')::uuid else finish_option_id end,
      note = case when p ? 'note' then nullif(btrim(p->>'note'), '') else note end
    where id = q.id;
    if q.item_id is null and (select description from public.rfqs where id = q.id) is null then raise exception 'Describe what to buy'; end if;
  end if;
  for v in select (x #>> '{}')::uuid from jsonb_array_elements(coalesce(p->'vendor_ids', '[]')) x loop
    if not exists (select 1 from public.vendor_profiles where contact_id = v) then raise exception 'Vendor not found'; end if;
    insert into public.rfq_vendors (rfq_id, vendor_id) values (q.id, v) on conflict (rfq_id, vendor_id) do nothing;
  end loop;
  return q.id;
end;
$$;

create or replace function public.os_rfq_vendor_remove(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can change quote requests' using errcode = '42501'; end if;
  update public.vendor_links set closed_at = now() where ref_type = 'rfq_vendor' and ref_id = p_id and closed_at is null;
  delete from public.rfq_vendors rv using public.rfqs q
  where rv.id = p_id and q.id = rv.rfq_id and q.status = 'open' and rv.status = 'asked';
  if not found then raise exception 'Only a vendor who has not answered can be taken off an open request'; end if;
end;
$$;

-- Purchase types in a quote given by phone or email (or that the vendor cannot supply)
create or replace function public.os_rfq_quote_enter(p_id uuid, p jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  rv public.rfq_vendors;
  v_status text;
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can enter quotes' using errcode = '42501'; end if;
  select * into rv from public.rfq_vendors where id = p_id for update;
  if not found then raise exception 'Vendor not on this request'; end if;
  select status into v_status from public.rfqs where id = rv.rfq_id;
  if v_status <> 'open' then raise exception 'This quote request is closed'; end if;
  if coalesce((p->>'declined')::boolean, false) then
    update public.rfq_vendors set status = 'declined', rate = null, note = nullif(btrim(p->>'note'), ''), quoted_at = now(),
      quoted_via = 'staff', entered_by = auth.uid() where id = p_id;
    return;
  end if;
  if coalesce(nullif(p->>'rate', '')::numeric, 0) <= 0 then raise exception 'Enter the rate'; end if;
  if nullif(p->>'valid_until', '')::date < current_date then raise exception 'The quote is already out of date'; end if;
  update public.rfq_vendors set status = 'quoted', rate = (p->>'rate')::numeric, lead_days = nullif(p->>'lead_days', '')::int,
    min_qty = nullif(p->>'min_qty', '')::numeric, valid_until = nullif(p->>'valid_until', '')::date,
    note = nullif(btrim(p->>'note'), ''), quoted_at = now(), quoted_via = 'staff', entered_by = auth.uid()
  where id = p_id;
end;
$$;

-- Choose a vendor. Not the cheapest, or fewer than 2 quotes, needs a reason. Sets the vendor's agreed rate and can
-- raise an item to buy.
create or replace function public.os_rfq_decide(p_rfq uuid, p_quote uuid, p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  q public.rfqs;
  rv public.rfq_vendors;
  v_min numeric;
  v_quotes int;
  v_reason text := nullif(btrim(p->>'reason'), '');
  v_req uuid;
  vi public.vendor_items;
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can choose a vendor' using errcode = '42501'; end if;
  select * into q from public.rfqs where id = p_rfq for update;
  if not found then raise exception 'Quote request not found'; end if;
  if q.status <> 'open' then raise exception 'This quote request is closed'; end if;
  select * into rv from public.rfq_vendors where id = p_quote and rfq_id = q.id;
  if not found or rv.status <> 'quoted' then raise exception 'Pick a vendor who has quoted'; end if;
  if rv.valid_until < current_date then raise exception 'This quote is out of date; ask the vendor to send it again'; end if;
  select min(rate), count(*) into v_min, v_quotes from public.rfq_vendors
  where rfq_id = q.id and status = 'quoted' and coalesce(valid_until, current_date) >= current_date;
  if v_quotes < 2 and v_reason is null then raise exception 'Only one quote: say why you are choosing without comparing'; end if;
  if rv.rate > v_min and v_reason is null then raise exception 'This is not the cheapest quote: say why you are choosing it'; end if;
  if q.item_id is not null then
    select * into vi from public.vendor_items where vendor_id = rv.vendor_id and item_id = q.item_id;
    perform public.os_vendor_item_save(jsonb_build_object('vendor_id', rv.vendor_id, 'item_id', q.item_id,
      'vendor_code', vi.vendor_code, 'rate', rv.rate, 'min_qty', coalesce(rv.min_qty, vi.min_qty),
      'lead_days', coalesce(rv.lead_days, vi.lead_days), 'preferred', coalesce((p->>'preferred')::boolean, true)));
  end if;
  if coalesce((p->>'raise_request')::boolean, false) then
    insert into public.purchase_requests (item_id, finish_option_id, description, qty, unit, need_by, vendor_id, rate, source, note, created_by)
    values (q.item_id, q.finish_option_id, q.description, greatest(q.qty, coalesce(rv.min_qty, 0)), q.unit,
            coalesce(q.need_by, current_date + coalesce(rv.lead_days, 7)), rv.vendor_id, rv.rate, 'quote', 'From ' || q.number, auth.uid())
    returning id into v_req;
  end if;
  update public.rfqs set status = 'decided', chosen_quote_id = rv.id, decision_reason = v_reason, decided_by = auth.uid(),
    decided_at = now(), request_id = v_req where id = q.id;
  update public.vendor_links set closed_at = now()
  where ref_type = 'rfq_vendor' and ref_id in (select id from public.rfq_vendors where rfq_id = q.id) and closed_at is null;
  return v_req;
end;
$$;

create or replace function public.os_rfq_cancel(p_rfq uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.os_purchase_editor() then raise exception 'Only purchase can cancel quote requests' using errcode = '42501'; end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'Say why it is cancelled'; end if;
  update public.rfqs set status = 'cancelled', cancel_reason = btrim(p_reason) where id = p_rfq and status = 'open';
  if not found then raise exception 'This quote request is already closed'; end if;
  update public.vendor_links set closed_at = now()
  where ref_type = 'rfq_vendor' and ref_id in (select id from public.rfq_vendors where rfq_id = p_rfq) and closed_at is null;
end;
$$;

revoke all on function public.os_rfq_save(uuid, jsonb), public.os_rfq_vendor_remove(uuid), public.os_rfq_quote_enter(uuid, jsonb),
  public.os_rfq_decide(uuid, uuid, jsonb), public.os_rfq_cancel(uuid, text) from public, anon;
grant execute on function public.os_rfq_save(uuid, jsonb), public.os_rfq_vendor_remove(uuid), public.os_rfq_quote_enter(uuid, jsonb),
  public.os_rfq_decide(uuid, uuid, jsonb), public.os_rfq_cancel(uuid, text) to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Vendor links: quote requests (one link per vendor per request)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_vendor_link_create(p_ref_type text, p_ref_id uuid)
returns text
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_vendor uuid;
  v_status text;
  v_token text;
begin
  if p_ref_type = 'purchase_order' then
    if not public.os_purchase_editor() then raise exception 'Only purchase can share purchase orders' using errcode = '42501'; end if;
    select vendor_id, status into v_vendor, v_status from public.purchase_orders where id = p_ref_id;
    if v_status not in ('approved', 'sent', 'partial') then raise exception 'Share the link once the purchase order is approved'; end if;
  elsif p_ref_type = 'job_work_challan' then
    if not (public.os_stock_handler() or public.os_purchase_editor()) then
      raise exception 'Only stores or purchase can share challans' using errcode = '42501';
    end if;
    select vendor_id, status into v_vendor, v_status from public.job_work_challans where id = p_ref_id;
    if v_status not in ('sent', 'partial') then raise exception 'Share the link once the challan has gone'; end if;
  elsif p_ref_type = 'rfq_vendor' then
    if not public.os_purchase_editor() then raise exception 'Only purchase can share quote requests' using errcode = '42501'; end if;
    select rv.vendor_id, q.status into v_vendor, v_status from public.rfq_vendors rv join public.rfqs q on q.id = rv.rfq_id where rv.id = p_ref_id;
    if v_status <> 'open' then raise exception 'This quote request is closed'; end if;
  else
    raise exception 'Unknown document';
  end if;
  if v_vendor is null then raise exception 'Document not found'; end if;
  update public.vendor_links set closed_at = now() where ref_type = p_ref_type and ref_id = p_ref_id and closed_at is null;
  v_token := encode(gen_random_bytes(24), 'hex');
  insert into public.vendor_links (token_hash, ref_type, ref_id, vendor_id, created_by)
  values (encode(digest(v_token, 'sha256'), 'hex'), p_ref_type, p_ref_id, v_vendor, auth.uid());
  return v_token;
end;
$$;

create or replace function public.os_vendor_link_find(p_token text)
returns public.vendor_links
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  k public.vendor_links;
  v_status text;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{48}$' then return null; end if;
  select * into k from public.vendor_links where token_hash = encode(digest(p_token, 'sha256'), 'hex');
  if not found or k.closed_at is not null then return null; end if;
  -- Close links whose document has finished
  if k.ref_type = 'purchase_order' then
    select status into v_status from public.purchase_orders where id = k.ref_id;
    if v_status in ('received', 'cancelled') then update public.vendor_links set closed_at = now() where id = k.id; return null; end if;
  elsif k.ref_type = 'job_work_challan' then
    select status into v_status from public.job_work_challans where id = k.ref_id;
    if v_status in ('back', 'cancelled') then update public.vendor_links set closed_at = now() where id = k.id; return null; end if;
  else
    select q.status into v_status from public.rfq_vendors rv join public.rfqs q on q.id = rv.rfq_id where rv.id = k.ref_id;
    if v_status is distinct from 'open' then update public.vendor_links set closed_at = now() where id = k.id; return null; end if;
  end if;
  return k;
end;
$$;

create or replace function public.os_vendor_link_view(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  k public.vendor_links;
  v jsonb;
  v_company jsonb;
begin
  k := public.os_vendor_link_find(p_token);
  if k.id is null then return null; end if;
  update public.vendor_links set last_seen_at = now(), seen_count = seen_count + 1 where id = k.id;
  select jsonb_build_object('name', coalesce(value->>'legal_name', 'Minimal Stroke Studio Pvt. Ltd.'), 'phone', value->>'phone',
                            'email', value->>'email')
    into v_company from public.os_settings where key = 'company.profile';
  v_company := coalesce(v_company, jsonb_build_object('name', 'Minimal Stroke Studio Pvt. Ltd.'));
  if k.ref_type = 'purchase_order' then
    select jsonb_build_object(
      'kind', 'purchase_order', 'number', po.number, 'status', po.status, 'order_date', po.order_date, 'due_date', po.due_date,
      'vendor_name', c.name, 'confirmed_date', po.vendor_confirmed_date, 'proposed_date', po.vendor_proposed_date,
      'vendor_note', po.vendor_note, 'deliver_to', pl.name, 'deliver_address', pl.address,
      'lines', coalesce((select jsonb_agg(jsonb_build_object(
          'description', coalesce(l.description, ''), 'vendor_code', l.vendor_code,
          'shade', f.name, 'qty', l.qty, 'unit', l.unit, 'rate', l.rate, 'due_date', coalesce(l.due_date, po.due_date),
          'received', l.received_qty) order by l.sort)
        from public.purchase_order_lines l left join public.finish_options f on f.id = l.finish_option_id where l.po_id = po.id), '[]'),
      'total', po.total)
    into v
    from public.purchase_orders po join public.contacts c on c.id = po.vendor_id left join public.plants pl on pl.id = po.plant_id
    where po.id = k.ref_id;
  elsif k.ref_type = 'job_work_challan' then
    select jsonb_build_object(
      'kind', 'job_work_challan', 'number', ch.number, 'status', ch.status, 'challan_date', ch.challan_date, 'due_date', ch.due_back,
      'vendor_name', c.name, 'process', w.name, 'vendor_status', ch.vendor_status, 'proposed_date', ch.vendor_proposed_date,
      'vendor_note', ch.vendor_note, 'return_to', pl.name, 'return_address', pl.address,
      'lines', coalesce((select jsonb_agg(jsonb_build_object(
          'description', l.description, 'note', l.note, 'kind', l.kind, 'qty', l.qty, 'unit', l.unit,
          'rate', case when l.kind = 'pieces' then l.rate end, 'back', l.qty_back + l.qty_returned) order by l.sort)
        from public.job_work_challan_lines l where l.challan_id = ch.id), '[]'))
    into v
    from public.job_work_challans ch join public.contacts c on c.id = ch.vendor_id
    join public.work_centres w on w.id = ch.work_centre_id left join public.plants pl on pl.id = ch.plant_id
    where ch.id = k.ref_id;
  else
    -- Only this vendor's own quote; never another vendor's
    select jsonb_build_object(
      'kind', 'rfq', 'number', q.number, 'status', q.status, 'request_date', q.created_at::date, 'need_by', q.need_by,
      'vendor_name', c.name, 'quote_status', rv.status,
      'item', coalesce(nullif(concat_ws(' · ', m.name, f.name), ''), q.description), 'description', q.description,
      'vendor_code', vi.vendor_code, 'qty', q.qty, 'unit', q.unit, 'note', q.note,
      'deliver_to', pl.name, 'deliver_address', pl.address,
      'quote', jsonb_build_object('rate', rv.rate, 'lead_days', rv.lead_days, 'min_qty', rv.min_qty, 'valid_until', rv.valid_until,
                                  'note', rv.note, 'quoted_at', rv.quoted_at))
    into v
    from public.rfq_vendors rv join public.rfqs q on q.id = rv.rfq_id join public.contacts c on c.id = rv.vendor_id
    left join public.cost_materials m on m.id = q.item_id left join public.finish_options f on f.id = q.finish_option_id
    left join public.vendor_items vi on vi.item_id = q.item_id and vi.vendor_id = rv.vendor_id
    left join public.plants pl on pl.id = public.os_default_plant()
    where rv.id = k.ref_id;
  end if;
  return v || jsonb_build_object('company', v_company,
    'files', coalesce((select jsonb_agg(jsonb_build_object('filename', a.filename, 'label', a.label, 'at', a.created_at) order by a.created_at)
                       from public.attachments a where a.entity_type = k.ref_type and a.entity_id = k.ref_id and a.status = 'ready'
                         and a.uploaded_by is null), '[]'),
    'history', coalesce((select jsonb_agg(jsonb_build_object('action', e.action, 'body', e.body, 'at', e.created_at) order by e.created_at desc)
                         from (select * from public.vendor_link_events where link_id = k.id order by created_at desc limit 20) e), '[]'));
end;
$$;

-- p_action: confirm | propose | progress | note | quote | decline
create or replace function public.os_vendor_link_act(p_token text, p_action text, p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  k public.vendor_links;
  v_limit int := coalesce((select (value #>> '{}')::int from public.os_settings where key = 'vendor_link.actions_per_hour'), 30);
  v_date date;
  v_note text := left(nullif(btrim(p->>'note'), ''), 500);
  v_status text := p->>'status';
  v_number text;
  v_vendor text;
  v_body text;
  v_link text;
  v_rate numeric;
  v_lead int;
  v_min numeric;
  v_valid date;
  v_rfq uuid;
begin
  k := public.os_vendor_link_find(p_token);
  if k.id is null then raise exception 'This link has expired or the work is finished'; end if;
  if (select count(*) from public.vendor_link_events where link_id = k.id and created_at > now() - interval '1 hour') >= v_limit then
    raise exception 'Too many updates from this link; please try again in an hour';
  end if;
  v_vendor := (select name from public.contacts where id = k.vendor_id);

  if k.ref_type = 'rfq_vendor' then
    select q.number, q.id into v_number, v_rfq from public.rfq_vendors rv join public.rfqs q on q.id = rv.rfq_id where rv.id = k.ref_id;
    v_link := '/purchase/quotes/' || v_rfq;
    if p_action = 'quote' then
      begin
        v_rate := nullif(p->>'rate', '')::numeric;
        v_lead := nullif(p->>'lead_days', '')::int;
        v_min := nullif(p->>'min_qty', '')::numeric;
        v_valid := nullif(p->>'valid_until', '')::date;
      exception when others then
        raise exception 'Check the numbers and the date';
      end;
      if coalesce(v_rate, 0) <= 0 then raise exception 'Enter your rate'; end if;
      if v_lead < 0 or v_min < 0 then raise exception 'Check the numbers'; end if;
      if v_valid < current_date then raise exception 'The valid-until date cannot be in the past'; end if;
      update public.rfq_vendors set status = 'quoted', rate = v_rate, lead_days = v_lead, min_qty = v_min, valid_until = v_valid,
        note = v_note, quoted_at = now(), quoted_via = 'link', entered_by = null where id = k.ref_id;
      v_body := 'Quoted ₹' || trim(to_char(v_rate, 'FM999G999G990D00')) || coalesce(' · ' || v_lead || ' days', '')
                || coalesce(' · minimum ' || trim_scale(v_min), '') || coalesce(' · valid to ' || to_char(v_valid, 'DD Mon YYYY'), '')
                || coalesce(' · ' || v_note, '');
    elsif p_action = 'decline' then
      update public.rfq_vendors set status = 'declined', rate = null, note = v_note, quoted_at = now(), quoted_via = 'link'
      where id = k.ref_id;
      v_body := 'Cannot supply' || coalesce(' · ' || v_note, '');
    elsif p_action = 'note' then
      if v_note is null then raise exception 'Write a message'; end if;
      v_body := v_note;
    else
      raise exception 'Unknown action';
    end if;
    insert into public.vendor_link_events (link_id, ref_type, ref_id, action, body, meta)
    values (k.id, k.ref_type, k.ref_id, p_action, v_body,
            jsonb_strip_nulls(jsonb_build_object('rate', v_rate, 'lead_days', v_lead, 'min_qty', v_min, 'valid_until', v_valid)));
    perform public.os_notify('purchase.quote_received', v_vendor || ' · ' || coalesce(v_number, ''), v_body, v_link, null, 'rfq', v_rfq);
    return jsonb_build_object('ok', true);
  end if;

  if p_action in ('confirm', 'propose') then
    v_date := nullif(p->>'date', '')::date;
    if v_date is null then raise exception 'Pick a date'; end if;
    if v_date < current_date then raise exception 'The date cannot be in the past'; end if;
    if p_action = 'propose' and v_note is null then raise exception 'Say why the date changes'; end if;
  elsif p_action = 'progress' then
    if k.ref_type <> 'job_work_challan' or v_status not in ('received', 'in_progress', 'ready') then raise exception 'Pick a progress step'; end if;
  elsif p_action = 'note' then
    if v_note is null then raise exception 'Write a message'; end if;
  else
    raise exception 'Unknown action';
  end if;

  if k.ref_type = 'purchase_order' then
    select number into v_number from public.purchase_orders where id = k.ref_id;
    v_link := '/purchase/orders/' || k.ref_id;
    if p_action = 'confirm' then
      update public.purchase_orders set vendor_confirmed_date = v_date, vendor_proposed_date = null,
        vendor_note = coalesce(v_note, vendor_note), vendor_updated_at = now() where id = k.ref_id;
    elsif p_action = 'propose' then
      update public.purchase_orders set vendor_proposed_date = v_date, vendor_note = v_note, vendor_updated_at = now() where id = k.ref_id;
    elsif p_action = 'note' then
      update public.purchase_orders set vendor_note = v_note, vendor_updated_at = now() where id = k.ref_id;
    end if;
  else
    select number into v_number from public.job_work_challans where id = k.ref_id;
    v_link := '/purchase/outside/' || k.ref_id;
    if p_action = 'confirm' then
      update public.job_work_challans set vendor_proposed_date = v_date, vendor_note = coalesce(v_note, vendor_note) where id = k.ref_id;
    elsif p_action = 'propose' then
      update public.job_work_challans set vendor_proposed_date = v_date, vendor_note = v_note where id = k.ref_id;
    elsif p_action = 'progress' then
      update public.job_work_challans set vendor_status = v_status, vendor_status_at = now(),
        vendor_note = coalesce(v_note, vendor_note) where id = k.ref_id;
    elsif p_action = 'note' then
      update public.job_work_challans set vendor_note = v_note where id = k.ref_id;
    end if;
  end if;

  v_body := case p_action
    when 'confirm' then 'Confirmed delivery by ' || to_char(v_date, 'DD Mon YYYY')
    when 'propose' then 'Proposed a new date: ' || to_char(v_date, 'DD Mon YYYY') || ' · ' || v_note
    when 'progress' then case v_status when 'received' then 'Received the goods' when 'in_progress' then 'Work in progress'
                                       else 'Ready to collect' end || coalesce(' · ' || v_note, '')
    else v_note end;
  insert into public.vendor_link_events (link_id, ref_type, ref_id, action, body, meta)
  values (k.id, k.ref_type, k.ref_id, p_action, v_body, jsonb_strip_nulls(jsonb_build_object('date', v_date, 'status', v_status)));

  if p_action in ('confirm', 'propose') then
    perform public.os_notify('vendor.date_changed', v_vendor || ' · ' || coalesce(v_number, ''), v_body, v_link, null, k.ref_type, k.ref_id);
  elsif p_action = 'progress' and v_status = 'ready' then
    perform public.os_notify('jobwork.ready_to_collect', 'Ready to collect · ' || v_vendor, coalesce(v_number, '') || coalesce(' · ' || v_note, ''),
      '/stores/outside/' || k.ref_id, null, k.ref_type, k.ref_id);
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.os_vendor_link_file_begin(p_token text, p_kind text, p_filename text, p_mime text, p_size bigint)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  k public.vendor_links;
  safe text := regexp_replace(coalesce(nullif(trim(p_filename), ''), 'file'), '[^A-Za-z0-9._-]+', '-', 'g');
  a public.attachments;
begin
  k := public.os_vendor_link_find(p_token);
  if k.id is null then raise exception 'This link has expired or the work is finished'; end if;
  if p_kind not in ('invoice', 'photo', 'quote') then raise exception 'Unknown file kind'; end if;
  if (k.ref_type = 'rfq_vendor') <> (p_kind = 'quote') and not (k.ref_type = 'rfq_vendor' and p_kind = 'photo') then
    raise exception 'Unknown file kind';
  end if;
  if p_size is null or p_size > 15 * 1024 * 1024 then raise exception 'Files can be at most 15 MB'; end if;
  if coalesce(p_mime, '') !~ '^(image/(jpeg|png|webp|heic|heif)|application/pdf)$' then raise exception 'Upload a photo or a PDF'; end if;
  if (select count(*) from public.attachments where entity_type = k.ref_type and entity_id = k.ref_id and uploaded_by is null
        and created_at > now() - interval '1 day') >= 20 then
    raise exception 'Too many files today from this link';
  end if;
  insert into public.attachments (entity_type, entity_id, path, filename, mime_type, size_bytes, label, version, status)
  values (k.ref_type, k.ref_id, k.ref_type || '/' || k.ref_id || '/vendor-' || gen_random_uuid() || '-' || left(safe, 100),
          p_filename, p_mime, p_size,
          case p_kind when 'invoice' then 'Vendor invoice' when 'quote' then 'Vendor quote' else 'Vendor photo' end, 1, 'pending')
  returning * into a;
  return jsonb_build_object('id', a.id, 'bucket', a.bucket, 'path', a.path);
end;
$$;

create or replace function public.os_vendor_link_file_done(p_token text, p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  k public.vendor_links;
  a public.attachments;
  v_number text;
begin
  k := public.os_vendor_link_find(p_token);
  if k.id is null then raise exception 'This link has expired or the work is finished'; end if;
  update public.attachments set status = 'ready'
  where id = p_id and entity_type = k.ref_type and entity_id = k.ref_id and status = 'pending' and uploaded_by is null
  returning * into a;
  if a.id is null then raise exception 'File not found'; end if;
  insert into public.vendor_link_events (link_id, ref_type, ref_id, action, body)
  values (k.id, k.ref_type, k.ref_id,
          case a.label when 'Vendor invoice' then 'invoice' when 'Vendor quote' then 'quote_file' else 'photo' end,
          case a.label when 'Vendor invoice' then 'Uploaded the invoice' when 'Vendor quote' then 'Uploaded a quote'
                       else 'Uploaded a photo' end || ' · ' || a.filename);
  if a.label = 'Vendor invoice' then
    v_number := case k.ref_type when 'purchase_order' then (select number from public.purchase_orders where id = k.ref_id)
                                else (select number from public.job_work_challans where id = k.ref_id) end;
    perform public.os_notify('vendor.invoice_uploaded', 'Vendor invoice · ' || (select name from public.contacts where id = k.vendor_id),
      coalesce(v_number, '') || ' · ' || a.filename,
      case k.ref_type when 'purchase_order' then '/purchase/orders/' else '/purchase/outside/' end || k.ref_id, null, k.ref_type, k.ref_id);
  end if;
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 10. Sweep: today's counts, weekly minimum levels
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_stores_sweep()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_last timestamptz;
  v_every int := coalesce((select (value #>> '{}')::int from public.os_settings where key = 'stock.reorder_every_days'), 7);
  v_recalc jsonb := null;
  v_counts int := 0;
  pl record;
begin
  if coalesce((select (value #>> '{}')::boolean from public.os_settings where key = 'stock.count_auto'), true) then
    for pl in select id from public.plants where is_active loop
      if public.os_count_make_rolling(pl.id) is not null then v_counts := v_counts + 1; end if;
    end loop;
  end if;
  select nullif(value #>> '{}', 'null')::timestamptz into v_last from public.os_settings where key = 'stock.reorder_last_at';
  if v_last is null or v_last < now() - make_interval(days => v_every) then
    v_recalc := public.os_reorder_recalc();
  end if;
  return jsonb_build_object('counts', v_counts, 'reorder', v_recalc);
end;
$$;
revoke all on function public.os_stores_sweep() from public, anon, authenticated;
grant execute on function public.os_stores_sweep() to service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 11. Lists the app reads
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Stock places (new columns at the end)
create or replace view public.stock_location_list as
select l.id, l.code, l.name, l.kind, l.plant_id, l.is_active, l.sort, l.created_at, p.code as plant_code,
       l.vendor_id, l.branch_id, b.name as branch_name, l.contact_id, c.name as contact_name,
       coalesce(l.address, p.address) as address,
       public.os_stock_approver() as can_edit
from public.stock_locations l
left join public.plants p on p.id = l.plant_id
left join public.branches b on b.id = l.branch_id
left join public.contacts c on c.id = l.contact_id
where public.os_stock_viewer();
revoke all on public.stock_location_list from anon, public;
grant select on public.stock_location_list to authenticated;

-- Stock on the way shows in "Stock in hand"
do $$
declare d text;
begin
  d := pg_get_viewdef('public.stock_on_hand'::regclass);
  if position('''transit''' in d) = 0 then
    d := replace(d, '''job_work''::text]', '''job_work''::text, ''transit''::text]');
    execute 'create or replace view public.stock_on_hand as ' || d;
  end if;
end $$;

-- Stock items: automatic levels (new columns at the end)
do $$
declare d text;
begin
  d := pg_get_viewdef('public.stock_item_list'::regclass);
  if position('reorder_manual' in d) = 0 then
    d := replace(d, 'os_purchase_editor() AS can_edit', 'os_purchase_editor() AS can_edit, m.reorder_manual, m.reorder_auto_min,
      m.reorder_auto_max, m.usage_90d, CASE WHEN os_purchase_rates_viewer() THEN m.usage_value_90d ELSE NULL::numeric END AS usage_value_90d,
      m.abc_class, m.reorder_calc_at');
    execute 'create or replace view public.stock_item_list as ' || d;
  end if;
end $$;

create or replace view public.stock_transfer_list as
select t.id, t.number, t.status, t.transfer_date, t.from_location, lf.code as from_code, lf.name as from_name, lf.kind as from_kind,
       coalesce(lf.address, pf.address) as from_address, t.to_location, lt.code as to_code, lt.name as to_name, lt.kind as to_kind,
       coalesce(lt.address, pt.address) as to_address, ct.name as to_contact_name, ct.gstin as to_gstin,
       t.vehicle_no, t.transporter, t.note, t.sent_at, sp.full_name as sent_by_name, t.received_at, rp.full_name as received_by_name,
       t.receive_note, t.cancelled_at, t.cancel_reason, t.created_at, cp.full_name as created_by_name,
       (select count(*)::int from public.stock_transfer_lines l where l.transfer_id = t.id) as line_count,
       (select coalesce(sum(l.qty - l.received_qty), 0) from public.stock_transfer_lines l where l.transfer_id = t.id and l.received_qty < l.qty) as short_qty,
       case when public.os_purchase_rates_viewer() or public.os_stock_handler()
            then (select round(sum(l.qty * coalesce(l.unit_cost, sc.avg_cost, 0)), 2) from public.stock_transfer_lines l
                  left join public.stock_item_costs sc on sc.item_id = l.item_id where l.transfer_id = t.id) end as value,
       public.os_stock_handler() as can_edit
from public.stock_transfers t
join public.stock_locations lf on lf.id = t.from_location
join public.stock_locations lt on lt.id = t.to_location
left join public.plants pf on pf.id = lf.plant_id
left join public.plants pt on pt.id = lt.plant_id
left join public.contacts ct on ct.id = lt.contact_id
left join public.profiles sp on sp.id = t.sent_by
left join public.profiles rp on rp.id = t.received_by
left join public.profiles cp on cp.id = t.created_by
where public.os_stock_viewer();
revoke all on public.stock_transfer_list from anon, public;
grant select on public.stock_transfer_list to authenticated;

create or replace view public.stock_transfer_line_list as
select l.id, l.transfer_id, l.item_id, m.code as item_code, m.name as item_name, m.unit, m.hsn, m.gst_pct, l.lot_id, sl.lot_no,
       f.code as shade_code, f.name as shade_name, f.image_path as shade_image, l.qty, l.received_qty, l.short_reason, l.note, l.sort,
       case when public.os_purchase_rates_viewer() or public.os_stock_handler()
            then round(l.qty * coalesce(l.unit_cost, sc.avg_cost, 0), 2) end as value
from public.stock_transfer_lines l
join public.cost_materials m on m.id = l.item_id
left join public.stock_lots sl on sl.id = l.lot_id
left join public.finish_options f on f.id = sl.finish_option_id
left join public.stock_item_costs sc on sc.item_id = l.item_id
where public.os_stock_viewer();
revoke all on public.stock_transfer_line_list from anon, public;
grant select on public.stock_transfer_line_list to authenticated;

create or replace view public.stock_count_list as
select c.id, c.number, c.kind, c.plant_id, p.code as plant_code, c.location_id, l.name as location_name, c.count_date, c.status,
       c.submitted_at, sp.full_name as submitted_by_name, c.note, c.created_at,
       (select count(*)::int from public.stock_count_lines x where x.count_id = c.id) as line_count,
       (select count(*)::int from public.stock_count_lines x where x.count_id = c.id and x.state in ('to_count', 'recount')) as to_count,
       (select count(*)::int from public.stock_count_lines x where x.count_id = c.id and x.state = 'to_approve') as to_approve,
       (select count(*)::int from public.stock_count_lines x where x.count_id = c.id and x.state = 'posted') as posted,
       case when public.os_stock_approver() and public.os_purchase_rates_viewer()
            then (select sum(x.diff_value) from public.stock_count_lines x where x.count_id = c.id and x.state in ('posted', 'to_approve')) end as diff_value,
       public.os_stock_handler() as can_count, public.os_stock_approver() as can_approve
from public.stock_counts c
join public.stock_locations l on l.id = c.location_id
left join public.plants p on p.id = c.plant_id
left join public.profiles sp on sp.id = c.submitted_by
where public.os_stock_viewer();
revoke all on public.stock_count_list from anon, public;
grant select on public.stock_count_list to authenticated;

-- Blind count: the system quantity and the difference are shown only to approvers, or once the line is done
create or replace view public.stock_count_line_list as
select x.id, x.count_id, x.item_id, m.code as item_code, m.name as item_name, m.unit, x.lot_id, sl.lot_no,
       f.code as shade_code, f.name as shade_name, f.image_path as shade_image, x.location_id, x.state, x.counted_qty,
       cp.full_name as counted_by_name, x.counted_at, x.recounts, x.added, x.note, x.sort,
       case when public.os_stock_approver() or x.state = 'posted' then x.system_qty end as system_qty,
       case when public.os_stock_approver() or x.state = 'posted' then x.diff_qty end as diff_qty,
       case when public.os_purchase_rates_viewer() then x.diff_value end as diff_value,
       case when public.os_stock_approver() and x.system_qty > 0 then round(abs(x.diff_qty) / x.system_qty * 100, 1) end as diff_pct,
       dp.full_name as decided_by_name, x.decided_at, x.posted_at
from public.stock_count_lines x
join public.cost_materials m on m.id = x.item_id
left join public.stock_lots sl on sl.id = x.lot_id
left join public.finish_options f on f.id = sl.finish_option_id
left join public.profiles cp on cp.id = x.counted_by
left join public.profiles dp on dp.id = x.decided_by
where public.os_stock_viewer();
revoke all on public.stock_count_line_list from anon, public;
grant select on public.stock_count_line_list to authenticated;

create or replace view public.rfq_list as
select q.id, q.number, q.item_id, m.code as item_code, coalesce(m.name, q.description) as item_name, q.description,
       q.finish_option_id, f.code as shade_code, f.name as shade_name, q.qty, q.unit, q.need_by, q.status, q.note,
       q.chosen_quote_id, cv.vendor_id as chosen_vendor_id, cc.name as chosen_vendor_name, q.decision_reason,
       dp.full_name as decided_by_name, q.decided_at, q.request_id, q.cancel_reason, q.created_at, cp.full_name as created_by_name,
       (select count(*)::int from public.rfq_vendors rv where rv.rfq_id = q.id) as vendor_count,
       (select count(*)::int from public.rfq_vendors rv where rv.rfq_id = q.id and rv.status = 'quoted') as quote_count,
       case when public.os_purchase_rates_viewer()
            then (select min(rv.rate) from public.rfq_vendors rv where rv.rfq_id = q.id and rv.status = 'quoted') end as best_rate,
       public.os_purchase_editor() as can_edit
from public.rfqs q
left join public.cost_materials m on m.id = q.item_id
left join public.finish_options f on f.id = q.finish_option_id
left join public.rfq_vendors cv on cv.id = q.chosen_quote_id
left join public.contacts cc on cc.id = cv.vendor_id
left join public.profiles dp on dp.id = q.decided_by
left join public.profiles cp on cp.id = q.created_by
where coalesce(public.os_has_permission('purchase', 'view'), false) or public.os_is_top_exec();
revoke all on public.rfq_list from anon, public;
grant select on public.rfq_list to authenticated;

create or replace view public.rfq_vendor_list as
select rv.id, rv.rfq_id, rv.vendor_id, c.name as vendor_name, c.phone as vendor_phone, c.email as vendor_email, rv.status,
       case when public.os_purchase_rates_viewer() then rv.rate end as rate, rv.lead_days, rv.min_qty, rv.valid_until,
       (rv.valid_until < current_date) as expired, rv.note, rv.quoted_at, rv.quoted_via, ep.full_name as entered_by_name,
       case when public.os_purchase_rates_viewer() and rv.status = 'quoted'
            then rv.rate = (select min(x.rate) from public.rfq_vendors x where x.rfq_id = rv.rfq_id and x.status = 'quoted') end as cheapest,
       (rv.status = 'quoted' and rv.lead_days = (select min(x.lead_days) from public.rfq_vendors x where x.rfq_id = rv.rfq_id and x.status = 'quoted')) as fastest,
       sc.on_time_pct, sc.delivery_rejected_pct, sc.flagged,
       (select max(k.created_at) from public.vendor_links k where k.ref_type = 'rfq_vendor' and k.ref_id = rv.id and k.closed_at is null) as link_created_at,
       (select max(k.last_seen_at) from public.vendor_links k where k.ref_type = 'rfq_vendor' and k.ref_id = rv.id) as link_seen_at,
       rv.created_at
from public.rfq_vendors rv
join public.contacts c on c.id = rv.vendor_id
left join public.vendor_scorecard sc on sc.vendor_id = rv.vendor_id
left join public.profiles ep on ep.id = rv.entered_by
where coalesce(public.os_has_permission('purchase', 'view'), false) or public.os_is_top_exec();
revoke all on public.rfq_vendor_list from anon, public;
grant select on public.rfq_vendor_list to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20261230100000', 'phase3c_transfers_counts_rfq');

-- ═════ 20261230110000_phase3c_screens.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261230110000') then raise exception 'Step already run: 20261230110000_phase3c_screens.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 3c screens: partners to pick when adding a partner's showroom as a stock place (names only).
create or replace view public.partner_pick_list as
select c.id, c.name, c.city
from public.contacts c
where c.kind = 'partner' and coalesce(c.archived, false) = false and public.os_stock_approver();
revoke all on public.partner_pick_list from anon, public;
grant select on public.partner_pick_list to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20261230110000', 'phase3c_screens');

-- ═════ 20261231100000_phase4a_floor.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261231100000') then raise exception 'Step already run: 20261231100000_phase4a_floor.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 4a · Factory floor: job cards, the worker tablet, quality checks and rework, time and labour cost, real cost
-- Every in-house making step of a locked materials list becomes a job card. Workers start and finish work on a shared
-- tablet by scanning their badge; each start and stop is a time log costed from the SalaryBox salary (visible only to
-- costing). The QC Supervisor checks finished pieces; failures wait for the Factory Manager (rework, scrap or use as is).
-- Scrap and offcuts, material requests from the floor, order progress and planned vs actual cost.
-- Additive only: no SalaryBox table is touched (profiles are only read).

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, files, notifications
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('production.work_days_month', '26', 'Working days in a month, to turn a monthly salary into an hourly cost'),
  ('production.hours_per_day', '8', 'Working hours in a day, to turn a salary into an hourly cost'),
  ('production.default_hour_cost', '120', 'Hourly cost used when a worker has no salary entered (rupees)'),
  ('production.kiosk_idle_seconds', '30', 'The tablet logs a worker out after this many seconds without a tap'),
  ('production.max_log_hours', '12', 'A time log left running longer than this is closed by the system at this many hours'),
  ('production.supervisor_roles', '["line_supervisor", "production_manager", "factory_manager"]', 'Roles that run the floor (assign, record work, scrap)')
on conflict (key) do nothing;

insert into public.attachment_entity_types (entity_type, module_code, table_name) values
  ('job_card', 'production', null),
  ('qc_inspection', 'qc', null),
  ('production_problem', 'production', null)
on conflict (entity_type) do nothing;

alter table public.order_events drop constraint if exists order_events_kind_check;
alter table public.order_events add constraint order_events_kind_check check (kind in
  ('booked', 'payment', 'payment_verified', 'payment_rejected', 'po_submitted', 'po_verified', 'po_rejected', 'materials_saved',
   'materials_approved', 'materials_reopened', 'site_saved', 'ready', 'released', 'override', 'cancelled', 'note', 'imported',
   'tasks_created', 'task_done', 'task_skipped', 'design_assigned', 'design_output', 'design_approved', 'design_declined',
   'design_frozen', 'design_reopened', 'change_requested', 'change_decided', 'bom_drafted', 'bom_checked', 'bom_locked',
   'bom_reopened', 'materials_reserved', 'materials_ready', 'materials_issued', 'jobwork_sent', 'jobwork_back', 'rework', 'scrap'));

alter table public.stock_moves drop constraint if exists stock_moves_reason_check;
alter table public.stock_moves add constraint stock_moves_reason_check check (reason in
  ('receipt', 'qc_pass', 'qc_reject', 'issue', 'return', 'adjust', 'opening', 'transfer', 'scrap',
   'job_work_out', 'job_work_back', 'job_work_used', 'count', 'offcut'));

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.job_cards (
  id uuid primary key default gen_random_uuid(),
  number text not null unique,
  kind text not null default 'make' check (kind in ('make', 'rework')),
  order_id uuid references public.orders(id) on delete set null,
  order_line_id uuid references public.order_lines(id) on delete set null,
  bom_id uuid references public.order_boms(id) on delete set null,
  route_step_id uuid references public.order_route_steps(id) on delete set null,
  parent_card_id uuid references public.job_cards(id) on delete set null,     -- rework: the card whose pieces failed
  rework_id uuid,
  work_centre_id uuid not null references public.work_centres(id),
  plant_id uuid references public.plants(id),
  seq int not null default 0,
  description text not null,
  note text,                                                                   -- shade, coating colour, instructions
  qty numeric(12,3) not null check (qty > 0),
  done_qty numeric(12,3) not null default 0 check (done_qty >= 0),
  passed_qty numeric(12,3) not null default 0 check (passed_qty >= 0),         -- passed a check (or reworked / used as is)
  failed_qty numeric(12,3) not null default 0 check (failed_qty >= 0),
  status text not null default 'waiting' check (status in ('waiting', 'ready', 'in_progress', 'done', 'cancelled')),
  priority int not null default 0,
  assigned_to uuid references public.profiles(id) on delete set null,
  planned_start date,
  due_date date,
  started_at timestamptz,
  finished_at timestamptz,
  late_notified_at timestamptz,
  cancelled_at timestamptz,
  cancel_reason text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index if not exists job_cards_centre on public.job_cards (work_centre_id, status);
create index if not exists job_cards_order on public.job_cards (order_id);
create index if not exists job_cards_bom on public.job_cards (bom_id);
create unique index if not exists job_cards_step on public.job_cards (route_step_id) where kind = 'make' and status <> 'cancelled';

create table if not exists public.worker_badges (
  profile_id uuid primary key references public.profiles(id) on delete cascade,
  code text not null unique check (code ~ '^[A-Z0-9]{10}$'),
  issued_at timestamptz not null default now(),
  issued_by uuid,
  is_active boolean not null default true
);

create table if not exists public.production_kiosks (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  plant_id uuid references public.plants(id),
  work_centre_ids uuid[] not null default '{}',
  token_hash text unique,
  lang text not null default 'hi' check (lang in ('en', 'hi', 'mr')),
  is_active boolean not null default true,
  last_seen_at timestamptz,
  bad_badges int not null default 0,
  bad_badges_since timestamptz,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

create table if not exists public.job_time_logs (
  id uuid primary key default gen_random_uuid(),
  job_card_id uuid not null references public.job_cards(id) on delete cascade,
  worker_id uuid not null references public.profiles(id),
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  minutes numeric(8,1),
  pieces numeric(12,3) not null default 0 check (pieces >= 0),
  hour_cost numeric(10,2),
  cost numeric(12,2),
  via text not null default 'tablet' check (via in ('tablet', 'supervisor', 'system')),
  kiosk_id uuid references public.production_kiosks(id) on delete set null,
  note text,
  created_by uuid,
  created_at timestamptz not null default now(),
  check (ended_at is null or ended_at >= started_at)
);
create unique index if not exists job_time_logs_open on public.job_time_logs (worker_id) where ended_at is null;
create index if not exists job_time_logs_card on public.job_time_logs (job_card_id);

create table if not exists public.qc_checklists (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  work_centre_id uuid not null references public.work_centres(id),
  category_id uuid references public.product_categories(id) on delete set null,   -- empty: every product
  is_active boolean not null default true,
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index if not exists qc_checklists_centre on public.qc_checklists (work_centre_id) where is_active;

create table if not exists public.qc_checklist_items (
  id uuid primary key default gen_random_uuid(),
  checklist_id uuid not null references public.qc_checklists(id) on delete cascade,
  sort int not null default 10,
  label text not null,
  kind text not null default 'pass' check (kind in ('pass', 'measure', 'photo')),
  min_value numeric(12,3),
  max_value numeric(12,3),
  unit text,
  required boolean not null default true
);
create index if not exists qc_checklist_items_list on public.qc_checklist_items (checklist_id, sort);

create table if not exists public.qc_inspections (
  id uuid primary key default gen_random_uuid(),
  job_card_id uuid not null references public.job_cards(id) on delete cascade,
  checklist_id uuid references public.qc_checklists(id) on delete set null,
  qty_checked numeric(12,3) not null check (qty_checked > 0),
  qty_passed numeric(12,3) not null default 0 check (qty_passed >= 0),
  qty_failed numeric(12,3) not null default 0 check (qty_failed >= 0),
  results jsonb not null default '[]',
  cause text,
  note text,
  inspected_by uuid,
  created_at timestamptz not null default now(),
  check (qty_passed + qty_failed = qty_checked)
);
create index if not exists qc_inspections_card on public.qc_inspections (job_card_id);

create table if not exists public.rework_requests (
  id uuid primary key default gen_random_uuid(),
  inspection_id uuid references public.qc_inspections(id) on delete set null,
  job_card_id uuid not null references public.job_cards(id) on delete cascade,
  order_id uuid references public.orders(id) on delete set null,
  qty numeric(12,3) not null check (qty > 0),
  cause text,
  status text not null default 'to_approve' check (status in ('to_approve', 'rework', 'scrap', 'use_as_is')),
  decided_by uuid,
  decided_at timestamptz,
  decision_note text,
  rework_card_id uuid references public.job_cards(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists rework_requests_status on public.rework_requests (status);

create table if not exists public.material_requests (
  id uuid primary key default gen_random_uuid(),
  job_card_id uuid references public.job_cards(id) on delete set null,
  order_id uuid references public.orders(id) on delete set null,
  work_centre_id uuid references public.work_centres(id),
  item_id uuid references public.cost_materials(id),
  description text not null,
  qty numeric(12,3),
  unit text,
  note text,
  status text not null default 'open' check (status in ('open', 'done', 'cancelled')),
  requested_by uuid references public.profiles(id),
  kiosk_id uuid references public.production_kiosks(id) on delete set null,
  closed_by uuid,
  closed_at timestamptz,
  close_note text,
  created_at timestamptz not null default now()
);
create index if not exists material_requests_status on public.material_requests (status, created_at);

create table if not exists public.production_problems (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('machine', 'defect', 'drawing', 'material', 'other')),
  job_card_id uuid references public.job_cards(id) on delete set null,
  work_centre_id uuid references public.work_centres(id),
  kiosk_id uuid references public.production_kiosks(id) on delete set null,
  note text,
  reported_by uuid references public.profiles(id),
  status text not null default 'open' check (status in ('open', 'closed')),
  closed_by uuid,
  closed_at timestamptz,
  close_note text,
  created_at timestamptz not null default now()
);
create index if not exists production_problems_status on public.production_problems (status, created_at);

do $$
declare t text;
begin
  foreach t in array array['job_cards', 'worker_badges', 'production_kiosks', 'job_time_logs', 'qc_checklists', 'qc_checklist_items',
                           'qc_inspections', 'rework_requests', 'material_requests', 'production_problems'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;

drop trigger if exists os_touch on public.job_cards;
create trigger os_touch before update on public.job_cards for each row execute function public.os_touch_updated();
drop trigger if exists os_touch on public.production_kiosks;
create trigger os_touch before update on public.production_kiosks for each row execute function public.os_touch_updated();
drop trigger if exists os_touch on public.qc_checklists;
create trigger os_touch before update on public.qc_checklists for each row execute function public.os_touch_updated();
drop trigger if exists os_audit on public.job_cards;
create trigger os_audit after insert or delete or update on public.job_cards for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_audit on public.worker_badges;
create trigger os_audit after insert or delete or update on public.worker_badges for each row execute function public.os_audit_trigger('profile_id');
drop trigger if exists os_audit on public.production_kiosks;
create trigger os_audit after insert or delete or update on public.production_kiosks for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_audit on public.qc_checklists;
create trigger os_audit after insert or delete or update on public.qc_checklists for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_audit on public.rework_requests;
create trigger os_audit after insert or delete or update on public.rework_requests for each row execute function public.os_audit_trigger('id');

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('production.problem', 'production', 'Problem on the floor', 'A worker reported a problem from the tablet', true, 130),
  ('production.rework_to_approve', 'production', 'Failed check to decide', 'Pieces failed a quality check: rework, scrap or use as is', false, 131),
  ('production.material_request', 'inventory', 'Material asked for', 'The floor asked the stores for material', false, 132),
  ('production.card_late', 'production', 'Job card late', 'A job card is past its due date', false, 133),
  ('production.scrapped', 'production', 'Pieces scrapped', 'The Factory Manager scrapped failed pieces of an order', false, 134)
on conflict (key) do nothing;

insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('production.problem', 'role', 'line_supervisor', '{in_app,push}'),
  ('production.problem', 'role', 'factory_manager', '{in_app,push}'),
  ('production.rework_to_approve', 'role', 'factory_manager', '{in_app,push}'),
  ('production.material_request', 'role', 'stores_keeper', '{in_app,push}'),
  ('production.card_late', 'role', 'line_supervisor', '{in_app,push}'),
  ('production.card_late', 'role', 'production_manager', '{in_app}'),
  ('production.scrapped', 'role', 'om', '{in_app,push}'),
  ('production.scrapped', 'role', 'production_manager', '{in_app}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value = r.audience_value);

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Who can do what
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Sees the floor: production or QC viewers and top executives
create or replace function public.os_floor_viewer()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (coalesce(public.os_has_permission('production', 'view'), false)
                                     or coalesce(public.os_has_permission('qc', 'view'), false) or public.os_is_top_exec());
$$;
-- Runs the floor: supervisors, the Production and Factory Manager
create or replace function public.os_floor_runner()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_my_role_code() = any (public.os_setting_list('production.supervisor_roles'))
                                     or coalesce(public.os_has_permission('production', 'approve'), false) or public.os_is_top_exec());
$$;
-- Decides failed pieces, sets up tablets: production approvers (Factory and Production Manager)
create or replace function public.os_floor_approver()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (coalesce(public.os_has_permission('production', 'approve'), false) or public.os_is_top_exec());
$$;
-- Checks pieces: QC editors
create or replace function public.os_qc_inspector()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (coalesce(public.os_has_permission('qc', 'edit'), false) or public.os_is_top_exec());
$$;
-- Writes checklists: the Production Engineer, QC approvers
create or replace function public.os_qc_editor()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_bom_editor() or coalesce(public.os_has_permission('qc', 'approve'), false));
$$;
-- Gives badges: production approvers and HR
create or replace function public.os_badge_manager()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_floor_approver() or coalesce(public.os_has_permission('hr.attendance', 'edit'), false));
$$;
grant execute on function public.os_floor_viewer(), public.os_floor_runner(), public.os_floor_approver(), public.os_qc_inspector(),
  public.os_qc_editor(), public.os_badge_manager() to authenticated;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Labour cost and job card rules (service only)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- Hourly cost of a worker from their SalaryBox salary. Never shown to the floor.
create or replace function public.os_worker_hour_cost(p_worker uuid)
returns numeric language plpgsql stable security definer set search_path = public as $$
declare
  p record;
  v_days numeric := coalesce((select (value #>> '{}')::numeric from public.os_settings where key = 'production.work_days_month'), 26);
  v_hours numeric := coalesce((select (value #>> '{}')::numeric from public.os_settings where key = 'production.hours_per_day'), 8);
  v_default numeric := coalesce((select (value #>> '{}')::numeric from public.os_settings where key = 'production.default_hour_cost'), 120);
begin
  select ctc_amount, salary_type into p from public.profiles where id = p_worker;
  if coalesce(p.ctc_amount, 0) <= 0 then return v_default; end if;
  return round(case coalesce(p.salary_type, 'Monthly')
    when 'Monthly' then p.ctc_amount / v_days / v_hours
    when 'Daily' then p.ctc_amount / v_hours
    when 'Hourly' then p.ctc_amount
    when 'Piece' then v_default
    else p.ctc_amount / 12 / v_days / v_hours                       -- yearly CTC
  end, 2);
end;
$$;

-- Does this card's work centre have a checklist for this product?
create or replace function public.os_card_needs_check(p_card uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.job_cards c
    join public.qc_checklists k on k.work_centre_id = c.work_centre_id and k.is_active
    left join public.order_lines ol on ol.id = c.order_line_id
    left join public.products pr on pr.id = ol.product_id
    where c.id = p_card and c.kind = 'make' and (k.category_id is null or k.category_id = pr.category_id));
$$;

-- The checklist that applies (the one for the product's category first)
create or replace function public.os_card_checklist(p_card uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select k.id from public.job_cards c
  join public.qc_checklists k on k.work_centre_id = c.work_centre_id and k.is_active
  left join public.order_lines ol on ol.id = c.order_line_id
  left join public.products pr on pr.id = ol.product_id
  where c.id = p_card and (k.category_id is null or k.category_id = pr.category_id)
  order by (k.category_id is not null) desc, k.created_at limit 1;
$$;

-- Pieces this card hands on to the next step
create or replace function public.os_card_good(p_card uuid)
returns numeric language sql stable security definer set search_path = public as $$
  select case when public.os_card_needs_check(c.id) then c.passed_qty else c.done_qty end
  from public.job_cards c where c.id = p_card;
$$;

-- The step before this card's step (skipping bought-in steps)
create or replace function public.os_card_prev_step(p_card uuid)
returns public.order_route_steps language sql stable security definer set search_path = public as $$
  select r.* from public.job_cards c
  join public.order_route_steps r on r.bom_id = c.bom_id and r.seq < c.seq and r.mode <> 'bought'
  where c.id = p_card and c.kind = 'make'
  order by r.seq desc limit 1;
$$;

-- Pieces the step before has finished and passed on
create or replace function public.os_card_available(p_card uuid)
returns numeric language plpgsql stable security definer set search_path = public as $$
declare
  c public.job_cards;
  r public.order_route_steps;
  v numeric;
begin
  select * into c from public.job_cards where id = p_card;
  if not found then return 0; end if;
  if c.kind = 'rework' then return c.qty; end if;
  r := public.os_card_prev_step(p_card);
  if r.id is null then return c.qty; end if;
  if r.mode = 'in_house' then
    select public.os_card_good(x.id) into v from public.job_cards x
    where x.route_step_id = r.id and x.kind = 'make' and x.status <> 'cancelled';
  else
    select sum(l.qty_back - l.qty_rejected) into v
    from public.job_work_needs n join public.job_work_challan_lines l on l.need_id = n.id
    where n.route_step_id = r.id and n.status <> 'cancelled';
    if v is null and not exists (select 1 from public.job_work_needs n where n.route_step_id = r.id and n.status <> 'cancelled') then
      v := c.qty;                                                    -- outside work not tracked here: do not block
    end if;
  end if;
  return least(c.qty, greatest(coalesce(v, 0), 0));
end;
$$;

-- Status from the numbers: waiting → ready → in progress → done
create or replace function public.os_card_refresh(p_card uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  c public.job_cards;
  v_status text;
begin
  select * into c from public.job_cards where id = p_card for update;
  if not found or c.status = 'cancelled' then return; end if;
  if exists (select 1 from public.job_time_logs where job_card_id = c.id and ended_at is null) then v_status := 'in_progress';
  elsif c.done_qty >= c.qty then v_status := 'done';
  elsif public.os_card_available(c.id) > c.done_qty then v_status := 'ready';
  else v_status := 'waiting';
  end if;
  if v_status is distinct from c.status then
    update public.job_cards set status = v_status,
           finished_at = case when v_status = 'done' then coalesce(finished_at, now()) else null end
    where id = c.id;
  end if;
end;
$$;

create or replace function public.os_cards_refresh_bom(p_bom uuid)
returns void language plpgsql security definer set search_path = public as $$
declare x record;
begin
  if p_bom is null then return; end if;
  for x in select id from public.job_cards where bom_id = p_bom and status <> 'cancelled' order by seq, created_at loop
    perform public.os_card_refresh(x.id);
  end loop;
end;
$$;

-- Job cards for every in-house step of an order's locked materials lists
create or replace function public.os_cards_plan(p_order uuid)
returns int language plpgsql security definer set search_path = public as $$
declare
  s record;
  v_n int := 0;
  v_card uuid;
begin
  -- Outside work is planned first, so the cards after it know to wait for it
  perform public.os_jobwork_plan(p_order);
  -- Cards from older versions of a materials list that nobody has started are dropped
  update public.job_cards c set status = 'cancelled', cancelled_at = now(), cancel_reason = 'Materials list changed'
  where c.order_id = p_order and c.kind = 'make' and c.status in ('waiting', 'ready') and c.done_qty = 0
    and exists (select 1 from public.order_boms b where b.id = c.bom_id and not b.is_current)
    and not exists (select 1 from public.job_time_logs t where t.job_card_id = c.id);
  for s in
    select r.id as step_id, r.bom_id, r.seq, r.work_centre_id, coalesce(r.plant_id, w.plant_id) as plant_id, r.note,
           b.order_id, b.order_line_id, ol.qty,
           coalesce(nullif(btrim(ol.description), ''), 'Item') as description,
           coalesce(o.released_at, b.locked_at, now())::date as start_date,
           coalesce((select sum(r2.planned_days) from public.order_route_steps r2 where r2.bom_id = r.bom_id and r2.seq < r.seq), 0) as before_days,
           r.planned_days
    from public.order_boms b
    join public.orders o on o.id = b.order_id
    join public.order_route_steps r on r.bom_id = b.id and r.mode = 'in_house'
    join public.work_centres w on w.id = r.work_centre_id
    join public.order_lines ol on ol.id = b.order_line_id
    where b.order_id = p_order and b.is_current and b.status = 'locked' and o.status <> 'cancelled'
      and not exists (select 1 from public.job_cards c where c.route_step_id = r.id and c.kind = 'make' and c.status <> 'cancelled')
      and not exists (select 1 from public.job_cards c where c.order_line_id = b.order_line_id and c.work_centre_id = r.work_centre_id
                        and c.kind = 'make' and c.status <> 'cancelled')
    order by b.order_line_id, r.seq
  loop
    insert into public.job_cards (number, order_id, order_line_id, bom_id, route_step_id, work_centre_id, plant_id, seq,
                                  description, note, qty, planned_start, due_date)
    values (public.next_document_number('job_card'), s.order_id, s.order_line_id, s.bom_id, s.step_id, s.work_centre_id,
            s.plant_id, s.seq, s.description, s.note, greatest(s.qty, 1),
            s.start_date + ceil(s.before_days)::int,
            s.start_date + ceil(s.before_days + greatest(s.planned_days, 1))::int)
    returning id into v_card;
    v_n := v_n + 1;
  end loop;
  for s in select distinct bom_id from public.job_cards where order_id = p_order and status <> 'cancelled' loop
    perform public.os_cards_refresh_bom(s.bom_id);
  end loop;
  return v_n;
end;
$$;

-- Close a time log: minutes, cost, pieces onto the card (service only)
create or replace function public.os_log_close(p_log uuid, p_pieces numeric, p_end timestamptz default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  t public.job_time_logs;
  c public.job_cards;
  v_room numeric;
  v_end timestamptz := coalesce(p_end, now());
  v_rate numeric;
  v_min numeric;
begin
  select * into t from public.job_time_logs where id = p_log for update;
  if not found or t.ended_at is not null then raise exception 'This work is already stopped'; end if;
  select * into c from public.job_cards where id = t.job_card_id for update;
  if coalesce(p_pieces, 0) < 0 then raise exception 'Pieces cannot be less than 0'; end if;
  v_room := case when c.kind = 'rework' then c.qty else public.os_card_available(c.id) end - c.done_qty;
  if coalesce(p_pieces, 0) > greatest(v_room, 0) then
    raise exception 'Only % more piece(s) can be finished on this card', trim_scale(round(greatest(v_room, 0), 3));
  end if;
  v_rate := public.os_worker_hour_cost(t.worker_id);
  v_min := round(extract(epoch from (greatest(v_end, t.started_at) - t.started_at)) / 60.0, 1);
  update public.job_time_logs set ended_at = greatest(v_end, t.started_at), minutes = v_min, pieces = coalesce(p_pieces, 0),
         hour_cost = v_rate, cost = round(v_min / 60.0 * v_rate, 2)
  where id = t.id;
  if coalesce(p_pieces, 0) > 0 then
    update public.job_cards set done_qty = done_qty + p_pieces where id = c.id;
    -- Reworked pieces go back to the card they failed on
    if c.kind = 'rework' and c.parent_card_id is not null then
      update public.job_cards set passed_qty = passed_qty + p_pieces where id = c.parent_card_id;
      perform public.os_cards_refresh_bom((select bom_id from public.job_cards where id = c.parent_card_id));
    end if;
  end if;
  perform public.os_card_refresh(c.id);
  perform public.os_cards_refresh_bom(c.bom_id);
end;
$$;

-- Start work on a card (service only). A worker works on one card at a time: any other open work is paused.
create or replace function public.os_log_start(p_card uuid, p_worker uuid, p_via text, p_kiosk uuid default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  c public.job_cards;
  t public.job_time_logs;
  v_id uuid;
  v_avail numeric;
  r public.order_route_steps;
begin
  select * into c from public.job_cards where id = p_card;
  if not found or c.status = 'cancelled' then raise exception 'Job card not found'; end if;
  if c.status = 'done' then raise exception 'This job card is finished'; end if;
  v_avail := case when c.kind = 'rework' then c.qty else public.os_card_available(c.id) end;
  if v_avail <= c.done_qty then
    r := public.os_card_prev_step(c.id);
    raise exception 'Waiting for %: % of % piece(s) ready',
      coalesce((select name from public.work_centres where id = r.work_centre_id), 'the step before'), trim_scale(round(v_avail, 3)), trim_scale(round(c.qty, 3));
  end if;
  select * into t from public.job_time_logs where worker_id = p_worker and ended_at is null;
  if found then
    if t.job_card_id = c.id then return t.id; end if;
    perform public.os_log_close(t.id, 0);
  end if;
  insert into public.job_time_logs (job_card_id, worker_id, via, kiosk_id, created_by)
  values (c.id, p_worker, p_via, p_kiosk, auth.uid()) returning id into v_id;
  update public.job_cards set started_at = coalesce(started_at, now()) where id = c.id;
  perform public.os_card_refresh(c.id);
  return v_id;
end;
$$;

revoke all on function public.os_worker_hour_cost(uuid), public.os_card_needs_check(uuid), public.os_card_checklist(uuid),
  public.os_card_good(uuid), public.os_card_prev_step(uuid), public.os_card_available(uuid), public.os_card_refresh(uuid),
  public.os_cards_refresh_bom(uuid), public.os_cards_plan(uuid), public.os_log_close(uuid, numeric, timestamptz),
  public.os_log_start(uuid, uuid, text, uuid) from public, anon, authenticated;
grant execute on function public.os_worker_hour_cost(uuid), public.os_card_needs_check(uuid), public.os_card_checklist(uuid),
  public.os_card_good(uuid), public.os_card_prev_step(uuid), public.os_card_available(uuid), public.os_card_refresh(uuid),
  public.os_cards_refresh_bom(uuid), public.os_cards_plan(uuid), public.os_log_close(uuid, numeric, timestamptz),
  public.os_log_start(uuid, uuid, text, uuid) to service_role;

-- Orders: cards when the materials lists lock; stop everything when the order is cancelled
create or replace function public.os_trg_order_cards()
returns trigger language plpgsql security definer set search_path = public as $$
declare t record;
begin
  if new.status = 'cancelled' and old.status is distinct from 'cancelled' then
    for t in select l.id from public.job_time_logs l join public.job_cards c on c.id = l.job_card_id
             where c.order_id = new.id and l.ended_at is null loop
      update public.job_time_logs set ended_at = now(),
             minutes = round(extract(epoch from now() - started_at) / 60.0, 1), via = 'system', note = 'Order cancelled'
      where id = t.id;
    end loop;
    update public.job_cards set status = 'cancelled', cancelled_at = now(), cancel_reason = 'Order cancelled'
    where order_id = new.id and status <> 'done' and status <> 'cancelled';
  elsif new.bom_status = 'locked' and old.bom_status is distinct from 'locked' then
    perform public.os_cards_plan(new.id);
  end if;
  return new;
end;
$$;
drop trigger if exists os_order_cards on public.orders;
create trigger os_order_cards after update of bom_status, status on public.orders
  for each row execute function public.os_trg_order_cards();

-- Outside work coming back makes the next in-house card ready
create or replace function public.os_trg_jw_line_cards()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.kind = 'pieces' and new.need_id is not null
     and (new.qty_back, new.qty_rejected) is distinct from (old.qty_back, old.qty_rejected) then
    perform public.os_cards_refresh_bom((select bom_id from public.job_work_needs where id = new.need_id));
  end if;
  return new;
end;
$$;
drop trigger if exists os_jw_line_cards on public.job_work_challan_lines;
create trigger os_jw_line_cards after update of qty_back, qty_rejected on public.job_work_challan_lines
  for each row execute function public.os_trg_jw_line_cards();

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. The worker tablet (service only, called by the server route with the tablet's secret link)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_kiosk_find(p_token text)
returns public.production_kiosks language plpgsql security definer set search_path = public, extensions as $$
declare k public.production_kiosks;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{48}$' then return null; end if;
  select * into k from public.production_kiosks where token_hash = encode(digest(p_token, 'sha256'), 'hex') and is_active;
  if not found then return null; end if;
  update public.production_kiosks set last_seen_at = now() where id = k.id and (last_seen_at is null or last_seen_at < now() - interval '1 minute');
  return k;
end;
$$;

-- The worker behind a badge; wrong badges are counted and lock the tablet for 10 minutes after 10 tries
create or replace function public.os_kiosk_worker(p_kiosk uuid, p_badge text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  k public.production_kiosks;
  v uuid;
begin
  select * into k from public.production_kiosks where id = p_kiosk for update;
  if k.bad_badges >= 10 and k.bad_badges_since > now() - interval '10 minutes' then
    raise exception 'Too many wrong badges. Wait 10 minutes.';
  end if;
  select b.profile_id into v from public.worker_badges b join public.profiles p on p.id = b.profile_id
  where b.code = upper(btrim(coalesce(p_badge, ''))) and b.is_active and coalesce(p.is_active, true);
  if v is null then
    update public.production_kiosks set bad_badges = case when bad_badges_since > now() - interval '10 minutes' then bad_badges + 1 else 1 end,
           bad_badges_since = case when bad_badges_since > now() - interval '10 minutes' then bad_badges_since else now() end
    where id = p_kiosk;
    return null;
  end if;
  update public.production_kiosks set bad_badges = 0 where id = p_kiosk and bad_badges > 0;
  return v;
end;
$$;

create or replace function public.os_kiosk_card_json(p_card uuid, p_worker uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'id', c.id, 'number', c.number, 'kind', c.kind, 'order_number', o.number, 'description', c.description, 'note', c.note,
    'step', w.name, 'qty', c.qty, 'done', c.done_qty, 'available', public.os_card_available(c.id), 'status', c.status,
    'due_date', c.due_date, 'late', c.due_date < current_date and c.status <> 'done', 'mine', c.assigned_to = p_worker,
    'priority', c.priority,
    'waiting_for', case when c.status = 'waiting' then (select w2.name from public.work_centres w2
                        where w2.id = (public.os_card_prev_step(c.id)).work_centre_id) end,
    'working', (select coalesce(jsonb_agg(split_part(p.full_name, ' ', 1)), '[]') from public.job_time_logs t
                join public.profiles p on p.id = t.worker_id where t.job_card_id = c.id and t.ended_at is null))
  from public.job_cards c
  join public.work_centres w on w.id = c.work_centre_id
  left join public.orders o on o.id = c.order_id
  where c.id = p_card;
$$;

-- What the tablet shows. Without a badge: only the tablet's name and language.
create or replace function public.os_kiosk_view(p_token text, p_badge text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.production_kiosks;
  v_worker uuid;
  v_open public.job_time_logs;
  v_name text;
begin
  k := public.os_kiosk_find(p_token);
  if k.id is null then return null; end if;
  if p_badge is null or btrim(p_badge) = '' then
    return jsonb_build_object('kiosk', jsonb_build_object('name', k.name, 'lang', k.lang,
      'idle', coalesce((select (value #>> '{}')::int from public.os_settings where key = 'production.kiosk_idle_seconds'), 30),
      'centres', (select coalesce(jsonb_agg(w.name order by w.sort), '[]') from public.work_centres w where w.id = any (k.work_centre_ids))));
  end if;
  v_worker := public.os_kiosk_worker(k.id, p_badge);
  if v_worker is null then raise exception 'Badge not recognised'; end if;
  select full_name into v_name from public.profiles where id = v_worker;
  select * into v_open from public.job_time_logs where worker_id = v_worker and ended_at is null;
  return jsonb_build_object(
    'kiosk', jsonb_build_object('name', k.name, 'lang', k.lang),
    'worker', jsonb_build_object('name', v_name),
    'open', case when v_open.id is not null then public.os_kiosk_card_json(v_open.job_card_id, v_worker)
                 || jsonb_build_object('since', v_open.started_at) end,
    'cards', (select coalesce(jsonb_agg(public.os_kiosk_card_json(c.id, v_worker)
                     order by (c.assigned_to = v_worker) desc nulls last, (c.status = 'waiting'), c.priority desc, c.due_date nulls last, c.number), '[]')
              from public.job_cards c
              where c.work_centre_id = any (k.work_centre_ids) and c.status in ('waiting', 'ready', 'in_progress')
                and (k.plant_id is null or c.plant_id is null or c.plant_id = k.plant_id)),
    'today', jsonb_build_object(
      'minutes', (select coalesce(round(sum(coalesce(t.minutes, extract(epoch from now() - t.started_at) / 60.0))), 0)
                  from public.job_time_logs t where t.worker_id = v_worker and t.started_at >= current_date),
      'pieces', (select coalesce(sum(t.pieces), 0) from public.job_time_logs t where t.worker_id = v_worker and t.started_at >= current_date)));
end;
$$;

-- Tablet actions: start | stop | material | problem
create or replace function public.os_kiosk_act(p_token text, p_badge text, p_action text, p jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.production_kiosks;
  v_worker uuid;
  c public.job_cards;
  t public.job_time_logs;
  v_id uuid;
  v_pieces numeric;
begin
  k := public.os_kiosk_find(p_token);
  if k.id is null then raise exception 'This tablet is not set up. Ask the supervisor.'; end if;
  v_worker := public.os_kiosk_worker(k.id, p_badge);
  if v_worker is null then raise exception 'Badge not recognised'; end if;
  if nullif(p->>'card_id', '') is not null then
    select * into c from public.job_cards where id = (p->>'card_id')::uuid;
    if not found or not (c.work_centre_id = any (k.work_centre_ids)) then raise exception 'This job card is not for this tablet'; end if;
  end if;
  if p_action = 'start' then
    if c.id is null then raise exception 'Pick a job card'; end if;
    v_id := public.os_log_start(c.id, v_worker, 'tablet', k.id);
    return jsonb_build_object('log_id', v_id);
  elsif p_action = 'stop' then
    select * into t from public.job_time_logs where worker_id = v_worker and ended_at is null;
    if not found then raise exception 'You are not working on a card'; end if;
    v_pieces := coalesce(nullif(p->>'pieces', '')::numeric, 0);
    perform public.os_log_close(t.id, v_pieces);
    return jsonb_build_object('ok', true);
  elsif p_action = 'material' then
    if nullif(btrim(p->>'description'), '') is null then raise exception 'Say what material you need'; end if;
    if (select count(*) from public.material_requests where kiosk_id = k.id and created_at > now() - interval '1 hour') >= 30 then
      raise exception 'Too many requests from this tablet. Ask the supervisor.';
    end if;
    insert into public.material_requests (job_card_id, order_id, work_centre_id, description, qty, unit, note, requested_by, kiosk_id)
    values (c.id, c.order_id, coalesce(c.work_centre_id, k.work_centre_ids[1]), left(btrim(p->>'description'), 300),
            nullif(p->>'qty', '')::numeric, left(nullif(btrim(p->>'unit'), ''), 20), left(nullif(btrim(p->>'note'), ''), 500), v_worker, k.id)
    returning id into v_id;
    perform public.os_notify('production.material_request', 'Material asked for: ' || left(btrim(p->>'description'), 80),
      (select full_name from public.profiles where id = v_worker) || ' at ' || k.name || coalesce(' · ' || c.number, ''),
      '/stores/issue', null, 'material_request', v_id);
    return jsonb_build_object('id', v_id);
  elsif p_action = 'problem' then
    if coalesce(p->>'kind', '') not in ('machine', 'defect', 'drawing', 'material', 'other') then raise exception 'Pick what the problem is'; end if;
    if (select count(*) from public.production_problems where kiosk_id = k.id and created_at > now() - interval '1 hour') >= 20 then
      raise exception 'Too many problems reported from this tablet. Ask the supervisor.';
    end if;
    insert into public.production_problems (kind, job_card_id, work_centre_id, kiosk_id, note, reported_by)
    values (p->>'kind', c.id, coalesce(c.work_centre_id, k.work_centre_ids[1]), k.id, left(nullif(btrim(p->>'note'), ''), 500), v_worker)
    returning id into v_id;
    perform public.os_notify('production.problem',
      case p->>'kind' when 'machine' then 'Machine down' when 'defect' then 'Defect found' when 'drawing' then 'Drawing not clear'
                      when 'material' then 'Material problem' else 'Problem' end || ' at ' || k.name,
      (select full_name from public.profiles where id = v_worker) || coalesce(' · ' || c.number, '') || coalesce(' · ' || left(btrim(p->>'note'), 120), ''),
      '/production/floor', null, 'production_problem', v_id);
    return jsonb_build_object('id', v_id);
  end if;
  raise exception 'Unknown action';
end;
$$;

-- A photo of a problem, from the tablet
create or replace function public.os_kiosk_file_begin(p_token text, p_badge text, p_problem uuid, p_filename text, p_mime text, p_size bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.production_kiosks;
  v_worker uuid;
  a public.attachments;
  safe text := regexp_replace(coalesce(nullif(trim(p_filename), ''), 'photo'), '[^A-Za-z0-9._-]+', '-', 'g');
begin
  k := public.os_kiosk_find(p_token);
  if k.id is null then raise exception 'This tablet is not set up. Ask the supervisor.'; end if;
  v_worker := public.os_kiosk_worker(k.id, p_badge);
  if v_worker is null then raise exception 'Badge not recognised'; end if;
  if not exists (select 1 from public.production_problems where id = p_problem and kiosk_id = k.id and reported_by = v_worker
                   and created_at > now() - interval '1 hour') then
    raise exception 'File not found';
  end if;
  if p_size is null or p_size > 15 * 1024 * 1024 then raise exception 'Files can be at most 15 MB'; end if;
  if coalesce(p_mime, '') !~ '^image/(jpeg|png|webp|heic|heif)$' then raise exception 'Upload a photo'; end if;
  if (select count(*) from public.attachments where entity_type = 'production_problem' and entity_id = p_problem) >= 3 then
    raise exception 'Too many photos';
  end if;
  insert into public.attachments (entity_type, entity_id, path, filename, mime_type, size_bytes, label, version, status, uploaded_by)
  values ('production_problem', p_problem, 'production_problem/' || p_problem || '/' || gen_random_uuid() || '-' || left(safe, 100),
          p_filename, p_mime, p_size, 'Photo from the floor', 1, 'pending', v_worker)
  returning * into a;
  return jsonb_build_object('id', a.id, 'bucket', a.bucket, 'path', a.path);
end;
$$;

create or replace function public.os_kiosk_file_done(p_token text, p_badge text, p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  k public.production_kiosks;
  v_worker uuid;
begin
  k := public.os_kiosk_find(p_token);
  if k.id is null then raise exception 'This tablet is not set up. Ask the supervisor.'; end if;
  v_worker := public.os_kiosk_worker(k.id, p_badge);
  update public.attachments set status = 'ready'
  where id = p_id and entity_type = 'production_problem' and uploaded_by = v_worker and status = 'pending';
  if not found then raise exception 'File not found'; end if;
end;
$$;

revoke all on function public.os_kiosk_find(text), public.os_kiosk_worker(uuid, text), public.os_kiosk_card_json(uuid, uuid),
  public.os_kiosk_view(text, text), public.os_kiosk_act(text, text, text, jsonb),
  public.os_kiosk_file_begin(text, text, uuid, text, text, bigint), public.os_kiosk_file_done(text, text, uuid) from public, anon, authenticated;
grant execute on function public.os_kiosk_find(text), public.os_kiosk_worker(uuid, text), public.os_kiosk_card_json(uuid, uuid),
  public.os_kiosk_view(text, text), public.os_kiosk_act(text, text, text, jsonb),
  public.os_kiosk_file_begin(text, text, uuid, text, text, bigint), public.os_kiosk_file_done(text, text, uuid) to service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. Supervisors, QC and the Factory Manager (from the web)
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_job_card_update(p_card uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare c public.job_cards;
begin
  if not public.os_floor_runner() then raise exception 'Only supervisors can change job cards' using errcode = '42501'; end if;
  select * into c from public.job_cards where id = p_card for update;
  if not found or c.status = 'cancelled' then raise exception 'Job card not found'; end if;
  update public.job_cards set
    assigned_to = case when p ? 'assigned_to' then nullif(p->>'assigned_to', '')::uuid else assigned_to end,
    priority = case when p ? 'priority' then coalesce(nullif(p->>'priority', '')::int, 0) else priority end,
    note = case when p ? 'note' then nullif(btrim(p->>'note'), '') else note end,
    due_date = case when p ? 'due_date' then coalesce(nullif(p->>'due_date', '')::date, due_date) else due_date end
  where id = c.id;
end;
$$;

-- Record work for a worker without the tablet: start, stop, or add finished work with minutes
create or replace function public.os_job_card_record(p_card uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  c public.job_cards;
  t public.job_time_logs;
  v_worker uuid := nullif(p->>'worker_id', '')::uuid;
  v_min numeric := nullif(p->>'minutes', '')::numeric;
  v_log uuid;
begin
  if not public.os_floor_runner() then raise exception 'Only supervisors can record work' using errcode = '42501'; end if;
  select * into c from public.job_cards where id = p_card;
  if not found or c.status = 'cancelled' then raise exception 'Job card not found'; end if;
  if v_worker is null then raise exception 'Pick the worker'; end if;
  if p->>'action' = 'start' then
    perform public.os_log_start(c.id, v_worker, 'supervisor');
  elsif p->>'action' = 'stop' then
    select * into t from public.job_time_logs where worker_id = v_worker and job_card_id = c.id and ended_at is null;
    if not found then raise exception 'This worker is not working on this card'; end if;
    perform public.os_log_close(t.id, coalesce(nullif(p->>'pieces', '')::numeric, 0));
  elsif p->>'action' = 'add' then
    if v_min is null or v_min <= 0 or v_min > 16 * 60 then raise exception 'Enter the minutes worked (up to 16 hours)'; end if;
    if exists (select 1 from public.job_time_logs where worker_id = v_worker and ended_at is null) then
      raise exception 'Stop this worker''s running work first';
    end if;
    insert into public.job_time_logs (job_card_id, worker_id, started_at, via, created_by, note)
    values (c.id, v_worker, now() - make_interval(mins => v_min::int), 'supervisor', auth.uid(), nullif(btrim(p->>'note'), ''))
    returning id into v_log;
    perform public.os_log_close(v_log, coalesce(nullif(p->>'pieces', '')::numeric, 0));
  else
    raise exception 'Unknown action';
  end if;
end;
$$;

-- Scrap from the floor, or a reusable offcut back to the store (as its own batch)
create or replace function public.os_job_card_scrap(p_card uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  c public.job_cards;
  m public.cost_materials;
  v_item uuid := nullif(p->>'item_id', '')::uuid;
  v_lot uuid := nullif(p->>'lot_id', '')::uuid;
  v_qty numeric := nullif(p->>'qty', '')::numeric;
  v_wip uuid;
  v_new uuid;
begin
  if not public.os_floor_runner() then raise exception 'Only supervisors can record scrap' using errcode = '42501'; end if;
  select * into c from public.job_cards where id = p_card;
  if not found or c.order_id is null then raise exception 'Job card not found'; end if;
  select * into m from public.cost_materials where id = v_item;
  if not found then raise exception 'Pick the material'; end if;
  if v_qty is null or v_qty <= 0 then raise exception 'Enter the quantity'; end if;
  v_wip := public.os_plant_location(c.plant_id, 'wip');
  if p->>'kind' = 'scrap' then
    perform public.os_stock_move(v_item, v_lot, v_qty, v_wip, public.os_location('SCRAP'), 'scrap', null, c.order_id,
                                 'job_card', c.id, coalesce(nullif(btrim(p->>'note'), ''), 'Scrap from ' || c.number));
  elsif p->>'kind' = 'offcut' then
    insert into public.stock_lots (item_id, finish_option_id, lot_no, note)
    values (v_item, (select finish_option_id from public.stock_lots where id = v_lot),
            'OFFCUT-' || to_char(now(), 'YYMMDD') || '-' || substr(md5(random()::text), 1, 4), 'Offcut from ' || c.number)
    returning id into v_new;
    -- Out of the factory floor on the source batch, into the store as its own offcut batch
    perform public.os_stock_move(v_item, v_lot, v_qty, v_wip, public.os_location('ADJUST'), 'offcut', null, c.order_id,
                                 'job_card', c.id, coalesce(nullif(btrim(p->>'note'), ''), 'Offcut from ' || c.number));
    perform public.os_stock_move(v_item, v_new, v_qty, public.os_location('ADJUST'), public.os_plant_location(c.plant_id, 'store'),
                                 'offcut', null, null, 'job_card', c.id, 'Offcut from ' || c.number);
  else
    raise exception 'Pick scrap or offcut';
  end if;
  perform public.os_order_event(c.order_id, 'scrap', trim_scale(round(v_qty, 3)) || ' ' || m.unit || ' ' || m.name ||
    case p->>'kind' when 'scrap' then ' scrapped' else ' back to the store as an offcut' end || ' (' || c.number || ')');
end;
$$;

-- A quality check of finished pieces. Failed pieces wait for the Factory Manager.
create or replace function public.os_qc_inspect(p_card uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  c public.job_cards;
  v_checked numeric := nullif(p->>'qty_checked', '')::numeric;
  v_failed numeric := coalesce(nullif(p->>'qty_failed', '')::numeric, 0);
  v_open numeric;
  v_id uuid;
  v_req uuid;
  v_any_bad boolean;
begin
  if not public.os_qc_inspector() then raise exception 'Only QC can check pieces' using errcode = '42501'; end if;
  select * into c from public.job_cards where id = p_card for update;
  if not found or c.status = 'cancelled' then raise exception 'Job card not found'; end if;
  v_open := c.done_qty - coalesce((select sum(qty_checked) from public.qc_inspections where job_card_id = c.id), 0);
  if v_checked is null or v_checked <= 0 then raise exception 'Enter how many pieces you checked'; end if;
  if v_checked > v_open then raise exception 'Only % finished piece(s) are waiting for a check', trim_scale(round(greatest(v_open, 0), 3)); end if;
  if v_failed < 0 or v_failed > v_checked then raise exception 'Failed pieces must be between 0 and the pieces checked'; end if;
  select exists (select 1 from jsonb_array_elements(coalesce(p->'results', '[]')) r where (r->>'ok')::boolean is false) into v_any_bad;
  if v_any_bad and v_failed = 0 then raise exception 'A check item failed: enter how many pieces failed'; end if;
  if v_failed > 0 and nullif(btrim(p->>'cause'), '') is null then raise exception 'Say why the pieces failed'; end if;
  insert into public.qc_inspections (job_card_id, checklist_id, qty_checked, qty_passed, qty_failed, results, cause, note, inspected_by)
  values (c.id, coalesce(nullif(p->>'checklist_id', '')::uuid, public.os_card_checklist(c.id)), v_checked, v_checked - v_failed, v_failed,
          coalesce(p->'results', '[]'), nullif(btrim(p->>'cause'), ''), nullif(btrim(p->>'note'), ''), auth.uid())
  returning id into v_id;
  update public.job_cards set passed_qty = passed_qty + (v_checked - v_failed), failed_qty = failed_qty + v_failed where id = c.id;
  if v_failed > 0 then
    insert into public.rework_requests (inspection_id, job_card_id, order_id, qty, cause)
    values (v_id, c.id, c.order_id, v_failed, btrim(p->>'cause')) returning id into v_req;
    perform public.os_notify('production.rework_to_approve', trim_scale(round(v_failed, 3)) || ' piece(s) failed at ' ||
      (select name from public.work_centres where id = c.work_centre_id),
      c.number || ' · ' || coalesce((select number from public.orders where id = c.order_id), '') || ' · ' || btrim(p->>'cause'),
      '/production/rework', null, 'rework_request', v_req);
  end if;
  perform public.os_cards_refresh_bom(c.bom_id);
  return v_id;
end;
$$;

-- The Factory Manager decides failed pieces: rework (a new card), scrap, or use as is
create or replace function public.os_rework_decide(p_req uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  r public.rework_requests;
  c public.job_cards;
  v_card uuid;
  v_centre uuid;
  v_note text := nullif(btrim(p->>'note'), '');
begin
  if not public.os_floor_approver() then raise exception 'Only the Factory Manager can decide failed pieces' using errcode = '42501'; end if;
  select * into r from public.rework_requests where id = p_req for update;
  if not found or r.status <> 'to_approve' then raise exception 'Already decided'; end if;
  select * into c from public.job_cards where id = r.job_card_id;
  if p->>'decision' = 'rework' then
    v_centre := coalesce(nullif(p->>'work_centre_id', '')::uuid, c.work_centre_id);
    insert into public.job_cards (number, kind, order_id, order_line_id, bom_id, parent_card_id, rework_id, work_centre_id, plant_id,
                                  seq, description, note, qty, status, priority, planned_start, due_date, created_by)
    values (public.next_document_number('job_card'), 'rework', c.order_id, c.order_line_id, c.bom_id, c.id, r.id, v_centre, c.plant_id,
            c.seq, 'Rework: ' || c.description, coalesce(v_note, r.cause), r.qty, 'ready', greatest(c.priority, 1),
            current_date, current_date + 1, auth.uid())
    returning id into v_card;
    update public.rework_requests set status = 'rework', rework_card_id = v_card where id = r.id;
  elsif p->>'decision' = 'use_as_is' then
    if v_note is null then raise exception 'Say why the pieces can be used as they are'; end if;
    update public.job_cards set passed_qty = passed_qty + r.qty where id = c.id;
    update public.rework_requests set status = 'use_as_is' where id = r.id;
  elsif p->>'decision' = 'scrap' then
    if v_note is null then raise exception 'Say why the pieces are scrapped'; end if;
    update public.rework_requests set status = 'scrap' where id = r.id;
    perform public.os_notify('production.scrapped', trim_scale(round(r.qty, 3)) || ' piece(s) scrapped on ' ||
      coalesce((select number from public.orders where id = c.order_id), c.number),
      c.description || ' · ' || v_note || '. They have to be made again.', '/orders/' || c.order_id, null, 'order', c.order_id);
  else
    raise exception 'Pick rework, scrap or use as is';
  end if;
  update public.rework_requests set decided_by = auth.uid(), decided_at = now(), decision_note = v_note where id = r.id;
  if c.order_id is not null then
    perform public.os_order_event(c.order_id, 'rework', trim_scale(round(r.qty, 3)) || ' failed piece(s) of ' || c.description || ': ' ||
      case p->>'decision' when 'rework' then 'sent for rework' when 'scrap' then 'scrapped' else 'used as they are' end);
  end if;
  perform public.os_cards_refresh_bom(c.bom_id);
  return v_card;
end;
$$;

create or replace function public.os_material_request_add(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  c public.job_cards;
  v_id uuid;
begin
  if not public.os_floor_runner() then raise exception 'Only supervisors can ask for material here' using errcode = '42501'; end if;
  if nullif(p->>'job_card_id', '') is not null then select * into c from public.job_cards where id = (p->>'job_card_id')::uuid; end if;
  if nullif(btrim(p->>'description'), '') is null and nullif(p->>'item_id', '') is null then raise exception 'Say what material you need'; end if;
  insert into public.material_requests (job_card_id, order_id, work_centre_id, item_id, description, qty, unit, note, requested_by)
  values (c.id, c.order_id, c.work_centre_id, nullif(p->>'item_id', '')::uuid,
          coalesce(nullif(btrim(p->>'description'), ''), (select name from public.cost_materials where id = (p->>'item_id')::uuid)),
          nullif(p->>'qty', '')::numeric, nullif(btrim(p->>'unit'), ''), nullif(btrim(p->>'note'), ''), auth.uid())
  returning id into v_id;
  perform public.os_notify('production.material_request', 'Material asked for', coalesce(c.number || ' · ', '') ||
    coalesce(nullif(btrim(p->>'description'), ''), ''), '/stores/issue', null, 'material_request', v_id);
  return v_id;
end;
$$;

create or replace function public.os_material_request_close(p_id uuid, p_status text, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.os_stock_handler() or public.os_floor_runner()) then
    raise exception 'Only the stores or supervisors can close material requests' using errcode = '42501';
  end if;
  if p_status not in ('done', 'cancelled') then raise exception 'Pick done or cancelled'; end if;
  update public.material_requests set status = p_status, closed_by = auth.uid(), closed_at = now(), close_note = nullif(btrim(p_note), '')
  where id = p_id and status = 'open';
  if not found then raise exception 'Already closed'; end if;
end;
$$;

create or replace function public.os_problem_close(p_id uuid, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_floor_runner() then raise exception 'Only supervisors can close problems' using errcode = '42501'; end if;
  update public.production_problems set status = 'closed', closed_by = auth.uid(), closed_at = now(), close_note = nullif(btrim(p_note), '')
  where id = p_id and status = 'open';
  if not found then raise exception 'Already closed'; end if;
end;
$$;

-- Tablets: the Factory Manager sets them up and opens each one with its own secret link
create or replace function public.os_kiosk_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid;
begin
  if not public.os_floor_approver() then raise exception 'Only the Factory Manager can set up tablets' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Give the tablet a name'; end if;
  if coalesce(jsonb_array_length(p->'work_centre_ids'), 0) = 0 then raise exception 'Pick at least one work centre'; end if;
  if v_id is null then
    insert into public.production_kiosks (name, plant_id, work_centre_ids, lang, created_by)
    values (btrim(p->>'name'), nullif(p->>'plant_id', '')::uuid,
            array(select x::uuid from jsonb_array_elements_text(p->'work_centre_ids') x), coalesce(nullif(p->>'lang', ''), 'hi'), auth.uid())
    returning id into v_id;
  else
    update public.production_kiosks set name = btrim(p->>'name'), plant_id = nullif(p->>'plant_id', '')::uuid,
           work_centre_ids = array(select x::uuid from jsonb_array_elements_text(p->'work_centre_ids') x),
           lang = coalesce(nullif(p->>'lang', ''), lang), is_active = coalesce((p->>'is_active')::boolean, is_active)
    where id = v_id;
    if not found then raise exception 'Tablet not found'; end if;
  end if;
  return v_id;
end;
$$;

-- A new secret link for a tablet (the old one stops working)
create or replace function public.os_kiosk_link(p_id uuid)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_token text := encode(gen_random_bytes(24), 'hex');
begin
  if not public.os_floor_approver() then raise exception 'Only the Factory Manager can set up tablets' using errcode = '42501'; end if;
  update public.production_kiosks set token_hash = encode(digest(v_token, 'sha256'), 'hex'), bad_badges = 0 where id = p_id and is_active;
  if not found then raise exception 'Tablet not found'; end if;
  return v_token;
end;
$$;

-- Badges: a new code each time (a lost badge stops working)
create or replace function public.os_badge_issue(p_worker uuid)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare
  v_code text;
  v_alpha text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  i int;
begin
  if not public.os_badge_manager() then raise exception 'Only the Factory Manager or HR can give badges' using errcode = '42501'; end if;
  if not exists (select 1 from public.profiles where id = p_worker) then raise exception 'Person not found'; end if;
  loop
    v_code := '';
    for i in 1..10 loop v_code := v_code || substr(v_alpha, 1 + (get_byte(gen_random_bytes(1), 0) % 32), 1); end loop;
    exit when not exists (select 1 from public.worker_badges where code = v_code);
  end loop;
  insert into public.worker_badges (profile_id, code, issued_by) values (p_worker, v_code, auth.uid())
  on conflict (profile_id) do update set code = excluded.code, issued_at = now(), issued_by = excluded.issued_by, is_active = true;
  return v_code;
end;
$$;

create or replace function public.os_badge_stop(p_worker uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_badge_manager() then raise exception 'Only the Factory Manager or HR can stop badges' using errcode = '42501'; end if;
  update public.worker_badges set is_active = false where profile_id = p_worker;
end;
$$;

-- People for the floor pickers; badge codes only for those who print badges
create or replace function public.os_floor_workers(p_q text default null)
returns table (id uuid, full_name text, employee_id text, job_title text, department text, branch text, has_badge boolean,
               badge_code text, badge_issued_at timestamptz)
language sql stable security definer set search_path = public as $$
  select p.id, p.full_name, p.employee_id::text, p.job_title, p.department, p.branch, b.is_active is true,
         case when public.os_badge_manager() and b.is_active then b.code end, b.issued_at
  from public.profiles p left join public.worker_badges b on b.profile_id = p.id
  where (public.os_floor_runner() or public.os_badge_manager())
    and coalesce(p.is_active, true) and p.date_of_leaving is null
    and (p_q is null or btrim(p_q) = '' or p.full_name ilike '%' || btrim(p_q) || '%' or p.employee_id::text ilike '%' || btrim(p_q) || '%'
         or p.department ilike '%' || btrim(p_q) || '%')
  order by (b.is_active is true) desc, p.full_name
  limit 300;
$$;

-- Checklists (the Production Engineer)
create or replace function public.os_checklist_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
  x jsonb;
  v_n int := 0;
begin
  if not public.os_qc_editor() then raise exception 'Only the Production Engineer or QC can change checklists' using errcode = '42501'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Give the checklist a name'; end if;
  if nullif(p->>'work_centre_id', '') is null then raise exception 'Pick the work centre'; end if;
  if v_id is null then
    insert into public.qc_checklists (name, work_centre_id, category_id, is_active, note)
    values (btrim(p->>'name'), (p->>'work_centre_id')::uuid, nullif(p->>'category_id', '')::uuid,
            coalesce((p->>'is_active')::boolean, true), nullif(btrim(p->>'note'), ''))
    returning id into v_id;
  else
    update public.qc_checklists set name = btrim(p->>'name'), work_centre_id = (p->>'work_centre_id')::uuid,
           category_id = nullif(p->>'category_id', '')::uuid, is_active = coalesce((p->>'is_active')::boolean, is_active),
           note = nullif(btrim(p->>'note'), '')
    where id = v_id;
    if not found then raise exception 'Checklist not found'; end if;
  end if;
  if p ? 'items' then
    delete from public.qc_checklist_items where checklist_id = v_id;
    for x in select * from jsonb_array_elements(p->'items') loop
      continue when nullif(btrim(x->>'label'), '') is null;
      v_n := v_n + 1;
      insert into public.qc_checklist_items (checklist_id, sort, label, kind, min_value, max_value, unit, required)
      values (v_id, v_n * 10, btrim(x->>'label'), coalesce(nullif(x->>'kind', ''), 'pass'), nullif(x->>'min_value', '')::numeric,
              nullif(x->>'max_value', '')::numeric, nullif(btrim(x->>'unit'), ''), coalesce((x->>'required')::boolean, true));
    end loop;
  end if;
  return v_id;
end;
$$;

-- Daily sweep: late cards, forgotten running work
create or replace function public.os_floor_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  c record;
  v_late int := 0;
  v_closed int := 0;
  v_max numeric := coalesce((select (value #>> '{}')::numeric from public.os_settings where key = 'production.max_log_hours'), 12);
begin
  if auth.uid() is not null and not public.os_is_top_exec() then raise exception 'Not allowed' using errcode = '42501'; end if;
  for c in select t.id, t.started_at from public.job_time_logs t
           where t.ended_at is null and t.started_at < now() - make_interval(hours => v_max::int) loop
    perform public.os_log_close(c.id, 0, c.started_at + make_interval(hours => v_max::int));
    update public.job_time_logs set via = 'system', note = 'Left running: stopped by the system at ' || v_max || ' hours' where id = c.id;
    v_closed := v_closed + 1;
  end loop;
  for c in select j.id, j.number, j.description, j.due_date, w.name as centre, o.number as order_number
           from public.job_cards j join public.work_centres w on w.id = j.work_centre_id left join public.orders o on o.id = j.order_id
           where j.status in ('waiting', 'ready', 'in_progress') and j.due_date < current_date and j.late_notified_at is null loop
    perform public.os_notify('production.card_late', 'Late at ' || c.centre || ': ' || c.number,
      coalesce(c.order_number || ' · ', '') || c.description || ' · was due ' || to_char(c.due_date, 'DD Mon'),
      '/production/cards/' || c.id, null, 'job_card', c.id);
    update public.job_cards set late_notified_at = now() where id = c.id;
    v_late := v_late + 1;
  end loop;
  return jsonb_build_object('late', v_late, 'closed', v_closed);
end;
$$;

revoke all on function public.os_job_card_update(uuid, jsonb), public.os_job_card_record(uuid, jsonb), public.os_job_card_scrap(uuid, jsonb),
  public.os_qc_inspect(uuid, jsonb), public.os_rework_decide(uuid, jsonb), public.os_material_request_add(jsonb),
  public.os_material_request_close(uuid, text, text), public.os_problem_close(uuid, text), public.os_kiosk_save(jsonb),
  public.os_kiosk_link(uuid), public.os_badge_issue(uuid), public.os_badge_stop(uuid), public.os_floor_workers(text),
  public.os_checklist_save(jsonb), public.os_floor_sweep() from public, anon;
grant execute on function public.os_job_card_update(uuid, jsonb), public.os_job_card_record(uuid, jsonb), public.os_job_card_scrap(uuid, jsonb),
  public.os_qc_inspect(uuid, jsonb), public.os_rework_decide(uuid, jsonb), public.os_material_request_add(jsonb),
  public.os_material_request_close(uuid, text, text), public.os_problem_close(uuid, text), public.os_kiosk_save(jsonb),
  public.os_kiosk_link(uuid), public.os_badge_issue(uuid), public.os_badge_stop(uuid), public.os_floor_workers(text),
  public.os_checklist_save(jsonb), public.os_floor_sweep() to authenticated, service_role;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Lists the app reads
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace view public.job_card_list as
select c.id, c.number, c.kind, c.status, c.order_id, o.number as order_number, c.order_line_id, c.bom_id, c.route_step_id,
       c.parent_card_id, pc.number as parent_number, c.work_centre_id, w.code as work_centre_code, w.name as work_centre_name,
       c.plant_id, pl.code as plant_code, c.seq, c.description, c.note, c.qty, c.done_qty, c.passed_qty, c.failed_qty,
       public.os_card_available(c.id) as available_qty, public.os_card_good(c.id) as good_qty,
       public.os_card_needs_check(c.id) as needs_check,
       greatest(c.done_qty - coalesce((select sum(i.qty_checked) from public.qc_inspections i where i.job_card_id = c.id), 0), 0)
         * (case when public.os_card_needs_check(c.id) then 1 else 0 end) as to_check_qty,
       c.priority, c.assigned_to, ap.full_name as assigned_name, c.planned_start, c.due_date,
       (c.due_date < current_date and c.status in ('waiting', 'ready', 'in_progress')) as late,
       (select w2.name from public.work_centres w2 where w2.id = (public.os_card_prev_step(c.id)).work_centre_id) as prev_step_name,
       (select string_agg(p.full_name, ', ' order by t.started_at) from public.job_time_logs t join public.profiles p on p.id = t.worker_id
        where t.job_card_id = c.id and t.ended_at is null) as working_now,
       (select coalesce(sum(coalesce(t.minutes, extract(epoch from now() - t.started_at) / 60.0)), 0) from public.job_time_logs t
        where t.job_card_id = c.id) as minutes_total,
       c.started_at, c.finished_at, c.cancel_reason, c.created_at,
       public.os_floor_runner() as can_run, public.os_qc_inspector() as can_check
from public.job_cards c
join public.work_centres w on w.id = c.work_centre_id
left join public.orders o on o.id = c.order_id
left join public.plants pl on pl.id = c.plant_id
left join public.job_cards pc on pc.id = c.parent_card_id
left join public.profiles ap on ap.id = c.assigned_to
where public.os_floor_viewer() or (c.order_id is not null and public.os_order_visible(c.order_id) and public.os_bom_viewer());

create or replace view public.job_time_log_list as
select t.id, t.job_card_id, c.number as card_number, c.order_id, t.worker_id, p.full_name as worker_name, t.started_at, t.ended_at,
       coalesce(t.minutes, round(extract(epoch from now() - t.started_at) / 60.0, 1)) as minutes, t.pieces, t.via, t.note,
       k.name as kiosk_name,
       case when public.os_costing_viewer() or public.os_is_top_exec() then t.hour_cost end as hour_cost,
       case when public.os_costing_viewer() or public.os_is_top_exec() then t.cost end as cost
from public.job_time_logs t
join public.job_cards c on c.id = t.job_card_id
join public.profiles p on p.id = t.worker_id
left join public.production_kiosks k on k.id = t.kiosk_id
where public.os_floor_viewer();

create or replace view public.qc_checklist_list as
select k.id, k.name, k.work_centre_id, w.name as work_centre_name, k.category_id, pc.name as category_name, k.is_active, k.note,
       (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'label', i.label, 'kind', i.kind, 'min_value', i.min_value,
                 'max_value', i.max_value, 'unit', i.unit, 'required', i.required) order by i.sort), '[]')
        from public.qc_checklist_items i where i.checklist_id = k.id) as items,
       public.os_qc_editor() as can_edit
from public.qc_checklists k
join public.work_centres w on w.id = k.work_centre_id
left join public.product_categories pc on pc.id = k.category_id
where public.os_floor_viewer();

create or replace view public.qc_inspection_list as
select i.id, i.job_card_id, c.number as card_number, c.order_id, o.number as order_number, c.work_centre_id, w.name as work_centre_name,
       i.checklist_id, i.qty_checked, i.qty_passed, i.qty_failed, i.results, i.cause, i.note, i.inspected_by,
       p.full_name as inspected_by_name, i.created_at
from public.qc_inspections i
join public.job_cards c on c.id = i.job_card_id
join public.work_centres w on w.id = c.work_centre_id
left join public.orders o on o.id = c.order_id
left join public.profiles p on p.id = i.inspected_by
where public.os_floor_viewer();

create or replace view public.rework_request_list as
select r.id, r.job_card_id, c.number as card_number, c.description, c.work_centre_id, w.name as work_centre_name,
       r.order_id, o.number as order_number, r.qty, r.cause, r.status, r.decided_by, p.full_name as decided_by_name, r.decided_at,
       r.decision_note, r.rework_card_id, rc.number as rework_card_number, r.created_at, i.inspected_by,
       ip.full_name as inspected_by_name, public.os_floor_approver() as can_decide
from public.rework_requests r
join public.job_cards c on c.id = r.job_card_id
join public.work_centres w on w.id = c.work_centre_id
left join public.orders o on o.id = r.order_id
left join public.profiles p on p.id = r.decided_by
left join public.qc_inspections i on i.id = r.inspection_id
left join public.profiles ip on ip.id = i.inspected_by
left join public.job_cards rc on rc.id = r.rework_card_id
where public.os_floor_viewer();

create or replace view public.material_request_list as
select m.id, m.job_card_id, c.number as card_number, m.order_id, o.number as order_number, m.work_centre_id, w.name as work_centre_name,
       m.item_id, cm.name as item_name, m.description, m.qty, m.unit, m.note, m.status, m.requested_by, p.full_name as requested_by_name,
       k.name as kiosk_name, m.closed_by, cp.full_name as closed_by_name, m.closed_at, m.close_note, m.created_at,
       (public.os_stock_handler() or public.os_floor_runner()) as can_close
from public.material_requests m
left join public.job_cards c on c.id = m.job_card_id
left join public.orders o on o.id = m.order_id
left join public.work_centres w on w.id = m.work_centre_id
left join public.cost_materials cm on cm.id = m.item_id
left join public.profiles p on p.id = m.requested_by
left join public.profiles cp on cp.id = m.closed_by
left join public.production_kiosks k on k.id = m.kiosk_id
where public.os_floor_viewer() or public.os_stock_viewer();

create or replace view public.production_problem_list as
select x.id, x.kind, x.job_card_id, c.number as card_number, c.order_id, o.number as order_number, x.work_centre_id,
       w.name as work_centre_name, k.name as kiosk_name, x.note, x.reported_by, p.full_name as reported_by_name, x.status,
       x.closed_by, cp.full_name as closed_by_name, x.closed_at, x.close_note, x.created_at, public.os_floor_runner() as can_close
from public.production_problems x
left join public.job_cards c on c.id = x.job_card_id
left join public.orders o on o.id = c.order_id
left join public.work_centres w on w.id = x.work_centre_id
left join public.profiles p on p.id = x.reported_by
left join public.profiles cp on cp.id = x.closed_by
left join public.production_kiosks k on k.id = x.kiosk_id
where public.os_floor_viewer();

create or replace view public.production_kiosk_list as
select k.id, k.name, k.plant_id, pl.code as plant_code, pl.name as plant_name, k.work_centre_ids,
       (select string_agg(w.name, ', ' order by w.sort) from public.work_centres w where w.id = any (k.work_centre_ids)) as work_centre_names,
       k.lang, k.is_active, k.token_hash is not null as has_link, k.last_seen_at, k.created_at, public.os_floor_approver() as can_edit
from public.production_kiosks k
left join public.plants pl on pl.id = k.plant_id
where public.os_floor_runner() or public.os_badge_manager();

-- Each step of each order line, in order: in-house cards, outside work, bought-in parts
create or replace view public.order_step_progress as
select b.order_id, b.order_line_id, ol.description as line_description, ol.qty as line_qty, ol.sort as line_sort,
       r.id as route_step_id, r.seq, r.mode, w.id as work_centre_id, w.name as work_centre_name, r.note,
       c.id as card_id, c.number as card_number, c.status as card_status, c.done_qty, public.os_card_good(c.id) as good_qty,
       c.due_date, c.finished_at,
       (select string_agg(split_part(p.full_name, ' ', 1), ', ') from public.job_time_logs t join public.profiles p on p.id = t.worker_id
        where t.job_card_id = c.id and t.ended_at is null) as working_now,
       n.id as need_id, n.status as need_status, n.due_back,
       (select sum(l.qty_back - l.qty_rejected) from public.job_work_challan_lines l where l.need_id = n.id) as back_qty,
       case
         when r.mode = 'bought' then 'bought'
         when r.mode = 'in_house' then coalesce(c.status, 'not_planned')
         when n.status in ('open', 'on_challan') then 'to_send'
         when n.status = 'sent' then 'at_vendor'
         when n.status = 'back' then 'done'
         else 'not_planned'
       end as step_status
from public.order_boms b
join public.order_lines ol on ol.id = b.order_line_id
join public.order_route_steps r on r.bom_id = b.id
join public.work_centres w on w.id = r.work_centre_id
left join public.job_cards c on c.route_step_id = r.id and c.kind = 'make' and c.status <> 'cancelled'
left join public.job_work_needs n on n.route_step_id = r.id and n.status <> 'cancelled'
where b.is_current and b.status = 'locked'
  and (public.os_floor_viewer() or public.os_order_visible(b.order_id));

-- Planned against real cost per order: costing only
create or replace view public.order_cost_actual as
select o.id as order_id, o.number as order_number, o.amount_untaxed,
       (select sum(lc.planned_unit_cost * ol.qty) from public.order_lines ol join public.order_line_costs lc on lc.order_line_id = ol.id
        where ol.order_id = o.id) as planned_cost,
       coalesce((select sum(case when lt.kind = 'wip' then m.qty else 0 end * coalesce(m.unit_cost, 0))
                      - sum(case when lf.kind = 'wip' and lt.kind in ('store', 'adjust') then m.qty else 0 end * coalesce(m.unit_cost, 0))
                 from public.stock_moves m
                 join public.stock_locations lf on lf.id = m.from_location
                 join public.stock_locations lt on lt.id = m.to_location
                 where m.order_id = o.id), 0) as material_cost,
       coalesce((select sum(t.cost) from public.job_time_logs t join public.job_cards c on c.id = t.job_card_id where c.order_id = o.id), 0) as labour_cost,
       coalesce((select sum(t.minutes) from public.job_time_logs t join public.job_cards c on c.id = t.job_card_id where c.order_id = o.id), 0) as labour_minutes,
       coalesce((select sum(coalesce(l.rate, 0) * l.qty) from public.job_work_challan_lines l join public.job_work_challans ch on ch.id = l.challan_id
                 where l.order_id = o.id and l.kind = 'pieces' and ch.status in ('sent', 'partial', 'back')), 0) as outside_cost
from public.orders o
where (public.os_costing_viewer() or public.os_is_top_exec()) and o.status <> 'cancelled';

-- First-pass yield by work centre, last 30 days
create or replace view public.qc_yield as
select w.id as work_centre_id, w.name as work_centre_name, sum(i.qty_checked) as checked, sum(i.qty_passed) as passed,
       round(100.0 * sum(i.qty_passed) / nullif(sum(i.qty_checked), 0), 1) as first_pass_pct,
       (select x.cause from public.qc_inspections x join public.job_cards xc on xc.id = x.job_card_id
        where xc.work_centre_id = w.id and x.qty_failed > 0 and x.created_at > now() - interval '30 days'
        group by x.cause order by sum(x.qty_failed) desc limit 1) as top_cause
from public.qc_inspections i
join public.job_cards c on c.id = i.job_card_id
join public.work_centres w on w.id = c.work_centre_id
where i.created_at > now() - interval '30 days' and public.os_floor_viewer()
group by w.id, w.name;

do $$
declare v text;
begin
  foreach v in array array['job_card_list', 'job_time_log_list', 'qc_checklist_list', 'qc_inspection_list', 'rework_request_list',
                           'material_request_list', 'production_problem_list', 'production_kiosk_list', 'order_step_progress',
                           'order_cost_actual', 'qc_yield'] loop
    execute format('revoke all on public.%I from anon, public', v);
    execute format('grant select on public.%I to authenticated', v);
  end loop;
end $$;

-- Orders already locked before this phase get their cards now
do $$
declare o record;
begin
  for o in select id from public.orders where bom_status = 'locked' and status not in ('cancelled') and coalesce(imported, false) = false loop
    perform public.os_cards_plan(o.id);
  end loop;
end $$;

-- Floor workers (production access to their own work only) do not see stock, challans or their values
create or replace function public.os_stock_viewer()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (
    coalesce(public.os_has_permission('inventory', 'view'), false)
    or coalesce(public.os_has_permission('purchase', 'view'), false)
    or (public.os_bom_viewer() and coalesce(public.os_permission_scope('production', 'view'), '') <> 'own')
    or public.os_is_top_exec());
$$;

insert into supabase_migrations.schema_migrations (version, name) values ('20261231100000', 'phase4a_floor');

-- ═════ 20261231110000_phase4a_fix_card_list.sql ═════
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20261231110000') then raise exception 'Step already run: 20261231110000_phase4a_fix_card_list.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Phase 4a fix: the job card list used counting rules that signed-in users may not run, so the list failed for everyone.
-- The three counting rules return only piece counts and a yes/no; they are opened to signed-in users. The step before
-- gets a small rule that returns only the work centre name. The list keeps the same columns.

grant execute on function public.os_card_available(uuid), public.os_card_good(uuid), public.os_card_needs_check(uuid) to authenticated;

create or replace function public.os_card_prev_step_name(p_card uuid)
returns text language sql stable security definer set search_path = public as $$
  select w.name from public.work_centres w where w.id = (public.os_card_prev_step(p_card)).work_centre_id;
$$;
revoke all on function public.os_card_prev_step_name(uuid) from public, anon;
grant execute on function public.os_card_prev_step_name(uuid) to authenticated, service_role;

create or replace view public.job_card_list as
select c.id, c.number, c.kind, c.status, c.order_id, o.number as order_number, c.order_line_id, c.bom_id, c.route_step_id,
       c.parent_card_id, pc.number as parent_number, c.work_centre_id, w.code as work_centre_code, w.name as work_centre_name,
       c.plant_id, pl.code as plant_code, c.seq, c.description, c.note, c.qty, c.done_qty, c.passed_qty, c.failed_qty,
       public.os_card_available(c.id) as available_qty, public.os_card_good(c.id) as good_qty,
       public.os_card_needs_check(c.id) as needs_check,
       greatest(c.done_qty - coalesce((select sum(i.qty_checked) from public.qc_inspections i where i.job_card_id = c.id), 0), 0)
         * (case when public.os_card_needs_check(c.id) then 1 else 0 end) as to_check_qty,
       c.priority, c.assigned_to, ap.full_name as assigned_name, c.planned_start, c.due_date,
       (c.due_date < current_date and c.status in ('waiting', 'ready', 'in_progress')) as late,
       public.os_card_prev_step_name(c.id) as prev_step_name,
       (select string_agg(p.full_name, ', ' order by t.started_at) from public.job_time_logs t join public.profiles p on p.id = t.worker_id
        where t.job_card_id = c.id and t.ended_at is null) as working_now,
       (select coalesce(sum(coalesce(t.minutes, extract(epoch from now() - t.started_at) / 60.0)), 0) from public.job_time_logs t
        where t.job_card_id = c.id) as minutes_total,
       c.started_at, c.finished_at, c.cancel_reason, c.created_at,
       public.os_floor_runner() as can_run, public.os_qc_inspector() as can_check
from public.job_cards c
join public.work_centres w on w.id = c.work_centre_id
left join public.orders o on o.id = c.order_id
left join public.plants pl on pl.id = c.plant_id
left join public.job_cards pc on pc.id = c.parent_card_id
left join public.profiles ap on ap.id = c.assigned_to
where public.os_floor_viewer() or (c.order_id is not null and public.os_order_visible(c.order_id) and public.os_bom_viewer());
revoke all on public.job_card_list from anon, public;
grant select on public.job_card_list to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20261231110000', 'phase4a_fix_card_list');

commit;
select 'Step 05 of 10 done' as result;
