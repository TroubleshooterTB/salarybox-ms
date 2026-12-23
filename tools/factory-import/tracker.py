#!/usr/bin/env python3
"""Load the factory's PO trackers into Minimal Stroke OS as manufacturing orders (MOs).

Sources:
* FACTORY WORK UPDATE (xlsx export), tab "Ongoing Master": one block per factory PO ("190 H SAWDE"), a header
  row with the making steps, then one row per item with the state of each step.
* DELIVERY SCHEDULE (xlsx), tab "FACTORY PO": PO number, received date, client, expected material-ready and
  delivery dates, order status (stage) and location.

Each PO becomes factory_orders row MO/26-27/NNNN (legacy_number "PO MS OD 26-27/NNN"), source 'tracker', status
open, with client, location, dates and the stage as text; its items go to factory_order_items with their steps.
An MO is linked to an order in the OS only when one Odoo order clearly matches (client name and dates);
the rest keep the client as text and are listed in the review workbook. The MO number counter is moved past the
highest PO number so new MOs do not reuse a number. Re-runnable (fixed ids). Safety rules as in stock.py.

Usage: python3 -I tools/factory-import/tracker.py --work WORK.xlsx --schedule SCHEDULE.xlsx [--live] --review out.xlsx
"""
import argparse
import datetime as dt
import difflib
import json
import os
import re
import sys
import uuid

import openpyxl

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from stock import Api, LIVE, STAGING, clean, num  # noqa: E402

NS = uuid.UUID('9d1f0c2b-6a3e-4c7d-8b21-5e4f3a2d1c00')
FY = '26-27'
STEP_KEYS = [
    (r'po queries', 'po_queries'), (r'material list', 'material_list'), (r'work start', 'work_started'),
    (r'sub po', 'sub_po'), (r'fabrication', 'fabrication'), (r'powder', 'powder_coating'), (r'weight', 'weight_record'),
    (r'weaving', 'weaving'), (r'wood work', 'wood_work'), (r'wood polish', 'wood_polish'), (r'stone', 'stone'),
    (r'hanging rope', 'rope_making'), (r'farma', 'cushion_farma'), (r'fitting', 'fitting'), (r'cushion work', 'cushion'),
    (r'^glass', 'glass'), (r'all done', 'ready'), (r'final qc', 'final_qc'), (r'updates|remark', 'remark'),
]
STOP = {'MR', 'MRS', 'MS', 'DR', 'AR', 'THE', 'AND', 'PVT', 'LTD', 'LLP', 'SUITES', 'TRADING', 'CONSTRUCTION', 'PART',
        'SHOWROOM', 'EXTRA', 'NEW', 'STAND', 'SAMPLE'}


def toks(s):
    return {t for t in re.sub(r'[^A-Z ]', ' ', (s or '').upper()).split() if len(t) > 3 and t not in STOP}


def fix_date(v):
    """Excel read some dd-mm dates as mm-dd: swap them back; parse text dd-mm-yyyy."""
    if isinstance(v, dt.datetime):
        return dt.date(v.year, v.day, v.month) if v.day <= 12 else v.date()
    m = re.match(r'\s*(\d{1,2})\s*-\s*(\d{1,2})\s*-\s*(\d{2,4})', str(v or ''))
    if m:
        y = int(m.group(3)) if len(m.group(3)) == 4 else 2000 + int(m.group(3)[-2:])
        try:
            return dt.date(y, int(m.group(2)), int(m.group(1)))
        except ValueError:
            return None
    return None


def step_value(v):
    s = clean(v)
    if s is None:
        return None
    u = s.upper()
    if u in ('DONE', 'YES', 'TRUE', 'C', 'OK'):
        return 'done'
    if u in ('NA', 'N/A', '-'):
        return 'na'
    if u in ('FALSE', 'NO', 'NOT YET', 'PENDING'):
        return 'pending'
    if u in ('WIP', 'IN PROCESS', 'WORK IN PROCESS'):
        return 'in_progress'
    if u.startswith('HOLD'):
        return 'hold'
    return s[:80]


def read_work(path):
    """Blocks start on a row whose column B says CLIENT NAME (column A = "190 H SAWDE", C = the PO number), or on a
    new value in column A; the header row (C = ITEMS NAME) names the steps; the rows after it are the items."""
    ws = openpyxl.load_workbook(path, data_only=True)['Ongoing Master ']
    blocks, cur, steps_cols = [], None, {}
    for r in ws.iter_rows(min_row=1):
        v = [c.value for c in r]
        a, b, c = clean(v[0]), clean(v[1]), clean(v[2])
        is_client = bool(b and b.upper().startswith('CLIENT NAME'))
        is_header = bool(c and c.upper().startswith('ITEMS NAME'))
        if a and a.lower() != 'b' and (cur is None or a != cur['key']):
            cur = {'key': a, 'legacy': None, 'items': []}
            blocks.append(cur)
            steps_cols = {}
        if cur is None:
            continue
        if is_client:
            cur['legacy'] = c
            continue
        if is_header:
            steps_cols = {}
            for i, h in enumerate(v):
                hh = (clean(h) or '').lower()
                key = next((k for p, k in STEP_KEYS if re.search(p, hh)), None)
                if key and i >= 4 and key not in steps_cols.values():
                    steps_cols[i] = key
            continue
        if c and steps_cols:
            steps = {}
            for i, key in steps_cols.items():
                sv = step_value(v[i] if i < len(v) else None)
                if sv is not None:
                    steps[key] = sv
            note = steps.pop('remark', None)
            cur['items'].append({'name': c[:300], 'qty': num(v[3]), 'steps': steps, 'note': note, 'row': r[0].row})
    return blocks


SALUTE = {'MR', 'MRS', 'MS', 'DR', 'AR', 'MISS', 'SHRI', 'SMT'}


def first_ok(client, contact):
    """When the client has a first name or initial, it must agree with the contact's first name."""
    cw = [w for w in re.sub(r'[^A-Z ]', ' ', (client or '').upper()).split() if w not in SALUTE]
    kw = [w for w in re.sub(r'[^A-Z ]', ' ', (contact or '').upper()).split() if w not in SALUTE]
    if len(cw) < 2 or len(kw) < 2:
        return True
    f, g = cw[0], kw[0]
    if len(f) == 1:
        return g.startswith(f)
    return difflib.SequenceMatcher(None, f, g).ratio() >= 0.8


def po_number(key):
    m = re.match(r'^\s*(\d{1,4})\b', key or '')
    return int(m.group(1)) if m else None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--work', required=True)
    ap.add_argument('--schedule', required=True)
    ap.add_argument('--url', default=STAGING)
    ap.add_argument('--local')
    ap.add_argument('--live', action='store_true')
    ap.add_argument('--review')
    a = ap.parse_args()
    api = Api(LIVE if a.live and a.url == STAGING else (a.local or a.url), local=bool(a.local), live=a.live)

    blocks = read_work(a.work)
    sched = {}
    ws = openpyxl.load_workbook(a.schedule, data_only=True)['FACTORY PO']
    for r in ws.iter_rows(min_row=2, values_only=True):
        po = num(r[1])
        if po is None:
            continue
        sched[int(po)] = {'received': fix_date(r[2]), 'client': clean(r[3]), 'ready_by': fix_date(r[4]),
                          'deliver_by': fix_date(r[5]), 'deliver_text': clean(r[5]), 'stage': clean(r[6]),
                          'po_status': clean(r[8]), 'location': clean(r[9]), 'remark': clean(r[11])}

    mos = {}
    for bl in blocks:
        liso = 'LISO' in bl['key'].upper()
        n = po_number(bl['key']) if not liso else int((re.search(r'(\d+)', bl['key']) or [0, 0])[1] or 0)
        if n is None and not liso:
            continue
        key = f'LISO-{n or 0}' if liso else str(n)
        client = re.sub(r'^\s*(LISO\s*)?\d+\s*(-\s*)?', '', bl['key'], flags=re.I).strip()
        client = ('Liso ' + client) if liso and 'liso' not in client.lower() else client
        mo = mos.setdefault(key, {'n': n, 'liso': liso, 'client': client, 'legacy': bl['legacy'], 'items': []})
        mo['items'] += bl['items']
    for n, s in sched.items():
        if not s['client'] and not s['received']:
            continue
        mo = mos.setdefault(str(n), {'n': n, 'liso': False, 'client': s['client'], 'legacy': None, 'items': []})
        # a year typed wrong (delivery before the PO came in): move it on a year and say so
        for k in ('ready_by', 'deliver_by'):
            d, r = s.get(k), s.get('received')
            if d and r and d < r - dt.timedelta(days=30):
                fixed = d
                while fixed < r - dt.timedelta(days=30):
                    fixed = fixed.replace(year=fixed.year + 1)
                s.setdefault('fixes', []).append(f'{"delivery" if k == "deliver_by" else "material ready"} date {d:%d %b %Y} read as {fixed:%d %b %Y}')
                s[k] = fixed
        mo['sched'] = s
        mo['client'] = mo['client'] or s['client']

    # orders in the OS to link to
    orders = api.get('orders', 'id,legacy_number,order_date,contact_id,status', {'imported': 'eq.true'})
    contacts = {c['id']: c for c in api.get('contacts', 'id,name,parent_id', {'id': 'in.(%s)' % ','.join(
        sorted({o['contact_id'] for o in orders if o['contact_id']}))})} if orders else {}
    used_parts = {}
    review, rows, items = [], [], []
    for key, mo in sorted(mos.items(), key=lambda kv: (kv[1]['liso'], kv[1]['n'] or 0)):
        s = mo.get('sched', {})
        number = f'MO/LISO-24-25/{mo["n"] or 0:04d}' if mo['liso'] else f'MO/{FY}/{mo["n"]:04d}'
        legacy = mo['legacy'] if mo['legacy'] and re.search(r'\d', mo['legacy'].replace('24/25', '').replace('24-25', '')) else \
            (f'LISO PO OD {mo["n"]:02d}/24-25' if mo['liso'] else f'PO MS OD {mo["n"]}')
        words = [w for w in re.sub(r'[^A-Z ]', ' ', (mo['client'] or '').upper()).split() if len(w) > 3 and w not in STOP]
        last = words[-1] if words else None
        cands = []
        if last:
            for o in orders:
                c = contacts.get(o['contact_id']) or {}
                ct = toks(c.get('name'))
                # the surname (last word) must match, allowing a small spelling difference
                if any(difflib.SequenceMatcher(None, last, w).ratio() >= 0.85 for w in ct) and first_ok(mo['client'], c.get('name')):
                    od = dt.date.fromisoformat(o['order_date']) if o.get('order_date') else None
                    rec = s.get('received')
                    if rec and od and not (-10 <= (rec - od).days <= 90):
                        continue
                    cands.append((o, c.get('name')))
        link = cands[0] if len(cands) == 1 else None
        note = '; '.join(s.get('fixes', [])) or None
        if link:
            part = used_parts.get(link[0]['id'], 0) + 1
            used_parts[link[0]['id']] = part
        elif cands:
            note = '; '.join(x for x in (note, 'possible orders: ' + ', '.join(f'{o["legacy_number"]} {n}' for o, n in cands[:4])) if x)
        stage = '; '.join(x for x in (s.get('stage') and f'Stage: {s["stage"]}', s.get('po_status') and f'Sub-POs: {s["po_status"]}',
                                      s.get('deliver_by') is None and s.get('deliver_text') and f'Delivery: {s["deliver_text"]}',
                                      s.get('remark')) if x) or None
        mid = str(uuid.uuid5(NS, 'mo:' + key))
        rows.append({'id': mid, 'number': number, 'legacy_number': legacy, 'order_id': link[0]['id'] if link else None,
                     'part_no': used_parts[link[0]['id']] if link else 1, 'status': 'open', 'source': 'tracker',
                     'client_name': (mo['client'] or 'Showroom')[:200], 'site_location': s.get('location'),
                     'received_on': s.get('received'), 'material_ready_by': s.get('ready_by'), 'deliver_by': s.get('deliver_by'),
                     'stage_note': stage, 'notes': None})
        for i, it in enumerate(mo['items'], 1):
            items.append({'id': str(uuid.uuid5(NS, f'item:{key}:{it["row"]}')), 'mo_id': mid, 'sort': i * 10,
                          'item_name': it['name'], 'qty': it['qty'], 'steps': it['steps'], 'note': it['note'],
                          'legacy_ref': f'WORK!R{it["row"]}'})
        review.append([number, legacy, mo['client'], s.get('location'), s.get('received'), s.get('deliver_by'), s.get('stage'),
                       len(mo['items']), (link[0]['legacy_number'] + ' ' + (link[1] or '')) if link else None, note])

    api.upsert('factory_orders', rows, 'id')
    api.upsert('factory_order_items', items, 'id')
    top = max(m['n'] for m in mos.values() if not m['liso'] and m['n'])
    cur = api.get('number_series_counters', 'last_value', {'series_code': 'eq.manufacturing_order', 'period': f'eq.{FY}'})
    if not cur or cur[0]['last_value'] < top:
        api.upsert('number_series_counters', [{'series_code': 'manufacturing_order', 'brand_code': '', 'period': FY,
                                               'last_value': top}], 'series_code,brand_code,period')
    linked = sum(1 for r in rows if r['order_id'])
    print(json.dumps({'mos': len(rows), 'items': len(items), 'linked_to_order': linked, 'next_mo_number': top + 1}))
    if a.review:
        wb = openpyxl.Workbook()
        sh = wb.active
        sh.title = 'Manufacturing orders'
        sh.append(['MO', 'Factory PO', 'Client', 'Location', 'Received', 'Delivery by', 'Stage', 'Items', 'Linked order', 'Check'])
        for r in review:
            sh.append(r)
        for i, w in enumerate([16, 26, 28, 18, 12, 12, 16, 7, 34, 60]):
            sh.column_dimensions[openpyxl.utils.get_column_letter(i + 1)].width = w
        sh.freeze_panes = 'A2'
        sh.auto_filter.ref = sh.dimensions
        wb.save(a.review)
        print('review workbook', a.review)


if __name__ == '__main__':
    main()
