-- Step 36: project presentations (drawings with areas, 2-3 options per area, TV slides, client link with picks, quotes from it). Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270202100000') then raise exception 'Step already run: 20270202100000_presentations.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Project presentations: drawings from the architect or builder, areas marked on them, two or three options of
-- furniture for each area, shown as slides on a TV, shared by link (the client picks one option per area) and turned
-- into a Selection quote (every option) or a Primary quote (the picked option of each area) in one tap.

create table if not exists public.presentations (
  id uuid primary key default gen_random_uuid(),
  lead_id uuid not null references public.leads(id),
  brand_id uuid references public.brands(id),
  title text not null,
  subtitle text,
  template text not null default 'gallery' check (template in ('gallery', 'editorial', 'dark', 'natural', 'technical')),
  show_prices boolean not null default false,
  intro text,
  cover_path text,
  partner_logo_path text,
  partner_name text,
  selection_quote_id uuid references public.quotes(id),
  primary_quote_id uuid references public.quotes(id),
  owner_id uuid references public.profiles(id),
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);
create index if not exists presentations_lead_idx on public.presentations (lead_id);

create table if not exists public.presentation_sheets (
  id uuid primary key default gen_random_uuid(),
  presentation_id uuid not null references public.presentations(id) on delete cascade,
  sort int not null default 0,
  title text,
  file_path text not null,
  width int, height int,
  created_at timestamptz not null default now()
);

create table if not exists public.presentation_areas (
  id uuid primary key default gen_random_uuid(),
  presentation_id uuid not null references public.presentations(id) on delete cascade,
  sheet_id uuid references public.presentation_sheets(id) on delete set null,
  sort int not null default 0,
  name text not null,
  color text not null default '#e8452c',
  shape jsonb,                      -- {x, y, w, h} as fractions of the sheet
  note text,
  render_path text,                 -- optional 3D picture from the design team
  picked_option_id uuid             -- the option chosen for the Primary quote (by the client or the salesperson)
);

create table if not exists public.presentation_options (
  id uuid primary key default gen_random_uuid(),
  area_id uuid not null references public.presentation_areas(id) on delete cascade,
  label text not null,              -- A, B, C
  sort int not null default 0,
  name text,                        -- e.g. Premium, Project Series, Natural look
  note text
);

create table if not exists public.presentation_items (
  id uuid primary key default gen_random_uuid(),
  option_id uuid not null references public.presentation_options(id) on delete cascade,
  sort int not null default 0,
  product_id uuid references public.products(id),
  description text,
  qty numeric not null default 1,
  unit_mrp numeric,
  dims jsonb not null default '{}',
  choices jsonb not null default '{}',   -- slot key → finish option id
  note text
);

create table if not exists public.presentation_picks (
  id uuid primary key default gen_random_uuid(),
  presentation_id uuid not null references public.presentations(id) on delete cascade,
  link_id uuid references public.share_links(id),
  picks jsonb not null,                  -- {area id: option id}
  customer_name text,
  note text,
  created_at timestamptz not null default now()
);

alter table public.presentations enable row level security;
alter table public.presentation_sheets enable row level security;
alter table public.presentation_areas enable row level security;
alter table public.presentation_options enable row level security;
alter table public.presentation_items enable row level security;
alter table public.presentation_picks enable row level security;
-- No direct access: everything goes through the functions below.

-- Links: the presentation can be shared with the client
alter table public.share_links drop constraint if exists share_links_kind_check;
alter table public.share_links add constraint share_links_kind_check
  check (kind = any (array['book', 'product', 'card', 'approval', 'quote', 'offer', 'presentation']));

insert into public.attachment_entity_types (entity_type, module_code, table_name)
values ('presentation', 'sales.leads', null) on conflict (entity_type) do nothing;

insert into public.notification_events (key, module_code, name, description, urgent, default_channels, sort) values
  ('sales.presentation_viewed', 'sales.quotes', 'Client opened your presentation', 'The client opened the presentation link (first time, then every third time)', false, '{in_app,push}', 41),
  ('sales.presentation_picked', 'sales.quotes', 'Client picked options in your presentation', 'The client chose an option for each area on the presentation link', true, '{in_app,push}', 42)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select x.k, 'owner', null, '{in_app,push}'::text[] from (values ('sales.presentation_viewed'), ('sales.presentation_picked')) as x(k)
where not exists (select 1 from public.notification_rules r where r.event_key = x.k);

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- Who may see and change a presentation: those who see / may change its enquiry, and the design team
create or replace function public.os_pres_can(p_id uuid, p_action text default 'view')
returns boolean language plpgsql stable security definer set search_path = public as $$
declare pr public.presentations; l public.leads;
begin
  select * into pr from public.presentations where id = p_id and deleted_at is null;
  if not found then return false; end if;
  select * into l from public.leads where id = pr.lead_id;
  if p_action = 'view' then
    return public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id) or pr.created_by = auth.uid()
        or coalesce(public.os_has_permission('design', 'view'), false);
  end if;
  return public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id) or pr.created_by = auth.uid()
      or coalesce(public.os_has_permission('design', 'edit'), false);
end;
$$;

create or replace function public.os_pres_create(p_lead uuid, p_title text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare l public.leads; v_id uuid; v_title text;
begin
  select * into l from public.leads where id = p_lead and deleted_at is null;
  if not found then raise exception 'Enquiry not found'; end if;
  if not (public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id) or coalesce(public.os_has_permission('design', 'edit'), false)) then
    raise exception 'You cannot make a presentation for this enquiry' using errcode = '42501';
  end if;
  v_title := coalesce(nullif(btrim(p_title), ''), (select name from public.contacts where id = l.contact_id), l.title, 'Project');
  insert into public.presentations (lead_id, brand_id, title, subtitle, owner_id, created_by)
  values (l.id, l.brand_id, v_title, nullif(concat_ws(' · ', l.city, 'Furniture proposal'), ''), coalesce(l.owner_id, auth.uid()), auth.uid())
  returning id into v_id;
  insert into public.lead_activities (lead_id, kind, body, meta, created_by)
  values (l.id, 'note', 'Presentation started: ' || v_title, jsonb_build_object('presentation_id', v_id), auth.uid());
  return v_id;
end;
$$;

-- Everything for the editor, the slides and the link
create or replace function public.os_pres_data(p_id uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'id', pr.id, 'title', pr.title, 'subtitle', pr.subtitle, 'template', pr.template, 'show_prices', pr.show_prices,
    'intro', pr.intro, 'cover_path', pr.cover_path, 'partner_logo_path', pr.partner_logo_path, 'partner_name', pr.partner_name,
    'lead_id', pr.lead_id, 'selection_quote_id', pr.selection_quote_id, 'primary_quote_id', pr.primary_quote_id,
    'selection_quote_number', (select number from public.quotes where id = pr.selection_quote_id),
    'primary_quote_number', (select number from public.quotes where id = pr.primary_quote_id),
    'updated_at', pr.updated_at,
    'brand', (select jsonb_build_object('code', b.code, 'name', b.name) from public.brands b where b.id = pr.brand_id),
    'customer', (select c.name from public.leads l left join public.contacts c on c.id = l.contact_id where l.id = pr.lead_id),
    'city', (select l.city from public.leads l where l.id = pr.lead_id),
    'by', (select jsonb_build_object('name', p.full_name, 'phone', p.phone_number, 'title', p.job_title)
           from public.profiles p where p.id = coalesce(pr.owner_id, pr.created_by)),
    'company', (select value from public.os_settings where key = 'company.profile'),
    'sheets', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'title', s.title, 'file_path', s.file_path, 'width', s.width, 'height', s.height) order by s.sort, s.created_at), '[]')
               from public.presentation_sheets s where s.presentation_id = pr.id),
    'areas', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', a.id, 'sheet_id', a.sheet_id, 'name', a.name, 'color', a.color, 'shape', a.shape, 'note', a.note,
        'render_path', a.render_path, 'picked_option_id', a.picked_option_id,
        'options', (select coalesce(jsonb_agg(jsonb_build_object(
            'id', o.id, 'label', o.label, 'name', o.name, 'note', o.note,
            'items', (select coalesce(jsonb_agg(jsonb_build_object(
                'id', i.id, 'product_id', i.product_id, 'description', i.description, 'qty', i.qty, 'unit_mrp', i.unit_mrp,
                'dims', i.dims, 'choices', i.choices, 'note', i.note,
                'name', coalesce(p.name, i.description), 'code', p.code, 'image_path', p.image_path, 'spec', coalesce(p.spec_text, p.description),
                'brand', (select b.name from public.brands b where b.id = p.brand_id),
                'finishes', (select coalesce(jsonb_agg(jsonb_build_object('slot', ch.key, 'id', f.id, 'name', f.name, 'code', f.code, 'family', f.family_code, 'image_path', f.image_path)), '[]')
                             from jsonb_each_text(i.choices) ch join public.finish_options f on f.id::text = ch.value))
              order by i.sort), '[]') from public.presentation_items i left join public.products p on p.id = i.product_id where i.option_id = o.id)
          ) order by o.sort, o.label), '[]') from public.presentation_options o where o.area_id = a.id)
      ) order by a.sort), '[]') from public.presentation_areas a where a.presentation_id = pr.id),
    'picks', (select jsonb_build_object('picks', k.picks, 'name', k.customer_name, 'note', k.note, 'at', k.created_at)
              from public.presentation_picks k where k.presentation_id = pr.id order by k.created_at desc limit 1),
    'link', (select jsonb_build_object('views', s.views, 'last_seen_at', s.last_seen_at, 'created_at', s.created_at)
             from public.share_links s where s.kind = 'presentation' and s.ref_id = pr.id and s.closed_at is null order by s.created_at desc limit 1)
  )
  from public.presentations pr where pr.id = p_id and pr.deleted_at is null;
$$;
revoke all on function public.os_pres_data(uuid) from public;

create or replace function public.os_pres_get(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.os_pres_can(p_id, 'view') then raise exception 'Presentation not found'; end if;
  return public.os_pres_data(p_id) || jsonb_build_object('can_edit', public.os_pres_can(p_id, 'edit'));
end;
$$;

create or replace function public.os_pres_list(p_lead uuid default null)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', pr.id, 'title', pr.title, 'subtitle', pr.subtitle, 'template', pr.template,
           'customer', c.name, 'lead_id', pr.lead_id, 'updated_at', pr.updated_at, 'owner', p.full_name,
           'areas', (select count(*) from public.presentation_areas a where a.presentation_id = pr.id),
           'cover_path', pr.cover_path,
           'views', (select max(s.views) from public.share_links s where s.kind = 'presentation' and s.ref_id = pr.id),
           'picked', exists (select 1 from public.presentation_picks k where k.presentation_id = pr.id),
           'quote', coalesce((select number from public.quotes where id = pr.primary_quote_id), (select number from public.quotes where id = pr.selection_quote_id)))
         order by pr.updated_at desc), '[]')
  from public.presentations pr
  join public.leads l on l.id = pr.lead_id
  left join public.contacts c on c.id = l.contact_id
  left join public.profiles p on p.id = pr.owner_id
  where pr.deleted_at is null and (p_lead is null or pr.lead_id = p_lead) and public.os_pres_can(pr.id, 'view');
$$;

-- Save the whole presentation: details, areas, options and items (ids kept when given)
create or replace function public.os_pres_save(p_id uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare a jsonb; o jsonb; i jsonb; v_area uuid; v_opt uuid; ai int := 0; oi int; ii int;
  keep_areas uuid[] := '{}'; keep_opts uuid[] := '{}'; v_picked uuid;
begin
  if not public.os_pres_can(p_id, 'edit') then raise exception 'You cannot change this presentation' using errcode = '42501'; end if;
  update public.presentations set
    title = coalesce(nullif(btrim(p->>'title'), ''), title),
    subtitle = case when p ? 'subtitle' then nullif(btrim(p->>'subtitle'), '') else subtitle end,
    template = coalesce(nullif(p->>'template', ''), template),
    show_prices = coalesce((p->>'show_prices')::boolean, show_prices),
    intro = case when p ? 'intro' then nullif(btrim(p->>'intro'), '') else intro end,
    cover_path = case when p ? 'cover_path' then nullif(p->>'cover_path', '') else cover_path end,
    partner_logo_path = case when p ? 'partner_logo_path' then nullif(p->>'partner_logo_path', '') else partner_logo_path end,
    partner_name = case when p ? 'partner_name' then nullif(btrim(p->>'partner_name'), '') else partner_name end,
    updated_at = now()
  where id = p_id;
  if not p ? 'areas' then return; end if;
  for a in select * from jsonb_array_elements(coalesce(p->'areas', '[]')) loop
    ai := ai + 1;
    if nullif(a->>'sheet_id', '') is not null and not exists (select 1 from public.presentation_sheets where id = (a->>'sheet_id')::uuid and presentation_id = p_id) then
      a := a - 'sheet_id';
    end if;
    v_area := nullif(a->>'id', '')::uuid;
    if v_area is not null and exists (select 1 from public.presentation_areas where id = v_area and presentation_id = p_id) then
      update public.presentation_areas set sheet_id = nullif(a->>'sheet_id', '')::uuid, sort = ai, name = coalesce(nullif(btrim(a->>'name'), ''), 'Area ' || ai),
        color = coalesce(nullif(a->>'color', ''), color), shape = a->'shape', note = nullif(btrim(a->>'note'), ''),
        render_path = nullif(a->>'render_path', '')
      where id = v_area;
    else
      insert into public.presentation_areas (id, presentation_id, sheet_id, sort, name, color, shape, note, render_path)
      values (coalesce(v_area, gen_random_uuid()), p_id, nullif(a->>'sheet_id', '')::uuid, ai, coalesce(nullif(btrim(a->>'name'), ''), 'Area ' || ai), coalesce(nullif(a->>'color', ''), '#e8452c'),
              a->'shape', nullif(btrim(a->>'note'), ''), nullif(a->>'render_path', ''))
      returning id into v_area;
    end if;
    keep_areas := keep_areas || v_area;
    oi := 0;
    for o in select * from jsonb_array_elements(coalesce(a->'options', '[]')) loop
      oi := oi + 1;
      exit when oi > 3;
      v_opt := nullif(o->>'id', '')::uuid;
      if v_opt is not null and exists (select 1 from public.presentation_options where id = v_opt and area_id = v_area) then
        update public.presentation_options set label = chr(64 + oi), sort = oi, name = nullif(btrim(o->>'name'), ''), note = nullif(btrim(o->>'note'), '') where id = v_opt;
      else
        insert into public.presentation_options (id, area_id, label, sort, name, note)
        values (coalesce(v_opt, gen_random_uuid()), v_area, chr(64 + oi), oi, nullif(btrim(o->>'name'), ''), nullif(btrim(o->>'note'), '')) returning id into v_opt;
      end if;
      keep_opts := keep_opts || v_opt;
      delete from public.presentation_items where option_id = v_opt;
      ii := 0;
      for i in select * from jsonb_array_elements(coalesce(o->'items', '[]')) loop
        ii := ii + 1;
        insert into public.presentation_items (option_id, sort, product_id, description, qty, unit_mrp, dims, choices, note)
        values (v_opt, ii, nullif(i->>'product_id', '')::uuid, nullif(btrim(i->>'description'), ''),
                greatest(coalesce(nullif(i->>'qty', '')::numeric, 1), 0),
                coalesce(nullif(i->>'unit_mrp', '')::numeric, (select mrp from public.products where id = nullif(i->>'product_id', '')::uuid)),
                coalesce(i->'dims', '{}'), coalesce(i->'choices', '{}'), nullif(btrim(i->>'note'), ''));
      end loop;
    end loop;
    -- the option picked for this area (only one of its own)
    v_picked := nullif(a->>'picked_option_id', '')::uuid;
    update public.presentation_areas set picked_option_id = case when v_picked = any (keep_opts) then v_picked end where id = v_area;
  end loop;
  delete from public.presentation_options o using public.presentation_areas ar
    where o.area_id = ar.id and ar.presentation_id = p_id and not (o.id = any (keep_opts));
  delete from public.presentation_areas where presentation_id = p_id and not (id = any (keep_areas));
end;
$$;

create or replace function public.os_pres_sheet_add(p_id uuid, p_path text, p_width int, p_height int, p_title text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v uuid;
begin
  if not public.os_pres_can(p_id, 'edit') then raise exception 'You cannot change this presentation' using errcode = '42501'; end if;
  if not exists (select 1 from public.attachments where path = p_path and entity_type = 'presentation' and entity_id = p_id) then
    raise exception 'Upload the drawing first';
  end if;
  insert into public.presentation_sheets (presentation_id, sort, title, file_path, width, height)
  values (p_id, (select coalesce(max(sort), 0) + 1 from public.presentation_sheets where presentation_id = p_id), nullif(btrim(p_title), ''), p_path, p_width, p_height)
  returning id into v;
  update public.presentations set updated_at = now() where id = p_id;
  return v;
end;
$$;

create or replace function public.os_pres_sheet_remove(p_sheet uuid)
returns void language plpgsql security definer set search_path = public as $$
declare s public.presentation_sheets;
begin
  select * into s from public.presentation_sheets where id = p_sheet;
  if not found or not public.os_pres_can(s.presentation_id, 'edit') then raise exception 'You cannot change this presentation' using errcode = '42501'; end if;
  delete from public.presentation_sheets where id = p_sheet;
end;
$$;

create or replace function public.os_pres_delete(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_pres_can(p_id, 'edit') then raise exception 'You cannot change this presentation' using errcode = '42501'; end if;
  update public.presentations set deleted_at = now() where id = p_id;
end;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- Turn it into a quote. 'selection': every option of every area, grouped "Area · Option A".
-- 'primary': the picked option of each area (all areas need a pick), with each area as a section.
create or replace function public.os_pres_to_quote(p_id uuid, p_kind text default 'selection')
returns uuid language plpgsql security definer set search_path = public as $$
declare pr public.presentations; v_q uuid; v_lines jsonb := '[]'::jsonb; ra record; ro record; v_group text; v_missing text;
begin
  if p_kind not in ('selection', 'primary') then raise exception 'Unknown quote type'; end if;
  if not public.os_pres_can(p_id, 'edit') then raise exception 'You cannot change this presentation' using errcode = '42501'; end if;
  select * into pr from public.presentations where id = p_id;
  if p_kind = 'primary' then
    select string_agg(name, ', ' order by sort) into v_missing from public.presentation_areas
      where presentation_id = p_id and picked_option_id is null
        and exists (select 1 from public.presentation_options o where o.area_id = presentation_areas.id);
    if v_missing is not null then raise exception 'Pick one option for: %', v_missing; end if;
  end if;
  for ra in select * from public.presentation_areas where presentation_id = p_id order by sort loop
    for ro in select * from public.presentation_options op where op.area_id = ra.id
               and (p_kind = 'selection' or op.id = ra.picked_option_id) order by op.sort loop
      continue when not exists (select 1 from public.presentation_items i where i.option_id = ro.id);
      v_group := case when p_kind = 'selection' then ra.name || ' · Option ' || ro.label || coalesce(' (' || ro.name || ')', '') else null end;
      v_lines := v_lines || jsonb_build_array(jsonb_build_object('line_kind', 'section',
        'description', coalesce(v_group, ra.name || coalesce(' · ' || ro.name, '')), 'option_group', v_group));
      v_lines := v_lines || coalesce((select jsonb_agg(jsonb_build_object(
          'line_kind', 'product', 'product_id', i.product_id, 'description', coalesce(p.name, i.description, 'Item'),
          'qty', i.qty, 'unit_mrp', i.unit_mrp, 'discount_pct', 0, 'option_group', v_group, 'placement', ra.name,
          'customisation_note', i.note, 'dims', i.dims,
          'sets', case when i.choices <> '{}'::jsonb then jsonb_build_array(jsonb_build_object('qty', i.qty, 'choices', i.choices)) else '[]'::jsonb end)
          order by i.sort)
        from public.presentation_items i left join public.products p on p.id = i.product_id where i.option_id = ro.id), '[]'::jsonb);
    end loop;
  end loop;
  if jsonb_array_length(v_lines) = 0 then raise exception 'Add products to the areas first'; end if;
  v_q := public.os_quote_create(pr.lead_id, p_kind, pr.brand_id);
  perform public.os_quote_save(v_q, jsonb_build_object('lines', v_lines, 'notes', 'From the presentation: ' || pr.title));
  if p_kind = 'selection' then update public.presentations set selection_quote_id = v_q, updated_at = now() where id = p_id;
  else update public.presentations set primary_quote_id = v_q, updated_at = now() where id = p_id; end if;
  return v_q;
end;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- The client's link
create or replace function public.os_pres_share(p_id uuid)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare pr public.presentations; v_token text;
begin
  if coalesce((select user_type from public.user_access where user_id = auth.uid()), 'staff') <> 'staff' then
    raise exception 'Only our staff share links' using errcode = '42501';
  end if;
  if not public.os_pres_can(p_id, 'edit') then raise exception 'You cannot share this presentation' using errcode = '42501'; end if;
  select * into pr from public.presentations where id = p_id;
  if not exists (select 1 from public.presentation_areas where presentation_id = p_id) then raise exception 'Mark at least one area first'; end if;
  update public.share_links set closed_at = now() where kind = 'presentation' and ref_id = p_id and closed_at is null;
  v_token := encode(gen_random_bytes(16), 'hex');
  insert into public.share_links (token_hash, kind, ref_id, lead_id, created_by)
  values (encode(digest(v_token, 'sha256'), 'hex'), 'presentation', p_id, pr.lead_id, auth.uid());
  insert into public.lead_activities (lead_id, kind, body, meta, created_by)
  values (pr.lead_id, 'whatsapp', 'Shared the presentation: ' || pr.title, jsonb_build_object('presentation_id', p_id), auth.uid());
  return v_token;
end;
$$;

create or replace function public.os_pres_public(p_token text, p_seen boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare k public.share_links; pr public.presentations; v jsonb;
begin
  k := public.os_share_find(p_token);
  if k.id is null or k.kind <> 'presentation' then return null; end if;
  select * into pr from public.presentations where id = k.ref_id and deleted_at is null;
  if not found then return null; end if;
  if p_seen then
    update public.share_links set views = views + 1, first_seen_at = coalesce(first_seen_at, now()), last_seen_at = now() where id = k.id;
    if k.views = 0 or (k.views + 1) % 3 = 0 then
      insert into public.lead_activities (lead_id, kind, body, meta, created_by)
      values (pr.lead_id, 'note', 'Client opened the presentation ' || pr.title || case when k.views > 0 then ' (' || (k.views + 1) || ' times now)' else '' end,
              jsonb_build_object('presentation_id', pr.id), k.created_by);
      update public.leads set last_activity_at = now(), temperature = case when temperature = 'cold' then 'warm' else temperature end where id = pr.lead_id;
      perform public.os_notify('sales.presentation_viewed', 'Client opened the presentation · ' || pr.title,
        case when k.views > 0 then 'Opened ' || (k.views + 1) || ' times. A good moment to call.' else 'Just now. A good moment to call.' end,
        '/sales/presentations/' || pr.id, coalesce(pr.owner_id, k.created_by), 'presentation', pr.id);
    end if;
  end if;
  v := public.os_pres_data(pr.id);
  -- the client sees the slides only: no enquiry, quote or link details, and prices only when shown
  v := v - 'lead_id' - 'selection_quote_id' - 'primary_quote_id' - 'selection_quote_number' - 'primary_quote_number' - 'link';
  return v;
end;
$$;
revoke all on function public.os_pres_public(text, boolean) from public;

create or replace function public.os_pres_pick(p_token text, p jsonb)
returns text language plpgsql security definer set search_path = public as $$
declare k public.share_links; pr public.presentations; v_name text := nullif(btrim(p->>'name'), ''); v_note text := nullif(btrim(p->>'note'), '');
  e record; v_ok jsonb := '{}'::jsonb; v_text text;
begin
  k := public.os_share_find(p_token);
  if k.id is null or k.kind <> 'presentation' then raise exception 'This link has expired. Please ask us for a new one.'; end if;
  if v_name is null then raise exception 'Please type your name'; end if;
  select * into pr from public.presentations where id = k.ref_id and deleted_at is null;
  if not found then raise exception 'This link has expired. Please ask us for a new one.'; end if;
  for e in select key, value from jsonb_each_text(coalesce(p->'picks', '{}'::jsonb)) loop
    if exists (select 1 from public.presentation_options o join public.presentation_areas a on a.id = o.area_id
               where a.presentation_id = pr.id and a.id::text = e.key and o.id::text = e.value) then
      v_ok := v_ok || jsonb_build_object(e.key, e.value);
    end if;
  end loop;
  if v_ok = '{}'::jsonb then raise exception 'Please pick an option for at least one area'; end if;
  insert into public.presentation_picks (presentation_id, link_id, picks, customer_name, note) values (pr.id, k.id, v_ok, left(v_name, 100), left(v_note, 1000));
  update public.presentation_areas a set picked_option_id = (v_ok->>a.id::text)::uuid where a.presentation_id = pr.id and v_ok ? a.id::text;
  select string_agg(a.name || ': Option ' || o.label, ', ' order by a.sort) into v_text
    from public.presentation_areas a join public.presentation_options o on o.id = (v_ok->>a.id::text)::uuid where a.presentation_id = pr.id and v_ok ? a.id::text;
  insert into public.lead_activities (lead_id, kind, body, meta, created_by)
  values (pr.lead_id, 'note', 'Client picked in the presentation (' || v_name || '): ' || v_text || coalesce('. Note: ' || v_note, ''), jsonb_build_object('presentation_id', pr.id), k.created_by);
  update public.leads set last_activity_at = now(), temperature = 'hot' where id = pr.lead_id;
  perform public.os_notify('sales.presentation_picked', 'Client picked options · ' || pr.title, left(v_text, 200) || coalesce(' · ' || v_note, ''),
    '/sales/presentations/' || pr.id, coalesce(pr.owner_id, k.created_by), 'presentation', pr.id);
  return 'ok';
end;
$$;
revoke all on function public.os_pres_pick(text, jsonb) from public;

grant execute on function public.os_pres_can(uuid, text) to authenticated;
grant execute on function public.os_pres_create(uuid, text) to authenticated;
grant execute on function public.os_pres_get(uuid) to authenticated;
grant execute on function public.os_pres_list(uuid) to authenticated;
grant execute on function public.os_pres_save(uuid, jsonb) to authenticated;
grant execute on function public.os_pres_sheet_add(uuid, text, int, int, text) to authenticated;
grant execute on function public.os_pres_sheet_remove(uuid) to authenticated;
grant execute on function public.os_pres_delete(uuid) to authenticated;
grant execute on function public.os_pres_to_quote(uuid, text) to authenticated;
grant execute on function public.os_pres_share(uuid) to authenticated;
grant execute on function public.os_pres_public(text, boolean) to service_role;
grant execute on function public.os_pres_pick(text, jsonb) to service_role;


insert into supabase_migrations.schema_migrations (version, name) values ('20270202100000', 'presentations');
commit;
select 'Step 36 done: project presentations' as result;
