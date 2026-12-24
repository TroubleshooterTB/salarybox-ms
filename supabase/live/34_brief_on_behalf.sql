-- Step 34: quote requests noted on behalf of the MD, GM or Sales Head. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270131100000') then raise exception 'Step already run: 20270131100000_brief_on_behalf.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Quote requests recorded on behalf of the MD, GM or Sales Head: when the MD walks up to a salesperson and asks for a
-- quote in person, anyone in sales records it (voice note and form) for them. The request shows who asked and who
-- recorded it; the person who asked is told and can check, change or cancel it. Additive: one column, one alert, and
-- the request functions redefined with the recorder allowed where the asker was.

alter table public.quote_briefs add column if not exists recorded_by uuid references public.profiles (id);

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('sales.brief_recorded', 'sales.quotes', 'Quote request noted for you', 'A salesperson recorded a quote request you gave in person; check it', false, 133)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select 'sales.brief_recorded', 'owner', null, '{in_app,push}'::text[]
where not exists (select 1 from public.notification_rules r where r.event_key = 'sales.brief_recorded');

-- Who can be chosen: the people a request can be on behalf of, and who can make the quote
create or replace function public.os_brief_record_options()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'can_record', coalesce(public.os_has_permission('sales.quotes', 'create'), false),
    'can_ask', public.os_brief_can_ask(),
    'askers', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'full_name', x.full_name, 'job_title', x.job_title) order by x.top desc, x.full_name), '[]')
      from (select p.id, p.full_name, p.job_title, public.os_is_top_exec(p.id) as top
            from public.profiles p
            where lower(coalesce(p.status, 'active')) = 'active' and p.id <> auth.uid()
              and not exists (select 1 from public.user_access ua where ua.user_id = p.id and not ua.is_active)
              and (public.os_is_top_exec(p.id) or coalesce(public.os_has_permission('sales.leads', 'approve', p.id), false))) x),
    'makers', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'full_name', p.full_name, 'job_title', p.job_title) order by p.full_name), '[]')
      from public.profiles p
      where lower(coalesce(p.status, 'active')) = 'active' and coalesce(public.os_has_permission('sales.quotes', 'create', p.id), false)
        and not exists (select 1 from public.user_access ua where ua.user_id = p.id and not ua.is_active)))
  where auth.uid() is not null;
$$;

create or replace function public.os_brief_can_see(b public.quote_briefs)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (b.asked_by = auth.uid() or b.recorded_by = auth.uid() or b.assigned_to = auth.uid() or public.os_is_top_exec()
    or coalesce(public.os_am_super_admin(), false) or public.os_can_see_owned('sales.quotes', b.assigned_to, b.brand_id));
$$;

create or replace function public.os_quote_brief_save(p_id uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  b public.quote_briefs;
  v_to uuid := nullif(p->>'assigned_to', '')::uuid;
  v_lead public.leads;
  v_items jsonb := coalesce(p->'items', '[]');
  v_name text;
  v_for uuid := nullif(p->>'on_behalf_of', '')::uuid;
  v_asker uuid := me;
  v_rec uuid;
  v_old public.quote_briefs;
begin
  if p_id is not null then
    select * into v_old from public.quote_briefs where id = p_id;
    if found and v_old.recorded_by = me then v_for := v_old.asked_by; end if;
  end if;
  if v_to is null then raise exception 'Choose who makes the quote'; end if;
  if v_for is not null and v_for <> me then
    -- recorded by a salesperson for the MD, GM or Sales Head who asked in person
    if not coalesce(public.os_has_permission('sales.quotes', 'create'), false) then
      raise exception 'You cannot record quote requests' using errcode = '42501';
    end if;
    if not (public.os_is_top_exec(v_for) or coalesce(public.os_has_permission('sales.leads', 'approve', v_for), false)) then
      raise exception 'Choose the MD, GM or Sales Head who asked';
    end if;
    if not coalesce(public.os_has_permission('sales.quotes', 'create', v_to), false) then
      raise exception 'This person cannot make quotes';
    end if;
    v_asker := v_for; v_rec := me;
  else
    if not public.os_brief_can_ask() then
      raise exception 'Choose who asked for this quote (MD, GM or Sales Head)' using errcode = '42501';
    end if;
    if not (public.os_is_top_exec() or coalesce(public.os_am_super_admin(), false)
            or public.os_can_act_owned('sales.leads', 'approve', v_to)) then
      raise exception 'You can only ask people in your team' using errcode = '42501';
    end if;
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
    insert into public.quote_briefs (asked_by, recorded_by, assigned_to, lead_id, customer_name, customer_phone, city, brand_id, segment_code,
      items, budget, max_discount_pct, payment_schedule, delivery_by, due_at, urgent, instructions, transcript)
    values (v_asker, v_rec, v_to, v_lead.id, v_name, nullif(btrim(p->>'customer_phone'), ''),
      coalesce(nullif(btrim(p->>'city'), ''), v_lead.city),
      coalesce(nullif(p->>'brand_id', '')::uuid, v_lead.brand_id), coalesce(nullif(p->>'segment_code', ''), v_lead.segment_code),
      v_items, nullif(p->>'budget', '')::numeric, nullif(p->>'max_discount_pct', '')::numeric, nullif(p->>'payment_schedule', ''),
      nullif(p->>'delivery_by', '')::date, coalesce(nullif(p->>'due_at', '')::timestamptz, now() + interval '4 hours'),
      coalesce((p->>'urgent')::boolean, false), nullif(btrim(p->>'instructions'), ''), nullif(btrim(p->>'transcript'), ''))
    returning * into b;
    perform public.os_brief_log(b.id, 'created', null);
    if b.assigned_to <> me then
      perform public.os_notify('sales.brief_new', (case when b.urgent then 'Urgent: ' else '' end) || 'Make a quote for ' || coalesce(b.customer_name, 'a customer'),
        'From ' || coalesce((select full_name from public.profiles where id = b.asked_by), 'your manager')
          || case when v_rec is not null then ', recorded by ' || coalesce((select full_name from public.profiles where id = me), 'a colleague') else '' end
          || '. Open it and confirm you understood.',
        '/sales/quote-requests/' || b.id, b.assigned_to, 'quote_brief', b.id);
    end if;
    if v_rec is not null then
      perform public.os_notify('sales.brief_recorded', coalesce((select full_name from public.profiles where id = me), 'A salesperson')
          || ' noted your quote request: ' || coalesce(b.customer_name, 'a customer'),
        'Check it is what you asked. Change or add anything in one tap.', '/sales/quote-requests/' || b.id, b.asked_by, 'quote_brief', b.id);
    end if;
    return b.id;
  end if;

  select * into b from public.quote_briefs where id = p_id for update;
  if not found then raise exception 'Request not found'; end if;
  if b.asked_by <> me and b.recorded_by is distinct from me and not public.os_is_top_exec() then raise exception 'Only the person who asked can change it' using errcode = '42501'; end if;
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
  if b.assigned_to <> me then
    perform public.os_notify('sales.brief_new', 'Quote request changed: ' || coalesce(b.customer_name, ''),
      'Please read it again and confirm.', '/sales/quote-requests/' || b.id, b.assigned_to, 'quote_brief', b.id);
  end if;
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
    'is_asker', b.asked_by = auth.uid() or b.recorded_by = auth.uid() or public.os_is_top_exec(),
    'recorded_by_name', (select full_name from public.profiles where id = b.recorded_by),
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
    and case p_scope when 'mine' then b.assigned_to = auth.uid() when 'asked' then (b.asked_by = auth.uid() or b.recorded_by = auth.uid()) else true end
    and (not p_open_only or b.status in ('sent', 'question', 'understood', 'quote_made'))
  order by (b.status in ('sent', 'question')) desc, b.urgent desc, b.due_at nulls last, b.created_at desc
  limit 200;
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
  if b.recorded_by is not null and b.recorded_by <> b.assigned_to then
    perform public.os_notify('sales.brief_question', 'Question on the quote for ' || coalesce(b.customer_name, ''), left(btrim(p_text), 200),
      '/sales/quote-requests/' || b.id, b.recorded_by, 'quote_brief', b.id);
  end if;
end;
$$;

create or replace function public.os_quote_brief_answer(p_id uuid, p_text text)
returns void language plpgsql security definer set search_path = public as $$
declare b public.quote_briefs;
begin
  select * into b from public.quote_briefs where id = p_id for update;
  if not found or not (b.asked_by = auth.uid() or b.recorded_by = auth.uid() or public.os_is_top_exec()) then raise exception 'Only the person who asked can answer' using errcode = '42501'; end if;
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
  if not found or not (b.asked_by = auth.uid() or b.recorded_by = auth.uid() or public.os_is_top_exec()) then raise exception 'Only the person who asked can cancel it' using errcode = '42501'; end if;
  if b.status in ('done', 'cancelled') then return; end if;
  update public.quote_briefs set status = 'cancelled', updated_at = now() where id = p_id;
  perform public.os_brief_log(p_id, 'cancelled', p_note);
  perform public.os_notify('sales.brief_answer', 'Quote request cancelled: ' || coalesce(b.customer_name, ''), nullif(btrim(p_note), ''),
    '/sales/quote-requests/' || b.id, b.assigned_to, 'quote_brief', b.id);
end;
$$;

revoke all on function public.os_brief_record_options() from public, anon;
grant execute on function public.os_brief_record_options() to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270131100000', 'brief_on_behalf');
commit;
select 'Step 34 done: anyone in sales can note a quote request for the MD' as result;
