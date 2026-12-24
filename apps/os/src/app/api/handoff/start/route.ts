// "Open Minimal Stroke OS" from SalaryBox, step 1 of 2.
//   POST /api/handoff/start   Authorization: Bearer <the person's current SalaryBox sign-in>
//   -> { code }   a one-time code that works once, within 60 seconds, at /handoff#code=<code>
// Only SalaryBox's own address may call it (HANDOFF_ORIGINS adds others, comma separated). The sign-in is checked
// with Supabase, the person must have Minimal Stroke OS access, and only a hash of the code is kept.
// Server settings: SUPABASE_SERVICE_ROLE_KEY.
import { NextRequest, NextResponse } from 'next/server';
import { createHash, randomBytes } from 'crypto';
import { serviceDb } from '@/lib/server/leadExtract';

export const dynamic = 'force-dynamic';

const ORIGINS = ['https://salarybox-ms.vercel.app', ...(process.env.HANDOFF_ORIGINS || '').split(',').map((s) => s.trim()).filter(Boolean)];
// SalaryBox previews of our own Vercel team, so a change can be tried before it reaches staff
const PREVIEW = /^https:\/\/salarybox-ms-[a-z0-9-]+-troubleshootertbs-projects\.vercel\.app$/;
const allowed = (o: string) => ORIGINS.includes(o) || PREVIEW.test(o);
function cors(req: NextRequest) {
  const o = req.headers.get('origin') || '';
  return {
    'Access-Control-Allow-Origin': allowed(o) ? o : ORIGINS[0],
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Access-Control-Allow-Headers': 'authorization, content-type',
    'Access-Control-Max-Age': '600',
    Vary: 'Origin',
    'Cache-Control': 'no-store',
  };
}
const fail = (req: NextRequest, status: number, error: string) => NextResponse.json({ error }, { status, headers: cors(req) });

export async function OPTIONS(req: NextRequest) {
  return new NextResponse(null, { status: 204, headers: cors(req) });
}

export async function POST(req: NextRequest) {
  const origin = req.headers.get('origin');
  if (origin && !allowed(origin)) return fail(req, 403, 'Not allowed from this site');
  const token = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '').trim();
  if (!token || token.length > 4000) return fail(req, 401, 'Sign in to SalaryBox first');
  const db = serviceDb();
  if (!db) return fail(req, 500, 'Not set up');

  const { data: u, error } = await db.auth.getUser(token);
  if (error || !u?.user) return fail(req, 401, 'Your SalaryBox sign-in has ended. Sign in again.');
  const uid = u.user.id;

  // Minimal Stroke OS access: an active role, or the Super Admin
  const [{ data: ua }, { data: sa }] = await Promise.all([
    db.from('user_access').select('is_active, user_type').eq('user_id', uid).maybeSingle(),
    db.rpc('is_super_admin', { uid }),
  ]);
  const staff = ua && ua.is_active && ua.user_type === 'staff';
  if (!staff && !sa) return fail(req, 403, 'You do not have Minimal Stroke OS access yet. Ask the GM.');

  // At most 10 codes per person in 10 minutes
  const since = new Date(Date.now() - 10 * 60_000).toISOString();
  const { count } = await db.from('os_login_handoffs').select('id', { count: 'exact', head: true }).eq('user_id', uid).gte('created_at', since);
  if ((count || 0) >= 10) return fail(req, 429, 'Too many tries. Wait a few minutes.');

  const code = randomBytes(32).toString('base64url');
  const { error: e2 } = await db.from('os_login_handoffs').insert({
    user_id: uid,
    code_hash: createHash('sha256').update(code).digest('hex'),
    expires_at: new Date(Date.now() + 60_000).toISOString(),
    user_agent: (req.headers.get('user-agent') || '').slice(0, 300),
  });
  if (e2) return fail(req, 500, 'Could not start. Try again.');
  return NextResponse.json({ code }, { headers: cors(req) });
}
