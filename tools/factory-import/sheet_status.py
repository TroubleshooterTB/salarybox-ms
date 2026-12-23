#!/usr/bin/env python3
"""Bring the factory sheet's status into the manufacturing orders (MOs) already loaded by tracker.py.

Source: FACTORY WORK UPDATE (xlsx export), three tabs:
* "ALL PO MASTER TRACK": one row per factory PO with WORK STATUS (WIP, MATERIAL READY, PART SELECTION PENDING, PO HOLD,
  DELIVERY DONE, PO CANCLE ...), the vendor orders behind it (fabric, wood work, wood polish, cushion, glass) and remarks.
  Only its 2026-27 section is used: older rows reuse the same numbers for other POs.
* "PO COMPLETE 26-27": blocks of POs the factory has finished.
* "Cushion glass stone update": per PO and product, the cushion maker, fabric status, cushion work and glass / stone.

A sheet row counts for an MO only when the PO number matches AND the client name shares a word with the MO's client
(the factory reuses numbers across years). What is not certain is listed in the review workbook, not written.

Writes, per tracker MO: work_status, work_status_note, vendor_orders, sheet_synced_at, deliver_by when empty, and
status 'done' / 'cancelled' when the sheet says delivered / cancelled. Per item: outside (cushion maker, fabric,
cushion work, glass, stone, size). Re-runnable. Safety rules as in stock.py.

Usage: python3 -I tools/factory-import/sheet_status.py --work WORK.xlsx [--live] --review out.xlsx
"""
import argparse
import datetime as dt
import difflib
import json
import os
import re
import sys

import openpyxl

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from stock import Api, LIVE, STAGING, clean  # noqa: E402

STOP = {'MR', 'MRS', 'MS', 'DR', 'AR', 'THE', 'AND', 'PVT', 'LTD', 'LLP', 'PART', 'FPO', 'PO', 'OD', 'XLSX', 'NEW'}
WORK = [  # sheet WORK STATUS -> work_status
    (r'DELIVERY DONE', 'delivered'), (r'CANC|CACLE', 'cancelled'), (r'MATERIAL READY', 'material_ready'),
    (r'SELECTION PENDING', 'waiting_selection'), (r'HOLD', 'on_hold'), (r'PENDING TO CREATE', 'po_pending'), (r'^WIP', 'in_work'),
]
VENDOR_COLS = {8: 'Fabric', 10: 'Wood work', 11: 'Wood work', 12: 'Wood polish', 13: 'Cushion', 14: 'Fabric', 15: 'Glass',
               16: 'Dust cover', 17: 'Extra work', 18: 'Extra work'}


REF_KIND = [(r'^PO\s*(SE|EVAN)|AGR', 'Fabric'), (r'^WWORK', 'Wood work'), (r'^DG\b', 'Wood polish'), (r'^CH\b', 'Cushion'),
            (r'^GLASS', 'Glass'), (r'^SHUKLA', 'Shukla (outside work)'), (r'^DC\b', 'Delivery challan'), (r'^PF\b', 'Fabric')]


def ref_kind(ref, fallback):
    return next((k for p, k in REF_KIND if re.search(p, ref.upper())), fallback)


def words(s):
    return {w for w in re.sub(r'[^A-Z ]', ' ', str(s or '').upper()).split() if len(w) > 2 and w not in STOP}


def same_client(a, b):
    wa, wb = words(a), words(b)
    if 'SHOWROOM' in wa and 'SHOWROOM' in wb:
        return True
    return bool(wa & wb) or any(difflib.SequenceMatcher(None, x, y).ratio() >= 0.85 for x in wa for y in wb if len(x) > 3 and len(y) > 3)


def mo_no(number):
    m = re.match(r'^MO/26-27/(\d+)$', number or '')
    return int(m.group(1)) if m else None


def work_status(text):
    t = (text or '').upper().strip()
    return next((code for p, code in WORK if re.search(p, t)), None)


def read_master(wb):
    rows = list(wb['ALL PO MASTER TRACK'].iter_rows(values_only=True))
    start = next(i for i, r in enumerate(rows) if r[6] and '26-27/' in str(r[6]))
    out = []
    for i, r in enumerate(rows[start:], start + 1):
        s = clean(r[6])
        if not s:
            continue
        if re.match(r'^\d+(\.0)?$', s):
            n = int(float(s))
            s = f'{n} {clean(r[1]) or ""}'.strip()  # bare number: the client is in column B
        else:
            m = re.search(r'P?O\s*MS\s*OD\s*26-27/\s*(\d+)', s.upper())
            if not m:
                continue  # service, Liso and challan rows have no MO in the tracker
            n = int(m.group(1))
        vendor = []
        for col, kind in VENDOR_COLS.items():
            v = clean(r[col]) if col < len(r) and not isinstance(r[col], bool) else None
            if v and re.search(r'\d', v) and v.upper() not in ('NA',):
                vendor.append({'kind': ref_kind(v, kind), 'ref': v[:120]})
        remarks = [clean(r[c]) for c in (2, 9, 19) if c < len(r) and isinstance(r[c], str) and clean(r[c])
                   and not re.search(r'\d', clean(r[c]))]
        remarks += [clean(r[19])] if len(r) > 19 and isinstance(r[19], str) and re.search(r'\d', r[19]) else []
        est = r[0] if isinstance(r[0], dt.datetime) else None
        out.append({'row': i, 'n': n, 'text': s, 'status_text': clean(r[7]), 'status': work_status(clean(r[7])),
                    'vendor': vendor, 'remarks': [x for x in remarks if x], 'est': est.date() if est else None})
    return out


def read_complete(wb):
    out = {}
    for r in wb['PO COMPLETE 26-27'].iter_rows(values_only=True):
        m = re.match(r'^(\d+)\s*(.*)', str(r[0] or '').strip())
        if m:
            out.setdefault(int(m.group(1)), set()).add(m.group(2).strip())
    return out


def read_cushion(wb):
    ws = next(w for w in wb.worksheets if w.title.strip().lower().startswith('cushion glass'))
    out = []
    for i, r in enumerate(ws.iter_rows(min_row=2, values_only=True), 2):
        try:
            n = int(float(r[0]))
        except (TypeError, ValueError):
            continue
        yn = lambda v: {'Y': 'needed', 'N': 'not needed'}.get((clean(v) or '').upper())  # noqa: E731
        o = {'cushion_maker': clean(r[4]), 'fabric': clean(r[5]),
             'cushion': 'done' if (clean(r[7]) or '').upper() in ('Y', 'C', 'CUSHION WORK DONE') else clean(r[7]),
             'glass': yn(r[8]) or clean(r[8]), 'glass_type': clean(r[9]), 'stone': yn(r[10]) or clean(r[10]),
             'stone_type': clean(r[11]), 'polish': yn(r[12]) or clean(r[12]), 'rope': clean(r[14]), 'remark': clean(r[15])}
        o = {k: v[:120] for k, v in o.items() if v}
        if o:
            out.append({'row': i, 'n': n, 'client': clean(r[1]), 'product': clean(r[2]), 'o': o})
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--work', required=True)
    ap.add_argument('--url', default=STAGING)
    ap.add_argument('--local')
    ap.add_argument('--live', action='store_true')
    ap.add_argument('--review')
    a = ap.parse_args()
    api = Api(LIVE if a.live and a.url == STAGING else (a.local or a.url), local=bool(a.local), live=a.live)
    wb = openpyxl.load_workbook(a.work, data_only=True)
    master, complete, cushion = read_master(wb), read_complete(wb), read_cushion(wb)

    mos = api.get('factory_orders', 'id,number,client_name,status,deliver_by', {'source': 'eq.tracker'})
    items = api.get('factory_order_items', 'id,mo_id,item_name,steps')
    by_mo = {}
    for it in items:
        by_mo.setdefault(it['mo_id'], []).append(it)
    now = dt.datetime.now(dt.timezone.utc).isoformat()
    review, mo_rows, item_rows = [], [], []
    counts = {}
    for mo in mos:
        n, its = mo_no(mo['number']), by_mo.get(mo['id'], [])
        ready = sum(1 for i in its if (i['steps'] or {}).get('ready') == 'done')
        held = sorted({k for i in its for k, v in (i['steps'] or {}).items() if v == 'hold'})
        rows = [m for m in master if n is not None and m['n'] == n and same_client(m['text'], mo['client_name'])]
        other = [m for m in master if n is not None and m['n'] == n and m not in rows]
        status, note, vendor, est, done = None, [], [], None, None
        if rows:
            r = rows[-1]
            status, vendor, est = r['status'], [v for x in rows for v in x['vendor']], r['est']
            note += [f"Sheet: {r['status_text']}"] if r['status_text'] else []
            note += [x for x in rows for x in x['remarks']]
        elif other:
            review.append([mo['number'], mo['client_name'], 'master row with the same number is another client',
                           '; '.join(x['text'] for x in other)])
        in_complete = n in complete and any(same_client(c, mo['client_name']) for c in complete[n])
        if status in ('delivered', 'cancelled'):
            done = 'done' if status == 'delivered' else 'cancelled'
        elif in_complete and its and ready == len(its):
            status, done = 'delivered', 'done'
            note.append('Listed in PO COMPLETE 26-27, every item ready')
        elif in_complete:
            review.append([mo['number'], mo['client_name'], 'listed in PO COMPLETE 26-27 but not every item is ready',
                           f'{ready} of {len(its)} ready'])
        if not status:
            status = 'material_ready' if its and ready == len(its) else 'on_hold' if held else 'in_work'
        if held:
            note.append('On hold at: ' + ', '.join(h.replace('_', ' ') for h in held))
        counts[status] = counts.get(status, 0) + 1
        row = {'id': mo['id'], 'number': mo['number'], 'work_status': status,
               'work_status_note': '; '.join(dict.fromkeys(x for x in note if x)) or None,
               'vendor_orders': vendor, 'sheet_synced_at': now, 'status': done or mo['status'],
               'deliver_by': mo['deliver_by'] or (est.isoformat() if est else None)}
        mo_rows.append(row)

        # cushion / glass / stone per item
        cr = [c for c in cushion if c['n'] == n and same_client(c['client'], mo['client_name'])]
        for it in its:
            best, score = None, 0.0
            for c in cr:
                s = difflib.SequenceMatcher(None, (c['product'] or '').upper(), it['item_name'].upper()).ratio()
                if s > score:
                    best, score = c, s
            allp = next((c for c in cr if (c['product'] or '').upper().startswith('ALL PRODUCT')), None)
            pick = best if best and score >= 0.6 else allp
            if pick:
                item_rows.append({'id': it['id'], 'outside': pick['o']})

    # each table gets only its own columns
    mo_up = [{k: v for k, v in r.items() if k != 'number'} for r in mo_rows]
    for r in mo_up:
        api.req('PATCH', f"factory_orders?id=eq.{r['id']}", 'update MO', data=json.dumps({k: v for k, v in r.items() if k != 'id'}, default=str),
                headers={'Prefer': 'return=minimal'})
    for r in item_rows:
        api.req('PATCH', f"factory_order_items?id=eq.{r['id']}", 'update item', data=json.dumps({'outside': r['outside']}),
                headers={'Prefer': 'return=minimal'})
    print(json.dumps({'mos': len(mo_rows), 'by_status': counts, 'items_with_outside_work': len(item_rows),
                      'done': sum(1 for r in mo_rows if r['status'] == 'done'),
                      'cancelled': sum(1 for r in mo_rows if r['status'] == 'cancelled'), 'to_review': len(review)}))
    if a.review:
        out = openpyxl.Workbook()
        sh = out.active
        sh.title = 'MO status'
        sh.append(['MO', 'Client', 'Factory status', 'Status note', 'Vendor orders', 'MO done?'])
        names = {m['id']: m['client_name'] for m in mos}
        for r in mo_rows:
            sh.append([r['number'], names[r['id']], r['work_status'], r['work_status_note'],
                       ', '.join(f"{v['kind']}: {v['ref']}" for v in r['vendor_orders']), r['status']])
        sh2 = out.create_sheet('To check')
        sh2.append(['MO', 'Client', 'Why', 'Detail'])
        for r in review:
            sh2.append(r)
        out.save(a.review)


if __name__ == '__main__':
    main()
