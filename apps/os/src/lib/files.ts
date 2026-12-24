'use client';

// Minimal Stroke OS files: private storage with short-lived signed links, and record attachments.
//
// Attachments upload in three steps so the database decides who may add files to which record:
//   os_attachment_begin (checks access, reserves a path) → upload to that path → os_attachment_commit.

import { useEffect, useState } from 'react';
import { supabase } from './supabase';

const cache = new Map<string, { url: string; until: number }>();
const key = (bucket: string, path: string) => `${bucket}/${path}`;

/** Signed links for many private files at once (one request per 100), cached until shortly before they expire. */
export async function signedUrls(bucket: string, paths: string[], seconds = 3600, problems?: string[]): Promise<Record<string, string>> {
  const now = Date.now();
  const out: Record<string, string> = {};
  const missing: string[] = [];
  for (const p of new Set(paths.filter(Boolean))) {
    const c = cache.get(key(bucket, p));
    if (c && c.until > now) out[p] = c.url;
    else missing.push(p);
  }
  for (let i = 0; i < missing.length; i += 100) {
    const chunk = missing.slice(i, i + 100);
    const { data, error } = await supabase.storage.from(bucket).createSignedUrls(chunk, seconds);
    if (error) problems?.push(error.message);
    for (const d of data || []) {
      if (d.error) problems?.push(`${d.path}: ${d.error}`);
      if (d.signedUrl && d.path) {
        out[d.path] = d.signedUrl;
        cache.set(key(bucket, d.path), { url: d.signedUrl, until: now + (seconds - 120) * 1000 });
      }
    }
  }
  // Catalogue photos the browser could not get links for: ask the OS server, which checks catalogue access itself
  const left = bucket === 'os-catalogue' ? missing.filter((p) => !out[p]) : [];
  if (left.length) {
    try {
      const token = (await supabase.auth.getSession()).data.session?.access_token;
      for (let i = 0; token && i < left.length; i += 200) {
        const r = await fetch('/api/photos/sign', { method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` }, body: JSON.stringify({ paths: left.slice(i, i + 200) }) });
        if (!r.ok) { problems?.push(`photo links: ${r.status}`); break; }
        const j = await r.json() as { urls: Record<string, string> };
        for (const [p, u] of Object.entries(j.urls || {})) { out[p] = u; cache.set(key(bucket, p), { url: u, until: now + (seconds - 120) * 1000 }); }
      }
    } catch { /* offline: placeholders stay */ }
  }
  return out;
}

/** React hook: signed links for the given paths (re-fetched when the list changes). */
export function useSignedUrls(bucket: string, paths: (string | null | undefined)[]): Record<string, string> {
  const list = paths.filter((p): p is string => !!p);
  const sig = list.join('|');
  const [urls, setUrls] = useState<Record<string, string>>({});
  useEffect(() => {
    let alive = true;
    if (!list.length) { setUrls({}); return; }
    signedUrls(bucket, list).then((u) => { if (alive) setUrls(u); });
    return () => { alive = false; };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [bucket, sig]);
  return urls;
}

/** Like useSignedUrls, and also says why pictures could not be opened (shown on print pages so problems can be reported). */
export function useSignedUrlsChecked(bucket: string, paths: (string | null | undefined)[]): { urls: Record<string, string>; problems: string[] } {
  const list = paths.filter((p): p is string => !!p);
  const sig = list.join('|');
  const [state, setState] = useState<{ urls: Record<string, string>; problems: string[] }>({ urls: {}, problems: [] });
  useEffect(() => {
    let alive = true;
    if (!list.length) { setState({ urls: {}, problems: [] }); return; }
    const problems: string[] = [];
    signedUrls(bucket, list, 3600, problems)
      .then((urls) => { if (alive) setState({ urls, problems }); })
      .catch((e) => { if (alive) setState({ urls: {}, problems: [String(e?.message || e)] }); });
    return () => { alive = false; };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [bucket, sig]);
  return state;
}

/** Shrink photos before upload (longest side 2000 px, WebP). Other files are returned unchanged. */
export async function compressImage(file: File, maxSide = 2000, quality = 0.82): Promise<File> {
  if (!file.type.startsWith('image/') || file.type === 'image/svg+xml' || file.type === 'image/gif') return file;
  try {
    const bmp = await createImageBitmap(file);
    const scale = Math.min(1, maxSide / Math.max(bmp.width, bmp.height));
    if (scale === 1 && file.size < 600_000) return file;
    const canvas = document.createElement('canvas');
    canvas.width = Math.round(bmp.width * scale);
    canvas.height = Math.round(bmp.height * scale);
    canvas.getContext('2d')!.drawImage(bmp, 0, 0, canvas.width, canvas.height);
    const blob: Blob | null = await new Promise((r) => canvas.toBlob(r, 'image/webp', quality));
    if (!blob || blob.size >= file.size) return file;
    return new File([blob], file.name.replace(/\.[^.]+$/, '') + '.webp', { type: 'image/webp' });
  } catch {
    return file;
  }
}

export interface Attachment {
  id: string; entity_type: string; entity_id: string; bucket: string; path: string; filename: string;
  mime_type: string | null; size_bytes: number | null; label: string | null; version: number;
  supersedes_id: string | null; status: string; uploaded_by: string | null; created_at: string;
}

/** Add a file to a record. Pass `supersedes` to upload a new version of an existing file. */
export async function uploadAttachment(entityType: string, entityId: string, original: File,
  opts: { label?: string; supersedes?: string } = {}): Promise<Attachment> {
  const file = await compressImage(original);
  const { data: reserved, error } = await supabase.rpc('os_attachment_begin', {
    p_entity_type: entityType, p_entity_id: entityId, p_filename: file.name, p_mime: file.type || null,
    p_size: file.size, p_label: opts.label ?? null, p_supersedes: opts.supersedes ?? null,
  });
  if (error) throw error;
  const a = reserved as Attachment;
  const up = await supabase.storage.from(a.bucket).upload(a.path, file, { contentType: file.type || undefined });
  if (up.error) throw up.error;
  const { data: done, error: e2 } = await supabase.rpc('os_attachment_commit', { p_id: a.id });
  if (e2) throw e2;
  return done as Attachment;
}

/** Latest version of each file on a record (older versions are kept and reachable through supersedes_id). */
export async function listAttachments(entityType: string, entityId: string): Promise<Attachment[]> {
  const { data, error } = await supabase.from('attachments').select('*')
    .eq('entity_type', entityType).eq('entity_id', entityId).eq('status', 'ready')
    .order('created_at', { ascending: false });
  if (error) throw error;
  const rows = (data || []) as Attachment[];
  const replaced = new Set(rows.map((r) => r.supersedes_id).filter(Boolean));
  return rows.filter((r) => !replaced.has(r.id));
}

export async function openAttachment(a: Attachment) {
  const urls = await signedUrls(a.bucket, [a.path], 300);
  if (urls[a.path]) window.open(urls[a.path], '_blank', 'noopener');
}

export async function removeAttachment(id: string) {
  const { error } = await supabase.rpc('os_attachment_remove', { p_id: id });
  if (error) throw error;
}
