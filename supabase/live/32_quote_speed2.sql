-- Step 32: quote speed round 2 (quotation link on WhatsApp, opened alert, customer picks options, extend once, finish stock). Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270129100000') then raise exception 'Step already run: 20270129100000_quote_speed2.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Quote speed, round 2: one-tap send with a quotation link the customer opens on the phone (prices, pictures, sizes,
-- size approval), an alert when the customer opens it, the customer ticks the options they like on Selection quotes,
-- rescue of quotes about to lapse (extend once by 15 days), and live stock of each finish in the swatch picker.
-- Additive only. No SalaryBox table is touched.

alter table public.share_links drop constraint if exists share_links_kind_check;
alter table public.share_links add constraint share_links_kind_check check (kind in ('book', 'product', 'card', 'approval', 'quote', 'offer'));
alter table public.quotes add column if not exists extended_count int not null default 0;

-- What the customer ticked on a Selection quotation link
create table if not exists public.quote_customer_picks (
  id uuid primary key default gen_random_uuid(),
  quote_id uuid not null references public.quotes(id) on delete cascade,
  link_id uuid references public.share_links(id) on delete set null,
  line_ids uuid[] not null default '{}',
  customer_name text not null,
  note text,
  created_at timestamptz not null default now()
);
alter table public.quote_customer_picks enable row level security;
revoke all on public.quote_customer_picks from anon, authenticated;
create index if not exists quote_customer_picks_quote on public.quote_customer_picks (quote_id, created_at desc);

insert into public.notification_events (key, module_code, name, description, urgent, default_channels, sort) values
  ('sales.quote_viewed', 'sales.quotes', 'Customer opened your quotation', 'The customer opened the quotation link (first time, then every third time)', false, '{in_app,push}', 37),
  ('sales.customer_picked', 'sales.quotes', 'Customer picked options', 'The customer ticked the options they want on the quotation link', true, '{in_app,push}', 38)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select x.k, 'owner', null, '{in_app,push}'::text[] from (values ('sales.quote_viewed'), ('sales.customer_picked')) as x(k)
where not exists (select 1 from public.notification_rules r where r.event_key = x.k);

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. The quotation the customer sees on the link: what the printed quote shows (the print options decide whether
--    totals, discounts and GST are shown). Never costs, margins or partner prices.
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_quote_offer_view(p_quote uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare q public.quotes; v_show_disc boolean;
begin
  select * into q from public.quotes where id = p_quote;
  if q.id is null or q.state = 'cancelled' then return null; end if;
  v_show_disc := coalesce(q.show_unit_discounted, true) or coalesce(q.show_discount_total, false);
  return jsonb_build_object(
    'quote', jsonb_build_object('number', coalesce(q.number, q.legacy_number), 'type', q.quote_type, 'state', q.state,
      'customer', (select name from public.contacts where id = q.contact_id), 'brand', (select name from public.brands where id = q.brand_id),
      'date', q.quote_date, 'valid_until', q.valid_until, 'expired', q.valid_until is not null and q.valid_until < current_date,
      'show_total', q.show_total, 'show_gst', q.show_gst, 'show_unit_discounted', q.show_unit_discounted, 'show_discount_total', q.show_discount_total,
      'total_mrp', q.total_mrp, 'amount_total', case when q.show_total then q.amount_total end,
      'discount_amount', case when q.show_discount_total then q.total_mrp - q.amount_total end,
      'advance_pct', q.advance_pct, 'payment', public.os_schedule_text(q.payment_schedule), 'notes', q.notes,
      'spec_needed', public.os_quote_spec_needed(q.id), 'spec_ok', public.os_quote_spec_ok(q.id),
      'picked', (select jsonb_build_object('lines', p.line_ids, 'name', p.customer_name, 'at', p.created_at)
                 from public.quote_customer_picks p where p.quote_id = q.id order by p.created_at desc limit 1)),
    'terms', (select value from public.os_settings where key = 'sales.quote_terms'),
    'items', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'kind', l.line_kind, 'group', l.option_group,
        'name', coalesce(pr.name, l.description), 'description', l.description, 'spec', coalesce(pr.spec_text, pr.description),
        'qty', l.qty, 'mrp', l.unit_mrp, 'discount_pct', case when v_show_disc then l.discount_pct end,
        'unit_net', case when q.show_unit_discounted then round(coalesce(l.unit_mrp, 0) * (1 - coalesce(l.discount_pct, 0) / 100), 0) end,
        'amount', l.amount, 'dims', coalesce(nullif(l.dims - 'why', '{}'::jsonb), pr.dims), 'top_material', pr.top_rule->>'material',
        'note', l.customisation_note, 'placement', l.placement, 'image_path', pr.image_path, 'own_image_path', l.image_path,
        'sets', (select coalesce(jsonb_agg(jsonb_build_object('qty', s.qty,
            'choices', (select coalesce(jsonb_agg(jsonb_build_object('slot', ms.name, 'name', f.name, 'code', f.code, 'image_path', f.image_path) order by ms.sort), '[]')
                        from public.quote_material_choices c left join public.finish_options f on f.id = c.finish_option_id
                        left join public.material_slots ms on ms.key = c.slot_key where c.set_id = s.id)) order by s.sort), '[]')
          from public.quote_line_material_sets s where s.line_id = l.id)) order by l.sort), '[]')
      from public.quote_lines l left join public.products pr on pr.id = l.product_id where l.quote_id = q.id));
end $$;
revoke all on function public.os_quote_offer_view(uuid) from public, anon, authenticated;

-- Links: the quotation link is a new kind 'offer'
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
  elsif p_kind in ('quote', 'offer') then
    select * into q from public.quotes where id = p_ref;
    if q.id is null or q.state = 'cancelled' or q.number is null then raise exception 'Quote not found'; end if;
    if not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
      raise exception 'You cannot share this quote' using errcode = '42501';
    end if;
    if exists (select 1 from jsonb_array_elements(public.os_quote_check(q.id)) x where x->>'level' = 'stop' and x->>'code' not like 'terms%') then
      raise exception 'Fix the items in the quote check first, so the customer approves the right sizes';
    end if;
    v_lead := coalesce(p_lead, q.lead_id);
    update public.share_links set closed_at = now() where kind = p_kind and ref_id = p_ref and closed_at is null;
  elsif p_kind not in ('book', 'product', 'card') then raise exception 'Unknown link';
  end if;
  if v_lead is not null and not exists (select 1 from public.leads where id = v_lead) then raise exception 'Lead not found'; end if;
  v_token := encode(gen_random_bytes(16), 'hex');
  insert into public.share_links (token_hash, kind, ref_id, lead_id, order_id, created_by)
  values (encode(digest(v_token, 'sha256'), 'hex'), p_kind, p_ref, v_lead, v_order, auth.uid());
  if v_lead is not null then
    insert into public.lead_activities (lead_id, kind, body, meta, created_by)
    values (v_lead, 'whatsapp', 'Shared ' || case p_kind when 'book' then 'a catalogue' when 'product' then 'a product' when 'card' then 'my visiting card'
                                                         when 'quote' then 'the final sizes and details to approve' when 'offer' then 'the quotation link' else 'an approval link' end,
            jsonb_build_object('share_kind', p_kind, 'ref', p_ref), auth.uid());
  end if;
  if p_kind = 'approval' then perform public.os_order_event(v_order, 'approval_link', 'Approval link sent to the customer'); end if;
  return v_token;
end;
$$;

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
  elsif k.kind = 'offer' then
    v := public.os_quote_offer_view(k.ref_id);
  end if;
  return jsonb_build_object('kind', k.kind, 'by', v_by, 'data', v);
end;
$$;

create or replace function public.os_share_track(p_token text, p_page int default null, p_seconds int default 0)
returns void language plpgsql security definer set search_path = public as $$
declare k public.share_links; v_new boolean; l public.leads; q public.quotes;
begin
  k := public.os_share_find(p_token);
  if k.id is null or k.kind in ('card', 'approval') and p_page is not null then return; end if;
  v_new := p_page is null;
  if v_new then
    update public.share_links set views = views + 1, first_seen_at = coalesce(first_seen_at, now()), last_seen_at = now() where id = k.id;
  end if;
  insert into public.share_views (link_id, page_no, seconds) values (k.id, p_page, least(greatest(coalesce(p_seconds, 0), 0), 3600));
  -- The quotation link: the salesperson is told the first time and every third time, and the enquiry warms up
  if v_new and k.kind = 'offer' and (k.views = 0 or (k.views + 1) % 3 = 0) then
    select * into q from public.quotes where id = k.ref_id;
    if k.lead_id is not null then
      insert into public.lead_activities (lead_id, kind, body, meta, created_by)
      values (k.lead_id, 'note', 'Customer opened the quotation ' || coalesce(q.number, '') ||
              case when k.views > 0 then ' (' || (k.views + 1) || ' times now)' else '' end, jsonb_build_object('share_id', k.id, 'quote_id', q.id), k.created_by);
      update public.leads set last_activity_at = now(),
        temperature = case when k.views + 1 >= 3 and temperature <> 'hot' then 'hot' when temperature = 'cold' then 'warm' else temperature end
      where id = k.lead_id;
    end if;
    perform public.os_notify('sales.quote_viewed', coalesce((select name from public.contacts where id = q.contact_id), 'Your customer') || ' opened quotation ' || coalesce(q.number, ''),
      case when k.views > 0 then 'Opened ' || (k.views + 1) || ' times. A good moment to call.' else 'Just now. A good moment to call.' end,
      '/sales/quotes/' || q.id, coalesce(q.salesperson_id, k.created_by), 'quote', q.id);
    return;
  end if;
  if v_new and k.lead_id is not null and k.kind in ('book', 'product') and (k.views = 0 or (k.views + 1) % 3 = 0) then
    select * into l from public.leads where id = k.lead_id;
    insert into public.lead_activities (lead_id, kind, body, meta, created_by)
    values (k.lead_id, 'note', 'Customer opened the ' || case k.kind when 'book' then 'catalogue' else 'product' end || ' you shared' ||
            case when k.views > 0 then ' (' || (k.views + 1) || ' times now)' else '' end, jsonb_build_object('share_id', k.id), k.created_by);
    update public.leads set last_activity_at = now(),
      temperature = case when k.views + 1 >= 3 and temperature <> 'hot' then 'hot' when temperature = 'cold' then 'warm' else temperature end
    where id = k.lead_id;
    perform public.os_notify('sales.catalogue_viewed', coalesce(l.title, 'Your customer') || ' opened what you shared',
      case when k.views > 0 then 'Opened ' || (k.views + 1) || ' times. A good moment to call.' else 'Just now. A good moment to call.' end,
      '/sales/leads/' || k.lead_id, coalesce(l.owner_id, k.created_by), 'lead', k.lead_id);
  end if;
end;
$$;

-- The size approval works on the quotation link too
create or replace function public.os_approval_answer(p_token text, p jsonb)
returns text language plpgsql security definer set search_path = public as $$
declare k public.share_links; o public.orders; d public.design_outputs; j public.design_jobs; q public.quotes;
  v_ok boolean := coalesce((p->>'approve')::boolean, false);
  v_name text := nullif(trim(p->>'name'), ''); v_note text := nullif(trim(p->>'note'), '');
begin
  k := public.os_share_find(p_token);
  if k.id is null or k.kind not in ('approval', 'quote', 'offer') then raise exception 'This link has expired. Please ask us for a new one.'; end if;
  if v_name is null then raise exception 'Please type your name'; end if;
  if not v_ok and v_note is null then raise exception 'Please tell us what to change'; end if;
  if k.kind in ('quote', 'offer') then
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
    if not v_ok and k.kind = 'quote' then update public.share_links set closed_at = now() where id = k.id; end if;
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

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. The customer ticks the options they want on a Selection quotation (service only, from the public page)
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_offer_pick(p_token text, p jsonb)
returns text language plpgsql security definer set search_path = public as $$
declare k public.share_links; q public.quotes; v_lines uuid[]; v_name text := nullif(trim(p->>'name'), ''); v_note text := nullif(trim(p->>'note'), '');
  v_names text;
begin
  k := public.os_share_find(p_token);
  if k.id is null or k.kind <> 'offer' then raise exception 'This link has expired. Please ask us for a new one.'; end if;
  if v_name is null then raise exception 'Please type your name'; end if;
  select * into q from public.quotes where id = k.ref_id;
  if q.state not in ('draft', 'sent') then raise exception 'This link has expired. Please ask us for a new one.'; end if;
  select array_agg(l.id order by l.sort), string_agg(coalesce(pr.name, split_part(l.description, E'\n', 1)) || ' × ' || trim(to_char(l.qty, 'FM999990.##')), ', ' order by l.sort)
    into v_lines, v_names
  from public.quote_lines l left join public.products pr on pr.id = l.product_id
  where l.quote_id = q.id and l.line_kind = 'product'
    and l.id::text in (select jsonb_array_elements_text(coalesce(p->'lines', '[]'::jsonb)));
  if coalesce(array_length(v_lines, 1), 0) = 0 then raise exception 'Please tick at least one item'; end if;
  insert into public.quote_customer_picks (quote_id, link_id, line_ids, customer_name, note) values (q.id, k.id, v_lines, left(v_name, 100), left(v_note, 1000));
  if q.lead_id is not null then
    insert into public.lead_activities (lead_id, kind, body, meta, created_by)
    values (q.lead_id, 'note', 'Customer picked on the quotation link (' || v_name || '): ' || v_names || coalesce('. Note: ' || v_note, ''),
            jsonb_build_object('quote_id', q.id), k.created_by);
    update public.leads set last_activity_at = now(), temperature = 'hot' where id = q.lead_id;
  end if;
  perform public.os_notify('sales.customer_picked', 'Customer picked options · ' || coalesce(q.number, 'quote'), left(v_names, 200) || coalesce(' · ' || v_note, ''),
    '/sales/quotes/' || q.id, coalesce(q.salesperson_id, k.created_by), 'quote', q.id);
  return 'ok';
end $$;
revoke all on function public.os_offer_pick(text, jsonb) from public, anon, authenticated;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. For the salesperson: is the link open, how often the customer opened it, and what they picked
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_quote_offer_status(p_quote uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare q public.quotes;
begin
  select * into q from public.quotes where id = p_quote;
  if q.id is null or not public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id) then raise exception 'You cannot see this quote.'; end if;
  return jsonb_build_object(
    'link', (select jsonb_build_object('views', s.views, 'first_seen_at', s.first_seen_at, 'last_seen_at', s.last_seen_at, 'created_at', s.created_at)
             from public.share_links s where s.kind = 'offer' and s.ref_id = q.id and s.closed_at is null order by s.created_at desc limit 1),
    'picks', (select coalesce(jsonb_agg(jsonb_build_object('lines', p.line_ids, 'name', p.customer_name, 'note', p.note, 'at', p.created_at) order by p.created_at desc), '[]')
              from public.quote_customer_picks p where p.quote_id = q.id),
    'extended_count', q.extended_count, 'can_extend', q.extended_count < 1);
end $$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Expiry rescue: extend a quote once by up to 15 days (from today if it already lapsed, within 30 days of lapsing)
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_quote_extend(p_quote uuid, p_days int default 15)
returns date language plpgsql security definer set search_path = public as $$
declare q public.quotes; v_new date;
begin
  select * into q from public.quotes where id = p_quote for update;
  if q.id is null or not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then raise exception 'You cannot change this quote.'; end if;
  if q.state not in ('draft', 'sent') then raise exception 'Only an open quote can be extended.'; end if;
  if q.extended_count >= 1 and not public.os_has_permission('sales.quotes', 'approve') then
    raise exception 'This quote was extended once already. Make a revision at today''s prices, or ask the Sales Head.'; end if;
  if q.valid_until is not null and q.valid_until < current_date - 30 then raise exception 'This quote lapsed more than 30 days ago. Make a revision at today''s prices.'; end if;
  v_new := greatest(coalesce(q.valid_until, current_date), current_date) + least(greatest(coalesce(p_days, 15), 1), 15);
  update public.quotes set valid_until = v_new, extended_count = extended_count + 1, expiry_notified_at = null, updated_at = now() where id = q.id;
  if q.lead_id is not null then
    insert into public.lead_activities (lead_id, kind, body, meta, created_by)
    values (q.lead_id, 'note', 'Quote ' || coalesce(q.number, '') || ' extended till ' || to_char(v_new, 'DD Mon YYYY'), jsonb_build_object('quote_id', q.id), auth.uid());
  end if;
  return v_new;
end $$;

-- Quotes of mine that lapse in the next 3 days or lapsed in the last 7, still open
create or replace function public.os_quotes_lapsing()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'number', q.number, 'customer', c.name, 'amount_total', q.amount_total,
           'valid_until', q.valid_until, 'extended_count', q.extended_count, 'lead_id', q.lead_id,
           'views', (select s.views from public.share_links s where s.kind = 'offer' and s.ref_id = q.id and s.closed_at is null order by s.created_at desc limit 1))
         order by q.valid_until), '[]')
  from public.quotes q left join public.contacts c on c.id = q.contact_id
  where q.salesperson_id = auth.uid() and q.state = 'sent' and q.valid_until between current_date - 7 and current_date + 3
    and coalesce(q.archived, false) = false;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Live stock of finishes for the swatch picker: free stock in the stores (on hand less kept aside) and the next
--    purchase order due for that shade. Quantities only, no rates.
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_finish_stock(p_ids uuid[])
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.os_has_permission('sales.quotes', 'view') then raise exception 'You cannot see quotes.'; end if;
  return coalesce((
    select jsonb_object_agg(f.id, jsonb_build_object(
      'tracked', exists (select 1 from public.stock_lots sl where sl.finish_option_id = f.id)
                 or exists (select 1 from public.purchase_order_lines pl where pl.finish_option_id = f.id),
      'free', (select round(sum(greatest(h.qty - h.reserved, 0)), 1) from public.stock_on_hand h where h.finish_option_id = f.id and h.location_kind = 'store'),
      'unit', (select h.unit from public.stock_on_hand h where h.finish_option_id = f.id limit 1),
      'next_due', (select min(pl.due_date) from public.purchase_order_lines pl join public.purchase_orders po on po.id = pl.po_id
                   where pl.finish_option_id = f.id and po.status in ('approved', 'sent', 'partial') and coalesce(pl.received_qty, 0) < pl.qty),
      'discontinued', f.is_discontinued))
    from public.finish_options f where f.id = any (p_ids)), '{}'::jsonb);
end $$;

revoke all on function public.os_quote_offer_status(uuid) from public, anon;
revoke all on function public.os_quote_extend(uuid, int) from public, anon;
revoke all on function public.os_quotes_lapsing() from public, anon;
revoke all on function public.os_finish_stock(uuid[]) from public, anon;
grant execute on function public.os_quote_offer_status(uuid) to authenticated;
grant execute on function public.os_quote_extend(uuid, int) to authenticated;
grant execute on function public.os_quotes_lapsing() to authenticated;
grant execute on function public.os_finish_stock(uuid[]) to authenticated;
grant execute on function public.os_offer_pick(text, jsonb) to service_role;
grant execute on function public.os_quote_offer_view(uuid) to service_role;

insert into supabase_migrations.schema_migrations (version, name) values ('20270129100000', 'quote_speed2');
commit;
select 'Step 32 done: quote speed round 2 is on' as result;
