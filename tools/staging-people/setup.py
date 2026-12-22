"""Test people for the staging site: one sign-in for every job role, so the Super Admin can use
Admin Studio → "Try as a person" and see the app exactly as each person does.

Staging only: it refuses any database but the staging project. Safe to run again (it updates, never duplicates).
What it does on staging:
  1. one test person per role (plus a second field salesperson, so team views have a team), with reporting lines
  2. a sample dealer (Casa Decor, Nashik) with an owner and a staff login, and an architect (Ar. Kavita Rao Studio)
  3. gives the open imported leads, and their quotes and orders, to the test salespeople
  4. switches every module on, and "approved devices only" off (switching people would otherwise wait for approval)

The staging secret key is added by the session's network proxy; it is never read or stored here.
Run:  python3 -I tools/staging-people/setup.py
"""
import json, secrets, sys, urllib.parse
import requests

BASE = 'https://yydqivpfxzkwyienapyy.supabase.co'
assert urllib.parse.urlparse(BASE).hostname == 'yydqivpfxzkwyienapyy.supabase.co'
S = requests.Session()
S.headers['Content-Type'] = 'application/json'
DOMAIN = 'staging-test.example.com'
NOTE = 'Test person (staging only)'

# code, name, reports to (code)
PEOPLE = [
    ('md', 'Vikram Deshmukh', None), ('gm', 'Neha Joshi', 'md'),
    ('sales_head', 'Amit Shinde', 'gm'), ('bdm', 'Kunal Mehta', 'sales_head'),
    ('store_manager', 'Pooja Patil', 'sales_head'), ('asst_store_manager', 'Sneha More', 'store_manager'),
    ('field_sales', 'Rahul Patil', 'sales_head'), ('field_sales#2', 'Rohan Pawar', 'sales_head'),
    ('digital_marketer', 'Isha Kapoor', 'gm'), ('social_media', 'Tanvi Rao', 'digital_marketer'),
    ('design_lead', 'Aditi Gokhale', 'gm'), ('product_designer', 'Mihir Shah', 'design_lead'), ('jr_designer', 'Riya Jain', 'design_lead'),
    ('om', 'Sanjay Kale', 'gm'), ('logistics_manager', 'Prakash Jadhav', 'om'), ('dispatch_exec', 'Ganesh Mane', 'logistics_manager'),
    ('helper_loader', 'Sunil Gaikwad', 'dispatch_exec'), ('install_lead', 'Ravi Chavan', 'logistics_manager'), ('installer', 'Ajay Pawar', 'install_lead'),
    ('accountant', 'Meena Iyer', 'gm'), ('cost_accountant', 'Nitin Bhat', 'accountant'), ('admin_exec', 'Kavita Desai', 'accountant'),
    ('ca_readonly', 'CA Sameer Gupta', 'accountant'),
    ('hr_manager', 'Shweta Naik', 'gm'),
    ('purchase_manager', 'Deepak Rane', 'gm'), ('stores_keeper', 'Mahesh Shirke', 'purchase_manager'),
    ('mis_exec', 'Omkar Sawant', 'gm'), ('developer', 'Yash Kulkarni', 'gm'),
    ('factory_manager', 'Rajesh Patwardhan', 'gm'), ('factory_admin', 'Swati Kadam', 'factory_manager'),
    ('production_manager', 'Vinod Thorat', 'factory_manager'), ('production_engineer', 'Akash Deshpande', 'factory_manager'),
    ('qc_supervisor', 'Manoj Salunkhe', 'factory_manager'), ('line_supervisor', 'Santosh Pawar', 'production_manager'),
    ('factory_worker', 'Ramesh Gaikwad', 'line_supervisor'), ('security_guard', 'Balu Shinde', 'factory_admin'),
]
PARTNER_LOGINS = [('partner_owner', 'Nikhil Agarwal', 'dealer'), ('partner_staff', 'Prerna Sethi', 'dealer'), ('architect', 'Ar. Kavita Rao', 'architect')]


def check(r, what):
    if r.status_code >= 300:
        sys.exit(f'{what} failed: HTTP {r.status_code} {r.text[:300]}')
    return r


def rest(method, path, **kw):
    return check(S.request(method, f'{BASE}/rest/v1/{path}', timeout=60, **kw), f'{method} {path.split("?")[0]}')


def auth_users():
    out, page = {}, 1
    while True:
        r = check(S.get(f'{BASE}/auth/v1/admin/users', params={'page': page, 'per_page': 200}, timeout=60), 'list sign-ins').json()
        users = r.get('users', [])
        for u in users:
            out[(u.get('email') or '').lower()] = u['id']
        if len(users) < 200:
            return out
        page += 1


def person(email, name, existing):
    if email in existing:
        uid = existing[email]
        check(S.put(f'{BASE}/auth/v1/admin/users/{uid}', data=json.dumps({'user_metadata': {'full_name': name}}), timeout=60), 'update sign-in')
        return uid
    r = check(S.post(f'{BASE}/auth/v1/admin/users', timeout=60, data=json.dumps({
        'email': email, 'password': secrets.token_urlsafe(24), 'email_confirm': True, 'user_metadata': {'full_name': name}})), 'create sign-in')
    return r.json()['id']


def main():
    roles = {r['code']: r for r in rest('GET', 'role_templates?select=id,code,name,department_code').json()}
    existing = auth_users()
    ids = {}
    for code, name, _ in PEOPLE:
        rc = code.split('#')[0]
        email = f"t.{code.replace('#', '')}@{DOMAIN}"
        ids[code] = person(email, name, existing)
    for code, name, boss in PEOPLE:
        rc = code.split('#')[0]
        r = roles[rc]
        uid = ids[code]
        rest('PATCH', f'profiles?id=eq.{uid}', data=json.dumps({'full_name': name, 'role': 'Employee', 'status': 'Active', 'is_active': True,
             'department': r['department_code'], 'job_title': r['name']}), headers={'Prefer': 'return=minimal'})
        rest('POST', 'user_access?on_conflict=user_id', headers={'Prefer': 'resolution=merge-duplicates,return=minimal'}, data=json.dumps({
            'user_id': uid, 'user_type': 'staff', 'role_template_id': r['id'], 'department_code': r['department_code'],
            'reports_to': ids.get(boss) if boss else None, 'is_active': True, 'notes': NOTE}))
    print(f'staff test people: {len(PEOPLE)}')

    # Sample partners
    brands = {b['code']: b['id'] for b in rest('GET', 'brands?select=id,code').json()}
    def partner(name, kind, ptype, city, pincode):
        found = rest('GET', f'contacts?select=id&name=eq.{urllib.parse.quote(name)}&kind=eq.{kind}').json()
        if found:
            cid = found[0]['id']
        else:
            cid = rest('POST', 'contacts', headers={'Prefer': 'return=representation'}, data=json.dumps({
                'kind': kind, 'is_company': True, 'name': name, 'city': city, 'state': 'Maharashtra', 'pincode': pincode,
                'phone': '+91 90000 00000', 'notes': NOTE})).json()[0]['id']
        rest('POST', 'partner_profiles?on_conflict=contact_id', headers={'Prefer': 'resolution=merge-duplicates,return=minimal'}, data=json.dumps({
            'contact_id': cid, 'partner_type': ptype, 'status': 'active', 'city': city, 'pincode': pincode,
            'credit_days': 30 if ptype == 'dealer' else 0, 'credit_limit': 500000 if ptype == 'dealer' else 0,
            'architect_fee_pct': 5 if ptype == 'architect' else None, 'status_note': NOTE}))
        if ptype != 'architect':
            for b in ('MS', 'UJ'):
                rest('POST', 'partner_brands?on_conflict=partner_id,brand_id', headers={'Prefer': 'resolution=merge-duplicates,return=minimal'},
                     data=json.dumps({'partner_id': cid, 'brand_id': brands[b], 'discount_pct': 50, 'monthly_target': 1500000}))
        return cid
    dealer = partner('Casa Decor', 'partner', 'dealer', 'Nashik', '422005')
    arch = partner('Ar. Kavita Rao Studio', 'architect', 'architect', 'Pune', '411045')
    for code, name, which in PARTNER_LOGINS:
        uid = person(f't.{code}@{DOMAIN}', name, existing)
        rest('PATCH', f'profiles?id=eq.{uid}', data=json.dumps({'full_name': name, 'role': 'Employee', 'department': 'partners',
             'job_title': roles[code]['name']}), headers={'Prefer': 'return=minimal'})
        rest('POST', 'user_access?on_conflict=user_id', headers={'Prefer': 'resolution=merge-duplicates,return=minimal'}, data=json.dumps({
            'user_id': uid, 'user_type': code, 'role_template_id': roles[code]['id'], 'department_code': 'partners',
            'partner_id': dealer if which == 'dealer' else arch, 'is_active': True, 'notes': NOTE}))
        if code == 'partner_staff':
            rest('POST', 'partner_staff_limits?on_conflict=user_id', headers={'Prefer': 'resolution=merge-duplicates,return=minimal'},
                 data=json.dumps({'user_id': uid, 'max_discount_pct': 10}))
    print('sample partners: Casa Decor (dealer, owner + staff login), Ar. Kavita Rao Studio (architect)')

    # Give open imported leads, and their quotes and orders, to the test salespeople
    sellers = [ids[c] for c in ('field_sales', 'field_sales#2', 'bdm', 'store_manager', 'asst_store_manager')]
    leads = rest('GET', 'leads?select=id&owner_id=is.null&archived=eq.false&order=id').json()
    for i, l in enumerate(leads):
        rest('PATCH', f'leads?id=eq.{l["id"]}', data=json.dumps({'owner_id': sellers[i % len(sellers)]}), headers={'Prefer': 'return=minimal'})
    owners = {l['id']: l['owner_id'] for l in rest('GET', 'leads?select=id,owner_id&owner_id=not.is.null').json()}
    quotes = rest('GET', 'quotes?select=id,lead_id&salesperson_id=is.null&lead_id=not.is.null').json()
    n_q = 0
    for q in quotes:
        if owners.get(q['lead_id']):
            rest('PATCH', f'quotes?id=eq.{q["id"]}', data=json.dumps({'salesperson_id': owners[q['lead_id']]}), headers={'Prefer': 'return=minimal'}); n_q += 1
    qs = {q['id']: q['salesperson_id'] for q in rest('GET', 'quotes?select=id,salesperson_id&salesperson_id=not.is.null').json()}
    orders = rest('GET', 'orders?select=id,quote_id&salesperson_id=is.null').json()
    n_o = 0
    for o in orders:
        sp = qs.get(o.get('quote_id')) or sellers[n_o % len(sellers)]
        rest('PATCH', f'orders?id=eq.{o["id"]}', data=json.dumps({'salesperson_id': sp}), headers={'Prefer': 'return=minimal'}); n_o += 1
    print(f'given to test salespeople: {len(leads)} open leads, {n_q} quotes, {n_o} orders')

    rest('PATCH', 'os_feature_flags?key=neq.__none__', data=json.dumps({'enabled': True}), headers={'Prefer': 'return=minimal'})
    rest('PATCH', 'os_settings?key=eq.devices.required', data=json.dumps({'value': False}), headers={'Prefer': 'return=minimal'})
    print('every module switched on; "approved devices only" switched off')


if __name__ == '__main__':
    main()
