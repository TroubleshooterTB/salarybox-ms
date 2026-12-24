-- Step 29: quote check (sizes, glass tops, payment terms, customer size approval). Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270126100000') then raise exception 'Step already run: 20270126100000_quote_guard.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Quote guard: built-in checks so salespeople do not make silly mistakes on quotations.
--  1. Sizes: each quote line keeps its final size (dims). A change from the catalogue within the tolerance
--     (setting, 10%) needs a reason; a bigger change needs a price from Costing first.
--  2. Glass / stone tops: the Product Designer sets on each product how the top sits on the frame
--     (bigger by an overhang, flush, or set in), and the quote checks the top size against the frame.
--  3. One size for the customer: sizes go only in the size boxes. Size or terms typed into a description
--     or a note stop the quote from being sent.
--  4. Payment terms: picked from set schedules. A schedule that is not usual for the segment needs the
--     Sales Head (or GM / MD) to approve it. Terms typed into notes stop the quote.
--  5. Customer approval of the final sizes and details, by link or recorded by the salesperson. An order
--     cannot be booked from a quote with changed sizes or custom items until the customer has approved them.
-- Additive only. No SalaryBox table is touched.


-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
insert into public.os_settings (key, value, description) values
  ('sales.size_tolerance_pct', '10', 'A quote line may change a catalogue size by up to this % with a reason; more needs a price from Costing')
on conflict (key) do nothing;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Top rule on each product: {material: glass|stone|wood|other, fit: overhang|flush|inset, min_mm, max_mm}
--    min_mm / max_mm are per side: how much bigger (overhang) or smaller (inset) the top is than the frame.
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
alter table public.products add column if not exists top_rule jsonb;
grant select (top_rule) on public.products to authenticated;

create or replace function public.os_product_top_rule_save(p_id uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare v jsonb; v_min numeric; v_max numeric; v_fit text; v_mat text;
begin
  if not public.os_product_editor() then raise exception 'Only Design or Marketing change products' using errcode = '42501'; end if;
  if not exists (select 1 from public.products where id = p_id) then raise exception 'Product not found'; end if;
  if p is null or p = '{}'::jsonb or nullif(p->>'fit', '') is null then
    update public.products set top_rule = null, updated_by = auth.uid(), updated_at = now() where id = p_id;
    perform public.os_product_event(p_id, 'edited', 'Removed the top size rule');
    return;
  end if;
  v_fit := p->>'fit';
  v_mat := coalesce(nullif(p->>'material', ''), 'glass');
  if v_fit not in ('overhang', 'flush', 'inset') then raise exception 'Pick how the top sits: bigger than the frame, flush, or set in'; end if;
  if v_mat not in ('glass', 'stone', 'wood', 'other') then raise exception 'Pick the top material'; end if;
  v_min := coalesce(nullif(p->>'min_mm', '')::numeric, 0);
  v_max := coalesce(nullif(p->>'max_mm', '')::numeric, case when v_fit = 'flush' then 5 else v_min end);
  if v_min < 0 or v_max < 0 or v_max > 300 then raise exception 'Give the difference per side in mm, between 0 and 300'; end if;
  if v_min > v_max then raise exception 'The smallest difference cannot be more than the largest'; end if;
  if v_fit = 'flush' then v_min := 0; end if;
  v := jsonb_build_object('material', v_mat, 'fit', v_fit, 'min_mm', v_min, 'max_mm', v_max);
  update public.products set top_rule = v, updated_by = auth.uid(), updated_at = now() where id = p_id;
  perform public.os_product_event(p_id, 'edited', 'Top size rule: ' || v_mat || ' top ' ||
    case v_fit when 'overhang' then v_min || '–' || v_max || ' mm bigger than the frame on each side'
               when 'inset' then v_min || '–' || v_max || ' mm smaller than the frame on each side'
               else 'flush with the frame (up to ' || v_max || ' mm)' end);
end;
$$;
revoke all on function public.os_product_top_rule_save(uuid, jsonb) from public, anon;
grant execute on function public.os_product_top_rule_save(uuid, jsonb) to authenticated;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Payment schedules
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.payment_schedules (
  code text primary key,
  name text not null,
  stages jsonb not null,               -- [{pct, label}] in order; the first is the advance with the order
  segments text[] not null default '{}',     -- segments where it may be used without approval
  default_for text[] not null default '{}',  -- segments that get it on a new quote
  active boolean not null default true,
  sort int not null default 100
);
alter table public.payment_schedules enable row level security;
revoke all on public.payment_schedules from anon, authenticated;
grant select on public.payment_schedules to authenticated;
drop policy if exists payment_schedules_read on public.payment_schedules;
create policy payment_schedules_read on public.payment_schedules for select to authenticated using (true);

insert into public.payment_schedules (code, name, stages, segments, default_for, sort) values
  ('adv50', '50% advance, 50% before dispatch',
   '[{"pct": 50, "label": "advance with the order"}, {"pct": 50, "label": "before dispatch"}]',
   '{showroom,architect_id,partner}', '{showroom,architect_id,partner}', 10),
  ('adv70', '70% advance, 30% before dispatch',
   '[{"pct": 70, "label": "advance with the order"}, {"pct": 30, "label": "before dispatch"}]',
   '{showroom,architect_id,partner,b2b,hospitality,institutional,pmc}', '{b2b,hospitality,institutional,pmc}', 20),
  ('full', 'Full payment with the order',
   '[{"pct": 100, "label": "with the order"}]',
   '{showroom,architect_id,partner,b2b,hospitality,institutional,pmc}', '{}', 30),
  ('adv50_40_10', '50% advance, 40% before dispatch, 10% after installation',
   '[{"pct": 50, "label": "advance with the order"}, {"pct": 40, "label": "before dispatch"}, {"pct": 10, "label": "after installation"}]',
   '{}', '{}', 40),
  ('credit', 'On credit, as per the partner agreement',
   '[{"pct": 0, "label": "advance"}, {"pct": 100, "label": "within the agreed credit days"}]',
   '{partner_credit}', '{partner_credit}', 50)
on conflict (code) do nothing;

alter table public.quotes add column if not exists payment_schedule text references public.payment_schedules (code);
alter table public.quotes add column if not exists terms_status text not null default 'ok';
alter table public.quotes add column if not exists terms_request_note text;
alter table public.quotes add column if not exists terms_decision_note text;
alter table public.quotes add column if not exists terms_decided_by uuid references public.profiles (id) on delete set null;
alter table public.quotes add column if not exists terms_decided_at timestamptz;
alter table public.quotes add column if not exists checks_ack jsonb;
alter table public.quotes add column if not exists checks_ack_by uuid references public.profiles (id) on delete set null;
alter table public.quotes add column if not exists checks_ack_at timestamptz;
do $$ begin
  alter table public.quotes add constraint quotes_terms_status_check check (terms_status in ('ok', 'needed', 'pending', 'approved', 'rejected'));
exception when duplicate_object then null; end $$;

create or replace function public.os_schedule_advance(p_code text)
returns numeric language sql stable security definer set search_path = public as $$
  select coalesce((stages->0->>'pct')::numeric, 0) from public.payment_schedules where code = p_code;
$$;

create or replace function public.os_schedule_text(p_code text)
returns text language sql stable security definer set search_path = public as $$
  select 'Payment: ' || string_agg(x->>'pct' || '% ' || (x->>'label'), ', ' order by o) || '.'
  from public.payment_schedules s, jsonb_array_elements(s.stages) with ordinality as t(x, o)
  where s.code = p_code and (x->>'pct')::numeric > 0;
$$;

-- A new quote gets the usual schedule of its segment (or the one that matches its advance).
create or replace function public.os_quote_schedule_default()
returns trigger language plpgsql security definer set search_path = public as $$
declare pq public.quotes;
begin
  -- a revision keeps the terms of the quote it came from (and their approval) while the advance is the same
  if new.payment_schedule is null and new.parent_quote_id is not null then
    select * into pq from public.quotes where id = new.parent_quote_id;
    if pq.payment_schedule is not null and public.os_schedule_advance(pq.payment_schedule) = coalesce(new.advance_pct, -1)
       and pq.segment_code is not distinct from new.segment_code then
      new.payment_schedule := pq.payment_schedule;
      new.terms_status := case when pq.terms_status in ('approved', 'ok') then pq.terms_status else 'ok' end;
    end if;
  end if;
  if new.payment_schedule is null then
    select code into new.payment_schedule from public.payment_schedules
    where active and (stages->0->>'pct')::numeric = coalesce(new.advance_pct, -1)
    order by (coalesce(new.segment_code, '') = any (default_for)) desc, (coalesce(new.segment_code, '') = any (segments)) desc, sort
    limit 1;
  end if;
  if new.payment_schedule is not null and new.terms_status = 'ok'
     and not exists (select 1 from public.payment_schedules where code = new.payment_schedule and coalesce(new.segment_code, '') = any (segments)) then
    new.terms_status := 'needed';
  end if;
  return new;
end;
$$;
drop trigger if exists quotes_schedule_default on public.quotes;
create trigger quotes_schedule_default before insert on public.quotes for each row execute function public.os_quote_schedule_default();

-- Open drafts get the schedule that matches their advance today (nothing is approved by this).
update public.quotes q set payment_schedule = (
    select code from public.payment_schedules s
    where s.active and (s.stages->0->>'pct')::numeric = q.advance_pct
    order by (coalesce(q.segment_code, '') = any (s.default_for)) desc, (coalesce(q.segment_code, '') = any (s.segments)) desc, s.sort limit 1)
where q.state = 'draft' and q.number is not null and q.payment_schedule is null and q.advance_pct is not null;
update public.quotes q set terms_status = 'needed'
where q.state = 'draft' and q.payment_schedule is not null and q.terms_status = 'ok'
  and not exists (select 1 from public.payment_schedules s where s.code = q.payment_schedule and coalesce(q.segment_code, '') = any (s.segments));

-- Pick the payment terms for a draft quote. The advance follows the schedule.
create or replace function public.os_quote_terms_set(p_quote uuid, p_code text)
returns text language plpgsql security definer set search_path = public as $$
declare q public.quotes; s public.payment_schedules; v_status text;
begin
  select * into q from public.quotes where id = p_quote for update;
  if not found or not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
    raise exception 'You do not have permission to change this quote' using errcode = '42501';
  end if;
  if q.state <> 'draft' then raise exception 'Only a draft can be changed. Make a revision instead.'; end if;
  if q.terms_status = 'pending' then raise exception 'Waiting for approval of the payment terms. Withdraw the request to change them.'; end if;
  select * into s from public.payment_schedules where code = p_code and active;
  if s.code is null then raise exception 'Pick one of the payment terms on the list'; end if;
  v_status := case when coalesce(q.segment_code, '') = any (s.segments) then 'ok'
                   when q.payment_schedule = s.code and q.terms_status = 'approved' then 'approved'
                   else 'needed' end;
  update public.quotes set payment_schedule = s.code, advance_pct = public.os_schedule_advance(s.code), terms_status = v_status,
    terms_request_note = case when v_status = 'needed' then null else terms_request_note end
  where id = p_quote;
  return v_status;
end;
$$;

create or replace function public.os_quote_terms_ask(p_quote uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
declare q public.quotes;
begin
  select * into q from public.quotes where id = p_quote for update;
  if not found or not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
    raise exception 'You do not have permission to change this quote' using errcode = '42501';
  end if;
  if q.terms_status not in ('needed', 'rejected') then raise exception 'These payment terms do not need approval'; end if;
  if nullif(btrim(p_note), '') is null then raise exception 'Give a reason (repeat customer, big project…)'; end if;
  update public.quotes set terms_status = 'pending', terms_request_note = btrim(p_note), terms_decision_note = null where id = p_quote;
  perform public.os_notify('sales.terms_approval', 'Payment terms need approval · ' || coalesce(q.number, 'quote'),
    (select name from public.payment_schedules where code = q.payment_schedule) || ' · ' || btrim(p_note),
    '/sales/approvals', q.salesperson_id, 'quote', q.id);
end;
$$;

create or replace function public.os_quote_terms_withdraw(p_quote uuid)
returns void language plpgsql security definer set search_path = public as $$
declare q public.quotes;
begin
  select * into q from public.quotes where id = p_quote for update;
  if not found or not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
    raise exception 'You do not have permission to change this quote' using errcode = '42501';
  end if;
  if q.terms_status <> 'pending' then raise exception 'Nothing to withdraw'; end if;
  update public.quotes set terms_status = 'needed' where id = p_quote;
end;
$$;

-- Who may approve payment terms: the Sales Head or anyone with quote approval over the salesperson, the GM and the MD.
create or replace function public.os_quote_terms_can_decide(p_quote uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.quotes q where q.id = p_quote
    and (public.os_is_top_exec(auth.uid()) or (public.os_can_act_owned('sales.quotes', 'approve', q.salesperson_id, q.brand_id)
         and q.salesperson_id is distinct from auth.uid())));
$$;

create or replace function public.os_quote_terms_decide(p_quote uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare q public.quotes;
begin
  select * into q from public.quotes where id = p_quote for update;
  if not found then raise exception 'Quote not found'; end if;
  if not public.os_quote_terms_can_decide(p_quote) then raise exception 'You cannot approve these payment terms' using errcode = '42501'; end if;
  if q.terms_status <> 'pending' then raise exception 'This request was already answered'; end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Say why, so the salesperson knows what to change'; end if;
  update public.quotes set terms_status = case when p_approve then 'approved' else 'rejected' end,
    terms_decision_note = nullif(btrim(p_note), ''), terms_decided_by = auth.uid(), terms_decided_at = now()
  where id = p_quote;
  perform public.os_notify('sales.terms_decided', 'Payment terms ' || case when p_approve then 'approved' else 'declined' end || ' · ' || coalesce(q.number, 'quote'),
    nullif(btrim(p_note), ''), '/sales/quotes/' || q.id, q.salesperson_id, 'quote', q.id);
end;
$$;

-- Payment terms waiting for the signed-in person
create or replace function public.os_my_terms_approvals()
returns table (quote_id uuid, quote_number text, contact_name text, salesperson_name text, segment_code text, amount_total numeric,
               schedule_name text, usual_name text, request_note text, asked_at timestamptz)
language sql stable security definer set search_path = public as $$
  select q.id, q.number, c.name, p.full_name, q.segment_code, q.amount_total, s.name,
         (select u.name from public.payment_schedules u where coalesce(q.segment_code, '') = any (u.default_for) order by u.sort limit 1),
         q.terms_request_note, q.updated_at
  from public.quotes q
  join public.payment_schedules s on s.code = q.payment_schedule
  left join public.contacts c on c.id = q.contact_id
  left join public.profiles p on p.id = q.salesperson_id
  where q.terms_status = 'pending' and public.os_quote_terms_can_decide(q.id)
  order by q.updated_at;
$$;

insert into public.notification_events (key, module_code, name, description, urgent, default_channels, sort) values
  ('sales.terms_approval', 'sales.quotes', 'Payment terms need approval', 'A quote uses payment terms that are not usual for its segment', true, '{in_app,push}', 31),
  ('sales.terms_decided', 'sales.quotes', 'Payment terms answered', 'The Sales Head approved or declined the payment terms on your quote', false, '{in_app,push}', 32),
  ('sales.spec_approved', 'sales.quotes', 'Customer approved the final sizes', 'The customer approved or asked to change the sizes and details on a quote', false, '{in_app,push}', 33)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select x.k, x.a, null, '{in_app,push}'::text[] from (values ('sales.terms_approval', 'owner_manager'), ('sales.terms_decided', 'owner'), ('sales.spec_approved', 'owner')) as x(k, a)
where not exists (select 1 from public.notification_rules r where r.event_key = x.k);

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. The quote check. Returns [{level: stop, code, item, text}]. Stops block "Mark as sent".
--    The screen adds its own gentler checks (spelling, units, materials) that the salesperson ticks off.
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_num(p text)
returns numeric language sql immutable as $$
  select case when p ~ '^\s*[0-9]+(\.[0-9]+)?\s*$' then p::numeric end;
$$;

-- Size typed as text (L 900, H-450, 900 mm, 1200 x 600): a second size the customer would also see
create or replace function public.os_text_has_size(p text)
returns boolean language sql immutable as $$
  select coalesce(p ~* '(^|[^a-z])(l|w|h|d|sh|bh|dia|length|width|depth|height|size|diameter|dimensions?)\s*[-:=.]?\s*[0-9]{2,4}'
      or p ~* '[0-9]{3,4}\s*(mm|cm)'
      or p ~* '[0-9]{3,4}\s*[x×*]\s*[0-9]{3,4}', false);
$$;

-- Payment or other terms typed into a note
create or replace function public.os_text_has_terms(p text)
returns boolean language sql immutable as $$
  select coalesce(p ~* '(advance|payment|balance|instal+ments?|cheque|credit|warranty|guarantee|validity|valid (till|until|for|upto)|cancel|refund|lead ?time|[0-9]+\s*%|[0-9]+\s*(days|weeks|months))', false);
$$;

create or replace function public.os_quote_check(p_quote uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  q public.quotes; l record; v jsonb := '[]'; n int := 0; tol numeric := public.os_setting_num('sales.size_tolerance_pct', 10);
  k text; c numeric; x numeric; far boolean; changed boolean; r jsonb; fr_l numeric; fr_w numeric; fr_d numeric;
  t_l numeric; t_w numeric; t_d numeric; v_min numeric; v_max numeric; bad boolean; s public.payment_schedules; v_name text;
begin
  select * into q from public.quotes where id = p_quote;
  if q.id is null or not exists (select 1 from public.sales_quote_list where id = p_quote) then raise exception 'Quote not found'; end if;

  for l in select ql.*, pr.dims as cat_dims, pr.top_rule, pr.name as cat_name from public.quote_lines ql
           left join public.products pr on pr.id = ql.product_id
           where ql.quote_id = p_quote order by ql.sort loop
    if l.line_kind <> 'product' then
      if l.line_kind = 'note' and public.os_text_has_terms(l.description) then
        v := v || jsonb_build_object('level', 'stop', 'code', 'terms_in_note', 'item', null,
          'text', 'A note line has payment or other terms typed in. Terms come from the payment terms and the brand terms; remove them from the note.');
      end if;
      continue;
    end if;
    n := n + 1;
    v_name := coalesce(l.cat_name, nullif(l.description, ''), 'item');
    -- sizes typed into the description or the note
    if public.os_text_has_size(l.description) then
      v := v || jsonb_build_object('level', 'stop', 'code', 'size_in_text', 'item', n,
        'text', 'Item ' || n || ' (' || v_name || '): the description has a size typed in. Put sizes only in the size boxes, so the customer sees one size.');
    end if;
    if public.os_text_has_size(l.customisation_note) then
      v := v || jsonb_build_object('level', 'stop', 'code', 'size_in_note', 'item', n,
        'text', 'Item ' || n || ' (' || v_name || '): the customisation note has a size in it. Change the size boxes instead, so the customer sees one size.');
    end if;
    if public.os_text_has_terms(l.customisation_note) then
      v := v || jsonb_build_object('level', 'stop', 'code', 'terms_in_note', 'item', n,
        'text', 'Item ' || n || ' (' || v_name || '): the customisation note has payment, discount or other terms in it. Use the discount box and the payment terms instead.');
    end if;
    -- a custom item needs a price
    if l.product_id is null and coalesce(l.unit_mrp, 0) <= 0 then
      v := v || jsonb_build_object('level', 'stop', 'code', 'no_price', 'item', n,
        'text', 'Item ' || n || ' (' || v_name || '): a custom item has no price. Ask Costing for one.');
    end if;
    -- size changed from the catalogue
    far := false; changed := false;
    if l.cat_dims is not null then
      foreach k in array array['l', 'w', 'h', 'sh', 'bh', 'dia'] loop
        c := public.os_num(l.cat_dims->>k); x := public.os_num(l.dims->>k);
        if c is not null and c > 0 and x is not null and x <> c then
          changed := true;
          if abs(x - c) / c * 100 > tol then far := true; end if;
        end if;
      end loop;
    end if;
    if far and l.cost_sheet_id is null then
      v := v || jsonb_build_object('level', 'stop', 'code', 'size_costing', 'item', n,
        'text', 'Item ' || n || ' (' || v_name || '): the size is more than ' || tol || '% away from the catalogue. Ask Costing for the price of this size first.');
    end if;
    if changed and nullif(btrim(l.dims->>'why'), '') is null then
      v := v || jsonb_build_object('level', 'stop', 'code', 'size_reason', 'item', n,
        'text', 'Item ' || n || ' (' || v_name || '): the size is changed from the catalogue. Say why (fits the space, customer asked…).');
    end if;
    -- glass / stone top against the frame
    r := l.top_rule;
    if r is not null and r ? 'fit' then
      v_min := coalesce((r->>'min_mm')::numeric, 0); v_max := coalesce((r->>'max_mm')::numeric, v_min);
      fr_d := coalesce(public.os_num(l.dims->>'dia'), public.os_num(l.cat_dims->>'dia'));
      fr_l := coalesce(public.os_num(l.dims->>'l'), public.os_num(l.cat_dims->>'l'));
      fr_w := coalesce(public.os_num(l.dims->>'w'), public.os_num(l.cat_dims->>'w'));
      t_d := public.os_num(l.dims->>'top_dia'); t_l := public.os_num(l.dims->>'top_l'); t_w := public.os_num(l.dims->>'top_w');
      if (fr_d is not null and t_d is null) or (fr_d is null and (t_l is null or (fr_w is not null and t_w is null))) then
        v := v || jsonb_build_object('level', 'stop', 'code', 'top_missing', 'item', n,
          'text', 'Item ' || n || ' (' || v_name || '): enter the ' || coalesce(r->>'material', 'glass') || ' top size.');
      else
        bad := false;
        if fr_d is not null then
          bad := public.os_top_side_bad(r->>'fit', (t_d - fr_d) / 2, v_min, v_max);
        else
          bad := (fr_l is not null and public.os_top_side_bad(r->>'fit', (t_l - fr_l) / 2, v_min, v_max))
              or (fr_w is not null and t_w is not null and public.os_top_side_bad(r->>'fit', (t_w - fr_w) / 2, v_min, v_max));
        end if;
        if bad then
          v := v || jsonb_build_object('level', 'stop', 'code', 'top_fit', 'item', n,
            'text', 'Item ' || n || ' (' || v_name || '): the ' || coalesce(r->>'material', 'glass') || ' top does not fit the frame. For this product the top is ' ||
              case r->>'fit' when 'overhang' then v_min || '–' || v_max || ' mm bigger than the frame on each side'
                             when 'inset' then v_min || '–' || v_max || ' mm smaller than the frame on each side'
                             else 'the same size as the frame' end || '.');
        end if;
      end if;
    end if;
  end loop;

  if public.os_text_has_terms(q.notes) then
    v := v || jsonb_build_object('level', 'stop', 'code', 'terms_in_note', 'item', null,
      'text', 'The note to the customer has payment or other terms typed in. Terms come from the payment terms and the brand terms; remove them from the note.');
  end if;
  if public.os_text_has_size(q.notes) then
    v := v || jsonb_build_object('level', 'stop', 'code', 'size_in_note', 'item', null,
      'text', 'The note to the customer has a size in it. Put sizes only in the size boxes of the item.');
  end if;

  -- payment terms
  select * into s from public.payment_schedules where code = q.payment_schedule;
  if s.code is null then
    v := v || jsonb_build_object('level', 'stop', 'code', 'terms_missing', 'item', null, 'text', 'Pick the payment terms.');
  elsif coalesce(q.advance_pct, -1) <> public.os_schedule_advance(s.code) then
    v := v || jsonb_build_object('level', 'stop', 'code', 'terms_mismatch', 'item', null,
      'text', 'The booking advance does not match the payment terms. Pick the payment terms again.');
  elsif q.terms_status = 'needed' then
    v := v || jsonb_build_object('level', 'stop', 'code', 'terms_approval', 'item', null,
      'text', '"' || s.name || '" is not usual for this segment. Ask the Sales Head to approve it, or pick the usual terms.');
  elsif q.terms_status = 'pending' then
    v := v || jsonb_build_object('level', 'stop', 'code', 'terms_pending', 'item', null, 'text', 'Waiting for the Sales Head to approve the payment terms.');
  elsif q.terms_status = 'rejected' then
    v := v || jsonb_build_object('level', 'stop', 'code', 'terms_rejected', 'item', null,
      'text', 'The payment terms were declined' || coalesce(': ' || q.terms_decision_note, '') || '. Pick other terms.');
  end if;
  return v;
end;
$$;

create or replace function public.os_top_side_bad(p_fit text, p_side numeric, p_min numeric, p_max numeric)
returns boolean language sql immutable as $$
  select case p_fit when 'overhang' then p_side < p_min - 0.5 or p_side > p_max + 0.5
                    when 'inset' then -p_side < p_min - 0.5 or -p_side > p_max + 0.5
                    else abs(p_side) > greatest(p_max, 0) + 0.5 end;
$$;

-- The salesperson ticked the gentler checks before sending (kept for the record)
create or replace function public.os_quote_checks_ack(p_quote uuid, p_items jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare q public.quotes;
begin
  select * into q from public.quotes where id = p_quote for update;
  if not found or not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
    raise exception 'Quote not found';
  end if;
  update public.quotes set checks_ack = coalesce(p_items, '[]'), checks_ack_by = auth.uid(), checks_ack_at = now() where id = p_quote;
end;
$$;

-- Mark as sent now also refuses a quote with a stop in its check.
create or replace function public.os_quote_mark_sent(p_quote uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  q public.quotes;
  v_stop jsonb;
begin
  select * into q from public.quotes where id = p_quote for update;
  if not found or not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
    raise exception 'Quote not found';
  end if;
  if q.state <> 'draft' then raise exception 'This quote was already sent'; end if;
  if q.approval_status not in ('not_needed', 'approved') then
    raise exception 'The discount needs approval before the quote is sent';
  end if;
  if not exists (select 1 from public.quote_lines where quote_id = p_quote and line_kind = 'product') then
    raise exception 'Add at least one item';
  end if;
  select jsonb_agg(x) into v_stop from jsonb_array_elements(public.os_quote_check(p_quote)) x where x->>'level' = 'stop';
  if v_stop is not null then
    raise exception '%', 'Fix this first: ' || (v_stop->0->>'text') ||
      case when jsonb_array_length(v_stop) > 1 then ' (and ' || (jsonb_array_length(v_stop) - 1) || ' more in the quote check)' else '' end;
  end if;
  update public.quotes set state = 'sent', sent_at = now(), quote_date = current_date,
    valid_until = greatest(valid_until, current_date + 1)
  where id = p_quote;
  if q.lead_id is not null then
    update public.leads set
      stage_code = case when stage_code in ('new', 'qualified', 'site_visit') then 'quote_sent' else stage_code end,
      expected_value = greatest(coalesce(expected_value, 0), coalesce(q.amount_total, 0)),
      last_activity_at = now(),
      first_response_at = coalesce(first_response_at, now()),
      next_followup_at = case when next_followup_at is null or next_followup_at < now() + interval '1 day'
                              then now() + interval '3 days' else next_followup_at end
    where id = q.lead_id;
    insert into public.lead_activities (lead_id, kind, body, meta, created_by)
    values (q.lead_id, 'quote', 'Quote ' || coalesce(q.number, '') || ' sent',
            jsonb_build_object('quote_id', q.id, 'amount', q.amount_total), me);
  end if;
end;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. The customer approves the final sizes and details
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.quote_spec_approvals (
  id uuid primary key default gen_random_uuid(),
  quote_id uuid not null references public.quotes (id) on delete cascade,
  spec_hash text not null,
  approved boolean not null,
  method text not null check (method in ('link', 'whatsapp', 'in_person', 'email')),
  customer_name text,
  note text,
  attachment_id uuid references public.attachments (id) on delete set null,
  recorded_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists quote_spec_approvals_quote on public.quote_spec_approvals (quote_id, created_at desc);
alter table public.quote_spec_approvals enable row level security;
revoke all on public.quote_spec_approvals from anon, authenticated;

-- What is being made: items, sizes, notes and finishes (not prices). Any change needs a new approval.
create or replace function public.os_quote_spec_hash(p_quote uuid)
returns text language sql stable security definer set search_path = public as $$
  select md5(coalesce(string_agg(
    coalesce(l.product_id::text, '') || '|' || coalesce(l.description, '') || '|' || ((coalesce(l.dims, '{}') - 'why')::text) || '|' ||
    l.qty::text || '|' || coalesce(l.customisation_note, '') || '|' ||
    coalesce((select string_agg(s.qty::text || ':' || coalesce((select string_agg(c.slot_key || '=' || c.finish_option_id, ',' order by c.slot_key)
                from public.quote_material_choices c where c.set_id = s.id), ''), ';' order by s.sort)
              from public.quote_line_material_sets s where s.line_id = l.id), ''),
    '#' order by l.sort), ''))
  from public.quote_lines l where l.quote_id = p_quote and l.line_kind = 'product';
$$;

-- Needed when a size is changed from the catalogue or there is a custom item or a customisation note
create or replace function public.os_quote_spec_needed(p_quote uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.quote_lines l left join public.products pr on pr.id = l.product_id
    where l.quote_id = p_quote and l.line_kind = 'product' and (
      l.product_id is null or nullif(btrim(l.customisation_note), '') is not null
      or exists (select 1 from unnest(array['l', 'w', 'h', 'sh', 'bh', 'dia']) as t(k)
                 where public.os_num(pr.dims->>k) is not null and public.os_num(l.dims->>k) is not null
                   and public.os_num(pr.dims->>k) <> public.os_num(l.dims->>k))
      or coalesce(l.dims, '{}') ?| array['top_l', 'top_w', 'top_dia']));
$$;

-- Approved for exactly what is on the quote now (an approval of an earlier revision with the same items counts)
create or replace function public.os_quote_spec_ok(p_quote uuid)
returns boolean language sql stable security definer set search_path = public as $$
  with me as (select q.id, q.lead_id, public.os_quote_spec_hash(q.id) as h from public.quotes q where q.id = p_quote)
  select exists (
    select 1 from public.quote_spec_approvals a join public.quotes x on x.id = a.quote_id, me
    where a.spec_hash = me.h and (x.id = me.id or (me.lead_id is not null and x.lead_id = me.lead_id))
      and a.approved and not exists (select 1 from public.quote_spec_approvals b
        where b.quote_id = a.quote_id and b.spec_hash = a.spec_hash and b.created_at > a.created_at and not b.approved));
$$;

-- The salesperson records the customer's answer given in person, on WhatsApp or by email
create or replace function public.os_quote_spec_record(p_quote uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare q public.quotes; v_m text := p->>'method'; v_ok boolean := coalesce((p->>'approve')::boolean, true);
begin
  select * into q from public.quotes where id = p_quote;
  if not found or not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
    raise exception 'You do not have permission to change this quote' using errcode = '42501';
  end if;
  if v_m not in ('whatsapp', 'in_person', 'email') then raise exception 'Say how the customer told you'; end if;
  if nullif(btrim(p->>'note'), '') is null then raise exception 'Write what the customer said, and attach the WhatsApp or email if you have it'; end if;
  insert into public.quote_spec_approvals (quote_id, spec_hash, approved, method, customer_name, note, attachment_id, recorded_by)
  values (p_quote, public.os_quote_spec_hash(p_quote), v_ok, v_m, nullif(btrim(p->>'name'), ''), btrim(p->>'note'),
          nullif(p->>'attachment_id', '')::uuid, auth.uid());
  if q.lead_id is not null then
    insert into public.lead_activities (lead_id, kind, body, meta, created_by)
    values (q.lead_id, 'note', 'Customer ' || case when v_ok then 'approved' else 'asked to change' end || ' the final sizes and details of ' ||
            coalesce(q.number, 'the quote') || ' (' || replace(v_m, '_', ' ') || '): ' || btrim(p->>'note'), jsonb_build_object('quote_id', q.id), auth.uid());
  end if;
end;
$$;

-- Status for the quote page in one call
create or replace function public.os_quote_guard(p_quote uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare q public.quotes;
begin
  select * into q from public.quotes where id = p_quote;
  if q.id is null or not exists (select 1 from public.sales_quote_list where id = p_quote) then raise exception 'Quote not found'; end if;
  return jsonb_build_object(
    'tolerance_pct', public.os_setting_num('sales.size_tolerance_pct', 10),
    'payment_schedule', q.payment_schedule, 'terms_status', q.terms_status,
    'terms_request_note', q.terms_request_note, 'terms_decision_note', q.terms_decision_note,
    'terms_text', public.os_schedule_text(q.payment_schedule),
    'schedules', (select coalesce(jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name, 'stages', s.stages,
        'free', coalesce(q.segment_code, '') = any (s.segments), 'usual', coalesce(q.segment_code, '') = any (s.default_for)) order by s.sort), '[]')
      from public.payment_schedules s where s.active),
    'checks', public.os_quote_check(p_quote),
    'spec_needed', public.os_quote_spec_needed(p_quote),
    'spec_ok', public.os_quote_spec_ok(p_quote),
    'spec_answers', (select coalesce(jsonb_agg(jsonb_build_object('approved', a.approved, 'method', a.method, 'name', a.customer_name,
        'note', a.note, 'at', a.created_at, 'current', a.spec_hash = public.os_quote_spec_hash(p_quote)) order by a.created_at desc), '[]')
      from public.quote_spec_approvals a where a.quote_id = p_quote),
    'spec_link_open', exists (select 1 from public.share_links s where s.kind = 'quote' and s.ref_id = p_quote and s.closed_at is null),
    'checks_ack', coalesce(q.checks_ack, '[]'::jsonb));
end;
$$;

-- An order cannot be booked from a quote whose changed sizes or custom items the customer has not approved
create or replace function public.os_order_spec_gate()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.quote_id is not null and coalesce(new.order_kind, 'customer') = 'customer'
     and public.os_quote_spec_needed(new.quote_id) and not public.os_quote_spec_ok(new.quote_id) then
    raise exception 'The customer has not approved the final sizes and details yet. Send them the approval link from the quote, or record their approval.';
  end if;
  return new;
end;
$$;
drop trigger if exists orders_spec_gate on public.orders;
create trigger orders_spec_gate before insert on public.orders for each row execute function public.os_order_spec_gate();

-- The customer's page for a quote link (no prices)
create or replace function public.os_quote_approval_view(p_quote uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare q public.quotes;
begin
  select * into q from public.quotes where id = p_quote;
  return jsonb_build_object(
    'quote', jsonb_build_object('number', coalesce(q.number, q.legacy_number), 'customer', (select name from public.contacts where id = q.contact_id),
      'brand', (select name from public.brands where id = q.brand_id), 'approved', public.os_quote_spec_ok(q.id)),
    'items', (select coalesce(jsonb_agg(jsonb_build_object('name', coalesce(pr.name, l.description), 'description', l.description,
        'spec', coalesce(pr.spec_text, pr.description), 'qty', l.qty, 'dims', coalesce(nullif(l.dims - 'why', '{}'::jsonb), pr.dims),
        'top_material', pr.top_rule->>'material', 'note', l.customisation_note, 'placement', l.placement,
        'image_path', pr.image_path, 'own_image_path', l.image_path,
        'sets', (select coalesce(jsonb_agg(jsonb_build_object('qty', s.qty,
            'choices', (select coalesce(jsonb_agg(jsonb_build_object('slot', ms.name, 'name', f.name, 'code', f.code, 'image_path', f.image_path) order by ms.sort), '[]')
                        from public.quote_material_choices c left join public.finish_options f on f.id = c.finish_option_id
                        left join public.material_slots ms on ms.key = c.slot_key where c.set_id = s.id)) order by s.sort), '[]')
          from public.quote_line_material_sets s where s.line_id = l.id)) order by l.sort), '[]')
      from public.quote_lines l left join public.products pr on pr.id = l.product_id
      where l.quote_id = q.id and l.line_kind = 'product'));
end;
$$;
revoke all on function public.os_quote_approval_view(uuid) from public, anon, authenticated;

alter table public.share_links drop constraint if exists share_links_kind_check;
alter table public.share_links add constraint share_links_kind_check check (kind in ('book', 'product', 'card', 'approval', 'quote'));

-- Make a link to send to a customer. kind book / product / card (ref = the person) / approval (ref = the order) / quote (ref = the quote).
create or replace function public.os_share_make(p_kind text, p_ref uuid, p_lead uuid default null)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v_token text; v_order uuid; o public.orders; q public.quotes; v_lead uuid := p_lead;
begin
  if auth.uid() is null or coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') <> 'staff' then
    raise exception 'Only our staff share links' using errcode = '42501';
  end if;
  if p_kind = 'book' and not exists (select 1 from public.catalogue_books where id = p_ref and active) then raise exception 'Catalogue not found'; end if;
  if p_kind = 'product' and not exists (select 1 from public.products where id = p_ref and not archived) then raise exception 'Product not found'; end if;
  if p_kind = 'card' and p_ref <> auth.uid() then raise exception 'You share your own visiting card'; end if;
  if p_kind = 'approval' then
    select * into o from public.orders where id = p_ref;
    if o.id is null or o.status = 'cancelled' then raise exception 'Order not found'; end if;
    if not public.os_order_sales_side(o.salesperson_id, o.brand_id) and not exists (
        select 1 from public.design_jobs j where j.order_id = o.id and public.os_design_can_edit(j.id)) then
      raise exception 'You cannot share this order' using errcode = '42501';
    end if;
    v_order := o.id;
    update public.share_links set closed_at = now() where kind = 'approval' and ref_id = p_ref and closed_at is null;
  elsif p_kind = 'quote' then
    select * into q from public.quotes where id = p_ref;
    if q.id is null or q.state = 'cancelled' or q.number is null then raise exception 'Quote not found'; end if;
    if not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
      raise exception 'You cannot share this quote' using errcode = '42501';
    end if;
    if exists (select 1 from jsonb_array_elements(public.os_quote_check(q.id)) x where x->>'level' = 'stop' and x->>'code' not like 'terms%') then
      raise exception 'Fix the items in the quote check first, so the customer approves the right sizes';
    end if;
    v_lead := coalesce(p_lead, q.lead_id);
    update public.share_links set closed_at = now() where kind = 'quote' and ref_id = p_ref and closed_at is null;
  elsif p_kind not in ('book', 'product', 'card') then raise exception 'Unknown link';
  end if;
  if v_lead is not null and not exists (select 1 from public.leads where id = v_lead) then raise exception 'Lead not found'; end if;
  v_token := encode(gen_random_bytes(16), 'hex');
  insert into public.share_links (token_hash, kind, ref_id, lead_id, order_id, created_by)
  values (encode(digest(v_token, 'sha256'), 'hex'), p_kind, p_ref, v_lead, v_order, auth.uid());
  if v_lead is not null then
    insert into public.lead_activities (lead_id, kind, body, meta, created_by)
    values (v_lead, 'whatsapp', 'Shared ' || case p_kind when 'book' then 'a catalogue' when 'product' then 'a product' when 'card' then 'my visiting card'
                                                         when 'quote' then 'the final sizes and details to approve' else 'an approval link' end,
            jsonb_build_object('share_kind', p_kind, 'ref', p_ref), auth.uid());
  end if;
  if p_kind = 'approval' then perform public.os_order_event(v_order, 'approval_link', 'Approval link sent to the customer'); end if;
  return v_token;
end;
$$;

-- What the customer sees (service only, from the public page). Never costs or partner prices.
create or replace function public.os_share_view(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare k public.share_links; v_by jsonb; v jsonb;
begin
  k := public.os_share_find(p_token);
  if k.id is null then return null; end if;
  select jsonb_build_object('name', p.full_name, 'phone', p.phone_number, 'title', p.job_title)
    into v_by from public.profiles p where p.id = k.created_by;
  if k.kind = 'book' then
    v := (select jsonb_build_object('title', bk.title, 'edition', bk.edition, 'brand', b.name, 'pdf_path', bk.pdf_path,
            'pages', (select coalesce(jsonb_agg(jsonb_build_object('page_no', pg.page_no, 'image_path', pg.image_path,
                        'products', (select coalesce(jsonb_agg(jsonb_build_object('name', pr.name, 'mrp', pr.mrp)), '[]') from public.products pr where pr.id = any (pg.product_ids)))
                        order by pg.page_no), '[]') from public.catalogue_pages pg where pg.book_id = bk.id))
          from public.catalogue_books bk left join public.brands b on b.id = bk.brand_id where bk.id = k.ref_id);
  elsif k.kind = 'product' then
    v := (select jsonb_build_object('name', pr.name, 'code', pr.code, 'mrp', pr.mrp, 'dims', pr.dims, 'image_path', pr.image_path, 'brand', b.name)
          from public.products pr left join public.brands b on b.id = pr.brand_id where pr.id = k.ref_id);
  elsif k.kind = 'card' then
    v := (select jsonb_build_object('company', coalesce((select value->>'name' from public.os_settings where key = 'company.profile'), 'Minimal Stroke'),
            'website', (select value->>'website' from public.os_settings where key = 'company.profile'),
            'address', (select value->>'address' from public.os_settings where key = 'company.profile')));
  elsif k.kind = 'approval' then
    v := public.os_approval_view(k.order_id);
  elsif k.kind = 'quote' then
    v := public.os_quote_approval_view(k.ref_id);
  end if;
  return jsonb_build_object('kind', k.kind, 'by', v_by, 'data', v);
end;
$$;

-- The customer's answer on an approval link (service only). p: {what: 'materials' | 'drawing' | 'quote', id, approve, name, note}
create or replace function public.os_approval_answer(p_token text, p jsonb)
returns text language plpgsql security definer set search_path = public as $$
declare k public.share_links; o public.orders; d public.design_outputs; j public.design_jobs; q public.quotes;
  v_ok boolean := coalesce((p->>'approve')::boolean, false);
  v_name text := nullif(trim(p->>'name'), ''); v_note text := nullif(trim(p->>'note'), '');
begin
  k := public.os_share_find(p_token);
  if k.id is null or k.kind not in ('approval', 'quote') then raise exception 'This link has expired. Please ask us for a new one.'; end if;
  if v_name is null then raise exception 'Please type your name'; end if;
  if not v_ok and v_note is null then raise exception 'Please tell us what to change'; end if;
  if k.kind = 'quote' then
    if p->>'what' <> 'quote' then raise exception 'Unknown answer'; end if;
    select * into q from public.quotes where id = k.ref_id for update;
    if public.os_quote_spec_ok(q.id) and v_ok then return 'already'; end if;
    insert into public.quote_spec_approvals (quote_id, spec_hash, approved, method, customer_name, note, recorded_by)
    values (q.id, public.os_quote_spec_hash(q.id), v_ok, 'link', v_name, v_note, null);
    if q.lead_id is not null then
      insert into public.lead_activities (lead_id, kind, body, meta, created_by)
      values (q.lead_id, 'note', 'Customer ' || case when v_ok then 'approved' else 'asked to change' end || ' the final sizes and details of ' ||
              coalesce(q.number, 'the quote') || ' on the link (typed name: ' || v_name || ')' || coalesce(': ' || v_note, ''), jsonb_build_object('quote_id', q.id), k.created_by);
    end if;
    if not v_ok then update public.share_links set closed_at = now() where id = k.id; end if;
    perform public.os_notify('sales.spec_approved', 'Customer ' || case when v_ok then 'approved the sizes' else 'asked for changes' end || ' · ' || coalesce(q.number, 'quote'),
      coalesce(v_note, 'Final sizes and details approved'), '/sales/quotes/' || q.id, coalesce(q.salesperson_id, k.created_by), 'quote', q.id);
    return case when v_ok then 'approved' else 'changes' end;
  end if;
  select * into o from public.orders where id = k.order_id for update;
  if p->>'what' = 'materials' then
    if o.materials_status = 'approved' then return 'already'; end if;
    if v_ok then
      if exists (select 1 from public.os_order_material_gaps(o.id)) then raise exception 'Some items are not complete yet. We will send the link again.'; end if;
      update public.orders set materials_status = 'approved', materials_method = 'link', materials_approved_at = now() where id = o.id;
      update public.quote_line_material_sets s set approved_at = now() from public.quote_lines l where l.id = s.line_id and l.quote_id = o.quote_id;
      perform public.os_order_event(o.id, 'materials_approved', 'Customer approved the materials on the link (typed name: ' || v_name || ')' || coalesce(' · ' || v_note, ''));
      perform public.os_order_refresh(o.id);
    else
      perform public.os_order_event(o.id, 'materials_changes', 'Customer asked for changes to the materials (' || v_name || '): ' || v_note);
    end if;
  elsif p->>'what' = 'drawing' then
    select * into d from public.design_outputs where id = (p->>'id')::uuid for update;
    select * into j from public.design_jobs where id = d.job_id;
    if d.id is null or j.order_id <> o.id then raise exception 'Drawing not found'; end if;
    if d.status <> 'sent' then return 'already'; end if;
    update public.design_outputs set status = case when v_ok then 'approved' else 'declined' end, decided_at = now(),
      decision_method = 'link', decision_note = concat_ws(' · ', 'Customer: ' || v_name, v_note) where id = d.id;
    if not exists (select 1 from public.design_outputs x where x.job_id = j.id and x.status = 'sent') or not v_ok then
      update public.design_jobs set status = 'in_progress' where id = j.id and status = 'customer_review';
    end if;
    perform public.os_order_event(o.id, case when v_ok then 'design_approved' else 'design_declined' end,
      'Customer ' || case when v_ok then 'approved' else 'asked for changes to' end || ' ' || replace(d.kind, '_', ' ') || ' v' || d.version || ' on the link' || coalesce(': ' || v_note, ''));
    perform public.os_notify('design.output_decided', case when v_ok then 'Approved by the customer · ' else 'Changes asked · ' end || coalesce(o.number, 'order'),
      coalesce(v_note, replace(d.kind, '_', ' ') || ' v' || d.version), '/design/jobs/' || j.id, j.designer_id, 'design_job', j.id);
  else
    raise exception 'Unknown answer';
  end if;
  perform public.os_notify('sales.customer_approved', 'Customer ' || case when v_ok then 'approved' else 'asked for changes' end || ' · ' || coalesce(o.number, 'order'),
    coalesce(v_note, case when p->>'what' = 'materials' then 'Materials' else 'Drawing' end), '/orders/' || o.id, o.salesperson_id, 'order', o.id);
  return case when v_ok then 'approved' else 'changes' end;
end;
$$;

create or replace view public.share_link_list as
select s.id, s.kind, s.ref_id, s.lead_id, s.order_id, s.created_at, s.views, s.first_seen_at, s.last_seen_at, s.closed_at,
       coalesce(bk.title, pr.name, case s.kind when 'card' then 'Visiting card' when 'approval' then 'Approval page' when 'quote' then 'Sizes to approve' end) as what,
       l.title as lead_title,
       (select coalesce(sum(v.seconds), 0) from public.share_views v where v.link_id = s.id) as seconds,
       (select coalesce(jsonb_agg(jsonb_build_object('page', x.page_no, 'seconds', x.secs) order by x.secs desc), '[]')
          from (select page_no, sum(seconds) as secs from public.share_views v where v.link_id = s.id and page_no is not null group by page_no order by 2 desc limit 5) x) as top_pages
from public.share_links s left join public.catalogue_books bk on s.kind = 'book' and bk.id = s.ref_id
left join public.products pr on s.kind = 'product' and pr.id = s.ref_id left join public.leads l on l.id = s.lead_id
where s.created_by = auth.uid() or public.os_is_top_exec() or (s.lead_id is not null and exists (select 1 from public.sales_lead_list x where x.id = s.lead_id));

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- Grants
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
revoke all on function public.os_quote_check(uuid), public.os_quote_guard(uuid), public.os_quote_terms_set(uuid, text),
  public.os_quote_terms_ask(uuid, text), public.os_quote_terms_withdraw(uuid), public.os_quote_terms_decide(uuid, boolean, text),
  public.os_my_terms_approvals(), public.os_quote_checks_ack(uuid, jsonb), public.os_quote_spec_record(uuid, jsonb),
  public.os_quote_terms_can_decide(uuid), public.os_quote_spec_hash(uuid), public.os_quote_spec_needed(uuid), public.os_quote_spec_ok(uuid)
  from public, anon;
grant execute on function public.os_quote_check(uuid), public.os_quote_guard(uuid), public.os_quote_terms_set(uuid, text),
  public.os_quote_terms_ask(uuid, text), public.os_quote_terms_withdraw(uuid), public.os_quote_terms_decide(uuid, boolean, text),
  public.os_my_terms_approvals(), public.os_quote_checks_ack(uuid, jsonb), public.os_quote_spec_record(uuid, jsonb)
  to authenticated;
revoke all on function public.os_share_view(text), public.os_approval_answer(text, jsonb) from public, anon, authenticated;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Changes stay on the quote. Sizes, notes, pictures and prices from Costing belong to the quote line only;
--    nothing here ever changes the product. Revisions and copies of a quote carry them over in full,
--    including the link to the Costing price (catalogue items with a changed size too).
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_quote_lines_keep_cost()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  -- A revision (os_quote_derive) copies lines without the Costing link: take it from the line it copied
  if new.cost_sheet_id is null and new.line_kind = 'product' and new.unit_mrp is not null then
    select l.cost_sheet_id, l.costing_request_id into new.cost_sheet_id, new.costing_request_id
    from public.quote_lines l
    join public.quotes q on q.id = new.quote_id and l.quote_id = q.parent_quote_id
    where l.cost_sheet_id is not null and l.product_id is not distinct from new.product_id
      and l.description is not distinct from new.description and l.unit_mrp = new.unit_mrp and l.dims = new.dims
    order by l.sort limit 1;
  end if;
  return new;
end;
$$;

-- Copy a past quote to another enquiry: keep the Costing link as well
create or replace function public.os_quote_copy_to(p_quote uuid, p_lead uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  q public.quotes;
  v_id uuid;
  ln public.quote_lines;
  v_line uuid;
  st public.quote_line_material_sets;
  v_set uuid;
begin
  select * into q from public.quotes where id = p_quote;
  if not found or not public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id) then
    raise exception 'Quote not found';
  end if;
  v_id := public.os_quote_create(p_lead, case when q.quote_type in ('selection', 'primary') then q.quote_type else 'primary' end, q.brand_id);
  update public.quotes set show_gst = q.show_gst, show_unit_discounted = q.show_unit_discounted,
         show_discount_total = q.show_discount_total, notes = q.notes
   where id = v_id;
  for ln in select * from public.quote_lines where quote_id = p_quote order by sort loop
    insert into public.quote_lines (quote_id, sort, line_kind, product_id, brand_id, description, qty, unit_mrp,
                                    discount_pct, amount, dims, placement, customisation_required, customisation_note,
                                    option_group, mrp_overridden, gst_rate, image_path, cost_sheet_id, costing_request_id)
    values (v_id, ln.sort, ln.line_kind, ln.product_id, ln.brand_id, ln.description, ln.qty,
            case when ln.product_id is not null and not coalesce(ln.mrp_overridden, false)
                 then coalesce((select p.mrp from public.products p where p.id = ln.product_id and not p.archived), ln.unit_mrp)
                 else ln.unit_mrp end,
            ln.discount_pct, ln.amount, ln.dims, ln.placement, ln.customisation_required, ln.customisation_note,
            ln.option_group, ln.mrp_overridden, ln.gst_rate, ln.image_path, ln.cost_sheet_id, ln.costing_request_id)
    returning id into v_line;
    for st in select * from public.quote_line_material_sets where line_id = ln.id order by sort loop
      insert into public.quote_line_material_sets (line_id, qty, sort, note) values (v_line, st.qty, st.sort, st.note)
      returning id into v_set;
      insert into public.quote_material_choices (set_id, slot_key, finish_option_id)
      select v_set, slot_key, finish_option_id from public.quote_material_choices where set_id = st.id;
    end loop;
  end loop;
  perform public.os_quote_recalc(v_id);
  insert into public.lead_activities (lead_id, kind, body, meta, created_by)
  values (p_lead, 'note', 'Quote copied from ' || coalesce(q.number, 'an earlier quote'), jsonb_build_object('quote_id', v_id, 'from', p_quote), auth.uid());
  return v_id;
end;
$$;
revoke all on function public.os_quote_copy_to(uuid, uuid) from public, anon;
grant execute on function public.os_quote_copy_to(uuid, uuid) to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270126100000', 'quote_guard');
commit;
select 'Step 29 done: the quote check is on' as result;
