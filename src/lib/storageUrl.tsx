'use client';

// Photos and voice notes are stored as Supabase Storage links. Once the photo buckets are private, those links
// no longer open on their own, so everything that shows one asks for a short-lived signed link first.
// Works before and after the buckets go private, and leaves non-storage links unchanged.

import { useEffect, useState, type AnchorHTMLAttributes, type ImgHTMLAttributes } from 'react';
import { supabase } from './supabase';

const DEFAULT_TTL = 60 * 60; // 1 hour
const cache = new Map<string, { url: string; expires: number }>();
const queue = new Map<string, { bucket: string; path: string; ttl: number; waiters: ((u: string) => void)[] }>();
let flushTimer: ReturnType<typeof setTimeout> | null = null;

/** Bucket and path of a Supabase Storage link, or null if the link is not one. */
export function parseStorageUrl(url: string): { bucket: string; path: string } | null {
  const m = /\/storage\/v1\/object\/(?:public|sign|authenticated)\/([^/]+)\/([^?#]+)/.exec(url || '');
  if (!m) return null;
  try {
    return { bucket: m[1], path: decodeURIComponent(m[2]) };
  } catch {
    return { bucket: m[1], path: m[2] };
  }
}

async function flush() {
  flushTimer = null;
  const jobs = Array.from(queue.entries());
  queue.clear();
  const groups = new Map<string, typeof jobs>();
  for (const job of jobs) {
    const key = `${job[1].bucket}|${job[1].ttl}`;
    groups.set(key, [...(groups.get(key) || []), job]);
  }
  await Promise.all(Array.from(groups.values()).map(async (group) => {
    const { bucket, ttl } = group[0][1];
    let signed: { path: string | null; signedUrl: string | null; error: string | null }[] = [];
    try {
      const { data } = await supabase.storage.from(bucket).createSignedUrls(group.map(([, j]) => j.path), ttl);
      signed = (data as any) || [];
    } catch { /* fall back to the stored link */ }
    for (const [original, job] of group) {
      const hit = signed.find((s) => s.path === job.path && s.signedUrl);
      const url = hit?.signedUrl || original;
      if (hit?.signedUrl) cache.set(`${original}|${ttl}`, { url, expires: Date.now() + (ttl - 60) * 1000 });
      job.waiters.forEach((w) => w(url));
    }
  }));
}

/** A link that opens for the logged-in user. Requests made at the same moment are sent together. */
export function getSignedUrl(url: string | null | undefined, ttl = DEFAULT_TTL): Promise<string> {
  if (!url) return Promise.resolve('');
  const parsed = parseStorageUrl(url);
  if (!parsed) return Promise.resolve(url);
  const cached = cache.get(`${url}|${ttl}`);
  if (cached && cached.expires > Date.now()) return Promise.resolve(cached.url);
  return new Promise((resolve) => {
    const job = queue.get(url);
    if (job && job.ttl === ttl) job.waiters.push(resolve);
    else queue.set(url, { ...parsed, ttl, waiters: [resolve] });
    if (!flushTimer) flushTimer = setTimeout(flush, 0);
  });
}

/** Signs many links at once; returns original link → signed link. */
export async function getSignedUrls(urls: (string | null | undefined)[], ttl = DEFAULT_TTL): Promise<Map<string, string>> {
  const unique = Array.from(new Set(urls.filter(Boolean) as string[]));
  const signed = await Promise.all(unique.map((u) => getSignedUrl(u, ttl)));
  return new Map(unique.map((u, i) => [u, signed[i]]));
}

export function useSignedUrl(url: string | null | undefined, ttl = DEFAULT_TTL): string {
  const [signed, setSigned] = useState('');
  useEffect(() => {
    let alive = true;
    setSigned('');
    getSignedUrl(url, ttl).then((u) => { if (alive) setSigned(u); });
    return () => { alive = false; };
  }, [url, ttl]);
  return signed;
}

/** <img> for a stored photo. */
export function StorageImg({ src, ...rest }: ImgHTMLAttributes<HTMLImageElement> & { src?: string | null }) {
  const signed = useSignedUrl(src);
  if (!signed) return <span className={rest.className} style={{ display: 'inline-block', background: '#e2e8f0' }} />;
  // eslint-disable-next-line @next/next/no-img-element, jsx-a11y/alt-text
  return <img src={signed} {...rest} />;
}

/** <a> that opens a stored photo. */
export function StorageLink({ href, children, ...rest }: AnchorHTMLAttributes<HTMLAnchorElement> & { href?: string | null }) {
  const signed = useSignedUrl(href);
  return <a href={signed || undefined} {...rest}>{children}</a>;
}

/** Opens a stored file in a new tab (opens the tab first so pop-up blockers allow it). */
export async function openStorageUrl(url: string) {
  const win = typeof window !== 'undefined' ? window.open('', '_blank') : null;
  const signed = await getSignedUrl(url);
  if (win) win.location.href = signed;
  else window.open(signed, '_blank');
}

/** Plays a stored voice note. */
export async function playStorageAudio(url: string) {
  const signed = await getSignedUrl(url);
  await new Audio(signed).play();
}
