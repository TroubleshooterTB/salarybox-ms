-- Odoo history: everything the importer brings beyond the records themselves. Additive only.
--   • lead log notes, emails, WhatsApp/SMS, stage/owner/won/lost changes and Odoo's open follow-ups go into the lead's
--     own activity log (lead_activities, marked meta.source = 'odoo' with the Odoo author's name);
--   • lead tags; files on leads, quotes and contacts (attachments, already keyed by legacy_odoo_id);
--   • quote notes, Odoo projects and tasks, calendar meetings: a read-only Odoo archive, searchable;
--   • the Studio recruitment list: candidates in HR → Hiring.

alter table public.leads add column if not exists tags text[] not null default '{}';
alter table public.candidates add column if not exists legacy_odoo_id int unique;
alter table public.lead_activities add column if not exists legacy_odoo_id text unique;     -- 'mail.message:123', 'mail.activity:45'

create table if not exists public.odoo_archive (
  id uuid primary key,
  kind text not null check (kind in ('quote_note', 'contact_note', 'project', 'task', 'meeting')),
  title text,
  body text,
  stage text,
  people text,                       -- assignees / attendees / author, as names
  starts_at timestamptz,
  ends_at timestamptz,
  parent_id uuid,                    -- task → its project
  lead_id uuid references public.leads(id) on delete set null,
  quote_id uuid references public.quotes(id) on delete set null,
  contact_id uuid references public.contacts(id) on delete set null,
  legacy_model text not null,
  legacy_odoo_id int not null,
  created_at timestamptz not null default now(),
  unique (legacy_model, legacy_odoo_id)
);
create index if not exists odoo_archive_quote on public.odoo_archive (quote_id) where quote_id is not null;
create index if not exists odoo_archive_kind on public.odoo_archive (kind, starts_at desc);
alter table public.odoo_archive enable row level security;
revoke all on public.odoo_archive from anon, authenticated;

-- Quote notes follow the quote's own visibility; the rest of the archive (projects, tasks, meetings, contact notes)
-- is for management, operations and the Super Admin.
create or replace view public.odoo_archive_list as
select a.id, a.kind, a.title, a.body, a.stage, a.people, a.starts_at, a.ends_at, a.parent_id, a.lead_id, a.quote_id, a.contact_id,
       q.legacy_number as quote_number, c.name as contact_name, p.title as project_title
from public.odoo_archive a
left join public.quotes q on q.id = a.quote_id
left join public.contacts c on c.id = a.contact_id
left join public.odoo_archive p on p.id = a.parent_id
where auth.uid() is not null and (
  public.os_is_top_exec() or public.os_has_permission('studio.settings', 'view') or public.os_has_permission('sales.orders', 'approve')
  or (a.kind = 'quote_note' and q.id is not null and public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id)));
revoke all on public.odoo_archive_list from anon, public;
grant select on public.odoo_archive_list to authenticated;

-- Lead tags, read with the lead's own visibility.
create or replace view public.lead_tag_list as
select l.id as lead_id, l.tags from public.leads l
where cardinality(l.tags) > 0 and public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id);
revoke all on public.lead_tag_list from anon, public;
grant select on public.lead_tag_list to authenticated;

-- Files on Odoo tasks open from the Odoo archive page.
insert into public.attachment_entity_types (entity_type, module_code, table_name) values ('odoo_archive', 'studio.settings', null)
on conflict (entity_type) do nothing;
