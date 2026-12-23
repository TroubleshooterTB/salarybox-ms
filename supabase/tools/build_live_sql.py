# Builds supabase/live/*.sql: a read-only check, the OS migrations in parts (each all-or-nothing), and a read-only result check.
# Run: python3 -I supabase/tools/build_live_sql.py <repo root>
import os, re, sys
root = sys.argv[1]
mig = os.path.join(root, 'supabase/migrations'); out = os.path.join(root, 'supabase/live')
os.makedirs(out, exist_ok=True)
for f in os.listdir(out):
    if f.endswith('.sql') and '_short' not in f: os.remove(os.path.join(out, f))
files = sorted(os.listdir(mig))
already, os_files = files[:4], files[4:]
assert all(f.startswith('202612201') for f in already), already
names, policies, buckets = set(), set(), set()
for f in os_files:
    s = open(os.path.join(mig, f)).read()
    for m in re.finditer(r'create\s+(?:or\s+replace\s+)?(function|view|materialized\s+view|type|table|sequence)\s+(?:if\s+not\s+exists\s+)?public\.([a-z0-9_]+)', s, re.I):
        kind = m.group(1).lower().split()[-1]; names.add((kind, m.group(2).lower()))
    for m in re.finditer(r'create\s+policy\s+"([^"]+)"\s+on\s+storage\.objects', s, re.I): policies.add(m.group(1))
    for m in re.finditer(r"insert\s+into\s+storage\.buckets\s*\([^)]*\)\s*values\s*\(\s*'([^']+)'", s, re.I): buckets.add(m.group(1))
    for m in re.finditer(r"\(\s*'(os-[a-z-]+)',\s*'os-", s): buckets.add(m.group(1))
def q(x): return "'" + x.replace("'", "''") + "'"
# Names that exist on live because an OS file also creates them only after an earlier OS file did are fine; what matters is
# whether a name exists on live BEFORE step 01. Tables/views/functions/types:
vals = ',\n    '.join(f'({q(k)}, {q(n)})' for k, n in sorted(names))
check = f"""-- STEP 00 · READ-ONLY CHECK. Changes nothing. Run it in the LIVE project's SQL Editor and send me the result (Export → CSV, or a screenshot).
-- It says whether anything Minimal Stroke OS would add already has the same name on live (it must be none),
-- and whether the SalaryBox tables are all there.
with os_names(kind, name) as (values
    {vals}
),
clash as (
  select o.kind, o.name from os_names o
  where (o.kind in ('table','view','sequence') and exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relname = o.name))
     or (o.kind = 'function' and exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = o.name))
     or (o.kind = 'type' and exists (select 1 from pg_type t join pg_namespace n on n.oid = t.typnamespace where n.nspname = 'public' and t.typname = o.name))
),
pol as (select policyname from pg_policies where schemaname = 'storage' and tablename = 'objects'
        and policyname in ({', '.join(q(p) for p in sorted(policies))})),
bkt as (select id from storage.buckets where id in ({', '.join(q(b) for b in sorted(buckets)) or "''"}))
select 'Names already on live (must be 0)' as check_item, (select count(*) from clash)::text as result,
       coalesce((select string_agg(kind || ' ' || name, ', ' order by name) from (select * from clash limit 40) x), '') as details
union all select 'File-store rules already on live (must be 0)', (select count(*) from pol)::text, coalesce((select string_agg(policyname, ', ') from pol), '')
union all select 'File stores already on live (must be 0)', (select count(*) from bkt)::text, coalesce((select string_agg(id, ', ') from bkt), '')
union all select 'SalaryBox tables present (expect 35)', (select count(*) from pg_tables where schemaname = 'public' and tablename in
       ('attendance','attendance_corrections','audit_logs','branches','company_settings','date_notes','employee_notes','engine_state','field_expenses',
        'field_visit_logs','field_visits','franchise_leads','holiday_requests','holidays','leave_balances','leave_quotas','leave_quotas_backup_20261212_v3',
        'leave_requests','leaves','loan_schedules','loans','manual_punch_requests','manufacturing_orders','notifications','odoo_settings',
        'password_reset_requests','payroll_adjustments','payroll_lockdown','payroll_runs','profile_update_requests','profiles','punch_override_requests',
        'qc_logs','reimbursements','user_odoo_settings'))::text, ''
union all select 'People (logins) on live', (select count(*) from public.profiles)::text, ''
union all select 'Extensions', '', (select string_agg(extname, ', ' order by extname) from pg_extension)
union all select 'Database version', '', version();
"""
open(os.path.join(out, '00_check_live_read_only.sql'), 'w').write(check)
# Parts, about 260 KB each, never splitting a file.
parts, cur, size = [], [], 0
for f in os_files:
    n = os.path.getsize(os.path.join(mig, f))
    if cur and size + n > 260_000: parts.append(cur); cur, size = [], 0
    cur.append(f); size += n
parts.append(cur)
hdr = """create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text);
"""
total = len(parts)
for i, p in enumerate(parts, 1):
    body = [f"-- STEP {i:02d} of {total:02d} · adds Minimal Stroke OS tables (new tables only; SalaryBox tables are not changed).",
            "-- Paste ALL of this file into a NEW query in the LIVE SQL Editor and press Run. It is all-or-nothing: if anything fails,",
            "-- nothing from this step stays. Then run the next step. Files: " + ', '.join(p), "", "begin;", "", hdr]
    if i == 1:
        body.append("-- The four files that describe live as it already is: recorded as present, not run.")
        for a in already:
            body.append(f"insert into supabase_migrations.schema_migrations (version, name) values ({q(a[:14])}, {q(a[15:-4])}) on conflict (version) do nothing;")
        body.append("")
    for f in p:
        v, name = f[:14], f[15:-4]
        s = open(os.path.join(mig, f)).read()
        if 'create temporary table plain_phrases' in s:
            # The SQL Editor may save each statement on its own, so a temp table "on commit drop" vanishes at once.
            # Use a normal scratch table here and remove it at the end of the file.
            s = s.replace('create temporary table plain_phrases (ord int, old text, new text) on commit drop;',
                          'drop table if exists public.os_tmp_plain_phrases;\ncreate table public.os_tmp_plain_phrases (ord int, old text, new text);')
            s = s.replace('plain_phrases', 'os_tmp_plain_phrases').replace('os_tmp_os_tmp_plain_phrases', 'os_tmp_plain_phrases')
            s = s.rstrip() + '\n\ndrop table if exists public.os_tmp_plain_phrases;\n'
        body += [f"-- ═════ {f} ═════",
                 f"do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = {q(v)}) then raise exception 'Step already run: {f} is on live. Stop and tell Claude.'; end if; end $guard$;",
                 s.rstrip(), "",
                 f"insert into supabase_migrations.schema_migrations (version, name) values ({q(v)}, {q(name)});", ""]
    body += ["commit;", f"select 'Step {i:02d} of {total:02d} done' as result;", ""]
    open(os.path.join(out, f'{i:02d}_add_os_tables_part_{i}_of_{total}.sql'), 'w').write('\n'.join(body))
verify = f"""-- STEP {total+1:02d} · READ-ONLY RESULT CHECK. Changes nothing. Send me the result.
select 'OS changes recorded (expect {len(os_files)})' as check_item,
       (select count(*) from supabase_migrations.schema_migrations where version > '20261220130000')::text as result
union all select 'Newest recorded', (select max(version) from supabase_migrations.schema_migrations)
union all select 'SalaryBox people unchanged', (select count(*) from public.profiles)::text
union all select 'OS alerts copy into SalaryBox bell (expect false)', (select value::text from public.os_settings where key = 'notify.salarybox_bell')
union all select 'OS feature switches on (expect 0)', (select count(*) from public.os_feature_flags where enabled)::text;
"""
open(os.path.join(out, f'{total+1:02d}_check_result_read_only.sql'), 'w').write(verify)
print(total, 'parts;', len(names), 'names;', len(policies), 'policies;', sorted(buckets))
