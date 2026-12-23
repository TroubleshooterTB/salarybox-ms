import sys, re
S, R = sys.argv[1], sys.argv[2]
def lst(f): return [l.strip() for l in open(f'{S}/livesql/{f}') if l.strip()]
def arr(xs): return "array[" + ",".join("'" + x.replace("'", "''") + "'" for x in xs) + "]"
rel, fn, pol, trg = lst('exp_rel.txt'), lst('exp_fn.txt'), lst('exp_pol.txt'), lst('exp_trg.txt')
pw = open(f'{R}/supabase/migrations/20261228120000_plain_words.sql').read()
pw = pw.replace('create temporary table plain_phrases (ord int, old text, new text) on commit drop;',
                'drop table if exists public.os_tmp_plain_phrases;\ncreate table public.os_tmp_plain_phrases (ord int, old text, new text);')
pw = pw.replace('plain_phrases', 'os_tmp_plain_phrases').replace('os_tmp_os_tmp_plain_phrases', 'os_tmp_plain_phrases')
pw = pw.rstrip() + '\n\ndrop table if exists public.os_tmp_plain_phrases;\n'
olds = re.findall(r"^\s*\(\s*\d+,\s*'((?:[^']|'')*)'", pw, re.M)
likes = arr(['%' + o.replace("''", "'") + '%' for o in olds if len(o) > 12][:20])
out = f"""-- STEP 04b · finishes step 04 and checks steps 01-04. Safe to run more than once.
-- Part 1 redoes the plain-words text tidy-up that the SQL Editor skipped (wording in OS messages only).
-- Part 2 (read-only) lists anything from steps 01-04 that is missing on live. Expected: "All present".

{pw}
-- Part 2: read-only check
with rel(x) as (select unnest({arr(rel)})),
fn(x) as (select unnest({arr(fn)})),
pol(x) as (select unnest({arr(pol)})),
trg(x) as (select unnest({arr(trg)})),
missing as (
  select 'table/view' k, x from rel where not exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relkind::text || ':' || c.relname = rel.x)
  union all select 'function', x from fn where not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = fn.x)
  union all select 'access rule', x from pol where not exists (select 1 from pg_policies where schemaname || '.' || tablename || ':' || policyname = pol.x)
  union all select 'trigger', x from trg where not exists (select 1 from pg_trigger where not tgisinternal and tgrelid::regclass::text || ':' || tgname = trg.x)
)
select k as kind, x as name from missing
union all select 'OK', 'All present: {len(rel)} tables/views, {len(fn)} functions, {len(pol)} access rules, {len(trg)} triggers' where not exists (select 1 from missing)
union all select 'Old wording left in OS functions (expect 0)', count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname like 'os\\_%' and pg_get_functiondef(p.oid) like any ({likes})
union all select 'Recorded changes (expect 18)', count(*)::text from supabase_migrations.schema_migrations
order by 1, 2;
"""
open(f'{R}/supabase/live/04b_finish_step_04_and_check.sql', 'w').write(out)
print(len(olds), 'phrases')
