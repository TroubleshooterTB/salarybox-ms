-- Contacts and projects (GM, 23 Dec 2026):
--   * GSTIN on companies (checked for the right shape)
--   * the site supervisor's name and number on an enquiry or a project
--   * a second and third person to contact at a company or an architect's / designer's firm
--   * an existing client linked to the architect or designer who referred them
--   * projects: a PMC, builder, developer or company runs several sites at once; each enquiry can belong to one
-- Additive only. Writes go through the functions below.

create or replace function public.os_gstin_ok(g text) returns boolean language sql immutable as $$
  select nullif(btrim(coalesce(g, '')), '') is null or upper(btrim(g)) ~ '^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$';
$$;

alter table public.leads add column if not exists site_supervisor_name text;
alter table public.leads add column if not exists site_supervisor_phone text;
alter table public.leads add column if not exists project_id uuid;
alter table public.quotes add column if not exists project_id uuid;
alter table public.orders add column if not exists project_id uuid;

-- More people to contact at a company or firm
create table if not exists public.contact_people (
  id uuid primary key default gen_random_uuid(),
  contact_id uuid not null references public.contacts(id) on delete cascade,
  name text not null,
  role text,
  phone text,
  email text,
  sort int not null default 0,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now()
);
create index if not exists contact_people_contact on public.contact_people (contact_id, sort);
alter table public.contact_people enable row level security;

-- Projects run by a PMC, builder, developer, company or architect
create table if not exists public.client_projects (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  contact_id uuid not null references public.contacts(id),
  end_client_id uuid references public.contacts(id) on delete set null,
  city text,
  site_address text,
  site_supervisor_name text,
  site_supervisor_phone text,
  status text not null default 'active' check (status in ('active', 'on_hold', 'done')),
  notes text,
  owner_id uuid references public.profiles(id) on delete set null,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists client_projects_contact on public.client_projects (contact_id);
alter table public.client_projects enable row level security;

do $$ begin
  alter table public.leads add constraint leads_project_fk foreign key (project_id) references public.client_projects(id) on delete set null;
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.quotes add constraint quotes_project_fk foreign key (project_id) references public.client_projects(id) on delete set null;
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.orders add constraint orders_project_fk foreign key (project_id) references public.client_projects(id) on delete set null;
exception when duplicate_object then null; end $$;
create index if not exists leads_project on public.leads (project_id) where project_id is not null;

-- Quotes and orders carry the enquiry's project
create or replace function public.os_quote_project_default()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.project_id is null and new.lead_id is not null then
    select project_id into new.project_id from public.leads where id = new.lead_id;
  end if;
  return new;
end;
$$;
drop trigger if exists quotes_project_default on public.quotes;
create trigger quotes_project_default before insert on public.quotes for each row execute function public.os_quote_project_default();

create or replace function public.os_order_project_default()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.project_id is null then
    select coalesce(q.project_id, l.project_id) into new.project_id
    from public.quotes q left join public.leads l on l.id = q.lead_id where q.id = new.quote_id;
  end if;
  return new;
end;
$$;
drop trigger if exists orders_project_default on public.orders;
create trigger orders_project_default before insert on public.orders for each row execute function public.os_order_project_default();

create or replace function public.os_lead_project_sync()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.quotes set project_id = new.project_id
  where lead_id = new.id and (project_id is null or project_id = old.project_id);
  update public.orders o set project_id = new.project_id
  from public.quotes q
  where q.id = o.quote_id and q.lead_id = new.id and (o.project_id is null or o.project_id = old.project_id);
  return new;
end;
$$;
drop trigger if exists leads_project_sync on public.leads;
create trigger leads_project_sync after update of project_id on public.leads
  for each row when (new.project_id is distinct from old.project_id) execute function public.os_lead_project_sync();

-- Who may change a contact's details: its owner, their manager, the Sales Head, GM or MD, or anyone who may edit an
-- enquiry for that contact.
create or replace function public.os_contact_can_edit(p_contact uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.os_sales_staff() and (
    public.os_is_top_exec() or public.os_my_role_code() = 'sales_head'
    or exists (select 1 from public.contacts c where c.id = p_contact
               and (c.owner_id = auth.uid() or (c.owner_id is not null and public.os_is_manager_of(auth.uid(), c.owner_id))
                    or (c.owner_id is null and public.os_is_collaborator_kind(c.kind))))
    or exists (select 1 from public.leads l where l.contact_id = p_contact and l.deleted_at is null
               and public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id)));
$$;

-- GSTIN and company tick
create or replace function public.os_contact_details_save(p_contact uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare v_gst text := upper(nullif(btrim(p->>'gstin'), ''));
begin
  if not public.os_contact_can_edit(p_contact) then raise exception 'You cannot change this contact' using errcode = '42501'; end if;
  if not public.os_gstin_ok(v_gst) then raise exception 'The GSTIN should look like 27AATCM4621P1ZP (15 letters and numbers)'; end if;
  update public.contacts set
    gstin = case when p ? 'gstin' then v_gst else gstin end,
    is_company = case when p ? 'is_company' then coalesce((p->>'is_company')::boolean, is_company) else is_company end,
    updated_at = now()
  where id = p_contact;
end;
$$;

-- The other people to contact (replaces the list; up to 5)
create or replace function public.os_contact_people_save(p_contact uuid, p_people jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare r jsonb; i int := 0;
begin
  if not public.os_contact_can_edit(p_contact) then raise exception 'You cannot change this contact' using errcode = '42501'; end if;
  if jsonb_typeof(coalesce(p_people, '[]')) <> 'array' then raise exception 'Bad list'; end if;
  if jsonb_array_length(coalesce(p_people, '[]')) > 5 then raise exception 'Up to 5 people'; end if;
  delete from public.contact_people where contact_id = p_contact;
  for r in select * from jsonb_array_elements(coalesce(p_people, '[]')) loop
    continue when nullif(btrim(r->>'name'), '') is null;
    i := i + 1;
    insert into public.contact_people (contact_id, name, role, phone, email, sort)
    values (p_contact, btrim(r->>'name'), nullif(btrim(r->>'role'), ''), nullif(btrim(r->>'phone'), ''), nullif(btrim(r->>'email'), ''), i);
  end loop;
end;
$$;

-- Link an existing client to the architect / designer / PMC who referred them. Their open enquiries without a
-- collaborator get it too (and from there their quotes and orders).
create or replace function public.os_contact_link_collaborator(p_client uuid, p_collaborator uuid)
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not public.os_contact_can_edit(p_client) then raise exception 'You cannot change this client' using errcode = '42501'; end if;
  if p_collaborator is not null and not exists (select 1 from public.contacts where id = p_collaborator and public.os_is_collaborator_kind(kind)) then
    raise exception 'Choose an architect, interior designer, PMC, builder, purchase manager or developer';
  end if;
  if p_client = p_collaborator then raise exception 'A contact cannot refer themselves'; end if;
  update public.contacts set collaborator_id = p_collaborator, updated_at = now() where id = p_client;
  if p_collaborator is null then return 0; end if;
  update public.leads set architect_contact_id = p_collaborator
  where contact_id = p_client and architect_contact_id is null and deleted_at is null and public.os_lead_is_open(stage_code);
  get diagnostics n = row_count;
  return n;
end;
$$;

-- Projects
create or replace function public.os_project_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_name text := nullif(btrim(p->>'name'), ''); pr public.client_projects;
  v_contact uuid := nullif(p->>'contact_id', '')::uuid;
begin
  if not public.os_sales_staff() then raise exception 'Only the sales team keeps projects' using errcode = '42501'; end if;
  if v_name is null then raise exception 'Enter the project name'; end if;
  if coalesce(p->>'status', 'active') not in ('active', 'on_hold', 'done') then raise exception 'Unknown status'; end if;
  if v_id is null then
    if v_contact is null or not exists (select 1 from public.contacts where id = v_contact) then raise exception 'Choose who runs this project'; end if;
    insert into public.client_projects (name, contact_id, end_client_id, city, site_address, site_supervisor_name, site_supervisor_phone,
                                        status, notes, owner_id)
    values (v_name, v_contact, nullif(p->>'end_client_id', '')::uuid, nullif(btrim(p->>'city'), ''), nullif(btrim(p->>'site_address'), ''),
            nullif(btrim(p->>'site_supervisor_name'), ''), nullif(btrim(p->>'site_supervisor_phone'), ''),
            coalesce(nullif(p->>'status', ''), 'active'), nullif(btrim(p->>'notes'), ''), coalesce(nullif(p->>'owner_id', '')::uuid, auth.uid()))
    returning id into v_id;
    return v_id;
  end if;
  select * into pr from public.client_projects where id = v_id for update;
  if not found then raise exception 'Project not found'; end if;
  if pr.owner_id is distinct from auth.uid() and not public.os_is_top_exec() and public.os_my_role_code() <> 'sales_head'
     and not (pr.owner_id is not null and public.os_is_manager_of(auth.uid(), pr.owner_id))
     and not public.os_contact_can_edit(pr.contact_id) then
    raise exception 'Only the project''s owner or their manager can change it' using errcode = '42501';
  end if;
  update public.client_projects set
    name = v_name,
    end_client_id = case when p ? 'end_client_id' then nullif(p->>'end_client_id', '')::uuid else end_client_id end,
    city = case when p ? 'city' then nullif(btrim(p->>'city'), '') else city end,
    site_address = case when p ? 'site_address' then nullif(btrim(p->>'site_address'), '') else site_address end,
    site_supervisor_name = case when p ? 'site_supervisor_name' then nullif(btrim(p->>'site_supervisor_name'), '') else site_supervisor_name end,
    site_supervisor_phone = case when p ? 'site_supervisor_phone' and coalesce(p->>'site_supervisor_phone', '') !~ '•'
                                 then nullif(btrim(p->>'site_supervisor_phone'), '') else site_supervisor_phone end,
    status = coalesce(nullif(p->>'status', ''), status),
    notes = case when p ? 'notes' then nullif(btrim(p->>'notes'), '') else notes end,
    owner_id = case when p ? 'owner_id' then coalesce(nullif(p->>'owner_id', '')::uuid, owner_id) else owner_id end,
    updated_at = now()
  where id = v_id;
  return v_id;
end;
$$;

-- An enquiry's site supervisor and project
create or replace function public.os_lead_site_save(p_lead uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare l public.leads;
begin
  select * into l from public.leads where id = p_lead for update;
  if not found or l.deleted_at is not null then raise exception 'Enquiry not found'; end if;
  if not public.os_can_act_owned('sales.leads', 'edit', l.owner_id, l.brand_id) then
    raise exception 'You do not have permission to change this enquiry' using errcode = '42501';
  end if;
  if nullif(p->>'project_id', '') is not null and not exists (select 1 from public.client_projects where id = (p->>'project_id')::uuid) then
    raise exception 'Project not found';
  end if;
  update public.leads set
    site_supervisor_name = case when p ? 'site_supervisor_name' then nullif(btrim(p->>'site_supervisor_name'), '') else site_supervisor_name end,
    site_supervisor_phone = case when p ? 'site_supervisor_phone' and coalesce(p->>'site_supervisor_phone', '') !~ '•'
                                 then nullif(btrim(p->>'site_supervisor_phone'), '') else site_supervisor_phone end,
    project_id = case when p ? 'project_id' then nullif(p->>'project_id', '')::uuid else project_id end
  where id = p_lead;
end;
$$;

-- Read views (phones masked for anyone who may not see them)
create or replace view public.contact_extra_list as
select c.id, c.gstin, c.is_company, c.kind, c.collaborator_id, cc.name as collaborator_name, cc.salutation as collaborator_salutation,
       public.os_contact_can_edit(c.id) as can_edit
from public.contacts c left join public.contacts cc on cc.id = c.collaborator_id
where public.os_sales_staff();

create or replace view public.contact_people_list as
select p.id, p.contact_id, p.name, p.role, p.sort,
       case when public.os_contact_can_edit(p.contact_id) then p.phone else public.os_mask_phone(p.phone) end as phone,
       case when public.os_contact_can_edit(p.contact_id) then p.email else public.os_mask_email(p.email) end as email
from public.contact_people p
where public.os_sales_staff();

create or replace view public.client_project_list as
with l as (
  select project_id, count(*) as enquiries, count(*) filter (where public.os_lead_is_open(stage_code)) as open_enquiries,
         coalesce(sum(expected_value) filter (where public.os_lead_is_open(stage_code)), 0) as open_value
  from public.leads where project_id is not null and deleted_at is null group by 1
), o as (
  select project_id, count(*) as orders, coalesce(sum(amount_total), 0) as order_value
  from public.orders where project_id is not null and status <> 'cancelled' group by 1
)
select pr.id, pr.name, pr.contact_id, c.name as contact_name, c.salutation as contact_salutation, c.kind as contact_kind,
       pr.end_client_id, ec.name as end_client_name, pr.city, pr.site_address, pr.status, pr.notes,
       pr.site_supervisor_name,
       case when pr.owner_id = auth.uid() or public.os_contact_can_edit(pr.contact_id) or public.os_phone_visible(pr.owner_id)
            then pr.site_supervisor_phone else public.os_mask_phone(pr.site_supervisor_phone) end as site_supervisor_phone,
       pr.owner_id, op.full_name as owner_name, pr.created_at, pr.updated_at,
       coalesce(l.enquiries, 0) as enquiries, coalesce(l.open_enquiries, 0) as open_enquiries, coalesce(l.open_value, 0) as open_value,
       coalesce(o.orders, 0) as orders, coalesce(o.order_value, 0) as order_value
from public.client_projects pr
join public.contacts c on c.id = pr.contact_id
left join public.contacts ec on ec.id = pr.end_client_id
left join public.profiles op on op.id = pr.owner_id
left join l on l.project_id = pr.id
left join o on o.project_id = pr.id
where public.os_sales_staff();

create or replace view public.lead_site_list as
select l.id as lead_id, l.project_id, pr.name as project_name, pr.contact_id as project_contact_id, l.site_supervisor_name,
       case when public.os_phone_visible(l.owner_id) then l.site_supervisor_phone else public.os_mask_phone(l.site_supervisor_phone) end as site_supervisor_phone
from public.leads l
join public.sales_lead_list s on s.id = l.id
left join public.client_projects pr on pr.id = l.project_id;

revoke all on function public.os_contact_can_edit(uuid), public.os_contact_details_save(uuid, jsonb), public.os_contact_people_save(uuid, jsonb),
  public.os_contact_link_collaborator(uuid, uuid), public.os_project_save(jsonb), public.os_lead_site_save(uuid, jsonb) from public, anon;
grant execute on function public.os_gstin_ok(text), public.os_contact_can_edit(uuid), public.os_contact_details_save(uuid, jsonb),
  public.os_contact_people_save(uuid, jsonb), public.os_contact_link_collaborator(uuid, uuid), public.os_project_save(jsonb),
  public.os_lead_site_save(uuid, jsonb) to authenticated;
grant select on public.contact_extra_list, public.contact_people_list, public.client_project_list, public.lead_site_list to authenticated;

-- A costing request can name the client and the order it is for (GM, 23 Dec 2026)
alter table public.costing_requests add column if not exists contact_id uuid references public.contacts(id) on delete set null;
alter table public.costing_requests add column if not exists order_id uuid references public.orders(id) on delete set null;
create index if not exists costing_requests_order on public.costing_requests (order_id) where order_id is not null;

create or replace function public.os_costing_request_link(p_request uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare r public.costing_requests; v_lead uuid := nullif(p->>'lead_id', '')::uuid; v_order uuid := nullif(p->>'order_id', '')::uuid;
  v_contact uuid := nullif(p->>'contact_id', '')::uuid; l public.leads; o record;
begin
  select * into r from public.costing_requests where id = p_request for update;
  if not found or not public.os_costing_request_visible(p_request) then raise exception 'Request not found'; end if;
  if not (r.requested_by = auth.uid() or public.os_costing_handler()
          or public.os_can_act_owned('sales.quotes', 'edit', r.requested_by, r.brand_id)) then
    raise exception 'You cannot change this request' using errcode = '42501';
  end if;
  if v_order is not null then
    select ord.id, ord.contact_id, q.lead_id into o from public.orders ord left join public.quotes q on q.id = ord.quote_id where ord.id = v_order;
    if not found or not public.os_order_visible(v_order) then raise exception 'Order not found'; end if;
    v_lead := coalesce(v_lead, o.lead_id); v_contact := coalesce(v_contact, o.contact_id);
  end if;
  if v_lead is not null then
    select * into l from public.leads where id = v_lead and deleted_at is null;
    if not found or not public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id) then raise exception 'Enquiry not found'; end if;
    v_contact := coalesce(v_contact, l.contact_id);
  end if;
  update public.costing_requests set
    lead_id = case when p ? 'lead_id' or v_order is not null then v_lead else lead_id end,
    order_id = case when p ? 'order_id' then v_order else order_id end,
    contact_id = case when p ? 'contact_id' or p ? 'lead_id' or p ? 'order_id' then v_contact else contact_id end,
    updated_at = now(), updated_by = auth.uid()
  where id = p_request;
  perform public.os_costing_event(p_request, 'comment',
    'Linked to ' || coalesce((select number from public.orders where id = v_order), (select name from public.contacts where id = v_contact), 'no client'));
end;
$$;

create or replace view public.costing_request_link_list as
select r.id, r.contact_id, c.name as client_name, r.order_id, o.number as order_number, r.lead_id
from public.costing_requests r
left join public.contacts c on c.id = coalesce(r.contact_id, (select contact_id from public.leads where id = r.lead_id))
left join public.orders o on o.id = r.order_id
where public.os_costing_request_visible(r.id);

revoke all on function public.os_costing_request_link(uuid, jsonb) from public, anon;
grant execute on function public.os_costing_request_link(uuid, jsonb) to authenticated;
grant select on public.costing_request_link_list to authenticated;
