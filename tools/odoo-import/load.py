#!/usr/bin/env python3
"""Load an import bundle (made by extract.py) into the STAGING Minimal Stroke OS project.

* Talks to the Supabase REST and Storage APIs only. The staging secret key is never read by this script: it is
  saved once in the session's secure credential store, and the network proxy adds it (apikey header) to requests
  for the staging host. Locally you can instead export OS_IMPORT_APIKEY.
* Refuses any project other than staging, unless --live is given for the one-time launch import into the live project.
  --live needs: an unmasked bundle (never fake names on live), and OS_IMPORT_LIVE_APPROVAL set to the GM's approval
  line ("GM <date> import Odoo to live"), copied from chat. The live secret key is added by the network proxy, never
  read or stored by this script, and should be removed from the credential store after the run.
* Upserts on stable ids, so it can be re-run safely. Prints a reconciliation table and records an import_runs row.

Usage:
  python3 -I tools/odoo-import/load.py --bundle /path/to/bundle [--skip-images] [--only products,leads]
"""
import argparse
import json
import mimetypes
import os
import sys
import time
from datetime import datetime, timezone
from concurrent.futures import ThreadPoolExecutor

import requests

STAGING = 'https://yydqivpfxzkwyienapyy.supabase.co'
LIVE_REF = 'gxekdcwwzebvtxdlddkb'
ORDER = [
    ('product_categories', 'id'),
    ('finish_options', 'id'),
    ('products', 'id'),
    ('contacts', 'id'),
    ('leads', 'id'),
    ('quotes', 'id'),
    ('quote_lines', 'id'),
    ('quote_line_material_sets', 'id'),
    ('quote_material_choices', 'set_id,slot_key'),
    ('lead_activities', 'id'),
    ('odoo_archive', 'id'),
    ('attachments', 'legacy_odoo_id'),
    ('candidates', 'id'),
]
BATCH = 500


LIVE = f'https://{LIVE_REF}.supabase.co'


class Api:
    def __init__(self, base, live=False):
        base = base.rstrip('/')
        if live:
            appr = os.environ.get('OS_IMPORT_LIVE_APPROVAL', '')
            if base != LIVE or not appr.startswith('GM ') or 'live' not in appr.lower():
                sys.exit('Refusing the live import: --url must be the live project and OS_IMPORT_LIVE_APPROVAL must hold the GM approval line.')
        elif base.startswith('http://localhost:') or base.startswith('http://127.0.0.1:'):
            pass  # rehearsal on a local copy of the database (PostgREST); nothing leaves this machine
        elif base != STAGING or LIVE_REF in base:
            sys.exit(f'Refusing to load into {base}: only the staging project is allowed.')
        self.base = base.rstrip('/')
        self.rest = self.base if self.base.startswith('http://localhost:') else self.base + '/rest/v1'   # local PostgREST has no prefix
        self.s = requests.Session()
        key = os.environ.get('OS_IMPORT_APIKEY')
        if key:
            self.s.headers['apikey'] = key
        if base.startswith('http://localhost:') and os.environ.get('OS_IMPORT_LOCAL_JWT'):
            self.s.headers['Authorization'] = 'Bearer ' + os.environ['OS_IMPORT_LOCAL_JWT']   # local rehearsal only
        self.s.headers['Content-Type'] = 'application/json'

    def _check(self, r, what):
        if r.status_code >= 300:
            sys.exit(f'{what} failed: HTTP {r.status_code} {r.text[:500]}')
        return r

    def upsert(self, table, rows, conflict):
        # PostgREST takes one set of fields per request: rows with different fields go in separate batches.
        groups = {}
        for r in rows:
            groups.setdefault(tuple(sorted(r)), []).append(r)
        if len(groups) > 1:
            for g in groups.values():
                self._upsert(table, g, conflict)
            return
        self._upsert(table, rows, conflict)

    def _upsert(self, table, rows, conflict):
        for i in range(0, len(rows), BATCH):
            chunk = rows[i:i + BATCH]
            for attempt in range(4):
                r = self.s.post(f'{self.rest}/{table}', params={'on_conflict': conflict},
                                headers={'Prefer': 'resolution=merge-duplicates,return=minimal'},
                                data=json.dumps(chunk, default=str), timeout=120)
                if r.status_code < 500 and r.status_code != 429:
                    break
                time.sleep(2 ** attempt)
            self._check(r, f'upsert {table} rows {i}-{i + len(chunk)}')
            print(f'  {table}: {min(i + BATCH, len(rows))}/{len(rows)}', end='\r')
        print()

    def count(self, table, flt=None):
        r = self._check(self.s.get(f'{self.rest}/{table}', params={'select': '*', **(flt or {})},
                                   headers={'Prefer': 'count=exact', 'Range': '0-0'}, timeout=60), f'count {table}')
        return int(r.headers.get('content-range', '*/0').split('/')[-1])

    def insert_one(self, table, row):
        r = self._check(self.s.post(f'{self.rest}/{table}', data=json.dumps(row),
                                    headers={'Prefer': 'return=representation'}, timeout=60), f'insert {table}')
        return r.json()[0]

    def patch(self, table, flt, row):
        self._check(self.s.patch(f'{self.rest}/{table}', params=flt, data=json.dumps(row), timeout=60),
                    f'update {table}')

    def upload(self, bucket, path, local):
        with open(local, 'rb') as f:
            body = f.read()
        for attempt in range(4):
            r = self.s.post(f'{self.base}/storage/v1/object/{bucket}/{path}', data=body,
                            headers={'Content-Type': mimetypes.guess_type(path)[0] or 'application/octet-stream', 'x-upsert': 'true', 'cache-control': '86400'},
                            timeout=120)
            if r.status_code < 300:
                return True
            if r.status_code < 500 and r.status_code != 429:
                print(f'  upload {path}: HTTP {r.status_code} {r.text[:200]}', file=sys.stderr)
                return False
            time.sleep(2 ** attempt)
        return False


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--bundle', required=True)
    ap.add_argument('--url', default=STAGING)
    ap.add_argument('--skip-images', action='store_true')
    ap.add_argument('--skip-files', action='store_true', help='leave the Odoo files (drawings, PDFs) for later, e.g. until file storage is upgraded')
    ap.add_argument('--only', help='comma-separated tables')
    ap.add_argument('--live', action='store_true', help='launch only: load the real (unmasked) bundle into the live project')
    a = ap.parse_args()

    src = json.load(open(os.path.join(a.bundle, 'counts.json')))
    if a.live and src.get('masked'):
        sys.exit('Refusing: this bundle has fake customer details. Make the live bundle without --mask.')
    if not a.live and not src.get('masked') and a.url.rstrip('/') == STAGING:
        sys.exit('Refusing: this bundle has real customer details and staging has test logins. Rehearse it on the local copy instead.')
    api = Api(LIVE if a.live and a.url == STAGING else a.url, live=a.live)
    only = set(a.only.split(',')) if a.only else None

    # Writing an import_runs row needs the service role: it proves the key is the right one before loading anything.
    run = api.insert_one('import_runs', {'source': 'odoo', 'label': 'Odoo 19 backup (launch import)' if a.live else 'Odoo 19 backup (staging rehearsal)',
                                         'masked': bool(src.get('masked'))})
    print(f'import run {run["id"]} (masked={src.get("masked")})')

    try:
        if not a.skip_images and (only is None or 'images' in only):
            root = os.path.join(a.bundle, 'images')
            files = [os.path.relpath(os.path.join(d, f), root) for d, _, fs in os.walk(root) for f in fs]
            print(f'uploading {len(files)} images to os-catalogue …')
            with ThreadPoolExecutor(6) as ex:
                ok = sum(ex.map(lambda p: api.upload('os-catalogue', p, os.path.join(root, p)), files))
            print(f'  images uploaded: {ok}/{len(files)}')
            src['images.uploaded'] = ok

        froot = os.path.join(a.bundle, 'files')
        if os.path.isdir(froot) and not a.skip_files and (only is None or 'files' in only):
            files = [os.path.relpath(os.path.join(d, f), froot) for d, _, fs in os.walk(froot) for f in fs]
            print(f'uploading {len(files)} files to os-files …')
            with ThreadPoolExecutor(6) as ex:
                ok = sum(ex.map(lambda p: api.upload('os-files', p, os.path.join(froot, p)), files))
            print(f'  files uploaded: {ok}/{len(files)}')
            src['files.uploaded'] = ok

        for table, conflict in ORDER:
            if only and table not in only:
                continue
            rows = json.load(open(os.path.join(a.bundle, 'data', f'{table}.json')))
            print(f'{table}: {len(rows)} rows')
            api.upsert(table, rows, conflict)

        # Reconciliation: source count vs rows now in staging that came from Odoo.
        recon, ok = {}, True
        for table, _ in ORDER:
            flt = {} if table == 'quote_material_choices' else {'legacy_odoo_id': 'not.is.null'}
            written = api.count(table, flt)
            expected = src.get(table)
            recon[table] = {'source': expected, 'written': written}
            ok &= expected == written
        recon['quotes.value_by_state'] = src.get('quotes.value_by_state')
        recon['images'] = src.get('images')
        print('\n  {:<28} {:>8} {:>8}'.format('table', 'odoo', 'loaded'))
        for t, v in recon.items():
            if isinstance(v, dict) and 'source' in v:
                mark = '' if v['source'] == v['written'] else '  ← check'
                print('  {:<28} {:>8} {:>8}{}'.format(t, v['source'], v['written'], mark))
        api.patch('import_runs', {'id': f'eq.{run["id"]}'},
                  {'status': 'ok' if ok else 'mismatch', 'finished_at': datetime.now(timezone.utc).isoformat(), 'counts': recon})
        print('\nresult:', 'OK — all counts match' if ok else 'MISMATCH — see the table above')
    except SystemExit as e:
        api.patch('import_runs', {'id': f'eq.{run["id"]}'}, {'status': 'failed', 'notes': str(e)[:900]})
        raise


if __name__ == '__main__':
    main()
