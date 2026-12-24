-- Step 30: quote requests (ask a salesperson for a quote with a voice note; they confirm each point). Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270127100000') then raise exception 'Step already run: 20270127100000_quote_requests.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Quote requests: the GM, MD or Sales Head asks a salesperson for a quote in one go, by a short form and/or a voice
-- note. The salesperson must tick each point to say they understood it (or ask a question) before they start, and the
-- quote is then made from the request with the items, sizes, payment terms and notes already filled in.
-- Additive only. No SalaryBox table is touched.

create table if not exists public.quote_briefs (
  id uuid primary key default gen_random_uuid(),
  ref_no bigserial,
  asked_by uuid not null references public.profiles (id),
  assigned_to uuid not null references public.profiles (id),
  lead_id uuid references public.leads (id) on delete set null,
  customer_name text,
  customer_phone text,
  city text,
  brand_id uuid references public.brands (id),
  segment_code text,
  items jsonb not null default '[]',          -- [{product_id, name, qty, dims {l,w,h,...}, finish, note}]
  budget numeric,
  max_discount_pct numeric,
  payment_schedule text references public.payment_schedules (code),
  delivery_by date,
  due_at timestamptz,                         -- when the quote must be ready
  urgent boolean not null default false,
  instructions text,
  transcript text,                            -- the words of the voice note
  voice_path text,                            -- os-files path of the voice note (served by the server only)
  voice_seconds int,
  status text not null default 'sent' check (status in ('sent', 'question', 'understood', 'quote_made', 'done', 'cancelled')),
  understood_at timestamptz,
  understood_points jsonb,
  quote_id uuid references public.quotes (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists quote_briefs_assigned on public.quote_briefs (assigned_to, status);
create index if not exists quote_briefs_asked on public.quote_briefs (asked_by, status);
create index if not exists quote_briefs_quote on public.quote_briefs (quote_id);

create table if not exists public.quote_brief_events (
  id uuid primary key default gen_random_uuid(),
  brief_id uuid not null references public.quote_briefs (id) on delete cascade,
  kind text not null check (kind in ('created', 'changed', 'question', 'answer', 'understood', 'quote_made', 'sent', 'cancelled')),
  body text,
  created_by uuid references public.profiles (id),
  created_at timestamptz not null default now()
);
create index if not exists quote_brief_events_brief on public.quote_brief_events (brief_id, created_at);

alter table public.quote_briefs enable row level security;
alter table public.quote_brief_events enable row level security;
revoke all on public.quote_briefs, public.quote_brief_events from anon, authenticated;
-- Read and write only through the functions below

-- Who may ask for quotes: GM, MD, Super Admin, and the Sales Head (anyone who approves sales leads)
create or replace function public.os_brief_can_ask()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or coalesce(public.os_am_super_admin(), false)
    or coalesce(public.os_has_permission('sales.leads', 'approve'), false));
$$;

create or replace function public.os_brief_can_see(b public.quote_briefs)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (b.asked_by = auth.uid() or b.assigned_to = auth.uid() or public.os_is_top_exec()
    or coalesce(public.os_am_super_admin(), false) or public.os_can_see_owned('sales.quotes', b.assigned_to, b.brand_id));
$$;

create or replace function public.os_brief_log(p_brief uuid, p_kind text, p_body text)
returns void language sql security definer set search_path = public as $$
  insert into public.quote_brief_events (brief_id, kind, body, created_by) values (p_brief, p_kind, nullif(btrim(p_body), ''), auth.uid());
$$;

-- Create or change a request. Changing it after the salesperson said "understood" asks them to confirm again.
create or replace function public.os_quote_brief_save(p_id uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  b public.quote_briefs;
  v_to uuid := nullif(p->>'assigned_to', '')::uuid;
  v_lead public.leads;
  v_items jsonb := coalesce(p->'items', '[]');
  v_name text;
begin
  if not public.os_brief_can_ask() then
    raise exception 'Only the GM, MD and Sales Head can ask for quotes this way' using errcode = '42501';
  end if;
  if v_to is null then raise exception 'Choose who makes the quote'; end if;
  if not (public.os_is_top_exec() or coalesce(public.os_am_super_admin(), false)
          or public.os_can_act_owned('sales.leads', 'approve', v_to)) then
    raise exception 'You can only ask people in your team' using errcode = '42501';
  end if;
  if nullif(p->>'lead_id', '') is not null then
    select * into v_lead from public.leads where id = (p->>'lead_id')::uuid and deleted_at is null;
    if not found then raise exception 'Enquiry not found'; end if;
  elsif nullif(btrim(p->>'customer_name'), '') is null then
    raise exception 'Choose the enquiry or type the customer name';
  end if;
  if jsonb_typeof(v_items) <> 'array' then raise exception 'Items must be a list'; end if;
  if jsonb_array_length(v_items) = 0 and nullif(btrim(coalesce(p->>'instructions', '') || coalesce(p->>'transcript', '')), '') is null then
    raise exception 'Add the items, or say them in a voice note';
  end if;
  if nullif(p->>'max_discount_pct', '') is not null and ((p->>'max_discount_pct')::numeric < 0 or (p->>'max_discount_pct')::numeric > 90) then
    raise exception 'Discount must be between 0 and 90%%';
  end if;
  v_name := coalesce(nullif(btrim(p->>'customer_name'), ''), (select c.name from public.contacts c where c.id = v_lead.contact_id), v_lead.title);

  if p_id is null then
    insert into public.quote_briefs (asked_by, assigned_to, lead_id, customer_name, customer_phone, city, brand_id, segment_code,
      items, budget, max_discount_pct, payment_schedule, delivery_by, due_at, urgent, instructions, transcript)
    values (me, v_to, v_lead.id, v_name, nullif(btrim(p->>'customer_phone'), ''),
      coalesce(nullif(btrim(p->>'city'), ''), v_lead.city),
      coalesce(nullif(p->>'brand_id', '')::uuid, v_lead.brand_id), coalesce(nullif(p->>'segment_code', ''), v_lead.segment_code),
      v_items, nullif(p->>'budget', '')::numeric, nullif(p->>'max_discount_pct', '')::numeric, nullif(p->>'payment_schedule', ''),
      nullif(p->>'delivery_by', '')::date, coalesce(nullif(p->>'due_at', '')::timestamptz, now() + interval '4 hours'),
      coalesce((p->>'urgent')::boolean, false), nullif(btrim(p->>'instructions'), ''), nullif(btrim(p->>'transcript'), ''))
    returning * into b;
    perform public.os_brief_log(b.id, 'created', null);
    perform public.os_notify('sales.brief_new', (case when b.urgent then 'Urgent: ' else '' end) || 'Make a quote for ' || coalesce(b.customer_name, 'a customer'),
      'From ' || coalesce((select full_name from public.profiles where id = me), 'your manager') || '. Open it and confirm you understood.',
      '/sales/quote-requests/' || b.id, b.assigned_to, 'quote_brief', b.id);
    return b.id;
  end if;

  select * into b from public.quote_briefs where id = p_id for update;
  if not found then raise exception 'Request not found'; end if;
  if b.asked_by <> me and not public.os_is_top_exec() then raise exception 'Only the person who asked can change it' using errcode = '42501'; end if;
  if b.status not in ('sent', 'question', 'understood') then raise exception 'The quote is already made. Tell them in the quote''s discussion instead.'; end if;
  update public.quote_briefs set assigned_to = v_to, lead_id = v_lead.id, customer_name = v_name,
    customer_phone = nullif(btrim(p->>'customer_phone'), ''), city = coalesce(nullif(btrim(p->>'city'), ''), v_lead.city),
    brand_id = coalesce(nullif(p->>'brand_id', '')::uuid, v_lead.brand_id), segment_code = coalesce(nullif(p->>'segment_code', ''), v_lead.segment_code),
    items = v_items, budget = nullif(p->>'budget', '')::numeric, max_discount_pct = nullif(p->>'max_discount_pct', '')::numeric,
    payment_schedule = nullif(p->>'payment_schedule', ''), delivery_by = nullif(p->>'delivery_by', '')::date,
    due_at = coalesce(nullif(p->>'due_at', '')::timestamptz, due_at), urgent = coalesce((p->>'urgent')::boolean, urgent),
    instructions = nullif(btrim(p->>'instructions'), ''), transcript = coalesce(nullif(btrim(p->>'transcript'), ''), transcript),
    status = 'sent', understood_at = null, understood_points = null, updated_at = now()
  where id = p_id returning * into b;
  perform public.os_brief_log(b.id, 'changed', nullif(btrim(p->>'change_note'), ''));
  perform public.os_notify('sales.brief_new', 'Quote request changed: ' || coalesce(b.customer_name, ''),
    'Please read it again and confirm.', '/sales/quote-requests/' || b.id, b.assigned_to, 'quote_brief', b.id);
  return b.id;
end;
$$;

create or replace function public.os_quote_brief_get(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b public.quote_briefs;
begin
  select * into b from public.quote_briefs where id = p_id;
  if not found or not public.os_brief_can_see(b) then raise exception 'Request not found'; end if;
  return to_jsonb(b) - 'voice_path' || jsonb_build_object(
    'has_voice', b.voice_path is not null,
    'asked_by_name', (select full_name from public.profiles where id = b.asked_by),
    'assigned_to_name', (select full_name from public.profiles where id = b.assigned_to),
    'brand_name', (select name from public.brands where id = b.brand_id),
    'schedule_text', case when b.payment_schedule is null then null else public.os_schedule_text(b.payment_schedule) end,
    'quote_number', (select number from public.quotes where id = b.quote_id),
    'is_asker', b.asked_by = auth.uid() or public.os_is_top_exec(),
    'is_maker', b.assigned_to = auth.uid(),
    'items', (select coalesce(jsonb_agg(i || jsonb_build_object(
        'product_name', pr.name, 'product_code', coalesce(pr.code, pr.legacy_code), 'image_path', pr.image_path, 'catalogue_dims', pr.dims, 'mrp', pr.mrp)
        order by o), '[]')
      from jsonb_array_elements(b.items) with ordinality as x(i, o)
      left join public.products pr on pr.id = nullif(i->>'product_id', '')::uuid),
    'events', (select coalesce(jsonb_agg(jsonb_build_object('kind', e.kind, 'body', e.body, 'at', e.created_at,
        'by', (select full_name from public.profiles where id = e.created_by)) order by e.created_at), '[]')
      from public.quote_brief_events e where e.brief_id = b.id));
end;
$$;

create or replace function public.os_quote_brief_for_quote(p_quote uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v uuid;
begin
  select id into v from public.quote_briefs where quote_id = p_quote order by created_at desc limit 1;
  if v is null then return null; end if;
  return public.os_quote_brief_get(v);
end;
$$;

-- p_scope: 'mine' (I make them), 'asked' (I asked), 'all' (everything I can see)
create or replace function public.os_quote_brief_list(p_scope text default 'mine', p_open_only boolean default true)
returns table (id uuid, ref_no bigint, customer_name text, city text, status text, urgent boolean, due_at timestamptz,
  created_at timestamptz, asked_by_name text, assigned_to_name text, items_count int, quote_id uuid, quote_number text, has_voice boolean, late boolean)
language sql stable security definer set search_path = public as $$
  select b.id, b.ref_no, b.customer_name, b.city, b.status, b.urgent, b.due_at, b.created_at,
    (select full_name from public.profiles where id = b.asked_by), (select full_name from public.profiles where id = b.assigned_to),
    jsonb_array_length(b.items), b.quote_id, (select number from public.quotes where id = b.quote_id), b.voice_path is not null,
    b.status in ('sent', 'question', 'understood') and b.due_at < now()
  from public.quote_briefs b
  where public.os_brief_can_see(b)
    and case p_scope when 'mine' then b.assigned_to = auth.uid() when 'asked' then b.asked_by = auth.uid() else true end
    and (not p_open_only or b.status in ('sent', 'question', 'understood', 'quote_made'))
  order by (b.status in ('sent', 'question')) desc, b.urgent desc, b.due_at nulls last, b.created_at desc
  limit 200;
$$;

-- The salesperson ticks each point to confirm they understood it
create or replace function public.os_quote_brief_understood(p_id uuid, p_points jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare b public.quote_briefs;
begin
  select * into b from public.quote_briefs where id = p_id for update;
  if not found or b.assigned_to <> auth.uid() then raise exception 'Only the person making the quote can confirm' using errcode = '42501'; end if;
  if b.status not in ('sent', 'question') then raise exception 'Already confirmed'; end if;
  update public.quote_briefs set status = 'understood', understood_at = now(), understood_points = p_points, updated_at = now() where id = p_id;
  perform public.os_brief_log(p_id, 'understood', null);
end;
$$;

create or replace function public.os_quote_brief_ask(p_id uuid, p_text text)
returns void language plpgsql security definer set search_path = public as $$
declare b public.quote_briefs;
begin
  select * into b from public.quote_briefs where id = p_id for update;
  if not found or b.assigned_to <> auth.uid() then raise exception 'Only the person making the quote can ask here' using errcode = '42501'; end if;
  if nullif(btrim(p_text), '') is null then raise exception 'Type your question'; end if;
  if b.status in ('done', 'cancelled') then raise exception 'This request is closed'; end if;
  update public.quote_briefs set status = case when status in ('sent', 'understood') then 'question' else status end, updated_at = now() where id = p_id;
  perform public.os_brief_log(p_id, 'question', p_text);
  perform public.os_notify('sales.brief_question', 'Question on the quote for ' || coalesce(b.customer_name, ''), left(btrim(p_text), 200),
    '/sales/quote-requests/' || b.id, b.asked_by, 'quote_brief', b.id);
end;
$$;

create or replace function public.os_quote_brief_answer(p_id uuid, p_text text)
returns void language plpgsql security definer set search_path = public as $$
declare b public.quote_briefs;
begin
  select * into b from public.quote_briefs where id = p_id for update;
  if not found or not (b.asked_by = auth.uid() or public.os_is_top_exec()) then raise exception 'Only the person who asked can answer' using errcode = '42501'; end if;
  if nullif(btrim(p_text), '') is null then raise exception 'Type your answer'; end if;
  update public.quote_briefs set status = case when status = 'question' then 'sent' else status end, updated_at = now() where id = p_id;
  perform public.os_brief_log(p_id, 'answer', p_text);
  perform public.os_notify('sales.brief_answer', 'Answer on the quote for ' || coalesce(b.customer_name, ''), left(btrim(p_text), 200),
    '/sales/quote-requests/' || b.id, b.assigned_to, 'quote_brief', b.id);
end;
$$;

create or replace function public.os_quote_brief_cancel(p_id uuid, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare b public.quote_briefs;
begin
  select * into b from public.quote_briefs where id = p_id for update;
  if not found or not (b.asked_by = auth.uid() or public.os_is_top_exec()) then raise exception 'Only the person who asked can cancel it' using errcode = '42501'; end if;
  if b.status in ('done', 'cancelled') then return; end if;
  update public.quote_briefs set status = 'cancelled', updated_at = now() where id = p_id;
  perform public.os_brief_log(p_id, 'cancelled', p_note);
  perform public.os_notify('sales.brief_answer', 'Quote request cancelled: ' || coalesce(b.customer_name, ''), nullif(btrim(p_note), ''),
    '/sales/quote-requests/' || b.id, b.assigned_to, 'quote_brief', b.id);
end;
$$;

-- Make the quote from the request: the enquiry (made if needed), the items with sizes, the payment terms
create or replace function public.os_quote_brief_start(p_id uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  b public.quote_briefs;
  v_lead uuid;
  v_contact uuid;
  v_q uuid;
  it jsonb;
  pr public.products;
  v_sort int := 0;
  v_dims jsonb;
  v_note text;
  v_asker text;
begin
  select * into b from public.quote_briefs where id = p_id for update;
  if not found or b.assigned_to <> me then raise exception 'Only the person asked can make this quote' using errcode = '42501'; end if;
  if b.status = 'quote_made' and b.quote_id is not null then return b.quote_id; end if;
  if b.status <> 'understood' then raise exception 'First tick every point to confirm you understood it (or wait for the answer to your question)'; end if;
  v_asker := coalesce((select full_name from public.profiles where id = b.asked_by), 'manager');

  v_lead := b.lead_id;
  if v_lead is null then
    insert into public.contacts (kind, is_company, name, phone, city, lead_source)
    values ('customer', false, b.customer_name, b.customer_phone, b.city, 'other') returning id into v_contact;
    insert into public.leads (title, contact_id, owner_id, brand_id, segment_code, source_code, stage_code, kind, city,
                              expected_value, next_followup_at, created_by)
    values (b.customer_name, v_contact, me, b.brand_id, coalesce(b.segment_code, 'showroom'), 'other', 'qualified', 'lead', b.city,
            b.budget, now() + interval '1 day', me)
    returning id into v_lead;
    update public.quote_briefs set lead_id = v_lead where id = p_id;
  end if;
  insert into public.lead_activities (lead_id, kind, body, created_by)
  values (v_lead, 'note', 'Quote requested by ' || v_asker || coalesce(': ' || b.instructions, ''), me);

  v_q := public.os_quote_create(v_lead, 'primary', b.brand_id);

  for it in select x from jsonb_array_elements(b.items) x loop
    v_sort := v_sort + 10;
    pr := null;
    if nullif(it->>'product_id', '') is not null then
      select * into pr from public.products where id = (it->>'product_id')::uuid;
    end if;
    v_dims := coalesce(nullif(it->'dims', 'null'::jsonb), '{}');
    v_dims := (select coalesce(jsonb_object_agg(k, to_jsonb(public.os_num(v #>> '{}'))), '{}') from jsonb_each(v_dims) e(k, v)
               where public.os_num(v #>> '{}') is not null and public.os_num(v #>> '{}') > 0);
    if pr.id is not null and v_dims <> '{}' and exists (
        select 1 from jsonb_each(v_dims) e(k, v)
        where k in ('l', 'w', 'h', 'sh', 'bh', 'dia') and public.os_num(pr.dims->>k) is not null and public.os_num(v #>> '{}') <> public.os_num(pr.dims->>k)) then
      v_dims := v_dims || jsonb_build_object('why', 'Asked by ' || v_asker);
    end if;
    if pr.id is not null and v_dims = '{}' then v_dims := coalesce(pr.dims, '{}'); end if;
    v_note := nullif(btrim(concat_ws('. ', nullif(btrim(it->>'finish'), ''), nullif(btrim(it->>'note'), ''))), '');
    insert into public.quote_lines (quote_id, sort, line_kind, product_id, brand_id, description, qty, unit_mrp, discount_pct, amount,
                                    dims, customisation_required, customisation_note, gst_rate)
    values (v_q, v_sort, 'product', pr.id, coalesce(pr.brand_id, b.brand_id),
            coalesce(pr.name, nullif(btrim(it->>'name'), ''), 'Item'), greatest(coalesce(public.os_num(it->>'qty'), 1), 1),
            pr.mrp, 0, case when pr.mrp is null then null else round(greatest(coalesce(public.os_num(it->>'qty'), 1), 1) * pr.mrp, 0) end,
            v_dims, v_note is not null, v_note, coalesce(pr.gst_rate, 18));
  end loop;
  perform public.os_quote_recalc(v_q);
  if b.payment_schedule is not null then perform public.os_quote_terms_set(v_q, b.payment_schedule); end if;

  update public.quote_briefs set status = 'quote_made', quote_id = v_q, updated_at = now() where id = p_id;
  perform public.os_brief_log(p_id, 'quote_made', (select number from public.quotes where id = v_q));
  perform public.os_notify('sales.brief_answer', 'Quote started for ' || coalesce(b.customer_name, ''),
    coalesce((select full_name from public.profiles where id = me), 'They') || ' started the quote from your request.',
    '/sales/quote-requests/' || b.id, b.asked_by, 'quote_brief', b.id);
  return v_q;
end;
$$;

-- When the quote is sent, the request is done and the person who asked is told
create or replace function public.os_quote_brief_on_sent()
returns trigger language plpgsql security definer set search_path = public as $$
declare b public.quote_briefs;
begin
  if new.state = 'sent' and old.state is distinct from 'sent' then
    for b in select * from public.quote_briefs where quote_id = new.id and status = 'quote_made' loop
      update public.quote_briefs set status = 'done', updated_at = now() where id = b.id;
      insert into public.quote_brief_events (brief_id, kind, body, created_by) values (b.id, 'sent', new.number, auth.uid());
      perform public.os_notify('sales.brief_answer', 'Quote sent: ' || coalesce(new.number, '') || ' for ' || coalesce(b.customer_name, ''),
        'The quote you asked for is with the customer.', '/sales/quotes/' || new.id, b.asked_by, 'quote', new.id);
    end loop;
  end if;
  return new;
end;
$$;
drop trigger if exists quotes_brief_sent on public.quotes;
create trigger quotes_brief_sent after update of state on public.quotes for each row execute function public.os_quote_brief_on_sent();

insert into public.notification_events (key, module_code, name, description, urgent, default_channels, sort) values
  ('sales.brief_new', 'sales.quotes', 'Quote request for you', 'Your manager asked you to make a quote', true, '{in_app,push}', 34),
  ('sales.brief_question', 'sales.quotes', 'Question on your quote request', 'The salesperson asked a question about your quote request', true, '{in_app,push}', 35),
  ('sales.brief_answer', 'sales.quotes', 'Quote request update', 'An answer, a change or progress on a quote request', false, '{in_app,push}', 36)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select x.k, 'owner', null, '{in_app,push}'::text[] from (values ('sales.brief_new'), ('sales.brief_question'), ('sales.brief_answer')) as x(k)
where not exists (select 1 from public.notification_rules r where r.event_key = x.k);

do $$
declare f text;
begin
  foreach f in array array['os_brief_can_ask()', 'os_brief_can_see(public.quote_briefs)', 'os_brief_log(uuid, text, text)',
    'os_quote_brief_save(uuid, jsonb)', 'os_quote_brief_get(uuid)', 'os_quote_brief_for_quote(uuid)', 'os_quote_brief_list(text, boolean)',
    'os_quote_brief_understood(uuid, jsonb)', 'os_quote_brief_ask(uuid, text)', 'os_quote_brief_answer(uuid, text)',
    'os_quote_brief_cancel(uuid, text)', 'os_quote_brief_start(uuid)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
revoke all on function public.os_brief_log(uuid, text, text) from authenticated;
grant select, update on public.quote_briefs to service_role;

insert into supabase_migrations.schema_migrations (version, name) values ('20270127100000', 'quote_requests');
commit;
select 'Step 30 done: quote requests are on' as result;
