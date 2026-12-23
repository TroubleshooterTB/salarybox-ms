"""History from the Odoo backup, beyond the records themselves (used by extract.py).

  lead_activities  log notes, emails, WhatsApp/SMS, stage / owner / won / lost changes, meetings and Odoo's open
                   follow-ups, on each lead's own activity log (meta.source = 'odoo', with the Odoo author's name)
  leads            tags, and the next follow-up date from Odoo's earliest open activity
  odoo_archive     quote notes and follow-ups, contact notes, projects and tasks, calendar meetings
  attachments      files on leads, quotes, contacts and tasks (also files attached to their messages)
  candidates       the Studio "Recruitment Database"

With --mask (staging) free text is not copied: notes say "(text kept for the launch import)", customer files are
left out, and project, task, meeting and candidate names are replaced. Stage and owner changes, dates and staff
names are kept, so the history can be tested without customer details.
With --mask --real-notes (the GM's choice for staging) the note, email, WhatsApp, task and meeting texts are copied, but
every phone number and email address inside them is replaced; names of projects, tasks, meetings and candidates stay masked.
"""
import html
import mimetypes
import os
import re

HIDDEN = '(text kept for the launch import)'
CHANNEL = {'comment': 'note', 'email': 'email', 'email_outgoing': 'email', 'whatsapp_message': 'whatsapp', 'sms': 'note'}
PERSONAL_FIELDS = {'phone', 'mobile', 'email_from', 'contact_name', 'partner_name', 'street', 'street2', 'zip',
                   'partner_id', 'name', 'website', 'function'}
TRACK_LABEL = {'stage_id': 'Stage', 'user_id': 'Owner', 'won_status': 'Result', 'lost_reason_id': 'Lost reason',
               'expected_revenue': 'Expected value', 'active': 'Active', 'team_id': 'Team', 'state': 'Status',
               'source_id': 'Source', 'priority': 'Priority', 'date_deadline': 'Expected closing',
               'x_studio_quotation_stage': 'Quotation stage'}
ACT_KIND = {'Call': 'call', 'Email': 'email', 'Meeting': 'meeting'}


def text_of(h):
    """Odoo HTML body → plain text."""
    if not h:
        return ''
    s = re.sub(r'<(br|/p|/div|/li)[^>]*>', '\n', str(h), flags=re.I)
    s = re.sub(r'<[^>]+>', '', s)
    s = html.unescape(s).replace('\xa0', ' ')
    return re.sub(r'\n{3,}', '\n\n', '\n'.join(x.strip() for x in s.splitlines())).strip()


def _val(t, side):
    for k in ('char', 'integer', 'float', 'datetime', 'text'):
        v = t.get(f'{side}_value_{k}')
        if v not in (None, ''):
            return str(v)[:120]
    return '—'


PHONE = re.compile(r'(?<!\d)(?:\+?91[\s-]?|0)?[6-9](?:[\s-]?\d){9}(?!\d)|(?<!\d)0\d{2,4}[\s-]?\d{6,8}(?!\d)')
EMAIL = re.compile(r'[\w.+-]+@[\w-]+(?:\.[\w-]+)+')


def redact(t):
    """Note text for staging: phone numbers and email addresses replaced."""
    return EMAIL.sub('(email)', PHONE.sub('(phone)', t)) if t else t


def extract(db, a, sid, tr, clean, known, lead_ids, quote_ids, users, data, counts, zipf, out):
    mask = a.mask
    real = bool(getattr(a, 'real_notes', False))
    # what a note body becomes: hidden (masked), real with contact details replaced (--real-notes), or as is (launch)
    note = (lambda b: redact(b)) if (mask and real) else (lambda b: HIDDEN) if mask else (lambda b: b)
    hide = mask and not real
    lead_acts, archive, atts, cands = [], [], [], []

    # ── tracked changes, grouped by message ──
    tracking = {}
    for t in db.rows("""
        select v.mail_message_id as mid, f.name as field, v.old_value_char, v.new_value_char, v.old_value_integer,
               v.new_value_integer, v.old_value_float, v.new_value_float, v.old_value_datetime, v.new_value_datetime,
               v.old_value_text, v.new_value_text
        from mail_tracking_value v join ir_model_fields f on f.id = v.field_id
        join mail_message m on m.id = v.mail_message_id where m.model in ('crm.lead', 'sale.order')"""):
        if mask and t['field'] in PERSONAL_FIELDS:
            continue
        tracking.setdefault(t['mid'], []).append(f"{TRACK_LABEL.get(t['field'], t['field'])}: {_val(t, 'old')} → {_val(t, 'new')}")

    # ── messages on leads, quotes and contacts ──
    msgs = db.rows("""
        select m.id, m.model, m.res_id, m.message_type, m.body, m.subject, m.date, s.name as subtype,
               coalesce(p.name, m.email_from) as author, (u.id is not null) as staff
        from mail_message m left join mail_message_subtype s on s.id = m.subtype_id
        left join res_partner p on p.id = m.author_id left join res_users u on u.partner_id = m.author_id
        where m.model in ('crm.lead', 'sale.order', 'res.partner') and m.message_type <> 'user_notification'
        order by m.id""")
    for m in msgs:
        body = text_of(m['body'])
        chg = tracking.get(m['id'], [])
        sub = tr(m['subtype']) or ''
        if not body and not chg and sub not in ('Sales Order Confirmed', 'Opportunity Won', 'Opportunity Lost', 'Quotation sent'):
            continue
        author = clean(m['author']) if (m['staff'] or not mask) else 'Customer'
        if chg:
            kind = 'assign' if all(c.startswith('Owner:') for c in chg) else 'stage'
            text = '\n'.join(chg) + (f'\n{note(body)}' if body else '')
        elif body:
            kind = CHANNEL.get(m['message_type'], 'note')
            text = note(body)
        else:
            kind, text = 'stage', sub
        if m['model'] == 'crm.lead' and m['res_id'] in lead_ids:
            lead_acts.append(dict(id=sid('mail.message', m['id']), lead_id=sid('crm.lead', m['res_id']), kind=kind, body=text,
                                  meta={'source': 'odoo', 'author': author, 'channel': m['message_type']},
                                  created_at=m['date'], legacy_odoo_id=f"mail.message:{m['id']}"))
        elif m['model'] == 'sale.order' and m['res_id'] in quote_ids:
            archive.append(dict(id=sid('mail.message', m['id']), kind='quote_note', title=sub or kind, body=text, people=author,
                                starts_at=m['date'], quote_id=sid('sale.order', m['res_id']), legacy_model='mail.message',
                                legacy_odoo_id=m['id'], created_at=m['date']))
        elif m['model'] == 'res.partner' and m['res_id'] in known and body:
            archive.append(dict(id=sid('mail.message', m['id']), kind='contact_note', title=CHANNEL.get(m['message_type'], 'note'),
                                body=note(body), people=author, starts_at=m['date'],
                                contact_id=sid('res.partner', m['res_id']), legacy_model='mail.message', legacy_odoo_id=m['id'],
                                created_at=m['date']))

    # ── open follow-ups (Odoo activities not yet done) ──
    next_due = {}
    for x in db.rows("""
        select a.id, a.res_model, a.res_id, a.summary, a.note, a.date_deadline, a.create_date, a.user_id, t.name as type
        from mail_activity a left join mail_activity_type t on t.id = a.activity_type_id
        where a.date_done is null and coalesce(a.active, true) and a.res_model in ('crm.lead', 'sale.order')"""):
        typ = tr(x['type']) or 'To-Do'
        who = users.get(x['user_id']) or 'someone'
        note_txt = clean(x['summary']) or ''
        if mask:
            note_txt = redact(note_txt)
        detail = text_of(x['note'])
        if detail and not hide:
            note_txt = f'{note_txt}\n{redact(detail) if mask else detail}'.strip()
        text = f"Planned in Odoo: {typ} for {who}, due {x['date_deadline']}" + (f'\n{note_txt}' if note_txt else '')
        if x['res_model'] == 'crm.lead' and x['res_id'] in lead_ids:
            lead_acts.append(dict(id=sid('mail.activity', x['id']), lead_id=sid('crm.lead', x['res_id']), kind=ACT_KIND.get(typ, 'note'),
                                  body=text, meta={'source': 'odoo', 'author': who, 'planned': True, 'due': x['date_deadline']},
                                  created_at=x['create_date'], legacy_odoo_id=f"mail.activity:{x['id']}"))
            k = x['res_id']
            if k not in next_due or x['date_deadline'] < next_due[k]:
                next_due[k] = x['date_deadline']
        elif x['res_model'] == 'sale.order' and x['res_id'] in quote_ids:
            archive.append(dict(id=sid('mail.activity', x['id']), kind='quote_note', title=f'Planned: {typ}', body=text, people=who,
                                starts_at=x['date_deadline'], quote_id=sid('sale.order', x['res_id']), legacy_model='mail.activity',
                                legacy_odoo_id=x['id'], created_at=x['create_date']))

    # ── tags and next follow-up onto the leads ──
    tags = {}
    for t in db.rows('select r.lead_id, g.name from crm_tag_rel r join crm_tag g on g.id = r.tag_id'):
        tags.setdefault(t['lead_id'], []).append(clean(tr(t['name'])))
    for l in data['leads']:
        l['tags'] = sorted({t for t in tags.get(l['legacy_odoo_id'], []) if t})
        due = next_due.get(l['legacy_odoo_id'])
        open_lead = not l['archived'] and l['closed_at'] is None
        l['next_followup_at'] = f'{due}T10:00:00+05:30' if (due and open_lead) else None

    # ── projects and tasks ──
    projects = db.rows('select id, name, active, create_date from project_project')
    for p in projects:
        archive.append(dict(id=sid('project.project', p['id']), kind='project',
                            title=f"Project #{p['id']}" if mask else clean(tr(p['name'])), stage=None if p['active'] else 'archived',
                            starts_at=p['create_date'], legacy_model='project.project', legacy_odoo_id=p['id'], created_at=p['create_date']))
    assignees = {}
    for r in db.rows('select task_id, user_id from project_task_user_rel'):
        assignees.setdefault(r['task_id'], []).append(users.get(r['user_id']) or '')
    for t in db.rows("""select t.id, t.name, t.description, t.project_id, t.partner_id, t.date_deadline, t.date_end, t.create_date,
                              t.active, t.state, st.name as stage
                       from project_task t left join project_task_type st on st.id = t.stage_id"""):
        archive.append(dict(id=sid('project.task', t['id']), kind='task', title=f"Task #{t['id']}" if mask else clean(t['name']),
                            body=(note(text_of(t['description'])) if t['description'] else None) or None,
                            stage=clean(tr(t['stage'])) or t['state'], people=', '.join(x for x in assignees.get(t['id'], []) if x) or None,
                            starts_at=t['create_date'], ends_at=t['date_deadline'] or t['date_end'],
                            parent_id=sid('project.project', t['project_id']) if t['project_id'] else None,
                            contact_id=sid('res.partner', t['partner_id']) if t['partner_id'] in known else None,
                            legacy_model='project.task', legacy_odoo_id=t['id'], created_at=t['create_date']))

    # ── calendar meetings (on a lead → its activity log; the rest → archive, staff attendees only) ──
    staff_partner = {r['partner_id']: clean(r['name']) for r in db.rows(
        'select u.partner_id, p.name from res_users u join res_partner p on p.id = u.partner_id')}
    attendees = {}
    others = {}
    for r in db.rows('select calendar_event_id as e, res_partner_id as p from calendar_event_res_partner_rel'):
        if r['p'] in staff_partner:
            attendees.setdefault(r['e'], []).append(staff_partner[r['p']])
        else:
            others[r['e']] = others.get(r['e'], 0) + 1
    for e in db.rows('select id, name, start, stop, location, description, res_model, res_id, opportunity_id, active from calendar_event'):
        people = ', '.join(attendees.get(e['id'], [])) + (f" + {others[e['id']]} guest(s)" if others.get(e['id']) else '')
        lead = e['opportunity_id'] or (e['res_id'] if e['res_model'] == 'crm.lead' else None)
        title = 'Meeting' if mask else clean(e['name'])
        if lead in lead_ids:
            lead_acts.append(dict(id=sid('calendar.event', e['id']), lead_id=sid('crm.lead', lead), kind='meeting',
                                  body=f"Meeting in Odoo calendar: {title} · {e['start']}" + (f" · {people}" if people else ''),
                                  meta={'source': 'odoo', 'author': people or None, 'at': e['start']}, created_at=e['start'],
                                  legacy_odoo_id=f"calendar.event:{e['id']}"))
        else:
            archive.append(dict(id=sid('calendar.event', e['id']), kind='meeting', title=title,
                                body=None if hide else (note(text_of(e['description'])) or None), stage=None if e['active'] else 'cancelled',
                                people=people or None, starts_at=e['start'], ends_at=e['stop'],
                                quote_id=sid('sale.order', e['res_id']) if e['res_model'] == 'sale.order' and e['res_id'] in quote_ids else None,
                                legacy_model='calendar.event', legacy_odoo_id=e['id'], created_at=e['start']))

    # ── files on leads, quotes, contacts and tasks (and on their messages) — real data only, so launch import only ──
    if not mask and zipf is not None:
        task_ids = {t['legacy_odoo_id'] for t in archive if t['kind'] == 'task'}
        rows = db.rows("""
            select a.id, coalesce(m.model, a.res_model) as model, coalesce(m.res_id, a.res_id) as res_id, a.name, a.mimetype,
                   a.file_size, a.store_fname, a.create_date
            from ir_attachment a left join mail_message m on a.res_model = 'mail.message' and m.id = a.res_id
            where a.res_field is null and a.type = 'binary' and a.store_fname is not null
              and coalesce(m.model, a.res_model) in ('crm.lead', 'sale.order', 'res.partner', 'project.task')""")
        seen = set()
        for r in rows:
            target = {'crm.lead': ('lead', lead_ids), 'sale.order': ('quote', quote_ids), 'res.partner': ('contact', known),
                      'project.task': ('odoo_archive', task_ids)}[r['model']]
            if r['res_id'] not in target[1] or (r['store_fname'], r['res_id']) in seen:
                continue
            seen.add((r['store_fname'], r['res_id']))
            name = re.sub(r'[^\w.\- ]+', '_', r['name'] or f"file-{r['id']}")[:120]
            path = f"odoo/{target[0]}/{r['id']}-{name}"
            dest = os.path.join(out, 'files', path)
            try:
                if not os.path.exists(dest):
                    os.makedirs(os.path.dirname(dest), exist_ok=True)
                    with open(dest, 'wb') as f:
                        f.write(zipf.read('filestore/' + r['store_fname']))
            except KeyError:
                continue
            atts.append(dict(id=sid('ir.attachment', r['id']), entity_type=target[0],
                             entity_id=sid({'lead': 'crm.lead', 'quote': 'sale.order', 'contact': 'res.partner', 'odoo_archive': 'project.task'}[target[0]], r['res_id']),
                             bucket='os-files', path=path, filename=r['name'] or name,
                             mime_type=r['mimetype'] or mimetypes.guess_type(name)[0], size_bytes=r['file_size'],
                             status='ready', uploaded_by=None, legacy_odoo_id=r['id'], created_at=r['create_date']))

    # ── recruitment list → HR candidates ──
    stages = {s['id']: (tr(s['x_name']) or '').lower() for s in db.rows('select id, x_name from x_recruitment_database_stage')}
    for i, c in enumerate(db.rows("""select id, x_name, x_studio_partner_phone as phone, x_studio_partner_email as email,
               x_studio_current_city as city, x_studio_current_job_title as job, x_studio_department as dept,
               x_studio_notice_period as notice, x_studio_annual_salary as salary, x_studio_stage_id as stage, x_studio_notes as notes,
               x_studio_current_company as company, x_studio_years_of_work_experience as years, x_active as active, create_date
        from x_recruitment_database order by id""")):
        st = stages.get(c['stage'], '')
        stage = 'interview' if ('interview' in st or 'telephonic' in st) else 'offer' if 'decision' in st else 'new'
        if c['active'] is False:
            stage = 'rejected'
        notice = re.sub(r'\D', '', str(c['notice'] or ''))
        note = ' · '.join(x for x in [clean(c['job']), None if mask else clean(c['company']), clean(c['dept']), f"{c['years']} yrs" if c['years'] else None,
                                       f'Odoo stage: {st.title()}' if st else None] if x)
        if not mask and c['notes']:
            note = f"{note}\n{text_of(c['notes'])}"
        cands.append(dict(id=sid('x_recruitment_database', c['id']), name=f'Candidate {i + 1}' if mask else clean(tr(c['x_name'])),
                          phone=None if mask else clean(c['phone']), email=None if mask else clean(c['email']), city=clean(c['city']),
                          source='other', current_ctc=c['salary'], notice_days=int(notice) if notice else None, stage=stage,
                          stage_note=note or None, legacy_odoo_id=c['id'], created_at=c['create_date']))

    data['lead_activities'] = lead_acts
    data['odoo_archive'] = archive
    data['attachments'] = data.get('attachments', []) + atts   # quote line pictures were added by extract.py
    data['candidates'] = cands
    counts.update(lead_activities=len(lead_acts), odoo_archive=len(archive), attachments=len(data['attachments']), candidates=len(cands),
                  lead_tags=sum(1 for l in data['leads'] if l['tags']), lead_followups=sum(1 for l in data['leads'] if l['next_followup_at']))
    print(f'history: lead activity {len(lead_acts)}, archive {len(archive)}, files {len(atts)}, candidates {len(cands)}')
