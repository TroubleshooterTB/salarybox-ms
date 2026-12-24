'use client';

// The shelves products sit on: collections (per brand, e.g. Suave, Metro) and categories (Sofa, Swing, Dining table…).
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { loadMasters, type Masters } from '@/lib/products';

export default function CollectionsPage() {
  const access = useWorkspaceAccess();
  const canEdit = access.can('catalogue', 'edit');
  const [m, setM] = useState<Masters | null>(null);
  const [counts, setCounts] = useState<{ col: Record<string, number>; cat: Record<string, number> }>({ col: {}, cat: {} });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [col, setCol] = useState({ id: '', brand_id: '', series_id: '', name: '', code: '', tagline: '', is_active: true });
  const [cat, setCat] = useState({ id: '', name: '', hsn_code: '', gst_rate: '18', is_active: true });

  const load = useCallback(async () => {
    setM(await loadMasters());
    const col: Record<string, number> = {}; const cat: Record<string, number> = {};
    for (let from = 0; from < 5000; from += 1000) {
      const { data } = await supabase.from('products').select('collection_id, category_id').eq('status', 'active').range(from, from + 999);
      for (const r of (data as { collection_id: string | null; category_id: string | null }[]) || []) {
        if (r.collection_id) col[r.collection_id] = (col[r.collection_id] || 0) + 1;
        if (r.category_id) cat[r.category_id] = (cat[r.category_id] || 0) + 1;
      }
      if (!data || data.length < 1000) break;
    }
    setCounts({ col, cat });
  }, []);
  useEffect(() => { load(); }, [load]);

  const save = async (fn: string, p: Record<string, unknown>, ok: string, reset: () => void) => {
    const { error } = await supabase.rpc(fn, { p });
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: ok }); reset(); load();
  };
  if (!m) return <p className="text-sm text-ms-muted">Loading…</p>;
  const brandName = (id: string) => m.brands.find((b) => b.id === id)?.name || '';

  return (
    <>
      <PageHeader title="Collections and categories" subtitle="Collections group a brand's products by look (Suave, Metro…). Categories say what a product is (sofa, swing, dining table) and carry the HSN code and GST rate." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="grid gap-4 lg:grid-cols-2">
        <Card title={`Collections (${m.collections.length})`}>
          {!m.collections.length && <p className="mb-3 text-sm text-ms-muted">No collections yet. Add the first one below.</p>}
          <div className="mb-4 divide-y divide-ms-line">
            {m.collections.map((c) => (
              <div key={c.id} className="flex items-center justify-between gap-2 py-2 text-sm">
                <div><span className="font-semibold text-ms-ink">{c.name}</span> <span className="font-mono text-xs text-ms-muted">{c.code}</span>
                  <div className="text-xs text-ms-muted">{brandName(c.brand_id)}{c.tagline ? ` · ${c.tagline}` : ''}</div></div>
                <div className="flex items-center gap-2">
                  {!c.is_active && <Badge tone="neutral">Hidden</Badge>}
                  <Link href={`/products?collection=${c.id}`} className="text-xs text-ms-muted">{counts.col[c.id] || 0} products</Link>
                  {canEdit && <Button size="sm" variant="ghost" onClick={() => setCol({ id: c.id, brand_id: c.brand_id, series_id: c.series_id || '', name: c.name, code: c.code, tagline: c.tagline || '', is_active: c.is_active })}>Edit</Button>}
                </div>
              </div>
            ))}
          </div>
          {canEdit && <div className="rounded-[10px] bg-ms-surface-2 p-3">
            <h4 className="mb-2 text-sm font-semibold">{col.id ? 'Change collection' : 'Add a collection'}</h4>
            <div className="grid gap-2 sm:grid-cols-2">
              <Field label="Brand"><Select value={col.brand_id} disabled={!!col.id} onChange={(e) => setCol({ ...col, brand_id: e.target.value, series_id: '' })}>
                <option value="">Choose…</option>{m.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</Select></Field>
              <Field label="Series (optional)"><Select value={col.series_id} onChange={(e) => setCol({ ...col, series_id: e.target.value })}>
                <option value="">—</option>{m.series.filter((s) => s.brand_id === col.brand_id).map((s) => <option key={s.id} value={s.id}>{s.display_name || s.name}</option>)}</Select></Field>
              <Field label="Name"><Input value={col.name} onChange={(e) => setCol({ ...col, name: e.target.value })} placeholder="Suave" /></Field>
              <Field label="Short code" hint="2–10 letters, used in product codes"><Input value={col.code} disabled={!!col.id} onChange={(e) => setCol({ ...col, code: e.target.value.toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 10) })} placeholder="SUAVE" /></Field>
              <div className="sm:col-span-2"><Field label="Tagline"><Input value={col.tagline} onChange={(e) => setCol({ ...col, tagline: e.target.value })} placeholder="Suave lifestyle" /></Field></div>
              {col.id && <label className="flex items-center gap-2 text-sm"><Toggle checked={col.is_active} onChange={(v) => setCol({ ...col, is_active: v })} label="Shown" />Shown in pickers</label>}
            </div>
            <div className="mt-3 flex gap-2">
              <Button disabled={!col.brand_id || !col.name.trim()} onClick={() => save('os_collection_save', col, 'Collection saved.', () => setCol({ id: '', brand_id: '', series_id: '', name: '', code: '', tagline: '', is_active: true }))}>Save</Button>
              {col.id && <Button variant="ghost" onClick={() => setCol({ id: '', brand_id: '', series_id: '', name: '', code: '', tagline: '', is_active: true })}>Cancel</Button>}
            </div>
          </div>}
        </Card>

        <Card title={`Categories (${m.categories.length})`}>
          <div className="mb-4 max-h-[32rem] divide-y divide-ms-line overflow-y-auto">
            {m.categories.map((c) => (
              <div key={c.id} className="flex items-center justify-between gap-2 py-2 text-sm">
                <div><span className={`font-semibold ${c.is_active ? 'text-ms-ink' : 'text-ms-muted line-through'}`}>{c.full_name || c.name}</span>
                  <div className="text-xs text-ms-muted">HSN {c.hsn_code || '—'} · GST {c.gst_rate ?? '—'}%</div></div>
                <div className="flex items-center gap-2">
                  <span className="text-xs text-ms-muted">{counts.cat[c.id] || 0}</span>
                  {canEdit && <Button size="sm" variant="ghost" onClick={() => setCat({ id: c.id, name: c.full_name || c.name, hsn_code: c.hsn_code || '', gst_rate: String(c.gst_rate ?? 18), is_active: c.is_active })}>Edit</Button>}
                </div>
              </div>
            ))}
          </div>
          {canEdit && <div className="rounded-[10px] bg-ms-surface-2 p-3">
            <h4 className="mb-2 text-sm font-semibold">{cat.id ? 'Change category' : 'Add a category'}</h4>
            <div className="grid gap-2 sm:grid-cols-3">
              <div className="sm:col-span-3"><Field label="Name"><Input value={cat.name} onChange={(e) => setCat({ ...cat, name: e.target.value })} placeholder="Outdoor sofa" /></Field></div>
              <Field label="HSN"><Input value={cat.hsn_code} onChange={(e) => setCat({ ...cat, hsn_code: e.target.value.replace(/[^0-9]/g, '') })} placeholder="9401" /></Field>
              <Field label="GST %"><Select value={cat.gst_rate} onChange={(e) => setCat({ ...cat, gst_rate: e.target.value })}>{['0', '5', '12', '18', '28'].map((g) => <option key={g}>{g}</option>)}</Select></Field>
              {cat.id && <label className="flex items-center gap-2 text-sm"><Toggle checked={cat.is_active} onChange={(v) => setCat({ ...cat, is_active: v })} label="In use" />In use</label>}
            </div>
            <div className="mt-3 flex gap-2">
              <Button disabled={!cat.name.trim()} onClick={() => save('os_category_save', cat, 'Category saved.', () => setCat({ id: '', name: '', hsn_code: '', gst_rate: '18', is_active: true }))}>Save</Button>
              {cat.id && <Button variant="ghost" onClick={() => setCat({ id: '', name: '', hsn_code: '', gst_rate: '18', is_active: true })}>Cancel</Button>}
            </div>
          </div>}
        </Card>
      </div>
    </>
  );
}
