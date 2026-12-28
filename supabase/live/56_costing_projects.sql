-- Step 56: Costing projects — upload a client's spec pack, the reader fills the items, Nikhil costs each item beside its drawing page, questions for the designer, photos of working papers, full history of every costing, approval by the GM/MD and prices to Sales. Run once.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270219100000') then raise exception 'Step already run: 20270219100000_costing_projects.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Costing projects (GM, 28 Dec 2026).
--
-- A client's spec pack (specification PDFs, drawings, finishes book) is costed as one project instead of one request per
-- item. The files are read by the AI (server route), which lists every item with its quantity, size, materials, finishes
-- and spec page, cross-checks the pages against each other, and writes the questions for the designer with the
-- assumption we price on meanwhile. The AI never sets a cost or a rate:
--   * each item to make starts from a similar approved cost sheet, scaled to the item's size with the size rules already
--     used for automatic size pricing (os_size_calc), at today's approved rates;
--   * the Cost Accountant checks and confirms every item; confirming is blocked while a check fails (missing rate, no
--     quantity, no price for a bought-in item) and needs each warning ticked (size far from the similar product, cost far
--     from the scaled figure, margin under the floor, quantities that disagree between pages, points from the reader);
--   * a confirmed item whose cost then changes goes back to "to check";
--   * the finished project goes to the GM / MD when an item is under the margin floor or the project is worth at least
--     costing.approval_value (same rules as single requests), then its prices can be sent back to Sales.
-- Costs, rates and margins are reached only through these functions, by people with Costing access.
-- Additive. No SalaryBox table is touched.

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 1. Settings, numbering, files
insert into public.os_settings (key, value, description) values
  ('costing.project_reader_daily', '6', 'Costing projects: how many times a day one person can have files read by the AI'),
  ('costing.buyin_margin_pct', '30', 'Costing projects: margin aimed for on bought-in items (lighting, planters, rugs) at the project discount; never below the margin floor'),
  ('costing.project_cost_gap_pct', '30', 'Costing projects: warn when an item''s cost is more than this % away from the scaled similar product')
on conflict (key) do nothing;

insert into public.number_series (code, name, format, per_brand) values
  ('costing_project', 'Costing project', 'CP/{FY}/{SEQ}', false)
on conflict (code) do nothing;

insert into public.attachment_entity_types (entity_type, module_code, table_name) values
  ('costing_project', 'costing', null),
  ('costing_project_item', 'costing', null)         -- e.g. a photo of the paper the costing was worked on
on conflict (entity_type) do nothing;

alter table public.cost_sheets drop constraint if exists cost_sheets_source_check;
alter table public.cost_sheets add constraint cost_sheets_source_check check (source in ('excel', 'manual', 'request', 'size', 'project'));

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 2. Tables
create table if not exists public.costing_projects (
  id uuid primary key default gen_random_uuid(),
  number text unique,
  name text not null,
  client text,
  designer text,
  city text,
  revision text,
  brand_id uuid references public.brands(id),
  lead_id uuid references public.leads(id) on delete set null,
  enquiry_id uuid references public.project_enquiries(id) on delete set null,
  expected_discount_pct numeric(5,2) not null default 55 check (expected_discount_pct between 0 and 95),
  status text not null default 'to_cost' check (status in ('to_cost', 'waiting_approval', 'approved', 'sent', 'cancelled')),
  owner_id uuid references public.profiles(id) on delete set null,
  due_on date,
  notes text,
  summary jsonb not null default '{}',            -- from the reader: requirements, scope note, files read and skipped
  read_status text not null default 'none' check (read_status in ('none', 'reading', 'done', 'failed')),
  read_error text,
  read_at timestamptz,
  read_model text,
  approval_reason text,
  submitted_at timestamptz,
  submitted_by uuid references public.profiles(id) on delete set null,
  decided_at timestamptz,
  decided_by uuid references public.profiles(id) on delete set null,
  decision_note text,
  sent_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);

create table if not exists public.costing_project_items (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.costing_projects(id) on delete cascade,
  sort int not null default 0,
  item_code text,
  name text not null,
  grp text not null default 'other' check (grp in ('seating', 'table', 'casegood', 'cushion', 'lighting', 'accessory', 'rug', 'other')),
  location text,
  qty numeric(12,2) not null default 1 check (qty >= 0),
  unit text,
  qty_schedule numeric(12,2),                     -- as the item list says
  qty_spec numeric(12,2),                         -- as the item's own page says
  dims jsonb not null default '{}',
  dims_text text,
  materials text,
  finish text,
  notes text,
  pages text,
  supply text not null default 'make' check (supply in ('make', 'buy_in', 'exclude')),
  candidates jsonb not null default '[]',         -- similar cost sheets the reader suggested: [{sheet_id, why}]
  base_sheet_id uuid references public.cost_sheets(id) on delete set null,
  scale jsonb,                                    -- how the starting figures were worked out (base, sizes, factors, cost)
  sheet_id uuid references public.cost_sheets(id) on delete set null,
  buy_cost numeric(14,2) check (buy_cost is null or buy_cost >= 0),
  buy_note text,
  buy_margin_pct numeric(5,2) check (buy_margin_pct is null or buy_margin_pct between 0 and 90),
  offer_mrp numeric(14,2) check (offer_mrp is null or offer_mrp > 0),   -- MRP chosen by Costing (else the sheet's)
  status text not null default 'to_cost' check (status in ('to_cost', 'to_check', 'confirmed')),
  issues jsonb not null default '[]',             -- points from the reader for this item: [text]
  acknowledged text[] not null default '{}',
  unit_cost numeric(14,2),                        -- frozen when confirmed
  unit_mrp numeric(14,2),
  confirmed_by uuid references public.profiles(id) on delete set null,
  confirmed_at timestamptz,
  ai jsonb,                                       -- the reader's own line, kept for the record
  updated_at timestamptz not null default now()
);
create index if not exists costing_project_items_project on public.costing_project_items (project_id, sort);
create index if not exists costing_project_items_sheet on public.costing_project_items (sheet_id);

create table if not exists public.costing_project_questions (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.costing_projects(id) on delete cascade,
  sort int not null default 0,
  item_codes text,
  question text not null,
  why text,
  assumption text,
  priority text not null default 'medium' check (priority in ('high', 'medium', 'low')),
  status text not null default 'open' check (status in ('open', 'answered', 'dropped')),
  answer text,
  answered_at timestamptz,
  source text not null default 'reader' check (source in ('reader', 'manual'))
);
create index if not exists costing_project_questions_project on public.costing_project_questions (project_id, sort);

create table if not exists public.costing_project_events (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.costing_projects(id) on delete cascade,
  item_id uuid references public.costing_project_items(id) on delete set null,
  kind text not null,
  body text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists costing_project_events_project on public.costing_project_events (project_id, created_at desc);

alter table public.costing_projects enable row level security;
alter table public.costing_project_items enable row level security;
alter table public.costing_project_questions enable row level security;
alter table public.costing_project_events enable row level security;
revoke all on public.costing_projects, public.costing_project_items, public.costing_project_questions, public.costing_project_events
  from anon, authenticated;   -- reached only through the functions below

drop trigger if exists os_audit on public.costing_projects;
create trigger os_audit after insert or update or delete on public.costing_projects for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_audit on public.costing_project_items;
create trigger os_audit after insert or update or delete on public.costing_project_items for each row execute function public.os_audit_trigger('id');
drop trigger if exists os_touch on public.costing_projects;
create trigger os_touch before update on public.costing_projects for each row execute function public.os_touch_updated();

-- History of every cost sheet: each time its cost changes (an edit, a new rate, a restart) the lines and figures
-- are kept as they were, with who and when. Nothing here is ever changed or deleted.
create table if not exists public.cost_sheet_history (
  id uuid primary key default gen_random_uuid(),
  sheet_id uuid not null references public.cost_sheets(id) on delete cascade,
  taken_at timestamptz not null default now(),
  taken_by uuid references public.profiles(id) on delete set null,
  status text,
  unit_cost numeric(14,2),
  suggested_mrp numeric(14,2),
  multiplier numeric(6,3),
  lines jsonb not null default '[]'
);
create index if not exists cost_sheet_history_sheet on public.cost_sheet_history (sheet_id, taken_at desc);
alter table public.cost_sheet_history enable row level security;
revoke all on public.cost_sheet_history from anon, authenticated;
grant select on public.cost_sheet_history to authenticated;
drop policy if exists "Read: costing" on public.cost_sheet_history;
create policy "Read: costing" on public.cost_sheet_history for select to authenticated using (public.os_costing_viewer());

create or replace function public.os_cost_sheet_keep()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_lines jsonb; v_last uuid;
begin
  if tg_op = 'INSERT' or new.unit_cost is distinct from old.unit_cost or new.status is distinct from old.status
     or new.suggested_mrp is distinct from old.suggested_mrp then
    v_lines := coalesce((select jsonb_agg(jsonb_build_object('line_type', l.line_type, 'material', m.name, 'unit', m.unit, 'qty', l.qty,
                  'wastage_pct', l.wastage_pct, 'head', h.name, 'amount', l.amount, 'note', l.note) order by l.sort)
                from public.cost_sheet_lines l left join public.cost_materials m on m.id = l.material_id
                left join public.cost_heads h on h.code = l.head_code where l.sheet_id = new.id), '[]');
    if v_lines = '[]'::jsonb and coalesce(new.unit_cost, 0) = 0 then return new; end if;   -- an empty new sheet: nothing to keep yet
    -- the editor saves by itself while someone types: one row per person per 10-minute working session, so the
    -- history shows real versions. The first row of a sheet (how it started) and status changes are always kept.
    if tg_op = 'UPDATE' and new.status is not distinct from old.status then
      select h.id into v_last from public.cost_sheet_history h
      where h.sheet_id = new.id and h.taken_by is not distinct from auth.uid() and h.status is not distinct from new.status
        and h.taken_at > now() - interval '10 minutes'
        and h.id <> (select f.id from public.cost_sheet_history f where f.sheet_id = new.id order by f.taken_at, f.id limit 1)
      order by h.taken_at desc limit 1;
    end if;
    if v_last is not null then
      update public.cost_sheet_history set taken_at = now(), unit_cost = new.unit_cost, suggested_mrp = new.suggested_mrp,
        multiplier = new.multiplier, lines = v_lines where id = v_last;
    else
      insert into public.cost_sheet_history (sheet_id, taken_by, status, unit_cost, suggested_mrp, multiplier, lines)
      values (new.id, auth.uid(), new.status, new.unit_cost, new.suggested_mrp, new.multiplier, v_lines);
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists os_cost_sheet_keep on public.cost_sheets;
create trigger os_cost_sheet_keep after insert or update of unit_cost, status, suggested_mrp on public.cost_sheets
  for each row execute function public.os_cost_sheet_keep();
revoke all on function public.os_cost_sheet_keep() from public, anon, authenticated;

alter table public.costing_project_items add column if not exists past_sheets uuid[] not null default '{}';

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 3. Size from the old sheets' text, e.g. W83 1/2" x D27 1/2" x SH18" x BH 30", Dia30" X HT42", W1565mm x D700mm
create or replace function public.os_size_parse(p text)
returns jsonb language plpgsql immutable as $$
declare
  t text; m text[]; v numeric; k text; out jsonb := '{}'; v_inch boolean; v_max numeric := 0;
begin
  if p is null or btrim(p) = '' then return '{}'; end if;
  t := upper(translate(p, '”“″′', '""" '));
  t := replace(replace(t, 'INCHES', '"'), 'INCH', '"');
  t := regexp_replace(t, '(\d)(\d)/(\d+)', '\1 \2/\3', 'g');   -- 331/2 means 33 1/2
  for m in select regexp_matches(t, '(?:^|[^A-Z])(DIA|OD|SHT|SH|BHT|BH|HGT|HT|OH|W|L|D|H)\s*[:.]?\s*(\d+(?:\.\d+)?)(?:\s+(\d+)/(\d+))?', 'g') loop
    v := m[2]::numeric + case when m[3] is not null and m[4]::numeric > 0 then m[3]::numeric / m[4]::numeric else 0 end;
    v_max := greatest(v_max, v);
  end loop;
  v_inch := t ~ '"' or (t !~ '(MM|CM)' and v_max < 150);
  for m in select regexp_matches(t, '(?:^|[^A-Z])(DIA|OD|SHT|SH|BHT|BH|HGT|HT|OH|W|L|D|H)\s*[:.]?\s*(\d+(?:\.\d+)?)(?:\s+(\d+)/(\d+))?\s*(MM|CM)?', 'g') loop
    v := m[2]::numeric + case when m[3] is not null and m[4]::numeric > 0 then m[3]::numeric / m[4]::numeric else 0 end;
    v := case when m[5] = 'CM' then v * 10 when m[5] = 'MM' then v when v_inch then v * 25.4 else v end;
    k := case m[1] when 'DIA' then 'dia' when 'OD' then 'dia' when 'W' then 'l' when 'L' then 'l' when 'D' then 'w'
                   when 'SH' then 'sh' when 'SHT' then 'sh' when 'BH' then 'bh' when 'BHT' then 'bh' else 'h' end;
    if v > 0 and not out ? k then out := out || jsonb_build_object(k, round(v)); end if;
  end loop;
  return out;
end;
$$;

-- The size a sheet's lines are for
create or replace function public.os_cproj_base_dims(p_sheet uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(nullif(public.os_size_clean(s.size_base_dims), '{}'::jsonb), nullif(public.os_size_clean(s.dims), '{}'::jsonb),
                  nullif(public.os_size_parse(s.size_label), '{}'::jsonb), public.os_size_clean(p.dims), '{}'::jsonb)
  from public.cost_sheets s left join public.products p on p.id = s.product_id where s.id = p_sheet;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 4. Helpers
create or replace function public.os_cproj_event(p_project uuid, p_item uuid, p_kind text, p_body text)
returns void language sql security definer set search_path = public as $$
  insert into public.costing_project_events (project_id, item_id, kind, body, created_by) values (p_project, p_item, p_kind, p_body, auth.uid());
$$;

create or replace function public.os_cproj_open(p_project uuid)
returns public.costing_projects language plpgsql security definer set search_path = public as $$
declare p public.costing_projects;
begin
  if not public.os_costing_editor() then raise exception 'Only Costing can change a costing project' using errcode = '42501'; end if;
  select * into p from public.costing_projects where id = p_project for update;
  if p.id is null then raise exception 'Costing project not found'; end if;
  if p.status <> 'to_cost' then raise exception 'This project is %. Reopen it to change anything.', replace(p.status, '_', ' '); end if;
  return p;
end;
$$;

-- An item's figures: live while being costed, frozen once confirmed
create or replace function public.os_cproj_item_figures(i public.costing_project_items, p public.costing_projects)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  s public.cost_sheets; v_cost numeric; v_mrp numeric; v_sheet_mrp numeric; v_net numeric; v_margin numeric; v_floor numeric;
  v_gst numeric := public.os_cset('costing.gst_pct', 18); v_round numeric := greatest(public.os_cset('costing.mrp_round', 100), 1);
  v_bm numeric;
begin
  if i.supply = 'exclude' then return jsonb_build_object('unit_cost', null, 'unit_mrp', null); end if;
  if i.supply = 'buy_in' then
    v_cost := i.buy_cost;
    v_floor := public.os_margin_floor(p.brand_id, null);
    v_bm := coalesce(i.buy_margin_pct, greatest(public.os_cset('costing.buyin_margin_pct', 30), coalesce(v_floor, 0)));
    if v_cost is not null then
      v_sheet_mrp := ceil(v_cost / (1 - v_bm / 100) / (1 - p.expected_discount_pct / 100) * (1 + v_gst / 100) / v_round) * v_round;
    end if;
  else
    select * into s from public.cost_sheets where id = i.sheet_id;
    v_cost := s.unit_cost; v_sheet_mrp := s.suggested_mrp;
    v_floor := public.os_margin_floor(coalesce(s.brand_id, p.brand_id), s.category_id);
  end if;
  if i.status = 'confirmed' then v_cost := i.unit_cost; v_mrp := i.unit_mrp; else v_mrp := coalesce(i.offer_mrp, v_sheet_mrp); end if;
  if v_mrp > 0 then v_net := round(v_mrp * (1 - p.expected_discount_pct / 100) / (1 + v_gst / 100), 2); end if;
  v_margin := public.os_margin_at(v_mrp, v_cost, p.expected_discount_pct);
  return jsonb_build_object('unit_cost', v_cost, 'sheet_mrp', v_sheet_mrp, 'unit_mrp', v_mrp, 'unit_net', v_net,
    'margin_pct', v_margin, 'floor_pct', v_floor, 'missing_rates',
    case when s.id is not null then (public.os_cost_sheet_calc(s.id)->>'missing_rates')::int end,
    'lines', case when s.id is not null then (select count(*) from public.cost_sheet_lines where sheet_id = s.id) end);
end;
$$;

-- What has to be right before an item can be confirmed. block = must fix; warn = must be ticked as checked.
create or replace function public.os_cproj_item_checks(i public.costing_project_items, p public.costing_projects)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  f jsonb := public.os_cproj_item_figures(i, p); c jsonb := '[]'; v_gap numeric; v_scaled numeric; iss text; n int := 0;
  v_max numeric := public.os_cset('costing.size_max_change_pct', 40);
begin
  if i.supply = 'exclude' then return '[]'; end if;
  if coalesce(i.qty, 0) <= 0 then c := c || jsonb_build_object('code', 'qty', 'level', 'block', 'text', 'No quantity'); end if;
  if i.supply = 'buy_in' then
    if i.buy_cost is null then c := c || jsonb_build_object('code', 'buy_cost', 'level', 'block', 'text', 'Enter the buying cost per piece'); end if;
  else
    if i.sheet_id is null then
      c := c || jsonb_build_object('code', 'sheet', 'level', 'block', 'text', 'Start the costing: pick a similar product or start blank');
    else
      if coalesce((f->>'lines')::int, 0) = 0 then c := c || jsonb_build_object('code', 'lines', 'level', 'block', 'text', 'The cost sheet has no lines'); end if;
      if coalesce((f->>'missing_rates')::int, 0) > 0 then
        c := c || jsonb_build_object('code', 'rates', 'level', 'block', 'text', (f->>'missing_rates') || ' material(s) have no approved rate');
      end if;
      if i.scale is not null then
        if coalesce((i.scale->>'base_dims_known')::boolean, true) = false then
          c := c || jsonb_build_object('code', 'base_size', 'level', 'warn', 'text', 'The similar product has no size on record, so nothing was scaled. Check every weight.');
        elsif (i.scale->>'change_pct')::numeric > v_max then
          c := c || jsonb_build_object('code', 'far_size', 'level', 'warn', 'text',
            'Size is ' || round((i.scale->>'change_pct')::numeric) || '% away from the similar product. Scaled figures are less reliable.');
        end if;
        v_scaled := (i.scale->>'scaled_unit_cost')::numeric;
        if v_scaled > 0 and (f->>'unit_cost')::numeric > 0 then
          v_gap := abs((f->>'unit_cost')::numeric - v_scaled) / v_scaled * 100;
          if v_gap > public.os_cset('costing.project_cost_gap_pct', 30) then
            c := c || jsonb_build_object('code', 'cost_gap', 'level', 'warn', 'text',
              'Cost is ' || round(v_gap) || '% ' || case when (f->>'unit_cost')::numeric > v_scaled then 'above' else 'below' end
              || ' the scaled similar product (₹' || to_char(v_scaled, 'FM99,99,99,999') || ')');
          end if;
        end if;
      end if;
    end if;
  end if;
  if public.os_size_clean(i.dims) = '{}'::jsonb and i.supply = 'make' then
    c := c || jsonb_build_object('code', 'no_size', 'level', 'warn', 'text', 'No size on the item');
  end if;
  if i.qty_schedule is not null and i.qty_spec is not null and i.qty_schedule <> i.qty_spec then
    c := c || jsonb_build_object('code', 'qty_conflict', 'level', 'warn', 'text',
      'Item list says ' || i.qty_schedule || ', its page says ' || i.qty_spec || '. Costing ' || i.qty || '.');
  end if;
  if (f->>'margin_pct')::numeric < (f->>'floor_pct')::numeric then
    c := c || jsonb_build_object('code', 'margin', 'level', 'warn', 'text',
      'Margin ' || (f->>'margin_pct') || '% is under the ' || (f->>'floor_pct') || '% floor (GM will need to approve)');
  end if;
  for iss in select jsonb_array_elements_text(coalesce(i.issues, '[]')) loop
    n := n + 1;
    c := c || jsonb_build_object('code', 'reader_' || n, 'level', 'warn', 'text', iss);
  end loop;
  if exists (select 1 from public.costing_project_questions q where q.project_id = i.project_id and q.status = 'open' and q.priority = 'high'
             and i.item_code is not null and q.item_codes ilike '%' || i.item_code || '%') then
    c := c || jsonb_build_object('code', 'question', 'level', 'warn', 'text', 'A high-priority question to the designer is still open for this item');
  end if;
  return c;
end;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 5. Project: create, edit, list, view
create or replace function public.os_cproj_save(p_id uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := p_id; x public.costing_projects;
begin
  if not public.os_costing_editor() then raise exception 'Only Costing can do this' using errcode = '42501'; end if;
  if v_id is null then
    if nullif(btrim(p->>'name'), '') is null then raise exception 'Give the project a name'; end if;
    insert into public.costing_projects (number, name, client, designer, city, revision, brand_id, lead_id, enquiry_id,
      expected_discount_pct, owner_id, due_on, notes, created_by, updated_by)
    values (public.next_document_number('costing_project'), btrim(p->>'name'), nullif(btrim(p->>'client'), ''),
      nullif(btrim(p->>'designer'), ''), nullif(btrim(p->>'city'), ''), nullif(btrim(p->>'revision'), ''),
      coalesce(nullif(p->>'brand_id', '')::uuid, (select id from public.brands where code = 'MS')),
      nullif(p->>'lead_id', '')::uuid, nullif(p->>'enquiry_id', '')::uuid,
      coalesce(nullif(p->>'expected_discount_pct', '')::numeric,
        (select (c->>'discount_pct')::numeric from jsonb_array_elements((select value from public.os_settings where key = 'costing.channels')) c
         where c->>'code' = 'projects'), 55),
      coalesce(nullif(p->>'owner_id', '')::uuid, auth.uid()), nullif(p->>'due_on', '')::date, nullif(btrim(p->>'notes'), ''),
      auth.uid(), auth.uid())
    returning id into v_id;
    perform public.os_cproj_event(v_id, null, 'created', null);
  else
    x := public.os_cproj_open(v_id);
    update public.costing_projects set
      name = coalesce(nullif(btrim(p->>'name'), ''), name),
      client = case when p ? 'client' then nullif(btrim(p->>'client'), '') else client end,
      designer = case when p ? 'designer' then nullif(btrim(p->>'designer'), '') else designer end,
      city = case when p ? 'city' then nullif(btrim(p->>'city'), '') else city end,
      revision = case when p ? 'revision' then nullif(btrim(p->>'revision'), '') else revision end,
      brand_id = coalesce(nullif(p->>'brand_id', '')::uuid, brand_id),
      expected_discount_pct = coalesce(nullif(p->>'expected_discount_pct', '')::numeric, expected_discount_pct),
      owner_id = coalesce(nullif(p->>'owner_id', '')::uuid, owner_id),
      due_on = case when p ? 'due_on' then nullif(p->>'due_on', '')::date else due_on end,
      notes = case when p ? 'notes' then nullif(btrim(p->>'notes'), '') else notes end,
      updated_by = auth.uid()
    where id = v_id;
    if p ? 'expected_discount_pct' and (p->>'expected_discount_pct')::numeric is distinct from x.expected_discount_pct then
      -- the discount changes every margin: confirmed items are checked again
      update public.costing_project_items set status = 'to_check', updated_at = now() where project_id = v_id and status = 'confirmed';
      perform public.os_cproj_event(v_id, null, 'discount', 'Expected discount ' || x.expected_discount_pct || '% → ' || (p->>'expected_discount_pct') || '%');
    end if;
  end if;
  return v_id;
end;
$$;

create or replace function public.os_cproj_totals(p public.costing_projects)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'items', count(*) filter (where i.supply <> 'exclude'),
    'pieces', coalesce(sum(i.qty) filter (where i.supply <> 'exclude'), 0),
    'confirmed', count(*) filter (where i.supply <> 'exclude' and i.status = 'confirmed'),
    'to_check', count(*) filter (where i.supply <> 'exclude' and i.status = 'to_check'),
    'to_cost', count(*) filter (where i.supply <> 'exclude' and i.status = 'to_cost'),
    'excluded', count(*) filter (where i.supply = 'exclude'),
    'cost', coalesce(sum(i.qty * (f->>'unit_cost')::numeric), 0),
    'mrp', coalesce(sum(i.qty * (f->>'unit_mrp')::numeric), 0),
    'net', coalesce(sum(i.qty * (f->>'unit_net')::numeric), 0),
    'below_floor', count(*) filter (where (f->>'margin_pct')::numeric < (f->>'floor_pct')::numeric),
    'open_questions', (select count(*) from public.costing_project_questions q where q.project_id = p.id and q.status = 'open'))
  from public.costing_project_items i
  cross join lateral (select public.os_cproj_item_figures(i, p) as f) x
  where i.project_id = p.id;
$$;

create or replace function public.os_cproj_list()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.os_costing_viewer() then raise exception 'Costing is not part of your access' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'number', p.number, 'name', p.name, 'client', p.client,
      'status', p.status, 'read_status', p.read_status, 'due_on', p.due_on, 'owner_name', pr.full_name, 'owner_id', p.owner_id,
      'created_at', p.created_at, 'updated_at', p.updated_at, 'brand_code', b.code,
      'totals', public.os_cproj_totals(p), 'mine', p.owner_id = auth.uid()) order by p.updated_at desc)
    from public.costing_projects p left join public.profiles pr on pr.id = p.owner_id left join public.brands b on b.id = p.brand_id
    ), '[]');   -- every project ever made stays listed (cancelled and sent too), for looking back
end;
$$;

create or replace function public.os_cproj_view(p_project uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare p public.costing_projects; v jsonb;
begin
  if not public.os_costing_viewer() then raise exception 'Costing is not part of your access' using errcode = '42501'; end if;
  select * into p from public.costing_projects where id = p_project;
  if p.id is null then raise exception 'Costing project not found'; end if;
  v := to_jsonb(p) || jsonb_build_object(
    'brand_code', (select code from public.brands where id = p.brand_id),
    'owner_name', (select full_name from public.profiles where id = p.owner_id),
    'lead_title', (select title from public.leads where id = p.lead_id),
    'enquiry_title', (select title from public.project_enquiries where id = p.enquiry_id),
    'totals', public.os_cproj_totals(p),
    'approval_value', public.os_cset('costing.approval_value', 500000),
    'can_edit', public.os_costing_editor() and p.status = 'to_cost',
    'can_reopen', public.os_costing_editor() and p.status in ('waiting_approval', 'approved'),
    'can_decide', public.os_is_top_exec() and p.status = 'waiting_approval',
    'can_send', public.os_costing_editor() and p.status = 'approved',
    'items', coalesce((select jsonb_agg(to_jsonb(i) - 'ai' || jsonb_build_object(
        'figures', public.os_cproj_item_figures(i, p), 'checks', public.os_cproj_item_checks(i, p),
        'sheet_status', s.status, 'base_name', bs.name,
        'past', (select coalesce(jsonb_agg(jsonb_build_object('sheet_id', ps.id, 'name', ps.name, 'unit_cost', ps.unit_cost,
                   'suggested_mrp', ps.suggested_mrp, 'created_at', ps.created_at, 'notes', ps.notes) order by ps.created_at desc), '[]')
                 from public.cost_sheets ps where ps.id = any(i.past_sheets)), 'base_label', concat_ws(' · ', bs.type_label, bs.size_label),
        'candidates', (select coalesce(jsonb_agg(jsonb_build_object('sheet_id', cs.id, 'name', cs.name, 'type_label', cs.type_label,
                         'size_label', cs.size_label, 'unit_cost', cs.unit_cost, 'why', c->>'why')), '[]')
                       from jsonb_array_elements(i.candidates) c join public.cost_sheets cs on cs.id::text = c->>'sheet_id'))
      order by i.sort, i.item_code)
      from public.costing_project_items i left join public.cost_sheets s on s.id = i.sheet_id
      left join public.cost_sheets bs on bs.id = i.base_sheet_id where i.project_id = p.id), '[]'),
    'questions', coalesce((select jsonb_agg(to_jsonb(q) order by case q.priority when 'high' then 0 when 'medium' then 1 else 2 end, q.sort)
      from public.costing_project_questions q where q.project_id = p.id), '[]'),
    'events', coalesce((select jsonb_agg(jsonb_build_object('kind', e.kind, 'body', e.body, 'at', e.created_at, 'by', pr.full_name,
        'item_code', it.item_code) order by e.created_at desc)
      from (select * from public.costing_project_events where project_id = p.id order by created_at desc limit 60) e
      left join public.profiles pr on pr.id = e.created_by left join public.costing_project_items it on it.id = e.item_id), '[]'));
  return v;
end;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 6. The reader's result (called by the server route as the signed-in person)
create or replace function public.os_cproj_reader_context(p_project uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare p public.costing_projects;
begin
  p := public.os_cproj_open(p_project);
  return jsonb_build_object(
    'limit', public.os_setting_num('costing.project_reader_daily', 6),
    'sheets', coalesce((select jsonb_agg(jsonb_build_object('ref', s.id, 'name', s.name, 'type', s.type_label, 'size', s.size_label,
        'category', pc.name) order by s.name)
      from public.cost_sheets s left join public.product_categories pc on pc.id = s.category_id
      where s.status = 'approved' and s.kind = 'standard'), '[]'));
end;
$$;

create or replace function public.os_cproj_read_mark(p_project uuid, p_status text, p_error text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.os_cproj_open(p_project);
  if p_status not in ('reading', 'failed') then raise exception 'Bad status'; end if;
  update public.costing_projects set read_status = p_status, read_error = left(p_error, 500) where id = p_project;
end;
$$;

-- Items are matched by their code on a second reading: costing already done on an item is kept, its read
-- details are refreshed, new items are added and items no longer found are marked.
create or replace function public.os_cproj_items_load(p_project uuid, p_items jsonb, p_summary jsonb, p_questions jsonb, p_model text default null)
returns int language plpgsql security definer set search_path = public as $$
declare
  p public.costing_projects; it jsonb; v_key text; v_id uuid; v_sort int := 0; n int := 0; v_seen text[] := '{}'; c jsonb; v_cands jsonb;
  v_grp text; v_supply text;
begin
  p := public.os_cproj_open(p_project);
  for it in select * from jsonb_array_elements(coalesce(p_items, '[]')) loop
    v_sort := v_sort + 10;
    v_key := lower(coalesce(nullif(btrim(it->>'item_code'), ''), btrim(it->>'name')));
    if v_key is null or v_key = any(v_seen) then continue; end if;
    v_seen := v_seen || v_key;
    v_grp := case when it->>'group' in ('seating', 'table', 'casegood', 'cushion', 'lighting', 'accessory', 'rug') then it->>'group' else 'other' end;
    v_supply := case when it->>'supply' in ('make', 'buy_in', 'exclude') then it->>'supply' else 'make' end;
    -- only sheets that exist and are approved
    select coalesce(jsonb_agg(x), '[]') into v_cands from jsonb_array_elements(coalesce(it->'candidates', '[]')) x
    where exists (select 1 from public.cost_sheets s where s.id::text = x->>'sheet_id' and s.status = 'approved');
    select id into v_id from public.costing_project_items
    where project_id = p_project and lower(coalesce(item_code, name)) = v_key limit 1;
    if v_id is null then
      insert into public.costing_project_items (project_id, sort, item_code, name, grp, location, qty, unit, qty_schedule, qty_spec,
        dims, dims_text, materials, finish, notes, pages, supply, candidates, base_sheet_id, issues, ai)
      values (p_project, v_sort, nullif(btrim(it->>'item_code'), ''), coalesce(nullif(btrim(it->>'name'), ''), 'Item'), v_grp,
        nullif(btrim(it->>'location'), ''),
        coalesce(public.os_num(it->>'qty_schedule'), public.os_num(it->>'qty_spec'), 1), nullif(btrim(it->>'unit'), ''),
        public.os_num(it->>'qty_schedule'), public.os_num(it->>'qty_spec'),
        public.os_size_clean(coalesce(it->'dims', '{}')), nullif(btrim(it->>'dims_text'), ''), nullif(btrim(it->>'materials'), ''),
        nullif(btrim(it->>'finish'), ''), nullif(btrim(it->>'notes'), ''), nullif(btrim(it->>'pages'), ''), v_supply,
        v_cands, (v_cands->0->>'sheet_id')::uuid, coalesce(it->'issues', '[]'), it)
      returning id into v_id;
    else
      update public.costing_project_items set sort = v_sort, location = coalesce(nullif(btrim(it->>'location'), ''), location),
        qty_schedule = public.os_num(it->>'qty_schedule'), qty_spec = public.os_num(it->>'qty_spec'),
        dims_text = coalesce(nullif(btrim(it->>'dims_text'), ''), dims_text), materials = coalesce(nullif(btrim(it->>'materials'), ''), materials),
        finish = coalesce(nullif(btrim(it->>'finish'), ''), finish), notes = coalesce(nullif(btrim(it->>'notes'), ''), notes),
        pages = coalesce(nullif(btrim(it->>'pages'), ''), pages), candidates = case when sheet_id is null then v_cands else candidates end,
        base_sheet_id = case when sheet_id is null then coalesce((v_cands->0->>'sheet_id')::uuid, base_sheet_id) else base_sheet_id end,
        issues = coalesce(it->'issues', '[]'), ai = it,
        status = case when status = 'confirmed' then 'to_check' else status end, updated_at = now()
      where id = v_id;
    end if;
    n := n + 1;
  end loop;
  -- items the new reading did not find
  update public.costing_project_items set issues = issues || to_jsonb('Not found in the latest reading of the files. Keep or exclude it.'::text),
    status = case when status = 'confirmed' then 'to_check' else status end
  where project_id = p_project and not (lower(coalesce(item_code, name)) = any(v_seen))
    and not issues ? 'Not found in the latest reading of the files. Keep or exclude it.';

  delete from public.costing_project_questions where project_id = p_project and source = 'reader' and status = 'open';
  v_sort := 0;
  for c in select * from jsonb_array_elements(coalesce(p_questions, '[]')) loop
    v_sort := v_sort + 10;
    if nullif(btrim(c->>'question'), '') is null then continue; end if;
    insert into public.costing_project_questions (project_id, sort, item_codes, question, why, assumption, priority, source)
    values (p_project, v_sort, nullif(btrim(c->>'item_codes'), ''), btrim(c->>'question'), nullif(btrim(c->>'why'), ''),
      nullif(btrim(c->>'assumption'), ''), case when c->>'priority' in ('high', 'medium', 'low') then c->>'priority' else 'medium' end, 'reader');
  end loop;

  update public.costing_projects set summary = coalesce(p_summary, '{}'), read_status = 'done', read_error = null, read_at = now(),
    read_model = p_model,
    client = coalesce(client, nullif(btrim(p_summary #>> '{project,client}'), '')),
    designer = coalesce(designer, nullif(btrim(p_summary #>> '{project,designer}'), '')),
    city = coalesce(city, nullif(btrim(p_summary #>> '{project,city}'), '')),
    revision = coalesce(nullif(btrim(p_summary #>> '{project,revision}'), ''), revision)
  where id = p_project;
  perform public.os_cproj_event(p_project, null, 'read', n || ' items read from the files');
  return n;
end;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 7. Items
create or replace function public.os_cproj_item_save(p_item uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare i public.costing_project_items; v_resize boolean;
begin
  select * into i from public.costing_project_items where id = p_item for update;
  if i.id is null then raise exception 'Item not found'; end if;
  perform public.os_cproj_open(i.project_id);
  v_resize := p ? 'dims' and public.os_size_clean(p->'dims') is distinct from public.os_size_clean(i.dims);
  update public.costing_project_items set
    item_code = case when p ? 'item_code' then nullif(btrim(p->>'item_code'), '') else item_code end,
    name = coalesce(nullif(btrim(p->>'name'), ''), name),
    grp = case when p->>'grp' in ('seating', 'table', 'casegood', 'cushion', 'lighting', 'accessory', 'rug', 'other') then p->>'grp' else grp end,
    location = case when p ? 'location' then nullif(btrim(p->>'location'), '') else location end,
    qty = case when p ? 'qty' then coalesce(public.os_num(p->>'qty'), 0) else qty end,
    unit = case when p ? 'unit' then nullif(btrim(p->>'unit'), '') else unit end,
    dims = case when p ? 'dims' then public.os_size_clean(p->'dims') else dims end,
    dims_text = case when p ? 'dims_text' then nullif(btrim(p->>'dims_text'), '') else dims_text end,
    materials = case when p ? 'materials' then nullif(btrim(p->>'materials'), '') else materials end,
    finish = case when p ? 'finish' then nullif(btrim(p->>'finish'), '') else finish end,
    notes = case when p ? 'notes' then nullif(btrim(p->>'notes'), '') else notes end,
    supply = case when p->>'supply' in ('make', 'buy_in', 'exclude') then p->>'supply' else supply end,
    base_sheet_id = case when p ? 'base_sheet_id' then nullif(p->>'base_sheet_id', '')::uuid else base_sheet_id end,
    buy_cost = case when p ? 'buy_cost' then public.os_num(p->>'buy_cost') else buy_cost end,
    buy_note = case when p ? 'buy_note' then nullif(btrim(p->>'buy_note'), '') else buy_note end,
    buy_margin_pct = case when p ? 'buy_margin_pct' then public.os_num(p->>'buy_margin_pct') else buy_margin_pct end,
    offer_mrp = case when p ? 'offer_mrp' then public.os_num(p->>'offer_mrp') else offer_mrp end,
    status = case when status = 'confirmed' then 'to_check' when status = 'to_cost' and (p->>'supply' = 'buy_in' or (supply = 'buy_in' and not p ? 'supply'))
                  and public.os_num(coalesce(p->>'buy_cost', buy_cost::text)) is not null then 'to_check' else status end,
    updated_at = now()
  where id = p_item;
  if v_resize and i.sheet_id is not null then
    perform public.os_cproj_event(i.project_id, p_item, 'resized', 'Size changed to ' || public.os_size_text(public.os_size_clean(p->'dims')) || '. Scale again from the similar product, or adjust the weights.');
  end if;
  if i.status = 'confirmed' then perform public.os_cproj_event(i.project_id, p_item, 'unconfirmed', 'Changed after confirming'); end if;
end;
$$;

create or replace function public.os_cproj_item_add(p_project uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  perform public.os_cproj_open(p_project);
  insert into public.costing_project_items (project_id, sort, item_code, name, qty, dims, supply)
  values (p_project, coalesce((select max(sort) from public.costing_project_items where project_id = p_project), 0) + 10,
    nullif(btrim(p->>'item_code'), ''), coalesce(nullif(btrim(p->>'name'), ''), 'New item'), coalesce(public.os_num(p->>'qty'), 1),
    public.os_size_clean(coalesce(p->'dims', '{}')), coalesce(nullif(p->>'supply', ''), 'make'))
  returning id into v_id;
  perform public.os_cproj_event(p_project, v_id, 'added', null);
  return v_id;
end;
$$;

-- Start an item's cost sheet from a similar sheet (an approved one, or another item's sheet in the project), scaled to
-- the item's size with the sheet's size rules; or blank (p_base null and p_blank true).
create or replace function public.os_cproj_item_start(p_item uuid, p_base uuid default null, p_blank boolean default false)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  i public.costing_project_items; p public.costing_projects; b public.cost_sheets; v_base uuid; v_bdims jsonb; v_dims jsonb; c jsonb;
  v_id uuid; v_change numeric; v_known boolean;
begin
  select * into i from public.costing_project_items where id = p_item for update;
  if i.id is null then raise exception 'Item not found'; end if;
  p := public.os_cproj_open(i.project_id);
  if i.supply <> 'make' then raise exception 'Only items we make get a cost sheet'; end if;
  v_base := case when p_blank then null else coalesce(p_base, i.base_sheet_id) end;
  if v_base is null and not p_blank then raise exception 'Pick a similar product to start from, or start blank'; end if;
  if v_base is not null then
    select * into b from public.cost_sheets where id = v_base;
    if b.id is null then raise exception 'That cost sheet was not found'; end if;
    if b.status <> 'approved' and not exists (select 1 from public.costing_project_items x where x.project_id = i.project_id and x.sheet_id = b.id) then
      raise exception 'Start only from an approved cost sheet or another item of this project';
    end if;
  end if;
  v_dims := public.os_size_clean(i.dims);

  insert into public.cost_sheets (kind, source, status, name, type_label, size_label, dims, size_base_dims, brand_id, category_id, price_group,
                                  image_path, notes, created_by, updated_by)
  values ('custom', 'project', 'draft', concat_ws(' · ', p.number, i.item_code, i.name), coalesce(b.type_label, i.name),
    coalesce(nullif(public.os_size_text(v_dims), ' mm'), i.dims_text), v_dims, v_dims, coalesce(b.brand_id, p.brand_id), b.category_id,
    b.price_group, b.image_path,
    case when b.id is null then 'Started blank for ' || p.number else 'Started from "' || b.name || coalesce(' · ' || b.size_label, '') || '" for ' || p.number end,
    auth.uid(), auth.uid())
  returning id into v_id;
  update public.cost_sheets set family_id = v_id where id = v_id;

  if b.id is not null then
    v_bdims := public.os_cproj_base_dims(b.id);
    v_known := v_bdims <> '{}'::jsonb and v_dims <> '{}'::jsonb;
    v_change := case when v_known then public.os_size_change_pct(v_dims, v_bdims) end;
    if v_known then
      c := public.os_size_calc(b.id, v_dims, null, v_bdims);
      insert into public.cost_sheet_lines (sheet_id, sort, line_type, material_id, qty, wastage_pct, head_code, amount, note, grows_with, grow_share)
      select v_id, cl.sort, cl.line_type, cl.material_id,
             case when cl.line_type = 'material' then (x->>'new_qty')::numeric end, cl.wastage_pct, cl.head_code,
             case when cl.line_type = 'fixed' then (x->>'new_cost')::numeric end,
             nullif(concat_ws(' · ', cl.note, case when (x->>'factor')::numeric <> 1 then 'Scaled ×' || (x->>'factor') || ' from the similar product' end), ''),
             cl.grows_with, cl.grow_share
      from public.cost_sheet_lines cl join jsonb_array_elements(c->'lines') x on x->>'id' = cl.id::text
      where cl.sheet_id = b.id;
    else
      perform public.os_cost_sheet_lines_copy(b.id, v_id);
    end if;
  end if;
  perform public.os_cost_sheet_refresh(v_id);

  update public.costing_project_items set sheet_id = v_id, base_sheet_id = coalesce(b.id, base_sheet_id),
    past_sheets = case when i.sheet_id is not null and i.sheet_id <> v_id then past_sheets || i.sheet_id else past_sheets end,
    status = 'to_check', acknowledged = '{}',
    scale = case when b.id is null then null else jsonb_build_object('base_sheet_id', b.id, 'base_name', b.name,
      'base_size', b.size_label, 'base_dims', v_bdims, 'dims', v_dims, 'base_dims_known', v_known, 'change_pct', v_change,
      'base_unit_cost', b.unit_cost, 'scaled_unit_cost', (select unit_cost from public.cost_sheets where id = v_id),
      'lines', case when v_known then c->'lines' end) end,
    updated_at = now()
  where id = p_item;
  -- an earlier draft sheet of this item is no longer used
  if i.sheet_id is not null and i.sheet_id <> v_id then
    update public.cost_sheets set status = 'superseded' where id = i.sheet_id and status = 'draft' and source = 'project';
  end if;
  perform public.os_cproj_event(i.project_id, p_item, 'started',
    case when b.id is null then 'Started blank' else 'From ' || b.name || coalesce(' (' || b.size_label || ')', '')
      || case when v_known then ', scaled to ' || public.os_size_text(v_dims) else ', not scaled (size unknown)' end end);
  return v_id;
end;
$$;

-- Use one item's costing for others (e.g. the same pouf in three sizes), each scaled to its own size
create or replace function public.os_cproj_copy_to(p_from uuid, p_to uuid[])
returns int language plpgsql security definer set search_path = public as $$
declare f public.costing_project_items; t uuid; n int := 0;
begin
  select * into f from public.costing_project_items where id = p_from;
  if f.sheet_id is null then raise exception 'Cost this item first'; end if;
  foreach t in array coalesce(p_to, '{}') loop
    if t = p_from then continue; end if;
    if not exists (select 1 from public.costing_project_items where id = t and project_id = f.project_id and supply = 'make') then continue; end if;
    perform public.os_cproj_item_start(t, f.sheet_id, false);
    n := n + 1;
  end loop;
  return n;
end;
$$;

-- Swap one material for another in every item sheet of the project (e.g. the fabric the client finally chose)
create or replace function public.os_cproj_swap_material(p_project uuid, p_from uuid, p_to uuid)
returns int language plpgsql security definer set search_path = public as $$
declare r record; n int := 0;
begin
  perform public.os_cproj_open(p_project);
  if p_from is null or p_to is null or p_from = p_to then raise exception 'Pick two different materials'; end if;
  if not exists (select 1 from public.cost_materials where id = p_to and is_active) then raise exception 'Pick an active material'; end if;
  for r in select i.id, i.sheet_id, i.status from public.costing_project_items i join public.cost_sheets s on s.id = i.sheet_id
           where i.project_id = p_project and s.status = 'draft'
             and exists (select 1 from public.cost_sheet_lines l where l.sheet_id = i.sheet_id and l.material_id = p_from) loop
    update public.cost_sheet_lines set material_id = p_to where sheet_id = r.sheet_id and material_id = p_from;
    perform public.os_cost_sheet_refresh(r.sheet_id);
    update public.costing_project_items set status = case when status = 'confirmed' then 'to_check' else status end, updated_at = now() where id = r.id;
    n := n + 1;
  end loop;
  perform public.os_cproj_event(p_project, null, 'swap',
    (select name from public.cost_materials where id = p_from) || ' → ' || (select name from public.cost_materials where id = p_to) || ' on ' || n || ' item(s)');
  return n;
end;
$$;

create or replace function public.os_cproj_item_confirm(p_item uuid, p_ack text[] default '{}')
returns jsonb language plpgsql security definer set search_path = public as $$
declare i public.costing_project_items; p public.costing_projects; c jsonb; x jsonb; f jsonb; v_missing text[] := '{}';
begin
  select * into i from public.costing_project_items where id = p_item for update;
  if i.id is null then raise exception 'Item not found'; end if;
  p := public.os_cproj_open(i.project_id);
  if i.supply = 'exclude' then raise exception 'This item is left out'; end if;
  if i.sheet_id is not null then perform public.os_cost_sheet_refresh(i.sheet_id); select * into i from public.costing_project_items where id = p_item; end if;
  c := public.os_cproj_item_checks(i, p);
  for x in select * from jsonb_array_elements(c) loop
    if x->>'level' = 'block' then raise exception '%', x->>'text'; end if;
    if not (x->>'code' = any(coalesce(p_ack, '{}'))) then v_missing := v_missing || (x->>'text'); end if;
  end loop;
  if array_length(v_missing, 1) > 0 then
    raise exception 'Tick each point as checked first: %', array_to_string(v_missing, '; ');
  end if;
  f := public.os_cproj_item_figures(i, p);
  if coalesce((f->>'unit_mrp')::numeric, 0) <= 0 then raise exception 'No MRP worked out for this item'; end if;
  update public.costing_project_items set status = 'confirmed', acknowledged = coalesce(p_ack, '{}'),
    unit_cost = (f->>'unit_cost')::numeric, unit_mrp = (f->>'unit_mrp')::numeric,
    confirmed_by = auth.uid(), confirmed_at = now(), updated_at = now()
  where id = p_item;
  perform public.os_cproj_event(i.project_id, p_item, 'confirmed', 'Cost ₹' || to_char((f->>'unit_cost')::numeric, 'FM99,99,99,999')
    || ', MRP ₹' || to_char((f->>'unit_mrp')::numeric, 'FM99,99,99,999') || coalesce(', margin ' || (f->>'margin_pct') || '%', ''));
  return public.os_cproj_item_figures((select x2 from public.costing_project_items x2 where id = p_item), p);
end;
$$;

create or replace function public.os_cproj_item_unconfirm(p_item uuid)
returns void language plpgsql security definer set search_path = public as $$
declare i public.costing_project_items;
begin
  select * into i from public.costing_project_items where id = p_item;
  perform public.os_cproj_open(i.project_id);
  update public.costing_project_items set status = 'to_check', updated_at = now() where id = p_item and status = 'confirmed';
  perform public.os_cproj_event(i.project_id, p_item, 'unconfirmed', null);
end;
$$;

-- A confirmed item whose sheet cost then changes (edited, or a new rate) goes back to "to check" while the project is open
create or replace function public.os_cproj_sheet_changed()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.source = 'project' and new.unit_cost is distinct from old.unit_cost then
    update public.costing_project_items i set status = 'to_check', updated_at = now()
    from public.costing_projects p
    where i.sheet_id = new.id and i.status = 'confirmed' and p.id = i.project_id and p.status = 'to_cost'
      and i.unit_cost is distinct from new.unit_cost;
  end if;
  return new;
end;
$$;
drop trigger if exists os_cproj_sheet_changed on public.cost_sheets;
create trigger os_cproj_sheet_changed after update of unit_cost on public.cost_sheets for each row execute function public.os_cproj_sheet_changed();

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Questions for the designer
create or replace function public.os_cproj_question_save(p_id uuid, p_project uuid, p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := p_id; v_proj uuid := p_project;
begin
  if not public.os_costing_editor() then raise exception 'Only Costing can do this' using errcode = '42501'; end if;
  if v_id is not null then select project_id into v_proj from public.costing_project_questions where id = v_id; end if;
  if v_proj is null or not exists (select 1 from public.costing_projects where id = v_proj and status <> 'cancelled') then
    raise exception 'Costing project not found';
  end if;
  if v_id is null then
    if nullif(btrim(p->>'question'), '') is null then raise exception 'Write the question'; end if;
    insert into public.costing_project_questions (project_id, sort, item_codes, question, why, assumption, priority, source)
    values (v_proj, coalesce((select max(sort) from public.costing_project_questions where project_id = v_proj), 0) + 10,
      nullif(btrim(p->>'item_codes'), ''), btrim(p->>'question'), nullif(btrim(p->>'why'), ''), nullif(btrim(p->>'assumption'), ''),
      case when p->>'priority' in ('high', 'medium', 'low') then p->>'priority' else 'medium' end, 'manual')
    returning id into v_id;
  else
    update public.costing_project_questions set
      item_codes = case when p ? 'item_codes' then nullif(btrim(p->>'item_codes'), '') else item_codes end,
      question = coalesce(nullif(btrim(p->>'question'), ''), question),
      why = case when p ? 'why' then nullif(btrim(p->>'why'), '') else why end,
      assumption = case when p ? 'assumption' then nullif(btrim(p->>'assumption'), '') else assumption end,
      priority = case when p->>'priority' in ('high', 'medium', 'low') then p->>'priority' else priority end,
      status = case when p->>'status' in ('open', 'answered', 'dropped') then p->>'status' else status end,
      answer = case when p ? 'answer' then nullif(btrim(p->>'answer'), '') else answer end,
      answered_at = case when p->>'status' = 'answered' then now() when p->>'status' = 'open' then null else answered_at end
    where id = v_id;
    if p->>'status' = 'answered' then
      perform public.os_cproj_event(v_proj, null, 'answered', left((select question from public.costing_project_questions where id = v_id), 120)
        || coalesce(' → ' || nullif(btrim(p->>'answer'), ''), ''));
    end if;
  end if;
  return v_id;
end;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9. Finish, approve, send to Sales
create or replace function public.os_cproj_submit(p_project uuid, p_note text default null)
returns text language plpgsql security definer set search_path = public as $$
declare p public.costing_projects; t jsonb; v_reason text;
begin
  p := public.os_cproj_open(p_project);
  t := public.os_cproj_totals(p);
  if (t->>'items')::int = 0 then raise exception 'There are no items to cost'; end if;
  if (t->>'confirmed')::int < (t->>'items')::int then
    raise exception '% item(s) are not confirmed yet', (t->>'items')::int - (t->>'confirmed')::int;
  end if;
  v_reason := nullif(concat_ws(', ',
    case when (t->>'below_floor')::int > 0 then (t->>'below_floor') || ' item(s) under the margin floor' end,
    case when (t->>'mrp')::numeric >= public.os_cset('costing.approval_value', 500000)
         then 'worth ₹' || to_char((t->>'mrp')::numeric, 'FM99,99,99,999') || ' at MRP' end), '');
  if public.os_is_top_exec() then v_reason := null; end if;   -- the GM or MD finishing it is the approval
  update public.costing_projects set status = case when v_reason is null then 'approved' else 'waiting_approval' end,
    approval_reason = v_reason, submitted_at = now(), submitted_by = auth.uid(),
    decided_at = case when v_reason is null then now() end, decided_by = case when v_reason is null then auth.uid() end,
    decision_note = nullif(btrim(p_note), '')
  where id = p_project;
  if v_reason is null then
    perform public.os_cproj_event(p_project, null, 'approved', 'Finished' || coalesce('. ' || nullif(btrim(p_note), ''), ''));
  else
    perform public.os_cproj_event(p_project, null, 'to_approval', v_reason);
    perform public.os_notify('costing.to_approve', 'Project costing to approve · ' || p.number || ' · ' || p.name, v_reason,
      '/costing/projects/' || p_project, p.owner_id, 'costing_project', p_project);
  end if;
  return case when v_reason is null then 'approved' else 'waiting_approval' end;
end;
$$;

create or replace function public.os_cproj_decide(p_project uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare p public.costing_projects;
begin
  if not public.os_is_top_exec() then raise exception 'Only the GM or MD approve project costings' using errcode = '42501'; end if;
  select * into p from public.costing_projects where id = p_project for update;
  if p.status <> 'waiting_approval' then raise exception 'This project is not waiting for approval'; end if;
  if not p_approve and nullif(btrim(p_note), '') is null then raise exception 'Say what should change'; end if;
  update public.costing_projects set status = case when p_approve then 'approved' else 'to_cost' end,
    decided_at = now(), decided_by = auth.uid(), decision_note = nullif(btrim(p_note), '')
  where id = p_project;
  perform public.os_cproj_event(p_project, null, case when p_approve then 'approved' else 'sent_back' end, nullif(btrim(p_note), ''));
  perform public.os_notify(case when p_approve then 'costing.request_done' else 'costing.need_info' end,
    case when p_approve then 'Project costing approved · ' else 'Project costing sent back · ' end || p.number || ' · ' || p.name,
    nullif(btrim(p_note), ''), '/costing/projects/' || p_project, p.owner_id, 'costing_project', p_project);
end;
$$;

create or replace function public.os_cproj_reopen(p_project uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare p public.costing_projects;
begin
  if not public.os_costing_editor() then raise exception 'Only Costing can do this' using errcode = '42501'; end if;
  select * into p from public.costing_projects where id = p_project for update;
  if p.status not in ('waiting_approval', 'approved', 'sent') then raise exception 'This project is already open'; end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'Say why it is reopened'; end if;
  update public.costing_projects set status = 'to_cost', approval_reason = null where id = p_project;
  perform public.os_cproj_event(p_project, null, 'reopened', btrim(p_reason));
end;
$$;

create or replace function public.os_cproj_cancel(p_project uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.os_costing_handler() then raise exception 'Only the Cost Accountant, GM or MD can cancel' using errcode = '42501'; end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'Say why'; end if;
  update public.costing_projects set status = 'cancelled' where id = p_project and status <> 'sent';
  perform public.os_cproj_event(p_project, null, 'cancelled', btrim(p_reason));
end;
$$;

-- Approved: the item MRPs go back to the Sales project enquiry it came from (matched by item code); always marked sent.
create or replace function public.os_cproj_send(p_project uuid)
returns int language plpgsql security definer set search_path = public as $$
declare p public.costing_projects; i record; n int := 0;
begin
  if not public.os_costing_editor() then raise exception 'Only Costing can do this' using errcode = '42501'; end if;
  select * into p from public.costing_projects where id = p_project for update;
  if p.status <> 'approved' then raise exception 'Only an approved project can be sent'; end if;
  if p.enquiry_id is not null then
    for i in select * from public.costing_project_items where project_id = p_project and supply <> 'exclude' and item_code is not null loop
      update public.project_enquiry_items set unit_mrp = i.unit_mrp, price_status = 'manual',
        price_message = 'Priced by Costing in ' || p.number, updated_at = now()
      where enquiry_id = p.enquiry_id and lower(item_code) = lower(i.item_code);
      if found then n := n + 1; end if;
    end loop;
    update public.project_enquiry_items e set include = false, price_message = 'Left out by Costing in ' || p.number, updated_at = now()
    from public.costing_project_items i
    where i.project_id = p_project and i.supply = 'exclude' and e.enquiry_id = p.enquiry_id and lower(e.item_code) = lower(i.item_code);
  end if;
  update public.costing_projects set status = 'sent', sent_at = now() where id = p_project;
  perform public.os_cproj_event(p_project, null, 'sent', case when p.enquiry_id is not null then n || ' prices sent to the Sales enquiry' else 'Marked as sent to Sales' end);
  return n;
end;
$$;

-- Sales hands a whole project enquiry to Costing: one costing project with the enquiry's files and items
create or replace function public.os_cproj_from_enquiry(p_enquiry uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare e public.project_enquiries; v_id uuid; v_owner uuid;
begin
  select * into e from public.project_enquiries where id = p_enquiry;
  if e.id is null or not (public.os_penq_can(e, true) or public.os_costing_editor()) then
    raise exception 'Only the enquiry owner or Costing can do this' using errcode = '42501';
  end if;
  select id into v_id from public.costing_projects where enquiry_id = p_enquiry and status <> 'cancelled' limit 1;
  if v_id is not null then return v_id; end if;
  v_owner := public.os_costing_pick_accountant();
  insert into public.costing_projects (number, name, brand_id, lead_id, enquiry_id, owner_id, due_on, created_by, updated_by, summary)
  values (public.next_document_number('costing_project'), e.title, e.brand_id, e.lead_id, e.id, v_owner,
    current_date + 2, auth.uid(), auth.uid(), coalesce(e.summary, '{}'))
  returning id into v_id;
  insert into public.attachments (entity_type, entity_id, bucket, path, filename, mime_type, size_bytes, label, version, status, uploaded_by)
  select 'costing_project', v_id, a.bucket, a.path, a.filename, a.mime_type, a.size_bytes, a.label, 1, 'ready', a.uploaded_by
  from public.attachments a
  where a.entity_type = 'project_enquiry' and a.entity_id = p_enquiry and a.status = 'ready'
    and not exists (select 1 from public.attachments n where n.supersedes_id = a.id);
  insert into public.costing_project_items (project_id, sort, item_code, name, location, qty, unit, dims, dims_text, materials, finish, notes, pages, supply)
  select v_id, i.sort, i.item_code, i.name, i.location, i.qty, i.unit, public.os_size_clean(i.dims), i.dims_text, i.materials, i.finish, i.notes, i.page,
         case when not i.include then 'exclude' when i.kind = 'buy_in' then 'buy_in' else 'make' end
  from public.project_enquiry_items i where i.enquiry_id = p_enquiry;
  perform public.os_cproj_event(v_id, null, 'created', 'From the Sales project enquiry "' || e.title || '"');
  perform public.os_notify('costing.request_new', 'New project to cost · ' || e.title, 'From Sales, with the client''s files',
    '/costing/projects/' || v_id, v_owner, 'costing_project', v_id);
  return v_id;
end;
$$;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 9b. Looking back: a sheet's history, and search across every costing ever done
create or replace function public.os_cost_sheet_history_view(p_sheet uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.os_costing_viewer() then raise exception 'Costing is not part of your access' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', h.id, 'at', h.taken_at, 'by', pr.full_name, 'status', h.status,
      'unit_cost', h.unit_cost, 'suggested_mrp', h.suggested_mrp, 'multiplier', h.multiplier, 'lines', h.lines) order by h.taken_at desc)
    from public.cost_sheet_history h left join public.profiles pr on pr.id = h.taken_by where h.sheet_id = p_sheet), '[]');
end;
$$;

create or replace function public.os_costing_search(p_q text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare q text := '%' || btrim(coalesce(p_q, '')) || '%';
begin
  if not public.os_costing_viewer() then raise exception 'Costing is not part of your access' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_q, ''))) < 2 then return '[]'; end if;
  return coalesce((select jsonb_agg(x) from (
    (select 'project' as kind, p.id, p.number as ref, p.name as title, concat_ws(' · ', p.client, p.status) as sub, p.updated_at as at, null::uuid as parent
     from public.costing_projects p where p.number ilike q or p.name ilike q or p.client ilike q order by p.updated_at desc limit 8)
    union all
    (select 'item', i.id, concat_ws(' ', p.number, i.item_code), i.name, concat_ws(' · ', p.name, i.status,
       case when i.unit_mrp is not null then 'MRP ₹' || to_char(i.unit_mrp, 'FM99,99,99,999') end), i.updated_at, p.id
     from public.costing_project_items i join public.costing_projects p on p.id = i.project_id
     where i.item_code ilike q or i.name ilike q or i.materials ilike q order by i.updated_at desc limit 12)
    union all
    (select 'request', r.id, r.number, r.title, r.status, r.created_at, null
     from public.costing_requests r where r.number ilike q or r.title ilike q order by r.created_at desc limit 8)
    union all
    (select 'sheet', s.id, coalesce(s.type_label, ''), s.name, concat_ws(' · ', s.size_label, s.status,
       'cost ₹' || to_char(s.unit_cost, 'FM99,99,99,999')), s.updated_at, null
     from public.cost_sheets s where s.status <> 'superseded' and (s.name ilike q or s.type_label ilike q or s.size_label ilike q)
     order by (s.status = 'approved') desc, s.updated_at desc limit 12)
    union all
    (select 'material', m.id, m.code, m.name, concat_ws(' · ', m.kind, m.unit), m.updated_at, null
     from public.cost_materials m where m.name ilike q or m.code ilike q limit 6)) x), '[]');
end;
$$;
revoke all on function public.os_cost_sheet_history_view(uuid), public.os_costing_search(text) from public, anon;
grant execute on function public.os_cost_sheet_history_view(uuid), public.os_costing_search(text) to authenticated;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 10. Access
revoke all on function public.os_size_parse(text), public.os_cproj_base_dims(uuid), public.os_cproj_event(uuid, uuid, text, text),
  public.os_cproj_open(uuid), public.os_cproj_item_figures(public.costing_project_items, public.costing_projects),
  public.os_cproj_item_checks(public.costing_project_items, public.costing_projects), public.os_cproj_totals(public.costing_projects),
  public.os_cproj_sheet_changed()
  from public, anon, authenticated;
grant execute on function public.os_size_parse(text) to authenticated;

revoke all on function public.os_cproj_save(uuid, jsonb), public.os_cproj_list(), public.os_cproj_view(uuid),
  public.os_cproj_reader_context(uuid), public.os_cproj_read_mark(uuid, text, text),
  public.os_cproj_items_load(uuid, jsonb, jsonb, jsonb, text), public.os_cproj_item_save(uuid, jsonb), public.os_cproj_item_add(uuid, jsonb),
  public.os_cproj_item_start(uuid, uuid, boolean), public.os_cproj_copy_to(uuid, uuid[]), public.os_cproj_swap_material(uuid, uuid, uuid),
  public.os_cproj_item_confirm(uuid, text[]), public.os_cproj_item_unconfirm(uuid), public.os_cproj_question_save(uuid, uuid, jsonb),
  public.os_cproj_submit(uuid, text), public.os_cproj_decide(uuid, boolean, text), public.os_cproj_reopen(uuid, text),
  public.os_cproj_cancel(uuid, text), public.os_cproj_send(uuid), public.os_cproj_from_enquiry(uuid)
  from public, anon;
grant execute on function public.os_cproj_save(uuid, jsonb), public.os_cproj_list(), public.os_cproj_view(uuid),
  public.os_cproj_reader_context(uuid), public.os_cproj_read_mark(uuid, text, text),
  public.os_cproj_items_load(uuid, jsonb, jsonb, jsonb, text), public.os_cproj_item_save(uuid, jsonb), public.os_cproj_item_add(uuid, jsonb),
  public.os_cproj_item_start(uuid, uuid, boolean), public.os_cproj_copy_to(uuid, uuid[]), public.os_cproj_swap_material(uuid, uuid, uuid),
  public.os_cproj_item_confirm(uuid, text[]), public.os_cproj_item_unconfirm(uuid), public.os_cproj_question_save(uuid, uuid, jsonb),
  public.os_cproj_submit(uuid, text), public.os_cproj_decide(uuid, boolean, text), public.os_cproj_reopen(uuid, text),
  public.os_cproj_cancel(uuid, text), public.os_cproj_send(uuid), public.os_cproj_from_enquiry(uuid)
  to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270219100000', 'costing_projects');
commit;
select (select count(*) from pg_proc where proname like 'os_cproj%') as new_functions, (select count(*) from information_schema.tables where table_schema='public' and table_name in ('costing_projects','costing_project_items','costing_project_questions','costing_project_events','cost_sheet_history')) as new_tables;
