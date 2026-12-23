#!/usr/bin/env python3
"""Load a costing bundle (made by extract.py) into the staging (default) or live Minimal Stroke OS project.

* Same safety rules as tools/odoo-import/load.py: Supabase REST and Storage only, staging project by default.
  --live loads into the live project and needs OS_IMPORT_LIVE_APPROVAL set to the GM's approval line ("GM ...
  live ..."), copied from chat. Keys are added by the session's network proxy (or OS_IMPORT_APIKEY); the script
  never reads a key from a file.
* --local http://localhost:PORT runs against a local PostgREST for testing (OS_IMPORT_LOCAL_JWT = a service_role
  token for that local server). Photos are not uploaded in local mode.
* Materials and their rates load as approved (effective today). Sheets load as approved standard sheets
  (source excel). Products are linked by name and type; product MRPs are never changed.
* Re-runnable: upserts on stable refs; each sheet's lines are replaced.
* Writes a review workbook (Excel totals that differ, rows with no product link, materials) to --review.

Usage:
  python3 -I tools/costing-import/load.py --bundle /scratch/costing-bundle --review /scratch/costing_review.xlsx
"""
import argparse
import json
import os
import re
import sys
import time
from datetime import date, datetime, timezone

import requests

STAGING = 'https://yydqivpfxzkwyienapyy.supabase.co'
LIVE_REF = 'gxekdcwwzebvtxdlddkb'
LIVE = f'https://{LIVE_REF}.supabase.co'
BATCH = 200


class Api:
    def __init__(self, base, local=False, live=False):
        base = base.rstrip('/')
        self.local = local
        if live:
            appr = os.environ.get('OS_IMPORT_LIVE_APPROVAL', '')
            if base != LIVE or not appr.startswith('GM ') or 'live' not in appr.lower():
                sys.exit('Refusing the live load: --url must be the live project and OS_IMPORT_LIVE_APPROVAL must '
                         'hold the GM approval line.')
        elif LIVE_REF in base:
            sys.exit('Refusing the live project without --live.')
        if local:
            if not re.match(r'^http://(localhost|127\.0\.0\.1):\d+$', base):
                sys.exit('--local must be http://localhost:PORT')
            tok = os.environ.get('OS_IMPORT_LOCAL_JWT')
            if not tok:
                sys.exit('Set OS_IMPORT_LOCAL_JWT for local runs.')
            self.rest = base
        else:
            if base not in (STAGING, LIVE):
                sys.exit(f'Refusing to load into {base}: only the staging or live project is allowed.')
            self.rest = f'{base}/rest/v1'
        self.base = base
        self.s = requests.Session()
        self.s.headers['Content-Type'] = 'application/json'
        if local:
            self.s.headers['Authorization'] = f'Bearer {tok}'
        elif os.environ.get('OS_IMPORT_APIKEY'):
            self.s.headers['apikey'] = os.environ['OS_IMPORT_APIKEY']

    def _req(self, method, path, what, **kw):
        for attempt in range(4):
            r = self.s.request(method, f'{self.rest}/{path}', timeout=120, **kw)
            if r.status_code < 500 and r.status_code != 429:
                break
            time.sleep(2 ** attempt)
        if r.status_code >= 300:
            sys.exit(f'{what} failed: HTTP {r.status_code} {r.text[:500]}')
        return r

    def upsert(self, table, rows, conflict, returning=None):
        out = []
        for i in range(0, len(rows), BATCH):
            chunk = rows[i:i + BATCH]
            prefer = 'resolution=merge-duplicates,' + ('return=representation' if returning else 'return=minimal')
            params = {'on_conflict': conflict}
            if returning:
                params['select'] = returning
            r = self._req('POST', table, f'upsert {table}', params=params, headers={'Prefer': prefer},
                          data=json.dumps(chunk, default=str))
            if returning:
                out += r.json()
        return out

    def insert(self, table, rows, returning=False):
        out = []
        for i in range(0, len(rows), BATCH):
            r = self._req('POST', table, f'insert {table}', data=json.dumps(rows[i:i + BATCH], default=str),
                          headers={'Prefer': 'return=representation' if returning else 'return=minimal'})
            if returning:
                out += r.json()
        return out

    def delete_in(self, table, col, ids):
        for i in range(0, len(ids), 80):
            self._req('DELETE', table, f'delete {table}', params={col: 'in.(%s)' % ','.join(ids[i:i + 80])})

    def select_all(self, table, select, flt=None):
        rows, start = [], 0
        while True:
            r = self._req('GET', table, f'read {table}', params={'select': select, **(flt or {})},
                          headers={'Range': f'{start}-{start + 999}'})
            page = r.json()
            rows += page
            if len(page) < 1000:
                return rows
            start += 1000

    def patch(self, table, flt, row):
        self._req('PATCH', table, f'update {table}', params=flt, data=json.dumps(row, default=str))

    def rpc(self, fn, args=None):
        return self._req('POST', f'rpc/{fn}', f'rpc {fn}', data=json.dumps(args or {})).json()

    def upload(self, bucket, path, local):
        if self.local:
            return False
        with open(local, 'rb') as f:
            body = f.read()
        for attempt in range(4):
            r = self.s.post(f'{self.base}/storage/v1/object/{bucket}/{path}', data=body, timeout=120,
                            headers={'Content-Type': 'image/webp', 'x-upsert': 'true', 'cache-control': '86400'})
            if r.status_code < 300:
                return True
            if r.status_code < 500 and r.status_code != 429:
                print(f'  upload {path}: HTTP {r.status_code} {r.text[:200]}', file=sys.stderr)
                return False
            time.sleep(2 ** attempt)
        return False


# ───────────────────────── product matching ─────────────────────────
WORDS = {'centre': 'center', 'centr': 'center', 'searer': 'seater', 'seaetr': 'seater', 'dinning': 'dining',
         'one': '1', '0ne': '1', 'single': '1', 'two': '2', 'three': '3', 'four': '4', 'sofa': '', 'the': '',
         'seater': '', 'series': ''}
KINDS = [  # (feature, pattern)
    ('stand', r'\bstand\b'), ('swing', r'swing|jhula'), ('day_bed', r'day ?bed'), ('lounger', r'lounger'),
    ('bar_chair', r'bar (chair|stool)'), ('bar_table', r'bar table'), ('dining_chair', r'dining chair'),
    ('dining_table', r'dining table|dining set'), ('center_table', r'(center|coffee) table'),
    ('side_table', r'side table'), ('pouffe', r'pouf|puffy|puff\b'), ('ottoman', r'ottoman'),
    ('bench', r'bench'), ('bed', r'\bbed\b'), ('lamp', r'lamp|light'), ('chair', r'chair'), ('table', r'\btable\b'),
]


def norm(s):
    s = (s or '').lower()
    s = re.sub(r'\(.*?\)', ' ', s)
    s = re.sub(r'[^a-z0-9 ]+', ' ', s)
    return [WORDS.get(t, t) for t in s.split() if WORDS.get(t, t)]


def features(text):
    t = ' '.join(WORDS.get(w, w) for w in re.sub(r'[^a-z0-9 ]+', ' ', (text or '').lower()).split())
    kind = next((k for k, p in KINDS if re.search(p, t)), None)
    m = re.search(r'\b([1-4])\s*(seater|seat|s\b)', (text or '').lower().replace('single', '1').replace('one', '1')
                  .replace('two', '2').replace('three', '3').replace('0ne', '1'))
    seats = int(m.group(1)) if m else None
    if kind is None and seats:
        kind = 'sofa'
    return kind, seats


def match_products(sheets, products):
    cat = [p for p in products if p.get('is_catalogue') and not p.get('archived')]
    prepared = []
    for p in cat:
        toks = set(norm(p['name']))
        prepared.append((p, toks, features(p['name'])))
    best_for_product = {}
    for s in sheets:
        fam = [t for t in norm(s['name']) if t not in ('fabric', 'rope', 'wicker', 'rehau', 'alu', 'ms')]
        if not fam:
            continue
        kind, seats = features(s.get('type_label') or s.get('type_raw'))
        cands = []
        for p, toks, (pk, ps) in prepared:
            if not set(fam) <= toks:
                continue
            if kind and pk and kind != pk and not (pk == 'table' and kind.endswith('_table')):
                continue
            if kind and not pk:  # the product name says nothing about its type: too loose to link
                continue
            if (kind == 'swing') != (pk == 'swing') and (kind or pk):
                continue
            if seats and ps and seats != ps:
                continue
            score = (2 if kind and kind == pk else 0) + (1 if seats and seats == ps else 0) - len(toks) * 0.01
            cands.append((score, p))
        if not cands:
            continue
        cands.sort(key=lambda c: -c[0])
        if len(cands) > 1 and abs(cands[0][0] - cands[1][0]) < 0.005:
            s['issues'].append('product match unclear: ' + ' / '.join(c[1]['name'] for c in cands[:3]))
            continue
        sc, p = cands[0]
        s['_match'] = (sc, p)
        prev = best_for_product.get(p['id'])
        if prev is None or sc > prev['_match'][0]:
            best_for_product[p['id']] = s
    for s in sheets:
        m = s.pop('_match', None)
        if m and best_for_product.get(m[1]['id']) is s:
            s['product'] = m[1]
        elif m:
            s['issues'].append(f'same product as {best_for_product[m[1]["id"]]["legacy_ref"]}: {m[1]["name"]}')


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--bundle', required=True)
    ap.add_argument('--url', default=STAGING)
    ap.add_argument('--local', help='http://localhost:PORT of a local PostgREST (testing only)')
    ap.add_argument('--review', help='path for the review workbook (outside the repo)')
    ap.add_argument('--skip-images', action='store_true')
    ap.add_argument('--live', action='store_true', help='load into the live project (needs OS_IMPORT_LIVE_APPROVAL)')
    ap.add_argument('--label', default='Cost sheet workbook')
    a = ap.parse_args()

    api = Api(LIVE if a.live and a.url == STAGING else (a.local or a.url), local=bool(a.local), live=a.live)
    where = 'local test' if a.local else ('live' if a.live else 'staging')
    b = json.load(open(os.path.join(a.bundle, 'bundle.json')))
    today = date.today().isoformat()
    now = datetime.now(timezone.utc).isoformat()

    run = api.insert('import_runs', [{'source': 'cost_sheet', 'label': f'{a.label} ({where})', 'masked': False}],
                     returning=True)[0]
    print(f'import run {run["id"]}')

    brands = {r['code']: r['id'] for r in api.select_all('brands', 'id,code')}
    ms_brand = brands.get('MS')
    products = api.select_all('products', 'id,name,brand_id,category_id,is_catalogue,archived,mrp')
    match_products(b['sheets'], products)

    # price groups for rows the sheet prices at another multiplier (e.g. project costings at x2.5)
    have = {r['price_group'] for r in api.select_all('cost_multipliers', 'price_group', {'price_group': 'like.excel_x*'})}
    new = [{'price_group': g['price_group'], 'multiplier': g['multiplier'],
            'note': f'Rows of the cost sheet priced at x{g["multiplier"]:g}'} for g in b.get('multipliers', [])
           if g['price_group'] not in have]
    if new:
        api.insert('cost_multipliers', new)
    print(f'price groups {len(b.get("multipliers", []))} ({len(new)} new)')

    # materials and approved rates
    mats = api.upsert('cost_materials', [{k: m[k] for k in ('code', 'name', 'kind', 'unit', 'wastage_pct', 'notes',
                                                             'legacy_ref')} for m in b['materials']],
                      'code', returning='id,code')
    mat_id = {m['code']: m['id'] for m in mats}
    api.upsert('cost_rates', [{'material_id': mat_id[r['material_code']], 'rate': r['rate'], 'effective_from': today,
                               'status': 'approved', 'decided_at': now, 'legacy_ref': r['legacy_ref'],
                               'note': f'Rate used in {a.label}', 'decision_note': 'Imported baseline'}
                              for r in b['rates']], 'legacy_ref')
    print(f'materials {len(mats)}  rates {len(b["rates"])}')

    # photos
    uploaded = 0
    if not a.skip_images and not api.local:
        for s in b['sheets']:
            if s['image_path']:
                local = os.path.join(a.bundle, 'images', os.path.basename(s['image_path']))
                if os.path.exists(local) and api.upload('os-catalogue', s['image_path'], local):
                    uploaded += 1
        print(f'photos uploaded {uploaded}')

    rows = []
    for s in b['sheets']:
        p = s.get('product')
        notes = '; '.join(s['issues']) or None
        rows.append({
            'legacy_ref': s['legacy_ref'], 'kind': 'standard', 'source': 'excel', 'status': s.get('status', 'approved'),
            'version': 1,
            'name': s['name'], 'type_label': s['type_label'], 'size_label': s['size_label'],
            'product_id': p['id'] if p else None,
            'brand_id': (p and p.get('brand_id')) or ms_brand, 'category_id': p.get('category_id') if p else None,
            'price_group': s['price_group'],
            'image_path': s['image_path'] if (s['image_path'] and (uploaded or a.skip_images)) else None,
            'notes': notes, 'excel_total': s['excel_total'], 'excel_grand_total': s['excel_grand_total'],
            'excel_price': s['excel_price'], 'zoho_cost': s['zoho_cost'],
            'suggested_price_ref': s['suggested_price_ref'],
            'approved_at': now if s.get('status', 'approved') == 'approved' else None,
        })
    saved = api.upsert('cost_sheets', rows, 'legacy_ref', returning='id,legacy_ref')
    sheet_id = {r['legacy_ref']: r['id'] for r in saved}
    api.delete_in('cost_sheet_lines', 'sheet_id', list(sheet_id.values()))
    lines = []
    for s in b['sheets']:
        for ln in s['lines']:
            row = {'sheet_id': sheet_id[s['legacy_ref']], 'sort': ln['sort'], 'line_type': ln['line_type'],
                   'material_id': None, 'qty': None, 'wastage_pct': None, 'head_code': None, 'amount': None}
            if ln['line_type'] == 'material':
                row.update(material_id=mat_id[ln['material_code']], qty=ln['qty'], wastage_pct=ln['wastage_pct'])
            else:
                row.update(head_code=ln['head_code'], amount=ln['amount'])
            lines.append(row)
    api.insert('cost_sheet_lines', lines)
    print(f'sheets {len(saved)}  lines {len(lines)}')

    try:
        fin = api.rpc('os_costing_import_finish')
        print('finish', fin)
    except SystemExit as e:  # a large sheet set can pass the REST time limit: finish it in the SQL Editor
        print(f'{e}\nThe recalculation did not finish over the API. Run this once in the SQL Editor, then re-run '
              'with --review only to make the review workbook:\n  select public.os_costing_import_finish();')
        api.patch('import_runs', {'id': f'eq.{run["id"]}'}, {'status': 'failed', 'finished_at': now,
                                                       'notes': 'Recalculation to finish in the SQL Editor.'})
        return

    server = {r['legacy_ref']: r for r in api.select_all(
        'cost_sheets', 'legacy_ref,total_cost,grand_total,unit_cost,price,suggested_mrp,product_id',
        {'source': 'eq.excel'})}
    prod = {p['id']: p for p in products}
    diff = [s for s in b['sheets'] if abs((server[s['legacy_ref']]['total_cost'] or 0) - s['excel_total']) > 1]
    nolink = [s for s in b['sheets'] if not s.get('product')]
    counts = {'sheets': len(saved), 'lines': len(lines), 'materials': len(mats), 'rates': len(b['rates']),
              'photos': uploaded, 'linked': len(b['sheets']) - len(nolink), 'not_linked': len(nolink),
              'excel_total_differs': len(diff)}
    print(json.dumps(counts))
    api.patch('import_runs', {'id': f'eq.{run["id"]}'}, {'status': 'ok', 'finished_at': now, 'counts': counts,
                                                   'notes': 'Excel totals that differ and rows without a product link are listed in the review workbook.'})

    if a.review:
        write_review(a.review, b, server, prod, diff, nolink)
        print(f'review workbook: {a.review}')


def write_review(path, b, server, prod, diff, nolink):
    import openpyxl
    from openpyxl.styles import Font
    wb = openpyxl.Workbook()

    def sheet(title, head, rows, widths):
        ws = wb.create_sheet(title)
        ws.append(head)
        for c in ws[1]:
            c.font = Font(bold=True)
        for r in rows:
            ws.append(r)
        for i, w in enumerate(widths):
            ws.column_dimensions[openpyxl.utils.get_column_letter(i + 1)].width = w
        ws.freeze_panes = 'A2'
        ws.auto_filter.ref = ws.dimensions

    wb.remove(wb.active)
    sheet('Totals that differ',
          ['Excel row', 'Product', 'Type', 'Size', 'Excel TOTAL', 'Recomputed TOTAL', 'Difference', 'Why'],
          [[s['legacy_ref'], s['name'], s['type_label'], s['size_label'], s['excel_total'],
            server[s['legacy_ref']]['total_cost'], round(server[s['legacy_ref']]['total_cost'] - s['excel_total'], 2),
            '; '.join(s['issues'])] for s in diff], [14, 34, 20, 30, 14, 16, 12, 80])
    sheet('No product link',
          ['Excel row', 'Product', 'Type', 'Size', 'Suggested MRP', 'Note'],
          [[s['legacy_ref'], s['name'], s['type_label'], s['size_label'],
            server[s['legacy_ref']]['suggested_mrp'], '; '.join(s['issues'])] for s in nolink],
          [14, 34, 20, 30, 14, 80])
    sheet('Linked',
          ['Excel row', 'Sheet name', 'Type', 'Linked product', 'Current MRP', 'Suggested MRP', 'Unit cost'],
          [[s['legacy_ref'], s['name'], s['type_label'], s['product']['name'], s['product'].get('mrp'),
            server[s['legacy_ref']]['suggested_mrp'], server[s['legacy_ref']]['unit_cost']]
           for s in b['sheets'] if s.get('product')], [14, 34, 20, 40, 12, 14, 12])
    sheet('All notes', ['Excel row', 'Product', 'Type', 'Linked product', 'Notes'],
          [[s['legacy_ref'], s['name'], s['type_label'], s['product']['name'] if s.get('product') else None,
            '; '.join(s['issues'])] for s in b['sheets'] if s['issues']], [14, 34, 20, 40, 100])
    sheet('Materials', ['Code', 'Name', 'Kind', 'Unit', 'Rate'],
          [[m['code'], m['name'], m['kind'], m['unit'],
            next((r['rate'] for r in b['rates'] if r['material_code'] == m['code']), None)] for m in b['materials']],
          [18, 28, 10, 6, 10])
    wb.save(path)


if __name__ == '__main__':
    main()
