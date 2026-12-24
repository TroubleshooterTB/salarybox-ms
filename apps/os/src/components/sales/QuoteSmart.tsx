'use client';

// Speed round 3 on the quote: products from a customer's photo, items said out loud, items from the enquiry, and the
// discount we usually win at for this kind of customer. The photo and spoken items need the AI key; without it they say so
// and the salesperson searches by name. Nothing is added to the quote until the salesperson taps it.
import { useEffect, useRef, useState } from 'react';
import { Button, Card } from '@ms/ui/components';
import { Camera, Mic, Sparkles } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { compressImage, useSignedUrls } from '@/lib/files';
import { money } from '@/lib/sales';
import VoiceButton, { speechSupported } from '@/components/os/VoiceButton';

export interface TakeExtra { qty?: number | null; dims?: Record<string, number | null> | null; note?: string | null }
type Take = (productId: string, extra?: TakeExtra) => Promise<void>;
interface P { id: string; name: string; code?: string | null; mrp?: number | null; image_path?: string | null; why?: string }

async function post(url: string, body: unknown) {
  const { data: s } = await supabase.auth.getSession();
  try {
    const r = await fetch(url, { method: 'POST', headers: { 'content-type': 'application/json', authorization: `Bearer ${s.session?.access_token || ''}` }, body: JSON.stringify(body) });
    const j = await r.json().catch(() => ({}));
    return r.ok ? j : { error: j.error || 'Something went wrong. Please try again.' };
  } catch { return { error: 'No connection. Please try again.' }; }
}

function Thumb({ p, urls }: { p: P; urls: Record<string, string> }) {
  return (
    <span className="h-12 w-12 shrink-0 overflow-hidden rounded-ms border border-ms-line bg-ms-surface-2">
      {p.image_path && urls[p.image_path] && <img src={urls[p.image_path]} alt="" className="h-full w-full object-cover" />}
    </span>
  );
}

/** A customer's photo → what it is and the closest catalogue products, or a custom item described from the photo */
export function PhotoFind({ onTake, onCustom, onClose }: { onTake: Take; onCustom: (description: string) => void; onClose: () => void }) {
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');
  const [preview, setPreview] = useState('');
  const [res, setRes] = useState<{ look: { item: string; materials: string[]; custom_note: string }; products: P[] } | null>(null);
  const file = useRef<HTMLInputElement>(null);
  const urls = useSignedUrls('os-catalogue', (res?.products || []).map((p) => p.image_path));
  const pick = async (f: File) => {
    setBusy(true); setErr(''); setRes(null); setPreview(URL.createObjectURL(f));
    const small = await compressImage(f, 1400);
    const buf = new Uint8Array(await small.arrayBuffer());
    let bin = ''; for (let i = 0; i < buf.length; i += 0x8000) bin += String.fromCharCode(...buf.subarray(i, i + 0x8000));
    const j = await post('/api/os/quote/photo', { mime: small.type || 'image/jpeg', data: btoa(bin) });
    setBusy(false);
    if (j.error) setErr(j.error); else setRes(j);
  };
  return (
    <div className="mt-3 rounded-ms border border-ms-line bg-ms-surface-2 p-3">
      <div className="flex items-start gap-3">
        {preview ? <img src={preview} alt="" className="h-24 w-24 shrink-0 rounded-ms object-cover" /> : null}
        <div className="min-w-0 flex-1">
          <p className="text-sm font-semibold">Find a product from the customer&apos;s photo</p>
          <p className="text-xs text-ms-muted">A screenshot from WhatsApp or Instagram works. We show the closest items from our catalogue.</p>
          <div className="mt-2 flex flex-wrap gap-2">
            <Button size="sm" disabled={busy} onClick={() => file.current?.click()}><Camera className="h-4 w-4" /> {busy ? 'Looking…' : preview ? 'Another photo' : 'Choose a photo'}</Button>
            <Button size="sm" variant="ghost" onClick={onClose}>Close</Button>
          </div>
          <input ref={file} type="file" accept="image/*" className="hidden" onChange={(e) => { const f = e.target.files?.[0]; if (f) pick(f); e.target.value = ''; }} />
        </div>
      </div>
      {err && <p className="mt-2 text-sm text-ms-bad">{err}</p>}
      {res && (
        <div className="mt-3">
          <p className="text-sm">Looks like: <b>{res.look.item}</b>{res.look.materials.length ? <span className="text-ms-muted"> · {res.look.materials.join(', ')}</span> : null}</p>
          {res.products.length > 0 ? (
            <ul className="mt-2 divide-y divide-ms-line rounded-ms border border-ms-line bg-ms-surface">
              {res.products.map((p) => (
                <li key={p.id} className="flex items-center gap-3 px-3 py-2">
                  <Thumb p={p} urls={urls} />
                  <span className="min-w-0 flex-1 text-sm"><b className="block truncate">{p.name}</b><span className="text-xs text-ms-muted">{p.why}{p.mrp ? ` · ${money(p.mrp)}` : ''}</span></span>
                  <Button size="sm" onClick={() => onTake(p.id)}>Add</Button>
                </li>
              ))}
            </ul>
          ) : <p className="mt-1 text-sm text-ms-muted">Nothing of the same type in our catalogue.</p>}
          <button className="mt-2 text-sm font-semibold text-ms-accent" onClick={() => onCustom(res.look.custom_note)}>
            None of these: add it as a custom item (then ask Costing for the price)
          </button>
        </div>
      )}
    </div>
  );
}

interface Said { name: string; qty: number | null; sizes: Record<string, number | null> | null; finish: string | null; note: string | null }

/** Say (or type) the items: "two okinawa sofas in grey, one center table 900 by 750" → a list to check and add */
export function SayItems({ onTake, onClose }: { onTake: Take; onClose: () => void }) {
  const [words, setWords] = useState('');
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');
  const [rows, setRows] = useState<{ said: Said; options: P[]; pick: string; on: boolean }[]>([]);
  const urls = useSignedUrls('os-catalogue', rows.flatMap((r) => r.options.map((p) => p.image_path)));
  const read = async () => {
    setBusy(true); setErr(''); setRows([]);
    const j = await post('/api/os/quote-brief/read', { words: `Make a quote with these items: ${words}` });
    setBusy(false);
    if (j.error) return setErr(j.error);
    const items = ((j.fields?.items || []) as Said[]);
    const m = (j.matches || []) as P[][];
    if (!items.length) return setErr('No items heard. Say the product names, how many and any sizes.');
    setRows(items.map((s, i) => ({ said: s, options: m[i] || [], pick: m[i]?.[0]?.id || '', on: !!m[i]?.length })));
  };
  const addAll = async () => {
    for (const r of rows.filter((x) => x.on && x.pick)) {
      const note = [r.said.finish, r.said.note].filter(Boolean).join('. ');
      await onTake(r.pick, { qty: r.said.qty, dims: r.said.sizes, note: note || null });
    }
    onClose();
  };
  const sizeText = (s: Record<string, number | null> | null) => s ? Object.entries(s).filter(([, v]) => v).map(([k, v]) => `${k.toUpperCase()} ${v}`).join(' × ') : '';
  return (
    <div className="mt-3 rounded-ms border border-ms-line bg-ms-surface-2 p-3">
      <p className="text-sm font-semibold">Say the items</p>
      <p className="text-xs text-ms-muted">e.g. &ldquo;Two Okinawa two seaters in grey fabric, one Okinawa center table 900 by 750, four Deniz loungers&rdquo;. English, Hindi or Marathi.</p>
      <div className="mt-2 flex items-start gap-2">
        <textarea className="min-h-[72px] flex-1 rounded-ms border border-ms-line bg-ms-surface px-3 py-2 text-sm" value={words}
          onChange={(e) => setWords(e.target.value)} placeholder={speechSupported() ? 'Tap the microphone and speak, or type here' : 'Type the items here'} />
        {speechSupported() && <VoiceButton size="lg" onText={(t) => setWords((w) => (w ? `${w} ${t}` : t))} />}
      </div>
      <div className="mt-2 flex flex-wrap gap-2">
        <Button size="sm" disabled={busy || words.trim().length < 5} onClick={read}><Sparkles className="h-4 w-4" /> {busy ? 'Reading…' : 'Find these items'}</Button>
        <Button size="sm" variant="ghost" onClick={onClose}>Close</Button>
      </div>
      {err && <p className="mt-2 text-sm text-ms-bad">{err}</p>}
      {rows.length > 0 && (
        <div className="mt-3 space-y-2">
          {rows.map((r, i) => (
            <div key={i} className="flex items-start gap-2 rounded-ms border border-ms-line bg-ms-surface p-2 text-sm">
              <input type="checkbox" className="mt-1" checked={r.on} disabled={!r.pick}
                onChange={(e) => setRows((rs) => rs.map((x, j) => (j === i ? { ...x, on: e.target.checked } : x)))} />
              <div className="min-w-0 flex-1">
                <p><b>{r.said.qty || 1} ×</b> “{r.said.name}”{sizeText(r.said.sizes) ? <span className="text-ms-muted"> · {sizeText(r.said.sizes)} mm</span> : null}
                  {r.said.finish ? <span className="text-ms-muted"> · {r.said.finish}</span> : null}</p>
                {r.options.length ? (
                  <div className="mt-1 flex flex-wrap gap-1.5">
                    {r.options.map((p) => (
                      <button key={p.id} onClick={() => setRows((rs) => rs.map((x, j) => (j === i ? { ...x, pick: p.id, on: true } : x)))}
                        className={`flex items-center gap-1.5 rounded-full border px-2 py-0.5 text-xs ${r.pick === p.id ? 'border-ms-accent bg-ms-accent-soft font-semibold' : 'border-ms-line'}`}>
                        {p.image_path && urls[p.image_path] && <img src={urls[p.image_path]} alt="" className="h-5 w-5 rounded-full object-cover" />}{p.name}
                      </button>
                    ))}
                  </div>
                ) : <p className="text-xs text-ms-warn">Not found in the catalogue. Add it as a custom item.</p>}
              </div>
            </div>
          ))}
          <Button size="sm" disabled={!rows.some((r) => r.on && r.pick)} onClick={addAll}>Add {rows.filter((r) => r.on && r.pick).length} items to the quote</Button>
        </div>
      )}
    </div>
  );
}

/** Buttons beside the quick add: speak into the box, find from a photo, say several items */
export function SmartButtons({ onSpeak, onPhoto, onSay }: { onSpeak: (t: string) => void; onPhoto: () => void; onSay: () => void }) {
  return (
    <>
      {speechSupported() && <VoiceButton title="Speak the item" onText={onSpeak} />}
      <Button size="sm" variant="ghost" onClick={onPhoto}><Camera className="h-4 w-4" /> From a photo</Button>
      <Button size="sm" variant="ghost" onClick={onSay}><Mic className="h-4 w-4" /> Say the items</Button>
    </>
  );
}

/** What the customer asked for in the enquiry and their messages, with the catalogue items that match */
export function FromEnquiry({ quoteId, productIds, onTake }: { quoteId: string; productIds: string[]; onTake: Take }) {
  const [v, setV] = useState<{ texts: { source: string; text: string }[]; products: (P & { matched: string[] })[] } | null>(null);
  const [hide, setHide] = useState(false);
  const key = productIds.join(',');
  useEffect(() => {
    supabase.rpc('os_quote_enquiry_items', { p_quote: quoteId }).then(({ data }) => setV((data as typeof v) || null));
  }, [quoteId, key]);
  const urls = useSignedUrls('os-catalogue', (v?.products || []).map((p) => p.image_path));
  if (hide || !v || (!v.products.length && !v.texts.length)) return null;
  return (
    <div className="mb-4 rounded-ms border border-ms-line bg-ms-surface-2 p-3 text-sm">
      <div className="flex items-start justify-between gap-2">
        <p className="font-semibold">From the enquiry</p>
        <button className="text-xs text-ms-muted" onClick={() => setHide(true)}>Hide</button>
      </div>
      {v.texts.slice(0, 2).map((t, i) => <p key={i} className="mt-1 line-clamp-2 text-ms-muted"><b className="text-ms-ink">{t.source}:</b> {t.text}</p>)}
      {v.products.length > 0 && (
        <div className="mt-2 flex flex-wrap gap-1.5">
          {v.products.map((p) => (
            <button key={p.id} onClick={() => onTake(p.id)} title={`Matches: ${p.matched.join(', ')}`}
              className="flex items-center gap-1.5 rounded-full border border-ms-line bg-ms-surface px-2 py-0.5 text-xs hover:border-ms-ink">
              {p.image_path && urls[p.image_path] && <img src={urls[p.image_path]} alt="" className="h-5 w-5 rounded-full object-cover" />}+ {p.name}
            </button>
          ))}
        </div>
      )}
    </div>
  );
}

interface Win { scope: string; segment_name: string | null; won_n: number; won_mid: number | null; won_low: number | null; won_high: number | null;
  lost_n: number; lost_mid: number | null; mine_n: number; mine_mid: number | null; this_pct: number | null }

/** The discount we usually win at for this kind of customer, against this quote's discount */
export function WinDiscount({ quoteId, current, limit, onApply }: { quoteId: string; current: number | null; limit: number | null; onApply?: (pct: number) => void }) {
  const [w, setW] = useState<Win | null>(null);
  useEffect(() => { supabase.rpc('os_quote_win_discount', { p_quote: quoteId }).then(({ data }) => setW((data as Win) || null)); }, [quoteId]);
  if (!w || w.won_n < 5 || w.won_mid == null) return null;
  const who = w.scope === 'segment' && w.segment_name ? `${w.segment_name} quotes` : 'Quotes';
  const now = current ?? w.this_pct;
  const mid = Number(w.won_mid);
  const fit = limit == null || mid <= limit;
  return (
    <Card title="Usual winning discount">
      <p className="text-sm">{who} we won in the last year: <b>{w.won_low}%–{w.won_high}% off</b>, most often around <b>{mid}%</b> ({w.won_n} orders).</p>
      {w.lost_n >= 3 && w.lost_mid != null && <p className="mt-1 text-xs text-ms-muted">Quotes we lost had about {w.lost_mid}% off.</p>}
      {w.mine_n >= 3 && w.mine_mid != null && <p className="mt-1 text-xs text-ms-muted">Your won quotes: about {w.mine_mid}% off.</p>}
      {now != null && (
        <p className={`mt-2 text-sm ${Number(now) > Number(w.won_high) ? 'text-ms-warn' : 'text-ms-muted'}`}>
          This quote: {Number(now)}% off{Number(now) > Number(w.won_high) ? ' — more than we usually need to win' : Number(now) < Number(w.won_low) ? ' — less than usual; leave room to negotiate' : ''}.
        </p>
      )}
      {onApply && Math.abs(mid - Number(now ?? 0)) >= 1 && fit && (
        <Button size="sm" variant="ghost" className="mt-2" onClick={() => onApply(Math.round(mid))}>Put {Math.round(mid)}% on every item</Button>
      )}
    </Card>
  );
}
