// The 7 pm run (Vercel cron, 13:30 UTC): sends each salesperson "Tomorrow's plan" with their follow-ups, visits
// and collaborator meetings. Authorization: Bearer <CRON_SECRET>.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';

export const dynamic = 'force-dynamic';
export const maxDuration = 60;

async function handle(req: NextRequest) {
  const secret = process.env.CRON_SECRET || '';
  if (!secret || req.headers.get('authorization') !== `Bearer ${secret}`) return NextResponse.json({ error: 'Unauthorized' }, { status: 401 });
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'Server is missing Supabase settings' }, { status: 500 });
  const { data, error } = await db.rpc('os_evening_plan_sweep');
  if (error) return NextResponse.json({ error: error.message }, { status: 500 });
  return NextResponse.json({ ok: true, sent: data });
}
export const GET = handle;
export const POST = handle;
