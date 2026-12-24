'use client';

// A product's photo wherever a product is named. Order of preference:
//   the line's own picture (os-files) → the product's catalogue photo (os-catalogue) → a catalogue product with the
//   same name (for names without a product link, such as the factory sheet's items) → a quiet placeholder.
// Signed links are fetched in batches: every photo on a page asks in the same moment, so a list of 50 makes one request.
import { useEffect, useState } from 'react';
import { ImageOff } from 'lucide-react';
import { signedUrls } from '@/lib/files';
import { supabase } from '@/lib/supabase';

type Want = { bucket: string; path: string; done: (url: string | null) => void };
let queue: Want[] = [];
let timer: ReturnType<typeof setTimeout> | null = null;
function flush() {
  const q = queue; queue = []; timer = null;
  const by = new Map<string, Want[]>();
  for (const w of q) by.set(w.bucket, [...(by.get(w.bucket) || []), w]);
  for (const [bucket, ws] of by) {
    signedUrls(bucket, ws.map((w) => w.path)).then((u) => ws.forEach((w) => w.done(u[w.path] || null)))
      .catch(() => ws.forEach((w) => w.done(null)));
  }
}
function want(bucket: string, path: string): Promise<string | null> {
  return new Promise((done) => { queue.push({ bucket, path, done }); if (!timer) timer = setTimeout(flush, 0); });
}

// ── Catalogue names → photo, loaded once per visit (only products that have a photo)
const GENERIC = new Set(['SEATER', 'SOFA', 'CHAIR', 'TABLE', 'THE', 'AND', 'WITH', 'FOR', 'NEW', 'CUSTOMISED', 'CUSTOMIZED', 'SET', 'PCS', 'NOS',
  'MINIMAL', 'STROKE', 'URBAN', 'JULA', 'URABN', 'LISO', 'URBANO']);
const ALIAS: Record<string, string> = { CT: 'CENTRE', CENTER: 'CENTRE', ONE: '1', SINGLE: '1', TWO: '2', DOUBLE: '2', THREE: '3', SWINGS: 'SWING', CHAIRS: 'CHAIR' };
const words = (s: string) => s.toUpperCase().replace(/\[[^\]]*\]/g, ' ').replace(/(\d)/g, ' $1 ').replace(/[^A-Z0-9 ]/g, ' ')
  .split(/\s+/).filter(Boolean).map((w) => ALIAS[w] || w);
let catalogue: Promise<{ name: string; w: string[]; path: string; cat: boolean }[]> | null = null;
function loadCatalogue() {
  catalogue ||= (async () => {
    const out: { name: string; w: string[]; path: string; cat: boolean }[] = [];
    for (let from = 0; from < 10000; from += 1000) {
      const { data } = await supabase.from('products').select('name, image_path, is_catalogue').not('image_path', 'is', null).range(from, from + 999);
      for (const p of (data as { name: string; image_path: string; is_catalogue: boolean }[]) || []) out.push({ name: p.name, w: words(p.name), path: p.image_path, cat: p.is_catalogue });
      if (!data || data.length < 1000) break;
    }
    return out;
  })();
  return catalogue;
}
const byName = new Map<string, Promise<string | null>>();
/** The catalogue photo for a free-text item name, when one product clearly matches (its collection name and type). */
export function photoForName(name: string): Promise<string | null> {
  const k = name.trim().toUpperCase();
  if (!byName.has(k)) byName.set(k, loadCatalogue().then((cat) => {
    const w = words(k);
    const key = w.filter((x) => !GENERIC.has(x) && !/^\d+$/.test(x) && x.length > 2);
    if (!key.length) return null;
    let best: { path: string; s: number } | null = null;
    for (const p of cat) {
      if (!p.w.includes(key[0])) continue; // the collection name (first distinctive word) must match
      const hit = w.filter((x) => p.w.includes(x)).length;
      const s = hit / Math.max(w.length, p.w.length) + (p.cat ? 0.05 : 0);
      if (!best || s > best.s) best = { path: p.path, s };
    }
    return best && best.s >= 0.34 ? best.path : null;
  }));
  return byName.get(k)!;
}

const SIZES = { xs: 'h-8 w-8', sm: 'h-12 w-12', md: 'h-16 w-16', lg: 'h-24 w-24', xl: 'h-32 w-32', fill: 'aspect-square w-full' } as const;

export default function ProductPhoto({ own, catalogue: catPath, name, size = 'md', className = '', rounded = 'rounded-[10px]' }: {
  own?: string | null; catalogue?: string | null; name?: string | null; size?: keyof typeof SIZES; className?: string; rounded?: string;
}) {
  const [url, setUrl] = useState<string | null>(null);
  const [tried, setTried] = useState(false);
  useEffect(() => {
    let alive = true;
    setUrl(null); setTried(false);
    (async () => {
      let u: string | null = null;
      if (own) u = await want('os-files', own);
      if (!u && catPath) u = await want('os-catalogue', catPath);
      if (!u && name && !own && !catPath) { const p = await photoForName(name); if (p) u = await want('os-catalogue', p); }
      if (alive) { setUrl(u); setTried(true); }
    })();
    return () => { alive = false; };
  }, [own, catPath, name]);
  const box = `${SIZES[size]} ${rounded} shrink-0 overflow-hidden border border-ms-line/70 bg-ms-surface-2 ${className}`;
  if (url) return <img src={url} alt={name || ''} loading="lazy" className={`${box} object-cover`} />;
  return (
    <div className={`${box} flex items-center justify-center text-ms-muted/60 ${tried ? '' : 'animate-pulse'}`} title={tried ? 'No photo yet' : ''}>
      {tried && <ImageOff className="h-1/3 w-1/3" />}
    </div>
  );
}
