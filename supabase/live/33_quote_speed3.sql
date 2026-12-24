-- Step 33: quote speed round 3 (items from the enquiry, usual winning discount, weekly "why we lose" note). Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270130100000') then raise exception 'Step already run: 20270130100000_quote_speed3.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Quote speed round 3: items from the enquiry, the usual winning discount, and the weekly "why we lose" note.
-- (Photo to product and voice to quote run in the app with Claude and need no new tables; they log to ai_read_log.)
-- Additive only: one new table, new functions, one new alert. Nothing existing is changed.

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Items from the enquiry: what the customer asked for (enquiry notes, messages), matched to catalogue products
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_quote_enquiry_items(p_quote uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  q record;
  v_texts jsonb := '[]';
  v_all text := '';
  v_words text[];
  v_type text[] := array['sofa','table','chair','swing','lounger','daybed','bed','dining','bar','stool','planter','bench',
    'pergola','umbrella','ottoman','console','jhula','hammock','cabinet','sideboard','shelf','lamp','rug','cushion','divan','recliner'];
  v_stop text[] := array['the','and','for','with','need','want','please','price','prices','quote','quotation','size','sizes','piece',
    'pieces','pcs','nos','also','from','our','your','hello','hi','enquiry','inquiry','furniture','minimal','stroke','sir','madam',
    'send','details','interested','looking','regarding','require','required','set','sets','seater','single','double','outdoor',
    'indoor','one','two','three','four','five','six','about','this','that','have','will','can','you','are','all','any','some',
    'kindly','share','catalogue','catalog','options','option','good','best','new','like','home','site','villa','flat','office',
    'balcony','terrace','garden','lobby','room','cafe','hotel','restaurant','project','urgent','asap','budget','lakh','lakhs',
    'thanks','thank','regards','whatsapp','call','number','mobile','email','address','city','pune','mumbai'];
  v_products jsonb;
begin
  select qq.*, l.product_interest, l.title as lead_title into q
  from public.quotes qq left join public.leads l on l.id = qq.lead_id where qq.id = p_quote;
  if not found then raise exception 'Quote not found'; end if;
  if not public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id) then raise exception 'Not allowed'; end if;
  if q.lead_id is null then return jsonb_build_object('texts', '[]'::jsonb, 'products', '[]'::jsonb); end if;

  if nullif(btrim(coalesce(q.product_interest, '')), '') is not null then
    v_texts := v_texts || jsonb_build_array(jsonb_build_object('source', 'Enquiry', 'text', q.product_interest));
  end if;
  select v_texts || coalesce(jsonb_agg(jsonb_build_object('source', x.src, 'text', x.txt, 'at', x.received_at)), '[]') into v_texts
  from (select coalesce(i.channel_code, 'Message') as src, i.received_at,
               left(btrim(concat_ws(' · ', nullif(i.product_interest, ''), nullif(i.subject, ''), nullif(left(i.body, 400), ''))), 500) as txt
        from public.inbox_items i where i.lead_id = q.lead_id
        order by i.received_at desc limit 5) x
  where nullif(x.txt, '') is not null;

  select string_agg(t->>'text', ' ') into v_all from jsonb_array_elements(v_texts) t;
  v_all := lower(coalesce(v_all, '') || ' ' || coalesce(q.lead_title, ''));
  select array_agg(distinct w) into v_words
  from regexp_split_to_table(regexp_replace(v_all, '[^a-z0-9 ]', ' ', 'g'), '\s+') w
  where length(w) >= 3 and w !~ '^[0-9]+$' and not (w = any(v_stop));
  if v_words is null then return jsonb_build_object('texts', v_texts, 'products', '[]'::jsonb); end if;

  select coalesce(jsonb_agg(r order by (r->>'score')::int desc, (r->>'use_count')::int desc), '[]') into v_products
  from (
    select jsonb_build_object('id', p.id, 'name', p.name, 'code', p.code, 'mrp', p.mrp, 'image_path', p.image_path, 'dims', p.dims,
             'use_count', coalesce(p.use_count, 0), 'score', s.score, 'matched', s.matched) as r
    from public.products p
    cross join lateral (
      select sum(case when w = any(v_type) then 1 else 3 end)::int as score, array_agg(w) as matched
      from unnest(v_words) w where lower(p.name) ~ ('\m' || w)
    ) s
    where p.is_catalogue and not p.archived and coalesce(p.status, 'active') <> 'retired'
      and s.score >= 2
      and not exists (select 1 from public.quote_lines ql where ql.quote_id = p_quote and ql.product_id = p.id)
    order by s.score desc, p.use_count desc nulls last
    limit 8
  ) z;
  return jsonb_build_object('texts', v_texts, 'products', v_products);
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. The usual winning discount: what discount the quotes we won had, for this kind of customer, in the last year
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- A quote's overall discount on its items, worked out from the item prices (old imported quotes keep no overall figure)
create or replace function public.os_quote_disc_pct(p_quote uuid)
returns numeric language sql stable security definer set search_path = public as $$
  select greatest(0, least(95, round(100 * (1 - sum(l.amount) / nullif(sum(l.qty * l.unit_mrp), 0)), 1)))
  from public.quote_lines l where l.quote_id = p_quote and l.line_kind = 'product' and l.unit_mrp > 0 and l.qty > 0;
$$;
revoke all on function public.os_quote_disc_pct(uuid) from public;

create or replace function public.os_quote_win_discount(p_quote uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  q record;
  v_seg text;
  v_scope text;
  w record; l record; m record;
begin
  select qq.*, coalesce(qq.segment_code, ld.segment_code) as seg into q
  from public.quotes qq left join public.leads ld on ld.id = qq.lead_id where qq.id = p_quote;
  if not found then raise exception 'Quote not found'; end if;
  if not public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id) then raise exception 'Not allowed'; end if;
  v_seg := q.seg; v_scope := 'segment';

  -- won: quotes that became an order in the last 365 days (imported Odoo orders count too)
  create temp table if not exists _wd (seg text, pct numeric, sp uuid, won boolean) on commit drop;
  truncate _wd;
  insert into _wd
  select coalesce(qq.segment_code, ld.segment_code), public.os_quote_disc_pct(qq.id), qq.salesperson_id, true
  from public.orders o join public.quotes qq on qq.id = o.quote_id left join public.leads ld on ld.id = qq.lead_id
  where coalesce(o.order_date, o.created_at::date) >= current_date - 365 and o.status <> 'cancelled';
  delete from _wd where pct is null;
  -- lost: the latest quote of each enquiry lost in the last 365 days
  insert into _wd
  select coalesce(x.segment_code, x.lseg), x.discount_pct, x.salesperson_id, false
  from (select distinct on (ld.id) qq.segment_code, ld.segment_code as lseg, public.os_quote_disc_pct(qq.id) as discount_pct, qq.salesperson_id
        from public.leads ld join public.quotes qq on qq.lead_id = ld.id
        where ld.stage_code = 'lost' and ld.closed_at >= now() - interval '365 days'
        order by ld.id, qq.created_at desc) x
  where x.discount_pct is not null;

  if v_seg is null or (select count(*) from _wd where won and seg = v_seg) < 5 then v_scope := 'all'; end if;

  select count(*) as n,
         percentile_cont(0.5) within group (order by pct) as mid,
         percentile_cont(0.25) within group (order by pct) as low,
         percentile_cont(0.75) within group (order by pct) as high
    into w from _wd where won and (v_scope = 'all' or seg = v_seg);
  select count(*) as n, percentile_cont(0.5) within group (order by pct) as mid
    into l from _wd where not won and (v_scope = 'all' or seg = v_seg);
  select count(*) as n, percentile_cont(0.5) within group (order by pct) as mid
    into m from _wd where won and sp = q.salesperson_id and (v_scope = 'all' or seg = v_seg);

  return jsonb_build_object(
    'scope', v_scope,
    'segment', v_seg,
    'segment_name', (select name from public.sales_segments where code = v_seg),
    'won_n', w.n, 'won_mid', round(w.mid::numeric, 1), 'won_low', round(w.low::numeric, 1), 'won_high', round(w.high::numeric, 1),
    'lost_n', l.n, 'lost_mid', round(l.mid::numeric, 1),
    'mine_n', m.n, 'mine_mid', round(m.mid::numeric, 1),
    'this_pct', public.os_quote_disc_pct(q.id));
end;
$$;

-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Why we lose: a weekly note for the Sales Head, GM and MD (lost enquiries by reason, quotes that lapsed unanswered,
--    the discount on won against lost quotes), kept per week and alerted every Monday
-- ════════════════════════════════════════════════════════════════════════════════════════════════════════════════
create table if not exists public.sales_lose_notes (
  week_start date primary key,
  data jsonb not null,
  created_at timestamptz not null default now()
);
alter table public.sales_lose_notes enable row level security;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('sales.why_lost_weekly', 'sales.leads', 'Why we lose (weekly)', 'Every Monday: enquiries lost last week and why, quotes that lapsed unanswered, discounts on won and lost quotes', false, 140)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select r.event_key, r.audience_type, r.audience_value, r.channels::text[]
from (values
  ('sales.why_lost_weekly', 'role', 'sales_head', '{in_app,push}'),
  ('sales.why_lost_weekly', 'role', 'gm', '{in_app,email}'),
  ('sales.why_lost_weekly', 'role', 'md', '{in_app,email}')
) as r(event_key, audience_type, audience_value, channels)
where not exists (select 1 from public.notification_rules x where x.event_key = r.event_key
                  and x.audience_type = r.audience_type and x.audience_value is not distinct from r.audience_value);

-- The figures for a period, with no permission check (used by the sweep and by the checked function below)
create or replace function public.os_why_lost_data(p_from date, p_to date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_lost jsonb; v_reasons jsonb; v_segments jsonb; v_people jsonb; v_notes jsonb;
  v_lapsed jsonb; v_lapsed_list jsonb; v_won jsonb; v_disc jsonb;
  v_lines text[] := '{}';
  n_lost int; val_lost numeric; n_lapsed int; n_opened int; val_lapsed numeric; n_won int; val_won numeric;
  top record; d record;
  lakh text;
begin
  -- lost enquiries closed in the period
  create temp table if not exists _wl (id uuid, title text, value numeric, reason text, reason_name text, note text, seg text, owner text) on commit drop;
  truncate _wl;
  insert into _wl
  select l.id, l.title, coalesce(l.expected_value, 0), coalesce(l.lost_reason_code, 'other'),
         coalesce(r.name, l.lost_reason, 'No reason given'), nullif(btrim(coalesce(l.lost_note, '')), ''),
         coalesce(s.name, l.segment_code, 'No type'), coalesce(p.full_name, l.legacy_owner_name, 'No owner')
  from public.leads l
  left join public.lost_reasons r on r.code = l.lost_reason_code
  left join public.sales_segments s on s.code = l.segment_code
  left join public.profiles p on p.id = l.owner_id
  where l.stage_code = 'lost' and l.deleted_at is null and l.closed_at >= p_from and l.closed_at < p_to + 1;

  select count(*), coalesce(sum(value), 0) into n_lost, val_lost from _wl;
  select coalesce(jsonb_agg(jsonb_build_object('reason', reason_name, 'n', n, 'value', v) order by n desc, v desc), '[]') into v_reasons
    from (select reason_name, count(*) n, sum(value) v from _wl group by reason_name) x;
  select coalesce(jsonb_agg(jsonb_build_object('segment', seg, 'n', n, 'value', v) order by n desc), '[]') into v_segments
    from (select seg, count(*) n, sum(value) v from _wl group by seg) x;
  select coalesce(jsonb_agg(jsonb_build_object('name', owner, 'n', n, 'value', v) order by n desc), '[]') into v_people
    from (select owner, count(*) n, sum(value) v from _wl group by owner) x;
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'title', title, 'value', value, 'reason', reason_name, 'note', note, 'owner', owner)
           order by value desc), '[]') into v_notes
    from (select * from _wl order by value desc limit 8) x;

  -- quotes that lapsed in the period without an order
  select count(*), coalesce(sum(q.amount_total), 0),
         count(*) filter (where exists (select 1 from public.share_links s where s.kind in ('offer', 'quote') and s.ref_id = q.id and s.views > 0))
    into n_lapsed, val_lapsed, n_opened
  from public.quotes q
  where q.state = 'sent' and q.valid_until >= p_from and q.valid_until <= p_to
    and not exists (select 1 from public.orders o where o.quote_id = q.id);
  select coalesce(jsonb_agg(x order by (x->>'amount')::numeric desc nulls last), '[]') into v_lapsed_list
  from (select jsonb_build_object('id', q.id, 'number', q.number, 'customer', coalesce(c.name, l.title), 'amount', q.amount_total,
                 'salesperson', p.full_name, 'views', (select max(s.views) from public.share_links s where s.kind in ('offer', 'quote') and s.ref_id = q.id)) x
        from public.quotes q left join public.leads l on l.id = q.lead_id left join public.contacts c on c.id = q.contact_id
        left join public.profiles p on p.id = q.salesperson_id
        where q.state = 'sent' and q.valid_until >= p_from and q.valid_until <= p_to
          and not exists (select 1 from public.orders o where o.quote_id = q.id)
        order by q.amount_total desc nulls last limit 8) z;

  -- won in the period, for comparison
  select count(*), coalesce(sum(o.amount_total), 0) into n_won, val_won
  from public.orders o where coalesce(o.order_date, o.created_at::date) between p_from and p_to and o.status <> 'cancelled';

  -- discount on won against lost quotes over the last 90 days (a week alone is too few)
  select percentile_cont(0.5) within group (order by qq.discount_pct) filter (where won) as won_mid,
         percentile_cont(0.5) within group (order by qq.discount_pct) filter (where not won) as lost_mid,
         count(*) filter (where won) as won_n, count(*) filter (where not won) as lost_n
    into d
  from (
    select public.os_quote_disc_pct(qq.id) as discount_pct, true as won from public.orders o join public.quotes qq on qq.id = o.quote_id
      where coalesce(o.order_date, o.created_at::date) >= p_to - 90 and o.status <> 'cancelled'
    union all
    select x.discount_pct, false from (
      select distinct on (l.id) public.os_quote_disc_pct(qq.id) as discount_pct from public.leads l join public.quotes qq on qq.lead_id = l.id
      where l.stage_code = 'lost' and l.closed_at >= p_to - 90
      order by l.id, qq.created_at desc) x
  ) qq where qq.discount_pct is not null;

  -- the note in plain words
  lakh := case when val_lost >= 100000 then ' worth ₹' || to_char(round(val_lost / 100000, 1), 'FM999990.0') || ' lakh' else '' end;
  if n_lost = 0 then
    v_lines := v_lines || 'No enquiries were marked lost this week.'::text;
  else
    v_lines := v_lines || array[('Lost ' || n_lost || ' enquir' || case when n_lost = 1 then 'y' else 'ies' end || lakh || '.')::text];
    select reason_name, count(*) n, sum(value) v into top from _wl group by reason_name order by count(*) desc, sum(value) desc limit 1;
    v_lines := v_lines || array[('Biggest reason: ' || top.reason_name || ' (' || top.n || ').')::text];
    if (select count(*) from _wl where note is null) > 0 then
      v_lines := v_lines || array[((select count(*) from _wl where note is null) || ' of them have no note on what happened. Ask for one line each.')::text];
    end if;
  end if;
  if n_lapsed > 0 then
    v_lines := v_lines || array[(n_lapsed || ' quote' || case when n_lapsed = 1 then '' else 's' end || ' lapsed without an answer'
      || case when n_opened > 0 then '; the customer opened ' || n_opened || ' of them. Call those first.' else '.' end)::text];
  end if;
  if d.won_n >= 3 and d.lost_n >= 3 then
    v_lines := v_lines || array[('Last 90 days: won quotes had ' || round(d.won_mid::numeric, 1) || '% off in the middle; lost ones ' || round(d.lost_mid::numeric, 1) || '%.'
      || case when d.lost_mid < d.won_mid - 3 then ' We may be losing on price where a little more discount would win.'
              when d.lost_mid > d.won_mid + 3 then ' Lost quotes already had more discount, so price is not the main reason.' else '' end)::text];
  end if;
  v_lines := v_lines || array[('Won ' || n_won || ' order' || case when n_won = 1 then '' else 's' end || ' in the same week.')::text];

  return jsonb_build_object(
    'from', p_from, 'to', p_to, 'lines', to_jsonb(v_lines),
    'lost', jsonb_build_object('n', n_lost, 'value', val_lost, 'reasons', v_reasons, 'segments', v_segments, 'people', v_people, 'biggest', v_notes),
    'lapsed', jsonb_build_object('n', n_lapsed, 'value', val_lapsed, 'opened', n_opened, 'list', v_lapsed_list),
    'won', jsonb_build_object('n', n_won, 'value', val_won),
    'discount', jsonb_build_object('won_mid', round(d.won_mid::numeric, 1), 'lost_mid', round(d.lost_mid::numeric, 1), 'won_n', d.won_n, 'lost_n', d.lost_n));
end;
$$;
revoke all on function public.os_why_lost_data(date, date) from public;

-- For the screen: a saved week, or this week so far. Sales Head, GM, MD and those who see reports.
create or replace function public.os_why_lost(p_week date default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_start date;
  v jsonb;
begin
  if not (public.os_has_permission('sales.leads', 'approve') or public.os_has_permission('mis.reports', 'view') or public.os_is_top_exec()) then
    raise exception 'Not allowed';
  end if;
  v_start := coalesce(p_week, date_trunc('week', public.os_today())::date);
  select data into v from public.sales_lose_notes where week_start = v_start;
  if v is null then v := public.os_why_lost_data(v_start, least(v_start + 6, public.os_today())); end if;
  return v || jsonb_build_object(
    'week_start', v_start,
    'weeks', (select coalesce(jsonb_agg(week_start order by week_start desc), '[]') from (select week_start from public.sales_lose_notes order by week_start desc limit 12) w));
end;
$$;

-- Monday sweep: last week's note, once
create or replace function public.os_why_lost_sweep()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_today date := public.os_today();
  v_start date := date_trunc('week', public.os_today())::date - 7;
  v jsonb;
begin
  if extract(isodow from v_today) <> 1 or exists (select 1 from public.sales_lose_notes where week_start = v_start) then
    return '{}'::jsonb;
  end if;
  v := public.os_why_lost_data(v_start, v_start + 6);
  insert into public.sales_lose_notes (week_start, data) values (v_start, v) on conflict do nothing;
  perform public.os_notify('sales.why_lost_weekly', 'Why we lost last week · ' || to_char(v_start, 'DD Mon'),
    coalesce(v->'lines'->>0, '') || ' ' || coalesce(v->'lines'->>1, ''), '/sales/why-lost?week=' || v_start, null, 'sales_lose_note', null);
  return jsonb_build_object('week', v_start);
end;
$$;
revoke all on function public.os_why_lost_sweep() from public;

grant execute on function public.os_quote_enquiry_items(uuid) to authenticated;
grant execute on function public.os_quote_win_discount(uuid) to authenticated;
grant execute on function public.os_why_lost(date) to authenticated;
grant execute on function public.os_why_lost_data(date, date) to service_role;
grant execute on function public.os_why_lost_sweep() to service_role;

insert into supabase_migrations.schema_migrations (version, name) values ('20270130100000', 'quote_speed3');
commit;
select 'Step 33 done: quote speed round 3 is on' as result;
