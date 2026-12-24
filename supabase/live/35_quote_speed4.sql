-- Step 35: quote speed round 4 (follow-up after send, customer's language, cheaper swaps, products we lose, quiet quotes). Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270201100000') then raise exception 'Step already run: 20270201100000_quote_speed4.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Quote speed round 4
--   1. One-tap send sets the next follow-up by itself, and WhatsApp messages in the customer's language
--   2. Fit to budget: cheaper versions of the same item (another tier or a lower-priced piece of the same kind)
--   3. Why we lose: which products and which price levels lose most often
--   4. Quotes gone quiet: sent, no answer and no activity for some days, on Sales day and as an alert

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- Settings
insert into public.os_settings (key, value, description) values
  ('quote.followup_days', '2', 'After a quote is sent, the next follow-up is set this many days later (11 am), unless one is set sooner'),
  ('quote.quiet_days', '4', 'A sent quote with no answer and no activity on the enquiry for this many days shows as gone quiet')
on conflict (key) do nothing;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1a. The next follow-up after a quote is sent
create or replace function public.os_quote_followup_after_send(p_quote uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  q public.quotes; l public.leads;
  v_days int := coalesce((select (value #>> '{}')::int from public.os_settings where key = 'quote.followup_days'), 2);
  v_day date; v_at timestamptz; v_set boolean := false;
begin
  select * into q from public.quotes where id = p_quote;
  if not found or q.lead_id is null then return '{}'::jsonb; end if;
  select * into l from public.leads where id = q.lead_id for update;
  if not found or l.deleted_at is not null or not public.os_lead_is_open(l.stage_code) then return '{}'::jsonb; end if;
  if not public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id) then
    raise exception 'You do not have permission to update this enquiry' using errcode = '42501';
  end if;
  v_day := public.os_today() + greatest(v_days, 1);
  if extract(isodow from v_day) = 7 then v_day := v_day + 1; end if;   -- not on a Sunday
  v_at := (v_day + time '11:00') at time zone 'Asia/Kolkata';
  if l.next_followup_at is null or l.next_followup_at < now() or l.next_followup_at > v_at then
    update public.leads set next_followup_at = v_at where id = l.id;
    v_set := true;
  else
    v_at := l.next_followup_at;
  end if;
  return jsonb_build_object('at', v_at, 'set', v_set, 'lead_id', l.id);
end;
$$;

-- 1b. The customer's language for messages (English, Hindi, Marathi)
alter table public.contacts add column if not exists language text check (language in ('en', 'hi', 'mr'));

create or replace function public.os_lead_language(p_lead uuid)
returns text language plpgsql stable security definer set search_path = public as $$
declare l public.leads; v text;
begin
  select * into l from public.leads where id = p_lead;
  if not found or not public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id) then return null; end if;
  select language into v from public.contacts where id = l.contact_id;
  return coalesce(v, 'en');
end;
$$;

create or replace function public.os_lead_language_set(p_lead uuid, p_lang text)
returns void language plpgsql security definer set search_path = public as $$
declare l public.leads;
begin
  if p_lang not in ('en', 'hi', 'mr') then raise exception 'Choose English, Hindi or Marathi'; end if;
  select * into l from public.leads where id = p_lead;
  if not found then raise exception 'Enquiry not found'; end if;
  if not public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id) then
    raise exception 'You do not have permission to update this enquiry' using errcode = '42501';
  end if;
  if l.contact_id is null then return; end if;
  update public.contacts set language = p_lang where id = l.contact_id;
end;
$$;

-- Hindi and Marathi versions of the ready messages (added once; English ones stay as they are)
update public.os_settings set value = value || $j$[
  {"name": "First hello", "lang": "hi", "text": "नमस्ते {name} जी, Minimal Stroke से {me}। आपकी रुचि के लिए धन्यवाद। बात करने का सही समय कब रहेगा?"},
  {"name": "Follow-up", "lang": "hi", "text": "नमस्ते {name} जी, Minimal Stroke से {me}। क्या आपने हमारा कोटेशन देखा? कोई सवाल हो तो ज़रूर बताइए।"},
  {"name": "Showroom invite", "lang": "hi", "text": "नमस्ते {name} जी, हमारे बानेर शोरूम में आकर फ़र्नीचर ज़रूर देखिए। शोरूम सुबह 10 से रात 8 बजे तक खुला है। क्या मैं आपके लिए समय बुक कर दूँ?"},
  {"name": "Quotation", "lang": "hi", "text": "नमस्ते {name} जी, आपका कोटेशन {quote} यहाँ देखें: {link} कोई बदलाव चाहिए तो बताइए। – {me}, Minimal Stroke"},
  {"name": "First hello", "lang": "mr", "text": "नमस्कार {name}, Minimal Stroke मधून {me}. आपल्या चौकशीबद्दल धन्यवाद. बोलण्यासाठी कोणती वेळ सोयीची आहे?"},
  {"name": "Follow-up", "lang": "mr", "text": "नमस्कार {name}, Minimal Stroke मधून {me}. आमचे कोटेशन पाहिलेत का? काही प्रश्न असल्यास नक्की सांगा."},
  {"name": "Showroom invite", "lang": "mr", "text": "नमस्कार {name}, आमच्या बाणेर शोरूममध्ये येऊन फर्निचर प्रत्यक्ष पाहा. शोरूम सकाळी 10 ते रात्री 8 पर्यंत उघडे असते. तुमच्यासाठी वेळ बुक करू का?"},
  {"name": "Quotation", "lang": "mr", "text": "नमस्कार {name}, तुमचे कोटेशन {quote} इथे पाहा: {link} काही बदल हवे असल्यास कळवा. – {me}, Minimal Stroke"}
]$j$::jsonb
where key = 'whatsapp.templates' and jsonb_typeof(value) = 'array'
  and not exists (select 1 from jsonb_array_elements(value) e where e ? 'lang');

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Cheaper versions of an item: same kind of piece (swing, 2-seater sofa, centre table …), lower MRP.
--    First the same design in another tier (e.g. a Seiza swing in the Liso tier), then others in the same category.
create or replace function public.os_product_shape(p_name text)
returns text language sql immutable as $$
  with n as (
    select regexp_replace(regexp_replace(regexp_replace(regexp_replace(lower(coalesce(p_name, '')),
             'cent(er|re)|coffee', 'center', 'g'), 'din+ing', 'dining', 'g'), 'day ?bed', 'daybed', 'g'), 'bar stool', 'bar chair', 'g') t),
  m as (
    select (regexp_match(t, '(swing stand|swing|daybed|lounger|bar chair|bar table|dining chair|dining table|center table|side table|accent chair|chair|sofa|planter|stand|bench|ottoman|pouf|bed|table)'))[1] kind,
           (regexp_match(t, '(\d|single|one|two|three|four)\s*-?\s*seat'))[1] seats
    from n)
  select case when kind is null then null else kind || '|' || coalesce(
    case seats when 'single' then '1' when 'one' then '1' when 'two' then '2' when 'three' then '3' when 'four' then '4' else seats end, '') end
  from m;
$$;

create or replace function public.os_cheaper_options(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r jsonb; out jsonb := '[]'::jsonb; v_alts jsonb;
  v_pid uuid; v_mrp numeric; v_qty numeric; pr public.products; v_shape text; v_fam text;
begin
  if not (public.os_has_permission('sales.quotes', 'create') or public.os_has_permission('sales.quotes', 'view')) then
    raise exception 'Not allowed';
  end if;
  for r in select * from jsonb_array_elements(coalesce(p, '[]'::jsonb)) loop
    v_pid := nullif(r->>'product_id', '')::uuid;
    v_mrp := nullif(r->>'mrp', '')::numeric;
    v_qty := coalesce(nullif(r->>'qty', '')::numeric, 1);
    continue when v_pid is null or v_mrp is null or v_mrp <= 0;
    select * into pr from public.products where id = v_pid;
    continue when not found;
    v_shape := public.os_product_shape(pr.name);
    continue when v_shape is null;
    v_fam := lower(substring(pr.name from '^[A-Za-z]+'));
    select coalesce(jsonb_agg(x order by (x->>'rank')::int, (x->>'mrp')::numeric desc), '[]') into v_alts from (
      select jsonb_build_object('product_id', c.id, 'name', c.name, 'mrp', c.mrp, 'image_path', c.image_path,
               'brand', b.name, 'series', coalesce(s.display_name, s.name),
               'saving', round((v_mrp - c.mrp) * v_qty),
               'rank', case when lower(substring(c.name from '^[A-Za-z]+')) = v_fam then 1 else 2 end,
               'why', case when lower(substring(c.name from '^[A-Za-z]+')) = v_fam then 'Same design, another tier' else 'Same kind of piece' end) x
      from public.products c
      left join public.brands b on b.id = c.brand_id
      left join public.brand_series s on s.id = c.series_id
      where c.id <> pr.id and c.is_catalogue and not coalesce(c.archived, false) and coalesce(c.status, 'active') = 'active'
        and c.mrp is not null and c.mrp > 0 and c.mrp < v_mrp * 0.97 and c.mrp >= v_mrp * 0.35
        and public.os_product_shape(c.name) = v_shape
        and (lower(substring(c.name from '^[A-Za-z]+')) = v_fam or (pr.category_id is not null and c.category_id = pr.category_id))
      order by case when lower(substring(c.name from '^[A-Za-z]+')) = v_fam then 1 else 2 end, c.mrp desc
      limit 3) z;
    if jsonb_array_length(v_alts) > 0 then
      out := out || jsonb_build_array(jsonb_build_object('key', r->>'key', 'product_id', pr.id, 'name', pr.name, 'mrp', v_mrp, 'qty', v_qty, 'options', v_alts));
    end if;
  end loop;
  return out;
end;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Why we lose: which products and which quote sizes lose most often (last 90 days)
create or replace function public.os_why_lost_products(p_to date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_products jsonb; v_bands jsonb;
begin
  create temp table if not exists _wq (quote_id uuid, won boolean, total numeric) on commit drop;
  truncate _wq;
  insert into _wq
  select distinct qq.id, true, coalesce(qq.amount_total, o.amount_total) from public.orders o join public.quotes qq on qq.id = o.quote_id
  where coalesce(o.order_date, o.created_at::date) between p_to - 90 and p_to and o.status <> 'cancelled';
  insert into _wq
  select x.id, false, x.amount_total from (
    select distinct on (l.id) qq.id, qq.amount_total from public.leads l join public.quotes qq on qq.lead_id = l.id
    where l.stage_code = 'lost' and l.deleted_at is null and l.closed_at >= p_to - 90 and l.closed_at < p_to + 1
    order by l.id, qq.created_at desc) x
  where not exists (select 1 from _wq w where w.quote_id = x.id);

  select coalesce(jsonb_agg(jsonb_build_object('product_id', product_id, 'name', name, 'lost', lost, 'won', won,
           'lost_value', lost_value, 'lost_disc', lost_disc, 'won_disc', won_disc) order by lost desc, lost_value desc), '[]')
    into v_products
  from (
    select ql.product_id, pr.name,
           count(distinct ql.quote_id) filter (where not w.won) as lost,
           count(distinct ql.quote_id) filter (where w.won) as won,
           round(coalesce(sum(ql.amount) filter (where not w.won), 0)) as lost_value,
           round(avg(ql.discount_pct) filter (where not w.won), 1) as lost_disc,
           round(avg(ql.discount_pct) filter (where w.won), 1) as won_disc
    from _wq w join public.quote_lines ql on ql.quote_id = w.quote_id and ql.line_kind = 'product' and ql.product_id is not null
    join public.products pr on pr.id = ql.product_id and pr.product_type is distinct from 'service'
    where pr.name !~* 'deliver|install|transport|charges|freight'
    group by ql.product_id, pr.name
    having count(distinct ql.quote_id) filter (where not w.won) >= 2
       and count(distinct ql.quote_id) >= 3
    order by lost desc, lost_value desc
    limit 10) t;

  select coalesce(jsonb_agg(jsonb_build_object('band', band, 'won', won, 'lost', lost) order by ord), '[]') into v_bands
  from (
    select case when total < 100000 then 1 when total < 300000 then 2 when total < 1000000 then 3 else 4 end ord,
           case when total < 100000 then 'Under ₹1 lakh' when total < 300000 then '₹1–3 lakh'
                when total < 1000000 then '₹3–10 lakh' else 'Over ₹10 lakh' end band,
           count(*) filter (where won) won, count(*) filter (where not won) lost
    from _wq where total is not null and total > 0
    group by 1, 2) b;

  return jsonb_build_object('products', v_products, 'bands', v_bands);
end;
$$;
revoke all on function public.os_why_lost_products(date) from public;

-- The weekly note keeps everything it had and adds the products and price levels (the earlier body is kept as core)
alter function public.os_why_lost_data(date, date) rename to os_why_lost_core;

create or replace function public.os_why_lost_data(p_from date, p_to date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v jsonb; x jsonb; v_lines jsonb; top jsonb; worst jsonb; v_names text;
begin
  v := public.os_why_lost_core(p_from, p_to);
  x := public.os_why_lost_products(p_to);
  v_lines := coalesce(v->'lines', '[]'::jsonb);
  select string_agg(e->>'name' || ' (lost ' || (e->>'lost') || ' of ' || ((e->>'lost')::int + (e->>'won')::int) || ')', ', ')
    into v_names from (select e from jsonb_array_elements(x->'products') e limit 3) z;
  if v_names is not null then
    v_lines := v_lines || to_jsonb('Lost most often in the last 90 days: ' || v_names || '.');
  end if;
  select e into worst from jsonb_array_elements(x->'bands') e
    where (e->>'won')::int + (e->>'lost')::int >= 5
    order by (e->>'won')::numeric / ((e->>'won')::int + (e->>'lost')::int) limit 1;
  if worst is not null and (worst->>'lost')::int > 0
     and (select sum((e->>'lost')::int) from jsonb_array_elements(x->'bands') e) >= 5
     and (select count(*) from jsonb_array_elements(x->'bands') e where (e->>'won')::int + (e->>'lost')::int >= 5) >= 2 then
    v_lines := v_lines || to_jsonb('Hardest quote size: ' || (worst->>'band') || ', won ' || (worst->>'won') || ' of '
      || ((worst->>'won')::int + (worst->>'lost')::int) || '.');
  end if;
  return v || jsonb_build_object('lines', v_lines, 'products', x->'products', 'bands', x->'bands');
end;
$$;
revoke all on function public.os_why_lost_data(date, date) from public;
revoke all on function public.os_why_lost_core(date, date) from public;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Quotes gone quiet
alter table public.quotes add column if not exists quiet_notified_at timestamptz;

insert into public.notification_events (key, module_code, name, description, urgent, default_channels, sort) values
  ('sales.quote_quiet', 'sales.quotes', 'Quote gone quiet', 'A sent quote has had no answer and no activity on the enquiry for some days', false, '{in_app,push}', 39)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select 'sales.quote_quiet', 'owner', null, '{in_app,push}'::text[]
where not exists (select 1 from public.notification_rules r where r.event_key = 'sales.quote_quiet');

create or replace function public.os_quote_quiet_rows(p_user uuid)
returns table (id uuid, number text, customer text, amount_total numeric, sent_at timestamptz, quiet_days int,
               views int, last_seen_at timestamptz, lead_id uuid, salesperson_id uuid, last_activity_at timestamptz, quiet_notified_at timestamptz)
language sql stable security definer set search_path = public as $$
  select q.id, coalesce(q.number, q.legacy_number), coalesce(c.name, l.title), q.amount_total, q.sent_at,
         (public.os_today() - greatest(coalesce(l.last_activity_at, q.sent_at), q.sent_at)::date)::int,
         s.views, s.last_seen_at, q.lead_id, q.salesperson_id, l.last_activity_at, q.quiet_notified_at
  from public.quotes q
  join public.leads l on l.id = q.lead_id
  left join public.contacts c on c.id = q.contact_id
  left join lateral (select sl.views, sl.last_seen_at from public.share_links sl where sl.kind in ('offer', 'quote') and sl.ref_id = q.id
                     order by sl.created_at desc limit 1) s on true
  where q.state = 'sent' and not coalesce(q.archived, false) and q.sent_at is not null
    and (p_user is null or q.salesperson_id = p_user)
    and (q.valid_until is null or q.valid_until > public.os_today() + 3)   -- those about to lapse have their own card
    and public.os_lead_is_open(l.stage_code) and l.deleted_at is null
    and greatest(coalesce(l.last_activity_at, q.sent_at), q.sent_at)
        < now() - make_interval(days => coalesce((select (value #>> '{}')::int from public.os_settings where key = 'quote.quiet_days'), 4))
    and not exists (select 1 from public.orders o where o.quote_id = q.id)
    -- a newer quote on the same enquiry replaces this one
    and not exists (select 1 from public.quotes q2 where q2.lead_id = q.lead_id and q2.id <> q.id and q2.created_at > q.created_at and q2.state in ('draft', 'sent'));
$$;
revoke all on function public.os_quote_quiet_rows(uuid) from public;

-- Sales day card: my quotes gone quiet
create or replace function public.os_quotes_quiet()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'number', r.number, 'customer', r.customer, 'amount_total', r.amount_total,
           'sent_at', r.sent_at, 'quiet_days', r.quiet_days, 'views', r.views, 'last_seen_at', r.last_seen_at, 'lead_id', r.lead_id)
         order by r.views desc nulls last, r.amount_total desc nulls last), '[]')
  from public.os_quote_quiet_rows(auth.uid()) r;
$$;

-- Daily: one alert per quiet spell (again only after new activity on the enquiry and a new quiet spell)
create or replace function public.os_quote_quiet_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; n int := 0;
begin
  for r in select * from public.os_quote_quiet_rows(null) x
           where x.quiet_notified_at is null or (x.last_activity_at is not null and x.quiet_notified_at < x.last_activity_at)
  loop
    perform public.os_notify('sales.quote_quiet', 'Quote gone quiet: ' || coalesce(r.customer, r.number, 'a customer'),
      'No answer for ' || r.quiet_days || ' days'
        || case when coalesce(r.views, 0) > 0 then ', but they opened the quote ' || r.views || ' time' || case when r.views = 1 then '' else 's' end || '. Call now.'
                else '. A short call or message usually gets it moving.' end,
      '/sales/quotes/' || r.id, r.salesperson_id, 'quote', r.id);
    update public.quotes set quiet_notified_at = now() where id = r.id;
    n := n + 1;
  end loop;
  return jsonb_build_object('alerted', n);
end;
$$;
revoke all on function public.os_quote_quiet_sweep() from public;

grant execute on function public.os_quote_followup_after_send(uuid) to authenticated;
grant execute on function public.os_lead_language(uuid) to authenticated;
grant execute on function public.os_lead_language_set(uuid, text) to authenticated;
grant execute on function public.os_cheaper_options(jsonb) to authenticated;
grant execute on function public.os_quotes_quiet() to authenticated;
grant execute on function public.os_why_lost_data(date, date) to service_role;
grant execute on function public.os_quote_quiet_sweep() to service_role;

insert into supabase_migrations.schema_migrations (version, name) values ('20270201100000', 'quote_speed4');
commit;
select 'Step 35 done: quote speed round 4' as result;
