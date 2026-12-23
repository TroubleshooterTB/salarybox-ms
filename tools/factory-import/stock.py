#!/usr/bin/env python3
"""Load the factory stock register (FACTORY STOCK LIST xlsx: RAW MATERIAL + INFLOW tabs) into Minimal Stroke OS.

* Items -> cost_materials (is_stocked), one per "dex" name (item - size), code STK-0001...; group, bin and the
  register's unit kept in notes. Units: KG/KGS -> kg, MTR -> m, LTR -> ltr (ML / 1000), GM -> kg / 1000,
  FT -> m x 0.3048, everything else -> nos.
* Opening stock -> one 'opening' stock move per item (Stock adjustments -> Plant A raw material store) for the
  register's CLOSING STOCK, dated the register date. Negative or empty closing stock -> nothing, listed for review.
* Value: the cost-sheet rate most used for that material (aluminium, mild steel, stainless steel, wicker by kg;
  fabric by metre), read from live cost_rates; everything else Rs 0 until Purchase enters a price.
* Vendors (INFLOW tab "Vendor Name") -> contacts kind vendor + vendor_profiles (no bank or tax details).
* Re-runnable: items upsert on legacy_ref, moves on a fixed id per item, vendors on legacy name.
* Same safety rules as the other importers: staging by default, --live needs OS_IMPORT_LIVE_APPROVAL ("GM ... live"),
  keys come from the network proxy; --local http://localhost:PORT for a local PostgREST (OS_IMPORT_LOCAL_JWT).

Usage: python3 -I tools/factory-import/stock.py --xlsx STOCK.xlsx --date 2026-12-22 [--live] --review out.xlsx
"""
import argparse
import json
import os
import re
import sys
import uuid
from collections import Counter, defaultdict
from datetime import datetime, timezone

import openpyxl
import requests

STAGING = 'https://yydqivpfxzkwyienapyy.supabase.co'
LIVE = 'https://gxekdcwwzebvtxdlddkb.supabase.co'
NS = uuid.UUID('6b3f7c1e-2d64-4f1a-9a55-0c9e7d5a1f00')
BATCH = 300


class Api:
    def __init__(self, base, local=False, live=False):
        base = base.rstrip('/')
        self.s = requests.Session()
        self.s.headers['Content-Type'] = 'application/json'
        if live:
            appr = os.environ.get('OS_IMPORT_LIVE_APPROVAL', '')
            if base != LIVE or not appr.startswith('GM ') or 'live' not in appr.lower():
                sys.exit('Refusing the live load: needs --url of the live project and the GM approval line.')
        elif 'gxekdcwwzebvtxdlddkb' in base:
            sys.exit('Refusing the live project without --live.')
        if local:
            if not re.match(r'^http://(localhost|127\.0\.0\.1):\d+$', base):
                sys.exit('--local must be http://localhost:PORT')
            self.rest = base
            self.s.headers['Authorization'] = 'Bearer ' + os.environ['OS_IMPORT_LOCAL_JWT']
        else:
            if base not in (STAGING, LIVE):
                sys.exit('Only the staging or live project is allowed.')
            self.rest = base + '/rest/v1'
            if os.environ.get('OS_IMPORT_APIKEY'):
                self.s.headers['apikey'] = os.environ['OS_IMPORT_APIKEY']

    def req(self, method, path, what, **kw):
        for _ in range(4):
            r = self.s.request(method, f'{self.rest}/{path}', timeout=120, **kw)
            if r.status_code < 500 and r.status_code != 429:
                break
        if r.status_code >= 300:
            sys.exit(f'{what} failed: HTTP {r.status_code} {r.text[:400]}')
        return r

    def get(self, table, select, flt=None):
        out, start = [], 0
        while True:
            page = self.req('GET', table, f'read {table}', params={'select': select, **(flt or {})},
                            headers={'Range': f'{start}-{start + 999}'}).json()
            out += page
            if len(page) < 1000:
                return out
            start += 1000

    def upsert(self, table, rows, conflict, returning=None):
        out = []
        for i in range(0, len(rows), BATCH):
            params = {'on_conflict': conflict}
            if returning:
                params['select'] = returning
            r = self.req('POST', table, f'upsert {table}', params=params, data=json.dumps(rows[i:i + BATCH], default=str),
                         headers={'Prefer': 'resolution=merge-duplicates,' + ('return=representation' if returning else 'return=minimal')})
            if returning:
                out += r.json()
        return out


def clean(v):
    s = re.sub(r'\s+', ' ', str(v)).strip() if v is not None else ''
    return s or None


def num(v):
    try:
        return float(v) if v not in (None, '') else None
    except (TypeError, ValueError):
        return None


UNITS = {'KG': ('kg', 1), 'KGS': ('kg', 1), 'MTR': ('m', 1), 'METER': ('m', 1), 'LTR': ('ltr', 1), 'ML': ('ltr', 0.001),
         'GM': ('kg', 0.001), 'FT': ('m', 0.3048), 'SET': ('set', 1)}


def material_key(name, group, unit):
    n, g = (name or '').upper(), (group or '').upper()
    if unit == 'kg':
        if n.startswith(('ALUMINIUM', 'AL ')) or 'ALUMINIUM' in n.split(' - ')[0]:
            return 'AL', 'metal'
        if re.match(r'^(S\.?S\.?|SS)\b', n) or g.startswith('SS '):
            return 'SS', 'metal'
        if re.match(r'^M\.?S\.?\b', n):
            return 'MS', 'metal'
        if g.startswith('WICKER'):
            return 'WKR', 'weave'
        if g.startswith('ROPE'):
            return 'ROPE', 'weave'
    if unit == 'm' and (g == 'CLOTH/FABRIC' or n.startswith('FABRIC')):
        return 'FAB', 'fabric'
    if g.startswith(('WICKER', 'ROPE')):
        return None, 'weave'
    if g == 'CLOTH/FABRIC':
        return None, 'fabric'
    if g.startswith(('ALUMINIUM', 'SS PIPE', 'SS PLATES', 'AL PLATE')):
        return None, 'metal'
    return None, 'bought'


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--xlsx', required=True)
    ap.add_argument('--date', required=True, help='date of the register (closing stock), e.g. 2026-12-22')
    ap.add_argument('--url', default=STAGING)
    ap.add_argument('--local')
    ap.add_argument('--live', action='store_true')
    ap.add_argument('--review')
    a = ap.parse_args()
    api = Api(LIVE if a.live and a.url == STAGING else (a.local or a.url), local=bool(a.local), live=a.live)
    now = datetime.now(timezone.utc).isoformat()

    wb = openpyxl.load_workbook(a.xlsx, data_only=True)
    ws = wb['RAW MATERIAL']
    items, review = {}, []
    for r in ws.iter_rows(min_row=2):
        v = [c.value for c in r]
        if not clean(v[4]):
            continue
        dex = clean(v[3]) or ' - '.join(x for x in (clean(v[4]), clean(v[5])) if x)
        key = dex.upper()
        unit_raw = (clean(v[6]) or '').upper()
        unit, factor = UNITS.get(unit_raw, ('nos', 1))
        closing = num(v[10])
        it = items.get(key)
        if it is None:
            it = items[key] = {'name': dex, 'group': clean(v[2]), 'unit': unit, 'factor': factor, 'unit_raw': unit_raw or None,
                               'qty': 0.0, 'bins': set(), 'rows': [], 'remark': clean(v[13])}
        elif it['unit'] != unit:
            review.append((dex, 'listed twice with different units: kept the first', closing))
            continue
        it['rows'].append(r[0].row)
        if clean(v[14]):
            it['bins'].add(clean(v[14]))
        if closing is None:
            continue
        if closing < 0:
            review.append((dex, f'negative closing stock {closing:g} in the register: loaded as 0', closing))
            continue
        it['qty'] += closing * factor
    for it in items.values():
        if len(it['rows']) > 1:
            review.append((it['name'], f'listed {len(it["rows"])} times (rows {", ".join(map(str, it["rows"]))}): quantities added', it['qty']))

    # cost-sheet rates: the approved rate used most in the sheets, per material
    rates = {}
    mats = api.get('cost_materials', 'id,code', {'code': 'like.XL-*'})
    mat_code = {m['id']: m['code'] for m in mats}
    used = Counter(mat_code.get(l['material_id']) for l in api.get('cost_sheet_lines', 'material_id', {'material_id': 'not.is.null'}))
    rate_of = {mat_code[r['material_id']]: float(r['rate']) for r in api.get('cost_rates', 'material_id,rate', {'status': 'eq.approved'})
               if r['material_id'] in mat_code}
    for k in ('AL', 'MS', 'SS', 'WKR', 'FAB'):
        best = max((c for c in used if c and c.startswith(f'XL-{k}-') and c in rate_of), key=lambda c: used[c], default=None)
        if best:
            rates[k] = rate_of[best]
    print('rates used:', rates)

    # items
    rows, ordered = [], sorted(items.values(), key=lambda x: (x['group'] or '', x['name']))
    for i, it in enumerate(ordered, 1):
        k, kind = material_key(it['name'], it['group'], it['unit'])
        it['rate'] = rates.get(k, 0) if k else 0
        it['code'] = f'STK-{i:04d}'
        note = '; '.join(x for x in (f'Group: {it["group"]}' if it['group'] else None,
                                     f'Bin: {", ".join(sorted(it["bins"]))}' if it['bins'] else None,
                                     f'Register unit: {it["unit_raw"]}' if it['unit_raw'] and it['factor'] != 1 else None,
                                     it['remark']) if x)
        rows.append({'legacy_ref': 'STOCK:' + it['name'].upper()[:180], 'name': it['name'][:200], 'kind': kind,
                     'unit': it['unit'], 'wastage_pct': 0, 'is_stocked': True, 'track_lots': False, 'is_active': True,
                     'notes': ('From the factory stock register. ' + note)[:900]})
    # keep the code of items already loaded (re-runs)
    have = {m['legacy_ref']: m['code'] for m in api.get('cost_materials', 'legacy_ref,code', {'legacy_ref': 'like.STOCK:*'})}
    for row, it in zip(rows, ordered):
        row['code'] = have.get(row['legacy_ref'], it['code'])
    saved = api.upsert('cost_materials', rows, 'legacy_ref', returning='id,legacy_ref')
    item_id = {s['legacy_ref']: s['id'] for s in saved}
    print(f'items {len(saved)}')

    # opening stock
    loc = {l['code']: l['id'] for l in api.get('stock_locations', 'id,code')}
    moves, costs, value = [], [], 0.0
    for row, it in zip(rows, ordered):
        iid = item_id[row['legacy_ref']]
        if it['qty'] > 0:
            moves.append({'id': str(uuid.uuid5(NS, 'opening:' + row['legacy_ref'])), 'moved_at': a.date + 'T18:00:00+05:30',
                          'item_id': iid, 'qty': round(it['qty'], 3), 'from_location': loc['ADJUST'], 'to_location': loc['A-RM'],
                          'unit_cost': it['rate'], 'reason': 'opening', 'ref_type': 'stock_register',
                          'note': f'Opening stock from the factory stock register ({a.date})'})
            value += it['qty'] * it['rate']
        costs.append({'item_id': iid, 'avg_cost': it['rate'], 'updated_at': now})
    api.upsert('stock_moves', moves, 'id')
    api.upsert('stock_item_costs', costs, 'item_id')
    print(f'opening stock lines {len(moves)}  value Rs {value:,.0f}')

    # vendors
    wi = wb['INFLOW-PURCHASE-RETURN']
    vend = Counter()
    for r in wi.iter_rows(min_row=2, values_only=True):
        n = clean(r[4])
        if n and n.upper() not in ('STORE RETURN', 'INWARD', 'RETURN', 'NA', '-'):
            vend[n] += 1
    canon = {}
    for n, c in vend.most_common():
        k = re.sub(r'[^A-Z0-9]', '', n.upper())
        canon.setdefault(k, (n, 0))
        canon[k] = (canon[k][0], canon[k][1] + c)
    vrows = [{'id': str(uuid.uuid5(NS, 'vendor:' + k)), 'kind': 'vendor', 'is_company': True, 'name': n[:200],
              'scope': 'main', 'archived': False, 'notes': 'Vendor from the factory stock register'} for k, (n, c) in canon.items()]
    api.upsert('contacts', vrows, 'id')
    api.upsert('vendor_profiles', [{'contact_id': v['id'], 'is_active': True,
                                    'notes': 'From the factory stock register inward entries'} for v in vrows], 'contact_id')
    print(f'vendors {len(vrows)}')

    # history: inward / store returns and consumption, as searchable reference (not stock moves)
    hist = []
    vid = {re.sub(r'[^A-Z0-9]', '', n.upper()): str(uuid.uuid5(NS, 'vendor:' + k)) for k, (n, c) in canon.items()}
    by_name = {k: item_id[r['legacy_ref']] for k, r in ((r['legacy_ref'][6:], r) for r in rows)}
    def d(v):
        return v.date().isoformat() if hasattr(v, 'date') else None
    unmatched = Counter()
    for r in wi.iter_rows(min_row=2):
        v = [c.value for c in r]
        name = clean(v[2])
        if not name:
            continue
        party = clean(v[4])
        kind = 'store_return' if party and party.upper() == 'STORE RETURN' else 'inward'
        iid = by_name.get(name.upper())
        if not iid:
            unmatched[name] += 1
        hist.append({'id': str(uuid.uuid5(NS, f'in:{r[0].row}')), 'legacy_ref': f'INFLOW!R{r[0].row}', 'kind': kind,
                     'entry_date': d(v[1]), 'item_id': iid, 'item_name': name[:300], 'qty': num(v[3]),
                     'vendor_id': vid.get(re.sub(r'[^A-Z0-9]', '', (party or '').upper())) if kind == 'inward' else None,
                     'party_name': party, 'doc_no': clean(v[5]), 'doc_date': d(v[6]), 'invoice_no': clean(v[7]),
                     'invoice_date': d(v[8]), 'remark': clean(v[9]), 'po_ref': clean(v[10])})
    wc = wb['CONSUMTION-USE']
    for r in wc.iter_rows(min_row=2):
        v = [c.value for c in r]
        name = clean(v[2])
        if not name:
            continue
        iid = by_name.get(name.upper())
        if not iid:
            unmatched[name] += 1
        hist.append({'id': str(uuid.uuid5(NS, f'use:{r[0].row}')), 'legacy_ref': f'USE!R{r[0].row}', 'kind': 'consumption',
                     'entry_date': d(v[1]), 'item_id': iid, 'item_name': name[:300], 'qty': num(v[3]),
                     'vendor_id': None, 'party_name': None, 'doc_no': None, 'doc_date': d(v[6]) if len(v) > 6 else None,
                     'invoice_no': None, 'invoice_date': None, 'finished_item': clean(v[4]), 'po_ref': clean(v[5]),
                     'customer_name': clean(v[7]), 'remark': clean(v[8]) if len(v) > 8 else None})
    for h in hist:
        h.setdefault('finished_item', None)
        h.setdefault('customer_name', None)
    api.upsert('stock_register_history', hist, 'id')
    print(f'history entries {len(hist)}  (item not in the register: {sum(unmatched.values())})')
    for n, c in unmatched.most_common(300):
        review.append((n, f'in the inward or consumption tabs ({c} entries) but not in the item list', None))

    counts = {'items': len(saved), 'history': len(hist), 'opening_lines': len(moves), 'value': round(value), 'vendors': len(vrows),
              'review': len(review)}
    print(json.dumps(counts))
    if a.review:
        out = openpyxl.Workbook()
        s1 = out.active
        s1.title = 'Items and opening stock'
        s1.append(['Code', 'Item', 'Group', 'Unit', 'Opening qty', 'Rate used (Rs)', 'Value (Rs)', 'Rate source'])
        for row, it in zip(rows, ordered):
            s1.append([row['code'], it['name'], it['group'], it['unit'], round(it['qty'], 3), it['rate'],
                       round(it['qty'] * it['rate']), 'cost sheet' if it['rate'] else 'to be priced by Purchase'])
        s2 = out.create_sheet('Check these')
        s2.append(['Item', 'What', 'Qty in register'])
        for x in review:
            s2.append(list(x))
        s3 = out.create_sheet('Vendors')
        s3.append(['Vendor', 'Inward entries'])
        for k, (n, c) in sorted(canon.items(), key=lambda x: -x[1][1]):
            s3.append([n, c])
        for sh, w in ((s1, [10, 60, 28, 6, 12, 14, 12, 22]), (s2, [60, 70, 14]), (s3, [45, 14])):
            for i, width in enumerate(w):
                sh.column_dimensions[openpyxl.utils.get_column_letter(i + 1)].width = width
            sh.freeze_panes = 'A2'
            sh.auto_filter.ref = sh.dimensions
        out.save(a.review)
        print('review workbook', a.review)


if __name__ == '__main__':
    main()
