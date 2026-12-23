#!/usr/bin/env python3
"""Odoo 19 backup → Minimal Stroke OS import bundle.

Reads a restored Odoo database (plain SQL through psql) and the backup zip's filestore, and writes a bundle folder:

    <out>/data/<table>.json      rows ready to upsert (ids are stable, so re-runs update instead of duplicating)
    <out>/images/<bucket path>   compressed WebP swatches and product photos
    <out>/files/odoo/...         files on leads, quotes, contacts and tasks (launch import only, not with --mask)
    <out>/counts.json            source counts, for reconciliation after loading
    <out>/catalogue_cleanup.csv  one row per catalogue product, for the brand / series / collection review

--mask (staging): customer, architect and partner names, phones, emails, street addresses, pincodes and GSTINs are
replaced with fake but stable values; note texts and customer files are left out (history.py). City and state are kept.
Without --mask (launch only) real values are kept.

The bundle holds business data: keep it in the session scratchpad, never in the repository.

Usage:
  python3 -I tools/odoo-import/extract.py --zip backup.zip --out /path/to/scratch/bundle --mask \
      [--psql "su postgres -c 'psql -d odoo'"] [--no-images]
"""
import argparse
import csv
import hashlib
import io
import json
import os
import re
import shlex
import subprocess
import sys
import uuid
import zipfile

NS = uuid.UUID('6f1d1c43-2f5e-4c43-9a0e-5b0a3c1d0e11')       # namespace for stable ids: uuid5(NS, "model:id")


def sid(model, odoo_id):
    return None if odoo_id is None else str(uuid.uuid5(NS, f'{model}:{odoo_id}'))


# ── Odoo access ─────────────────────────────────────────────────────────────────────────────────────────────────────
class Odoo:
    def __init__(self, psql_cmd):
        self.cmd = psql_cmd

    def rows(self, sql):
        wrapped = f"select coalesce(json_agg(t), '[]'::json) from ({sql}) t"
        if self.cmd.startswith('su '):
            # su postgres -c 'psql -d odoo'  → feed the query on stdin to avoid quoting problems
            args = shlex.split(self.cmd)
            r = subprocess.run(args[:-1] + [args[-1] + ' -At -v ON_ERROR_STOP=1'], input=wrapped,
                               capture_output=True, text=True)
        else:
            r = subprocess.run(shlex.split(self.cmd) + ['-At', '-v', 'ON_ERROR_STOP=1'], input=wrapped,
                               capture_output=True, text=True)
        if r.returncode != 0:
            sys.exit(f'psql failed: {r.stderr.strip()}\nSQL: {sql[:300]}')
        return json.loads(r.stdout)

    def scalar(self, sql):
        return list(self.rows(sql)[0].values())[0]


def tr(v):
    """Odoo translatable jsonb → English text."""
    if v is None:
        return None
    if isinstance(v, dict):
        return v.get('en_US') or next(iter(v.values()), None)
    return v


def clean(s):
    if s is None:
        return None
    s = re.sub(r'[ \t]+', ' ', str(s)).strip()
    return s or None


# ── Masking ─────────────────────────────────────────────────────────────────────────────────────────────────────────
FIRST = ['Aarav', 'Vivaan', 'Aditya', 'Vihaan', 'Arjun', 'Sai', 'Reyansh', 'Ayaan', 'Krishna', 'Ishaan', 'Ananya',
         'Diya', 'Aadhya', 'Saanvi', 'Pari', 'Anika', 'Navya', 'Myra', 'Sara', 'Ira', 'Rohan', 'Kabir', 'Neha',
         'Pooja', 'Meera', 'Tanvi', 'Nikhil', 'Rahul', 'Sneha', 'Kavya', 'Omkar', 'Siddharth', 'Riya', 'Aniket',
         'Prachi', 'Varun', 'Shreya', 'Yash', 'Mitali', 'Harsh']
LAST = ['Sharma', 'Patil', 'Kulkarni', 'Deshmukh', 'Joshi', 'Mehta', 'Shah', 'Iyer', 'Nair', 'Reddy', 'Gupta',
        'Jadhav', 'Pawar', 'Bhosale', 'Kapoor', 'Malhotra', 'Rao', 'Pillai', 'Chavan', 'Gokhale', 'Apte', 'Sawant',
        'Bansal', 'Agarwal', 'Verma', 'Menon', 'Desai', 'Khanna', 'Thakur', 'Naik']
FIRM = ['Interiors', 'Design Studio', 'Architects', 'Developers', 'Hospitality', 'Builders', 'Homes', 'Realty',
        'Spaces', 'Projects', 'Associates', 'Ventures']


def _h(*parts):
    return int(hashlib.sha256('|'.join(map(str, parts)).encode()).hexdigest(), 16)


def fake_person(i):
    return f'{FIRST[_h("f", i) % len(FIRST)]} {LAST[_h("l", i) % len(LAST)]}'


def fake_company(i):
    return f'{LAST[_h("c", i) % len(LAST)]} {FIRM[_h("k", i) % len(FIRM)]}'


def fake_phone(i):
    return f'+91 90000 {i % 100000:05d}'


def fake_gstin(i):
    letters = 'ABCDEFGHJKLMNPQRSTUVWXYZ'
    h = _h('g', i)
    pan = ''.join(letters[(h >> (5 * k)) % len(letters)] for k in range(5)) + f'{h % 10000:04d}' + letters[h % 24]
    return f'27{pan}1Z{h % 10}'


def fake_pincode(i):
    return f'4{_h("p", i) % 100000:05d}'


# ── Images ──────────────────────────────────────────────────────────────────────────────────────────────────────────
class Images:
    def __init__(self, zip_path, out_dir, enabled):
        self.enabled = enabled
        self.out = out_dir
        self.z = zipfile.ZipFile(zip_path) if enabled else None
        self.written = 0
        self.failed = 0

    def save(self, store_fname, rel_path, size, square=False):
        if not self.enabled or not store_fname:
            return None
        dest = os.path.join(self.out, rel_path)
        if os.path.exists(dest):
            self.written += 1
            return rel_path
        try:
            from PIL import Image
            im = Image.open(io.BytesIO(self.z.read('filestore/' + store_fname)))
            im = im.convert('RGBA') if im.mode in ('P', 'LA', 'RGBA') else im.convert('RGB')
            if square:
                w, h = im.size
                s = min(w, h)
                im = im.crop(((w - s) // 2, (h - s) // 2, (w - s) // 2 + s, (h - s) // 2 + s))
            im.thumbnail((size, size))
            os.makedirs(os.path.dirname(dest), exist_ok=True)
            im.save(dest, 'WEBP', quality=80)
            self.written += 1
            return rel_path
        except Exception as e:                                               # noqa: BLE001 — keep going, count it
            self.failed += 1
            print(f'  image skipped ({store_fname}): {e}', file=sys.stderr)
            return None


# ── Extract ─────────────────────────────────────────────────────────────────────────────────────────────────────────
FINISH_MODELS = [
    ('x_fabric_selection', 'fabric'),
    ('x_client_selections', 'wicker_rope'),
    ('x_weaving_type_selecti', 'weaving_pattern'),
    ('x_powder_coating_selec', 'powder_coat'),
    ('x_wood_type_selection', 'wood_type'),
    ('x_wood_polish_selectio', 'wood_polish'),
    ('x_wood_polish_type', 'polish_type'),
    ('x_stone_type_selection', 'stone'),
    ('x_glass_type_selection', 'glass'),
]

# sale_order_line slot column → (our slot key, finish model)
SLOTS = [
    ('x_studio_base_fabric_selection', 'base_fabric_1', 'x_fabric_selection'),
    ('x_studio_secondary_base_fabric_selection', 'base_fabric_2', 'x_fabric_selection'),
    ('x_studio_tertiary_base_fabric_selection', 'base_fabric_3', 'x_fabric_selection'),
    ('x_studio_primary_base_piping_fabric_selection', 'base_piping_1', 'x_fabric_selection'),
    ('x_studio_secondary_base_piping_fabric_selection', 'base_piping_2', 'x_fabric_selection'),
    ('x_studio_tertiary_base_piping_fabric_selection', 'base_piping_3', 'x_fabric_selection'),
    ('x_studio_primary_back_fabric_selection', 'back_fabric_1', 'x_fabric_selection'),
    ('x_studio_secondary_back_fabric_selection', 'back_fabric_2', 'x_fabric_selection'),
    ('x_studio_tertiary_back_fabric_selection', 'back_fabric_3', 'x_fabric_selection'),
    ('x_studio_primary_back_piping_fabric_selection', 'back_piping_1', 'x_fabric_selection'),
    ('x_studio_1st_pillow_fabric_selection', 'pillow_1', 'x_fabric_selection'),
    ('x_studio_2nd_pillow_fabric_selection', 'pillow_2', 'x_fabric_selection'),
    ('x_studio_3rd_pillow_fabric_selection', 'pillow_3', 'x_fabric_selection'),
    ('x_studio_4th_pillow_fabric_selection', 'pillow_4', 'x_fabric_selection'),
    ('x_studio_5th_pillow_fabric_selected', 'pillow_5', 'x_fabric_selection'),
    ('x_studio_wicker_selection_5', 'wicker_rope_1', 'x_client_selections'),
    ('x_studio_secondary_wicker', 'wicker_rope_2', 'x_client_selections'),
    ('x_studio_tertiary_wicker', 'wicker_rope_3', 'x_client_selections'),
    ('x_studio_weaving_type_pattern', 'weaving_pattern', 'x_weaving_type_selecti'),
    ('x_studio_powder_coating_selection', 'powder_coat', 'x_powder_coating_selec'),
    ('x_studio_wood_type_selection', 'wood_type', 'x_wood_type_selection'),
    ('x_studio_wood_polish_selection', 'wood_polish', 'x_wood_polish_selectio'),
    ('x_studio_wood_polish_type_selection', 'polish_type', 'x_wood_polish_type'),
    ('x_studio_stone_type_selection', 'stone', 'x_stone_type_selection'),
    ('x_studio_glass_type_selection', 'glass', 'x_glass_type_selection'),
]

QUOTE_TYPE = {'Selection Quotation': 'selection', 'Primary Quotation': 'primary',
              'Quotation For Approval': 'for_approval', 'Final Approved Quotation': 'final_approved'}
QUOTE_STATE = {'draft': 'draft', 'sent': 'sent', 'sale': 'confirmed', 'cancel': 'cancelled'}
CONTACT_KIND = {'Architect': 'architect', 'Interior Designer': 'interior_designer', 'Franchise Partner': 'partner'}
COLLAB_KINDS = ('architect', 'interior_designer', 'pmc', 'builder', 'purchase_manager', 'developer')
TEMPERATURE = {'3': 'hot', '2': 'warm', '1': 'cold'}   # Odoo priority stars
ARCHIVE_COMPANIES = ('APARNA', 'WOLF INDORE')


def maker_of(name):
    n = (name or '').upper()
    for key, label in (('AGORA', 'Agora'), ('REHAU', 'Rehau'), ('JOTUN', 'Jotun'), ('MINIMAL STROKE', 'Minimal Stroke'),
                       ('BALAJI', 'Balaji')):
        if key in n:
            return label
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--zip', required=True)
    ap.add_argument('--out', required=True)
    ap.add_argument('--psql', default="su postgres -c 'psql -d odoo'")
    ap.add_argument('--mask', action='store_true', help='staging: replace customer details with fake ones')
    ap.add_argument('--no-images', action='store_true')
    ap.add_argument('--real-notes', action='store_true', help='with --mask: keep note texts, with phone numbers and emails replaced')
    a = ap.parse_args()

    out = os.path.abspath(a.out)
    os.makedirs(os.path.join(out, 'data'), exist_ok=True)
    db = Odoo(a.psql)
    img = Images(a.zip, os.path.join(out, 'images'), not a.no_images)
    data, counts = {}, {}

    # Companies: the duplicate MS company merges into the main one; Aparna and Wolf Indore go to the archive.
    companies = db.rows('select id, name from res_company')
    archive_cids = {c['id'] for c in companies if any(k in c['name'].upper() for k in ARCHIVE_COMPANIES)}
    scope_of = lambda cid: 'archive' if cid in archive_cids else 'main'           # noqa: E731
    print('archive companies:', sorted(c['name'] for c in companies if c['id'] in archive_cids))

    # 1. Finish masters ------------------------------------------------------------------------------------------
    finishes = []
    for model, family in FINISH_MODELS:
        cols = {r['column_name'] for r in db.rows(
            f"select column_name from information_schema.columns where table_name = '{model}'")}
        notes = 'f.x_studio_notes' if 'x_studio_notes' in cols else 'null'
        active = 'f.x_active' if 'x_active' in cols else 'true'
        seq = 'f.x_studio_sequence' if 'x_studio_sequence' in cols else 'f.id'
        rows = db.rows(f"""
            select f.id, f.x_name as name, {notes} as notes, {active} as active, {seq} as seq,
                   (select a.store_fname from ir_attachment a where a.res_model = '{model}' and a.res_id = f.id
                      and a.res_field is not null and a.store_fname is not null order by a.id desc limit 1) as img
            from {model} f order by f.id""")
        counts[f'finish_options.{family}'] = len(rows)
        for r in rows:
            name = clean(tr(r['name'])) or f'{family} {r["id"]}'
            fid = sid(model, r['id'])
            finishes.append(dict(
                id=fid, family_code=family, name=name, maker=maker_of(name), notes=clean(r['notes']),
                image_path=img.save(r['img'], f'finishes/{family}/{fid}.webp', 512, square=True),
                is_active=bool(r['active']) if r['active'] is not None else True,
                is_discontinued='DISCONTINU' in name.upper(), sort=r['seq'] or 100,
                legacy_odoo_model=model, legacy_odoo_id=r['id']))
    data['finish_options'] = finishes
    counts['finish_options'] = len(finishes)
    print(f'finishes: {len(finishes)}')

    # 2. Categories and products -----------------------------------------------------------------------------------
    cats = db.rows('select id, parent_id, name, complete_name from product_category order by parent_path')
    data['product_categories'] = [dict(id=sid('product.category', c['id']), parent_id=sid('product.category', c['parent_id']),
                                       name=clean(c['name']), full_name=clean(c['complete_name']), legacy_odoo_id=c['id'])
                                  for c in cats]
    counts['product_categories'] = len(cats)

    prods = db.rows("""
        select t.id, t.name, t.default_code, t.description_sale, t.list_price, t.categ_id, t.type, t.active,
               t.x_studio_length as l, t.x_studio_width as w, t.x_studio_height_1 as h, t.x_studio_seat_height as sh,
               t.x_studio_back_height as bh, t.x_studio_diameter_out_out_dia as dia,
               (select count(*) from sale_order_line l join product_product p on p.id = l.product_id
                 where p.product_tmpl_id = t.id) as uses,
               (select a.store_fname from ir_attachment a where a.res_model = 'product.template' and a.res_id = t.id
                  and a.res_field = 'image_1920' and a.store_fname is not null limit 1) as img
        from product_template t order by t.id""")
    products = []
    for p in prods:
        pid = sid('product.template', p['id'])
        catalogue = p['uses'] >= 2 and p['active']
        dims = {k: p[k] for k in ('l', 'w', 'h', 'sh', 'bh', 'dia') if p[k]}
        products.append(dict(
            id=pid, legacy_code=clean(p['default_code']), name=clean(tr(p['name'])) or f'Product {p["id"]}',
            description=clean(tr(p['description_sale'])), category_id=sid('product.category', p['categ_id']),
            product_type='service' if p['type'] == 'service' else 'made', mrp=p['list_price'], dims=dims,
            image_path=img.save(p['img'], f'products/{pid}.webp', 1024),   # every product keeps its Odoo photo (old quotes show it)
            is_catalogue=catalogue, archived=not catalogue, use_count=p['uses'], source='odoo',
            legacy_odoo_id=p['id']))
    data['products'] = products
    counts['products'] = len(products)
    counts['products.catalogue'] = sum(p['is_catalogue'] for p in products)
    print(f'products: {len(products)} ({counts["products.catalogue"]} catalogue)')

    # 3. Contacts ----------------------------------------------------------------------------------------------------
    partners = db.rows("""
        select p.id, p.parent_id, p.company_id, p.name, p.is_company, p.function, p.email, p.phone, p.street,
               p.street2, p.city, p.zip, p.vat, p.active, s.name as state, c.code as country,
               p.x_studio_client_type as client_type, p.x_studio_lead_source as lead_source, p.create_date,
               coalesce(p.x_studio_principal_architectid_name, p.x_studio_associate_architectid, p.x_studio_architectid_1) as collab,
               p.x_studio_site_supervisor_name as sup_name, p.x_studio_site_supervisors_number as sup_phone
        from res_partner p
        left join res_country_state s on s.id = p.state_id
        left join res_country c on c.id = p.country_id
        where not exists (select 1 from res_users u where u.partner_id = p.id)
          and not exists (select 1 from res_company rc where rc.partner_id = p.id)
        order by p.id""")
    known = {p['id'] for p in partners}
    contacts = []
    for p in partners:
        i = p['id']
        kind = CONTACT_KIND.get(p['client_type'] or '', 'customer')
        row = dict(id=sid('res.partner', i), kind=kind, is_company=bool(p['is_company']),
                   parent_id=sid('res.partner', p['parent_id']) if p['parent_id'] in known else None,
                   collaborator_id=sid('res.partner', p['collab']) if p['collab'] in known and p['collab'] != i else None,
                   site_supervisor=None if a.mask else (clean(' · '.join(x for x in (p['sup_name'], p['sup_phone']) if x)) or None),
                   city=clean(p['city']), state=clean(p['state']),
                   country='India' if (p['country'] or 'IN') == 'IN' else p['country'],
                   client_type=clean(p['client_type']), scope=scope_of(p['company_id']),
                   archived=not p['active'], legacy_odoo_id=i, created_at=p['create_date'])
        if a.mask:
            name = fake_company(i) if p['is_company'] else fake_person(i)
            if kind in ('architect', 'interior_designer') and not p['is_company']:
                name = 'Ar. ' + name if kind == 'architect' else name + ' (ID)'
            row.update(name=name, job_title=None, phone=fake_phone(i) if p['phone'] else None,
                       email=f'c{i}@example.test' if p['email'] else None,
                       street=f'Plot {_h("s", i) % 300 + 1}, Test Road' if (p['street'] or p['street2']) else None,
                       pincode=fake_pincode(i) if p['zip'] else None, gstin=fake_gstin(i) if p['vat'] else None,
                       lead_source=None)   # the Odoo field mostly holds salesperson names; kept out on staging
        else:
            row.update(name=clean(p['name']) or f'Contact {i}', job_title=clean(p['function']), phone=clean(p['phone']),
                       email=clean(p['email']), street=clean(', '.join(x for x in (p['street'], p['street2']) if x)),
                       pincode=clean(p['zip']), gstin=clean(p['vat']), lead_source=clean(p['lead_source']))
        contacts.append(row)
    # Everyone named as an architect / designer somewhere becomes a collaborator (if Odoo had no client type)
    collab_src = {p['collab'] for p in partners if p['collab']}
    collab_src |= {r['res_partner_id'] for r in db.rows('select res_partner_id from x_crm_lead_res_partner_rel')}
    collab_src |= {r['c'] for r in db.rows('select x_studio_architects_contact as c from sale_order where x_studio_architects_contact is not null')}
    for r in contacts:
        if r['legacy_odoo_id'] in collab_src and r['kind'] == 'customer':
            r['kind'] = 'architect'
    counts['contacts.collaborators'] = sum(r['kind'] in COLLAB_KINDS for r in contacts)
    # parents and collaborators first, so every link points at a row that is already loaded
    by_sid = {r['id']: r for r in contacts}
    def depth(r, seen=()):
        refs = [x for x in (r['parent_id'], r['collaborator_id']) if x and x in by_sid and x not in seen]
        return 0 if not refs else 1 + max(depth(by_sid[x], seen + (r['id'],)) for x in refs)
    contacts.sort(key=lambda r: (depth(r), r['legacy_odoo_id']))
    data['contacts'] = contacts
    counts['contacts'] = len(contacts)
    print(f'contacts: {len(contacts)}')

    # Staff names (salespeople / lead owners) are kept: they are employees, not customers.
    users = {u['id']: clean(u['name']) for u in db.rows(
        'select u.id, p.name from res_users u join res_partner p on p.id = u.partner_id')}

    # 4. Leads -------------------------------------------------------------------------------------------------------
    leads_src = db.rows("""
        select l.id, l.name, l.partner_id, l.user_id, l.company_id, l.type, l.active, l.city, l.expected_revenue,
               l.probability, l.date_deadline, l.date_closed, l.create_date, l.priority,
               (select min(x.res_partner_id) from x_crm_lead_res_partner_rel x where x.crm_lead_id = l.id) as collab,
               st.name as stage, src.name as source, lr.name as lost_reason
        from crm_lead l
        left join crm_stage st on st.id = l.stage_id
        left join utm_source src on src.id = l.source_id
        left join crm_lost_reason lr on lr.id = l.lost_reason_id
        order by l.id""")
    # Odoo pipeline stage -> Minimal Stroke OS stage (GM decision, 23 Dec 2026). Order-progress stages count as won,
    # because the order tracks those steps.
    def stage_code(name):
        n = (name or '').strip().lower()
        if n == 'opportunities': return 'qualified'
        if n.startswith('field visit'): return 'site_visit'
        if n in ('selection stage', 'quotation'): return 'quote_sent'
        if 'blockage' in n: return 'negotiation'
        if n == 'closed lost': return 'lost'
        if n in ('new lead', 'online campaign leads', 'b2b leads & opportunities', ''): return 'new'
        return 'won'

    leads = []
    for l in leads_src:
        leads.append(dict(
            id=sid('crm.lead', l['id']),
            title=f'Enquiry #{l["id"]}' if a.mask else (clean(l['name']) or f'Enquiry #{l["id"]}'),
            contact_id=sid('res.partner', l['partner_id']) if l['partner_id'] in known else None,
            legacy_owner_name=users.get(l['user_id']), source=clean(l['source']), stage=clean(tr(l['stage'])), stage_code=stage_code(tr(l['stage'])),
            kind='opportunity' if l['type'] == 'opportunity' else 'lead', city=clean(l['city']),
            expected_value=l['expected_revenue'], probability=l['probability'], lost_reason=clean(tr(l['lost_reason'])),
            confidence_pct=int(round(l['probability'])) if l['probability'] is not None and l['active'] and not l['date_closed'] else None,
            temperature=TEMPERATURE.get(str(l['priority'] or '')),
            architect_contact_id=sid('res.partner', l['collab']) if l['collab'] in known else None,
            deadline=l['date_deadline'], closed_at=l['date_closed'], archived=not l['active'],
            scope=scope_of(l['company_id']), legacy_odoo_id=l['id'], created_at=l['create_date']))
    data['leads'] = leads
    counts['leads'] = len(leads)
    counts['leads.with_collaborator'] = sum(1 for l in leads if l['architect_contact_id'])
    lead_ids = {l['legacy_odoo_id'] for l in leads}

    # 5. Quotes, lines, material sets ---------------------------------------------------------------------------------
    so = db.rows("""
        select o.id, o.name, o.partner_id, o.user_id, o.company_id, o.opportunity_id, o.state, o.date_order,
               o.validity_date, o.amount_untaxed, o.amount_total, o.x_studio_discount_ as disc,
               o.x_total_mrp_qty_amount as total_mrp, o.x_studio_quotation_stage as stage, o.client_order_ref,
               o.create_date, o.x_studio_architects_contact as collab
        from sale_order o order by o.id""")
    quotes = []
    for o in so:
        quotes.append(dict(
            id=sid('sale.order', o['id']), legacy_number=o['name'],
            lead_id=sid('crm.lead', o['opportunity_id']) if o['opportunity_id'] in lead_ids else None,
            contact_id=sid('res.partner', o['partner_id']) if o['partner_id'] in known else None,
            legacy_salesperson_name=users.get(o['user_id']), quote_type=QUOTE_TYPE.get(o['stage'] or ''),
            state=QUOTE_STATE.get(o['state'], 'draft'), quote_date=(o['date_order'] or '')[:10] or None,
            valid_until=o['validity_date'], total_mrp=o['total_mrp'], discount_pct=o['disc'],
            amount_untaxed=o['amount_untaxed'], amount_total=o['amount_total'],
            customer_ref=None if a.mask else clean(o['client_order_ref']),
            collaborator_id=sid('res.partner', o['collab']) if o['collab'] in known else None,
            scope=scope_of(o['company_id']), legacy_odoo_id=o['id'], created_at=o['create_date']))
    data['quotes'] = quotes
    counts['quotes'] = len(quotes)
    counts['quotes.value_by_state'] = {}
    for q in quotes:
        counts['quotes.value_by_state'][q['state']] = round(counts['quotes.value_by_state'].get(q['state'], 0)
                                                            + float(q['amount_total'] or 0), 2)

    slot_cols = ', '.join(f'l.{c}' for c, _, _ in SLOTS)
    sol = db.rows(f"""
        select l.id, l.order_id, l.sequence, l.display_type, l.name, l.product_uom_qty as qty, l.price_unit,
               l.discount, l.price_total, l.x_studio_furniture_placement_location as placement,
               l.x_studio_customisation_required as custom, p.product_tmpl_id as tmpl, {slot_cols},
               (select a.id from ir_attachment a where a.res_model = 'sale.order.line' and a.res_id = l.id
                  and a.res_field = 'x_studio_product_image' and a.store_fname is not null limit 1) as pic_id,
               (select a.store_fname from ir_attachment a where a.res_model = 'sale.order.line' and a.res_id = l.id
                  and a.res_field = 'x_studio_product_image' and a.store_fname is not null limit 1) as pic
        from sale_order_line l left join product_product p on p.id = l.product_id
        order by l.order_id, l.sequence, l.id""")
    lines, sets, choices = [], [], []
    # The picture on each quote line (Odoo "product image" column) → a file of that quote, so whoever may see the
    # quote may see it. One file per quote and picture; lines of the same quote showing the same picture share it.
    data.setdefault('attachments', [])
    line_pics, line_imgs = {}, Images(a.zip, os.path.join(out, 'files'), img.enabled and not a.mask)
    def line_picture(l):
        if not l['pic'] or not line_imgs.enabled:
            return None
        key = (l['order_id'], l['pic'])
        if key not in line_pics:
            qid = sid('sale.order', l['order_id'])
            path = line_imgs.save(l['pic'], f"odoo/quote/{l['order_id']}/line-{l['pic_id']}.webp", 1024)
            line_pics[key] = path
            if path:
                data['attachments'].append(dict(id=sid('ir.attachment', l['pic_id']), entity_type='quote', entity_id=qid,
                    bucket='os-files', path=path, filename=f"Line picture {l['pic_id']}.webp", mime_type='image/webp',
                    size_bytes=os.path.getsize(os.path.join(a.out, 'files', path)), status='ready', uploaded_by=None,
                    legacy_odoo_id=l['pic_id']))
        return line_pics[key]
    for l in sol:
        lid = sid('sale.order.line', l['id'])
        kind = {'line_section': 'section', 'line_note': 'note'}.get(l['display_type'] or '', 'product')
        lines.append(dict(id=lid, quote_id=sid('sale.order', l['order_id']), sort=l['sequence'] or 0, line_kind=kind,
                          product_id=sid('product.template', l['tmpl']) if l['tmpl'] else None,
                          description=l['name'], qty=l['qty'] or 0, unit_mrp=l['price_unit'],
                          discount_pct=l['discount'] or 0, amount=l['price_total'], placement=clean(l['placement']),
                          customisation_required=bool(l['custom']), legacy_odoo_id=l['id'],
                          image_path=line_picture(l)))
        picked = [(slot, model, l[col]) for col, slot, model in SLOTS if l[col]]
        if kind == 'product' and picked:
            set_id = sid('material.set', l['id'])
            sets.append(dict(id=set_id, line_id=lid, qty=l['qty'] or 1, legacy_odoo_id=l['id']))
            for slot, model, fid in picked:
                choices.append(dict(set_id=set_id, slot_key=slot, finish_option_id=sid(model, fid)))
    data['quote_lines'] = lines
    data['quote_line_material_sets'] = sets
    data['quote_material_choices'] = choices
    counts.update(quote_lines=len(lines), quote_line_material_sets=len(sets), quote_material_choices=len(choices))
    print(f'leads {len(leads)}, quotes {len(quotes)}, lines {len(lines)}, material sets {len(sets)}, choices {len(choices)}')

    # 6. History: log notes, follow-ups, stage changes, tags, files, projects and tasks, meetings, recruitment -------
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import history                                                                   # noqa: E402 — sibling module
    history.extract(db, a, sid, tr, clean, known, lead_ids, {q['legacy_odoo_id'] for q in quotes}, users, data, counts,
                    zipfile.ZipFile(a.zip), out)

    # ── write ──
    for table, rows in data.items():
        with open(os.path.join(out, 'data', f'{table}.json'), 'w') as f:
            json.dump(rows, f, default=str)
    counts['images'] = {'written': img.written, 'failed': img.failed}
    counts['masked'] = a.mask
    with open(os.path.join(out, 'counts.json'), 'w') as f:
        json.dump(counts, f, indent=1)

    cat_name = {c['id']: c['full_name'] for c in data['product_categories']}
    with open(os.path.join(out, 'catalogue_cleanup.csv'), 'w', newline='') as f:
        w = csv.writer(f)
        w.writerow(['legacy_odoo_id', 'name', 'odoo_code', 'odoo_category', 'mrp', 'times_quoted',
                    'brand (MS/LU/UJ)', 'series', 'collection', 'category', 'new_code', 'keep (Y/N)'])
        for p in sorted((p for p in products if p['is_catalogue']), key=lambda p: -p['use_count']):
            w.writerow([p['legacy_odoo_id'], p['name'], p['legacy_code'] or '', cat_name.get(p['category_id']) or '',
                        p['mrp'], p['use_count'], '', '', '', '', '', 'Y'])
    print(f'images written {img.written}, failed {img.failed}')
    print(f'bundle: {out}')


if __name__ == '__main__':
    main()
