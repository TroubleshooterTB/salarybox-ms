// The voice note of a quote request. POST (form: id, file, seconds) by the person who asked; GET ?id= gives a short-lived
// link to play it, to anyone who can see the request. The file sits in the private os-files bucket.
import { NextRequest, NextResponse } from 'next/server';
import { serviceDb } from '@/lib/server/leadExtract';
import { briefFor } from '@/lib/server/quoteBrief';

export const dynamic = 'force-dynamic';
export const maxDuration = 60;
const tokenOf = (req: NextRequest) => (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');

export async function POST(req: NextRequest) {
  const token = tokenOf(req);
  if (!token) return NextResponse.json({ error: 'Sign in first' }, { status: 401 });
  const db = serviceDb();
  if (!db) return NextResponse.json({ error: 'Voice notes are not switched on yet' }, { status: 503 });
  const form = await req.formData().catch(() => null);
  const id = String(form?.get('id') || '');
  const file = form?.get('file');
  const seconds = Math.round(Number(form?.get('seconds') || 0)) || null;
  if (!/^[0-9a-f-]{36}$/.test(id) || !(file instanceof Blob) || file.size === 0) return NextResponse.json({ error: 'Bad request' }, { status: 400 });
  if (file.size > 15 * 1024 * 1024) return NextResponse.json({ error: 'The voice note is too long. Keep it under 10 minutes.' }, { status: 400 });
  const b = await briefFor(token, id);
  if (!b || !b.is_asker) return NextResponse.json({ error: 'Only the person who asked can add the voice note' }, { status: 403 });
  const type = (file.type || 'audio/webm').split(';')[0];
  const ext = type.includes('mp4') || type.includes('aac') ? 'm4a' : type.includes('ogg') ? 'ogg' : 'webm';
  const path = `quote-briefs/${id}/voice-${Date.now()}.${ext}`;
  const up = await db.storage.from('os-files').upload(path, file, { contentType: type, upsert: false });
  if (up.error) return NextResponse.json({ error: 'Could not keep the voice note. Try again.' }, { status: 502 });
  const { error } = await db.from('quote_briefs').update({ voice_path: path, voice_seconds: seconds }).eq('id', id);
  if (error) return NextResponse.json({ error: 'Could not keep the voice note. Try again.' }, { status: 502 });
  return NextResponse.json({ ok: true });
}

export async function GET(req: NextRequest) {
  const token = tokenOf(req);
  const id = req.nextUrl.searchParams.get('id') || '';
  if (!token) return NextResponse.json({ error: 'Sign in first' }, { status: 401 });
  const db = serviceDb();
  if (!db || !/^[0-9a-f-]{36}$/.test(id)) return NextResponse.json({ error: 'Not found' }, { status: 404 });
  const b = await briefFor(token, id);
  if (!b) return NextResponse.json({ error: 'Not found' }, { status: 404 });
  const { data } = await db.from('quote_briefs').select('voice_path').eq('id', id).maybeSingle();
  const path = (data as { voice_path: string | null } | null)?.voice_path;
  if (!path) return NextResponse.json({ error: 'No voice note' }, { status: 404 });
  const s = await db.storage.from('os-files').createSignedUrl(path, 600);
  if (s.error || !s.data) return NextResponse.json({ error: 'Could not open the voice note' }, { status: 502 });
  return NextResponse.json({ url: s.data.signedUrl });
}
