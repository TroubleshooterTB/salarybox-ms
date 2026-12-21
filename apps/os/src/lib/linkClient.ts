// Browser helpers for the no-login link pages (/c customer, /j contractor job): post an action, upload a file.
import { compressImage } from '@/lib/files';

export async function linkPost(token: string, body: Record<string, unknown>): Promise<{ error?: string; report_id?: string; [k: string]: unknown }> {
  const r = await fetch(`/api/link/${token}`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });
  const j = await r.json().catch(() => ({}));
  return r.ok ? j : { error: j.error || 'Something went wrong. Please try again.' };
}

/** Upload one file to the link's record; returns an error text or null. */
export async function linkUpload(token: string, kind: string, original: File, ref?: string): Promise<string | null> {
  const file = original.type.startsWith('image/') ? await compressImage(original) : original;
  const b = await linkPost(token, { action: 'file_begin', kind, filename: file.name, mime: file.type, size: file.size, ref });
  if (b.error) return b.error;
  const put = await fetch(String(b.signedUrl), { method: 'PUT', headers: { 'content-type': file.type, 'x-upsert': 'false' }, body: file });
  if (!put.ok) return 'Upload failed. Please try again.';
  const d = await linkPost(token, { action: 'file_done', id: b.id });
  return d.error || null;
}
