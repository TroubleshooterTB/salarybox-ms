// Try as a person (staging only): the Super Admin opens the app signed in as someone else, to see exactly what that
// person sees. The browser keeps the Super Admin's own sign-in and returns to it with "Back to my account".
// Two locks: the server setting OS_TRY_AS=1 must be on, and the database must be the staging project. Live refuses.
//   GET                      → the people the Super Admin can try as
//   POST { user_id }         → a one-time sign-in code for that person
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';

export const dynamic = 'force-dynamic';

const STAGING_REF = 'yydqivpfxzkwyienapyy';

function allowed(): boolean {
  const url = process.env.SUPABASE_URL || process.env.NEXT_PUBLIC_SUPABASE_URL || '';
  return process.env.OS_TRY_AS === '1' && url.includes(`${STAGING_REF}.supabase.co`);
}

async function superAdmin(req: NextRequest) {
  const token = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
  const db = serviceDb();
  if (!token || !db) return { db: null, me: null };
  const { data } = await db.auth.getUser(token);
  if (!data?.user) return { db, me: null };
  const { data: p } = await db.from('profiles').select('id, role').eq('id', data.user.id).maybeSingle();
  return { db, me: p?.role === 'Super Admin' ? data.user.id : null };
}

export async function GET(req: NextRequest) {
  if (!allowed()) return NextResponse.json({ error: 'Try as a person works on the staging site only' }, { status: 403 });
  const { db, me } = await superAdmin(req);
  if (!db || !me) return NextResponse.json({ error: 'Only the Super Admin can do this' }, { status: 403 });
  const [{ data: people }, { data: access }, { data: roles }] = await Promise.all([
    db.from('profiles').select('id, full_name, role, department, branch').neq('id', me).order('full_name'),
    db.from('user_access').select('user_id, user_type, role_template_id, department_code, is_active, notes'),
    db.from('role_templates').select('id, code, name, department_code'),
  ]);
  const ua = new Map((access || []).map((a) => [a.user_id, a]));
  const rt = new Map((roles || []).map((r) => [r.id, r]));
  const list = (people || []).map((p) => {
    const a = ua.get(p.id); const r = a?.role_template_id ? rt.get(a.role_template_id) : undefined;
    return { id: p.id, name: p.full_name, role: r?.name || p.role || '', role_code: r?.code || '', department: a?.department_code || r?.department_code || p.department || '',
      user_type: a?.user_type || 'staff', active: a ? a.is_active : true, test: (a?.notes || '').startsWith('Test person') };
  });
  return NextResponse.json({ people: list });
}

export async function POST(req: NextRequest) {
  if (!allowed()) return NextResponse.json({ error: 'Try as a person works on the staging site only' }, { status: 403 });
  const { db, me } = await superAdmin(req);
  if (!db || !me) return NextResponse.json({ error: 'Only the Super Admin can do this' }, { status: 403 });
  let userId = '';
  try { userId = String((await req.json())?.user_id || ''); } catch { /* empty */ }
  if (!userId || userId === me) return NextResponse.json({ error: 'Pick someone else' }, { status: 400 });
  const { data: u } = await db.auth.admin.getUserById(userId);
  const email = u?.user?.email;
  if (!email) return NextResponse.json({ error: 'This person has no email sign-in' }, { status: 400 });
  const { data, error } = await db.auth.admin.generateLink({ type: 'magiclink', email });
  if (error || !data?.properties?.hashed_token) return NextResponse.json({ error: error?.message || 'Could not sign in as this person' }, { status: 500 });
  await db.from('os_audit_log').insert({ actor: me, table_name: 'try_as', record_id: userId, action: 'INSERT',
    reason: 'Super Admin opened the staging app as this person' }).then(() => null, () => null);
  return NextResponse.json({ token_hash: data.properties.hashed_token, email });
}
