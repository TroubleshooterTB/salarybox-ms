'use client';

// Works without network: the catalogue saved on this phone or tablet (photos, sizes, MRP; never costs or partner
// prices) and a quick walk-in form. Walk-ins are kept here and become leads by themselves once the network is back.
import Link from 'next/link';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { signedUrls } from '@/lib/files';
import { dimsText } from '@/lib/partners';
import { CAT_KEY, PHOTOS, photoKey, readCatalogue, readWalkins, writeWalkins, type OfflineCatalogue, type OfflineItem, type Walkin } from '@/lib/offline';
import { sendWalkins } from '@/components/offline/OfflineSupport';

const inr = (n: number) => `₹${Math.round(n).toLocaleString('en-IN')}`;

function Photo({ id }: { id: string }) {
  const [src, setSrc] = useState<string | null>(null);
  useEffect(() => {
    let url: string | null = null;
    caches.open(PHOTOS).then((c) => c.match(photoKey(id))).then(async (r) => { if (r) { url = URL.createObjectURL(await r.blob()); setSrc(url); } });
    return () => { if (url) URL.revokeObjectURL(url); };
  }, [id]);
  return src ? <img src={src} alt="" className="h-full w-full object-cover" /> : null;
}

export default function OfflinePage() {
  const [online, setOnline] = useState(true);
  const [cat, setCat] = useState<OfflineCatalogue | null>(null);
  const [tab, setTab] = useState<'catalogue' | 'walkin'>('catalogue');
  const [q, setQ] = useState('');
  const [prices, setPrices] = useState(false);
  const [saving, setSaving] = useState<string | null>(null);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [walkins, setWalkins] = useState<Walkin[]>([]);
  const [f, setF] = useState({ name: '', phone: '', city: '', interest: '', note: '', segment: 'showroom', source: 'walk_in' });

  useEffect(() => {
    const up = () => setOnline(navigator.onLine);
    up(); setCat(readCatalogue()); setWalkins(readWalkins());
    const w = () => setWalkins(readWalkins());
    window.addEventListener('online', up); window.addEventListener('offline', up); window.addEventListener('ms-walkins', w);
    return () => { window.removeEventListener('online', up); window.removeEventListener('offline', up); window.removeEventListener('ms-walkins', w); };
  }, []);

  // Download the catalogue and its photos onto this device.
  const save = useCallback(async () => {
    setMsg(null); setSaving('Getting the product list…');
    const [{ data, error }, seg] = await Promise.all([
      allPages(() => supabase.from('product_list').select('id, name, code, legacy_code, brand_name, category_name, collection_name, dims, mrp, image_path')
        .eq('is_catalogue', true).eq('archived', false).eq('status', 'active').gt('mrp', 0).order('name').order('id')),
      supabase.from('sales_segments').select('code, name').order('sort'),
    ]);
    if (error || !data) { setSaving(null); setMsg({ tone: 'bad', text: error ? 'Sign in first (and you need access to Products).' : 'Nothing to save.' }); return; }
    const rows = data as { id: string; name: string; code: string | null; legacy_code: string | null; brand_name: string | null; category_name: string | null; collection_name: string | null; dims: Record<string, unknown> | null; mrp: number; image_path: string | null }[];
    const withPhoto = rows.filter((r) => r.image_path);
    const urls = await signedUrls('os-catalogue', withPhoto.map((r) => r.image_path as string), 3600);
    const cache = await caches.open(PHOTOS);
    let done = 0;
    const got = new Set<string>();
    for (let i = 0; i < withPhoto.length; i += 6) {
      await Promise.all(withPhoto.slice(i, i + 6).map(async (r) => {
        const u = urls[r.image_path as string];
        if (!u) return;
        try { const res = await fetch(u); if (res.ok) { await cache.put(photoKey(r.id), res); got.add(r.id); } } catch { /* skip */ }
      }));
      done = Math.min(i + 6, withPhoto.length);
      setSaving(`Saving photos ${done} of ${withPhoto.length}…`);
    }
    const c: OfflineCatalogue = {
      saved_at: new Date().toISOString(),
      items: rows.map((r): OfflineItem => ({ id: r.id, name: r.name, code: r.code || r.legacy_code, brand: r.brand_name, category: r.category_name,
        collection: r.collection_name, dims: r.dims, mrp: Number(r.mrp), has_photo: got.has(r.id) })),
      segments: ((seg.data as { code: string; name: string }[]) || []),
    };
    localStorage.setItem(CAT_KEY, JSON.stringify(c));
    setCat(c); setSaving(null);
    setMsg({ tone: 'ok', text: `${c.items.length} products and ${got.size} photos saved on this device.` });
  }, []);

  const shown = useMemo(() => {
    const t = q.trim().toLowerCase();
    return (cat?.items || []).filter((i) => !t || [i.name, i.code, i.brand, i.category, i.collection].some((x) => x?.toLowerCase().includes(t))).slice(0, 200);
  }, [cat, q]);

  const addWalkin = () => {
    const phone = f.phone.replace(/\D/g, '');
    if (!f.name.trim()) { setMsg({ tone: 'bad', text: 'Enter the customer name.' }); return; }
    if (phone.length < 10) { setMsg({ tone: 'bad', text: 'Enter a 10-digit mobile number.' }); return; }
    const w: Walkin = { id: crypto.randomUUID(), at: new Date().toISOString(), name: f.name.trim(), phone, city: f.city.trim(),
      interest: f.interest.trim(), note: f.note.trim(), segment: f.segment, source: f.source };
    writeWalkins([...readWalkins(), w]);
    setF({ ...f, name: '', phone: '', city: '', interest: '', note: '' });
    setMsg({ tone: 'ok', text: online ? 'Saved. Sending it now…' : 'Saved on this device. It becomes a lead by itself when the network is back.' });
    sendWalkins();
  };

  return (
    <div className="mx-auto max-w-5xl p-4">
      <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
        <div>
          <h1 className="text-2xl font-extrabold">Works offline</h1>
          <p className="text-sm text-ms-muted">The catalogue on this device and a quick walk-in form. Use it at exhibitions or when the network is weak.</p>
        </div>
        <div className="flex items-center gap-2">
          <Badge tone={online ? 'ok' : 'warn'}>{online ? 'Online' : 'No network'}</Badge>
          {online && <Link href="/home" className="text-sm font-semibold text-ms-accent underline">Back to the app</Link>}
        </div>
      </div>
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-3 flex gap-2">
        {(['catalogue', 'walkin'] as const).map((k) => (
          <button key={k} onClick={() => setTab(k)} className={`rounded-full border px-4 py-1.5 text-sm font-semibold ${tab === k ? 'border-ms-primary bg-ms-primary text-ms-on-primary' : 'border-ms-line bg-ms-surface text-ms-muted'}`}>
            {k === 'catalogue' ? 'Catalogue' : `Walk-in${walkins.length ? ` (${walkins.length} to send)` : ''}`}
          </button>
        ))}
      </div>

      {tab === 'catalogue' && (
        <>
          <Card>
            <div className="flex flex-wrap items-center gap-3">
              <p className="flex-1 text-sm text-ms-muted">{cat ? `${cat.items.length} products saved on ${new Date(cat.saved_at).toLocaleString('en-IN')}.` : 'Nothing saved on this device yet.'}</p>
              <Toggle checked={prices} onChange={setPrices} label="Show MRP" />
              <Button disabled={!online || !!saving} onClick={save}>{saving ? saving : cat ? 'Update' : 'Save the catalogue on this device'}</Button>
            </div>
          </Card>
          {cat && (
            <>
              <Input className="my-3" value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search name, code, brand or category" />
              <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-4">
                {shown.map((i) => (
                  <div key={i.id} className="overflow-hidden rounded-ms border border-ms-line bg-ms-surface">
                    <div className="aspect-square bg-ms-surface-2">{i.has_photo && <Photo id={i.id} />}</div>
                    <div className="p-2">
                      <p className="text-sm font-semibold leading-tight">{i.name}</p>
                      <p className="text-xs text-ms-muted">{[i.code, i.brand, dimsText(i.dims)].filter(Boolean).join(' · ')}</p>
                      {prices && <p className="mt-1 text-sm font-bold">{inr(i.mrp)}</p>}
                    </div>
                  </div>
                ))}
              </div>
              {shown.length === 200 && <p className="mt-2 text-xs text-ms-muted">Showing the first 200. Search to narrow it down.</p>}
            </>
          )}
        </>
      )}

      {tab === 'walkin' && (
        <div className="grid gap-4 md:grid-cols-[1fr_320px]">
          <Card title="A customer walked in" subtitle="Write it down now; it becomes a lead with a follow-up for tomorrow as soon as the network is back.">
            <div className="grid gap-3 sm:grid-cols-2">
              <Field label="Name"><Input value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} /></Field>
              <Field label="Mobile"><Input inputMode="tel" value={f.phone} onChange={(e) => setF({ ...f, phone: e.target.value })} /></Field>
              <Field label="City"><Input value={f.city} onChange={(e) => setF({ ...f, city: e.target.value })} /></Field>
              <Field label="Interested in"><Input value={f.interest} onChange={(e) => setF({ ...f, interest: e.target.value })} placeholder="e.g. swing, 3-seater sofa" /></Field>
              <Field label="Where from">
                <Select value={f.source} onChange={(e) => setF({ ...f, source: e.target.value })}>
                  <option value="walk_in">Showroom walk-in</option><option value="exhibition">Exhibition / event</option>
                  <option value="field_visit">Field visit</option><option value="phone">Phone call</option>
                </Select>
              </Field>
              <Field label="Kind of customer">
                <Select value={f.segment} onChange={(e) => setF({ ...f, segment: e.target.value })}>
                  {(cat?.segments.length ? cat.segments : [{ code: 'showroom', name: 'Showroom / retail' }]).map((s) => <option key={s.code} value={s.code}>{s.name}</option>)}
                </Select>
              </Field>
            </div>
            <Field label="Note"><Input value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} /></Field>
            <Button className="mt-3" onClick={addWalkin}>Save walk-in</Button>
          </Card>
          <Card title="Waiting to send">
            {walkins.length === 0 ? <p className="text-sm text-ms-muted">Nothing waiting. All walk-ins are leads now.</p> : (
              <ul className="space-y-2 text-sm">{walkins.map((w) => (
                <li key={w.id} className="rounded-[10px] bg-ms-surface-2 p-2">
                  <b>{w.name}</b> · {w.phone}<br /><span className="text-xs text-ms-muted">{new Date(w.at).toLocaleString('en-IN')}</span>
                  {w.error && <p className="text-xs text-ms-bad">Could not send: {w.error}
                    <button className="ml-2 underline" onClick={() => { writeWalkins(readWalkins().map((x) => x.id === w.id ? { ...x, error: undefined } : x)); sendWalkins(); }}>Try again</button>
                    <button className="ml-2 underline" onClick={() => writeWalkins(readWalkins().filter((x) => x.id !== w.id))}>Remove</button></p>}
                </li>
              ))}</ul>
            )}
            {walkins.some((w) => !w.error) && online && <Button size="sm" variant="ghost" className="mt-2" onClick={() => sendWalkins()}>Send now</Button>}
          </Card>
        </div>
      )}
    </div>
  );
}
