'use client';

// "Needs tidying": what a catalogue product is missing (code, category, collection, photo, plus brand and size),
// each shown in red with a quick way to fill it in right here. Saved one item at a time; the next product to tidy is
// one tap away so Design can work through the list.
import Link from 'next/link';
import { useEffect, useMemo, useRef, useState } from 'react';
import { AlertCircle, ArrowRight, Check, ImagePlus, Loader2 } from 'lucide-react';
import { Button, Card, Input, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { uploadProductPhoto, type Masters, type ProductRow } from '@/lib/products';

type Key = 'brand' | 'category' | 'collection' | 'code' | 'photo' | 'size';
const LABEL: Record<Key, string> = { brand: 'Brand', category: 'Category', collection: 'Collection', code: 'Product code', photo: 'Photo', size: 'Size' };
const HINT: Record<Key, string> = {
  brand: 'Which brand sells it.',
  category: 'What kind of product it is. Also sets the GST rate and HSN code.',
  collection: 'The family it belongs to, e.g. Suave or Metro.',
  code: 'The short code Sales and the factory use. A suggestion is filled in.',
  photo: 'Sales and customers see this photo on quotes.',
  size: 'Length, depth and height in cm (optional for tidying).',
};

export function tidyMissing(p: ProductRow): Key[] {
  const d = p.dims || {};
  return ([
    !p.brand_id && 'brand', !p.category_id && 'category', !p.collection_id && 'collection', !p.code && 'code', !p.image_path && 'photo',
    !Object.values(d).some((v) => v) && 'size',
  ].filter(Boolean) as Key[]);
}

export default function TidyCard({ p, m, photos, onSaved, onError, goToSize, tidying = false }: {
  tidying?: boolean; p: ProductRow; m: Masters | null; photos: { path: string; caption: string }[];
  onSaved: (text: string) => Promise<void> | void; onError: (text: string) => void; goToSize: () => void;
}) {
  const missing = tidyMissing(p);
  const needed = missing.filter((k) => k !== 'size');
  const [v, setV] = useState<Record<string, string>>({});
  const [busy, setBusy] = useState<string | null>(null);
  const [next, setNext] = useState<string | null | undefined>(undefined);
  const file = useRef<HTMLInputElement>(null);

  // Suggested code, once the brand is known
  useEffect(() => {
    if (p.code || !p.brand_id) return;
    supabase.rpc('os_product_code_suggest', { p_brand: p.brand_id, p_name: p.name }).then(({ data }) => {
      if (typeof data === 'string' && data) setV((o) => (o.code ? o : { ...o, code: data }));
    });
  }, [p.code, p.brand_id, p.name]);

  // The next product waiting for tidying (by name, after this one; wraps to the first)
  useEffect(() => {
    (async () => {
      const q = () => supabase.from('product_list').select('id').eq('status', 'active').eq('needs_tidy', true).neq('id', p.id).order('name').limit(1);
      const { data } = await q().gt('name', p.name);
      if (data?.length) { setNext(data[0].id); return; }
      const { data: first } = await q();
      setNext(first?.[0]?.id ?? null);
    })();
  }, [p.id, p.name]);

  const brandId = v.brand || p.brand_id || '';
  const collections = useMemo(() => (m?.collections || []).filter((c) => c.is_active !== false && (!brandId || c.brand_id === brandId)), [m, brandId]);
  const categories = useMemo(() => (m?.categories || []).filter((c) => c.is_active !== false), [m]);

  const save = async (k: string, body: Record<string, unknown>, ok: string) => {
    setBusy(k);
    const { error } = await supabase.rpc('os_product_save', { p_id: p.id, p: body });
    setBusy(null);
    if (error) onError(rpcError(error)); else await onSaved(ok);
  };
  const saveCategory = () => {
    const c = categories.find((x) => x.id === v.category);
    if (!c) return;
    const body: Record<string, unknown> = { category_id: c.id };
    if (!p.hsn_code && c.hsn_code) body.hsn_code = c.hsn_code;
    if (c.gst_rate != null) body.gst_rate = c.gst_rate;
    return save('category', body, `Category set to ${c.full_name || c.name}.`);
  };
  const addCollection = async () => {
    if (!brandId || !v.newCol?.trim()) return;
    setBusy('collection');
    const { data, error } = await supabase.rpc('os_collection_save', { p: { brand_id: brandId, name: v.newCol.trim() } });
    if (error) { setBusy(null); onError(rpcError(error)); return; }
    await save('collection', { collection_id: data }, `New collection "${v.newCol.trim()}" made and set.`);
  };
  const addPhoto = async (f: File | undefined) => {
    if (!f) return;
    setBusy('photo');
    try {
      const path = await uploadProductPhoto(p.id, f);
      const { error } = await supabase.rpc('os_product_photos_save', { p_id: p.id, p_photos: [{ path, caption: '' }, ...photos] });
      if (error) throw new Error(rpcError(error));
      await onSaved('Photo added. It is now the main photo.');
    } catch (e) { onError((e as Error).message || 'Could not add the photo.'); }
    setBusy(null);
  };

  const nextLink = next !== undefined && (next
    ? <Link href={`/products/${next}?tidy=1`} className="inline-flex items-center gap-1 text-sm font-semibold text-ms-accent hover:underline">Next to tidy <ArrowRight className="h-4 w-4" /></Link>
    : <span className="text-sm text-ms-muted">Last one to tidy</span>);
  if (!missing.length) return tidying ? <Card title="This product is tidy" subtitle="Everything is filled in." actions={nextLink}><span /></Card> : null;
  const done = !needed.length;
  return (
    <Card title={done ? 'Tidy: all the important details are there' : `Needs tidying: ${needed.length} thing${needed.length === 1 ? '' : 's'} missing`}
      subtitle={done ? 'Only the size is still empty. Add it when you have it.' : 'Fill each one in here. Each is saved on its own.'}
      actions={nextLink}
      className={done ? '' : 'border-ms-bad/40 ring-1 ring-ms-bad/20'}>
      <ul className="space-y-2.5">
        {missing.map((k) => (
          <li key={k} className={`rounded-[10px] border-l-4 p-3 ${k === 'size' ? 'border-l-ms-warn bg-ms-warn-soft' : 'border-l-ms-bad bg-ms-bad-soft'}`}>
            <div className="mb-2 flex items-start gap-2">
              <AlertCircle className={`mt-0.5 h-4 w-4 shrink-0 ${k === 'size' ? 'text-ms-warn' : 'text-ms-bad'}`} />
              <div><p className="text-sm font-bold text-ms-ink">{LABEL[k]} missing</p><p className="text-xs text-ms-muted">{HINT[k]}</p></div>
            </div>
            <div className="flex flex-wrap items-center gap-2 pl-6">
              {k === 'brand' && <>
                <Select className="min-w-[12rem] flex-1" value={v.brand || ''} onChange={(e) => setV({ ...v, brand: e.target.value })}>
                  <option value="">Pick the brand…</option>
                  {(m?.brands || []).map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
                </Select>
                <Button size="sm" disabled={!v.brand || busy === 'brand'} onClick={() => save('brand', { brand_id: v.brand }, 'Brand set.')}>{busy === 'brand' ? <Loader2 className="h-4 w-4 animate-spin" /> : <Check className="h-4 w-4" />}Save</Button>
              </>}
              {k === 'category' && <>
                <Select className="min-w-[12rem] flex-1" value={v.category || ''} onChange={(e) => setV({ ...v, category: e.target.value })}>
                  <option value="">Pick the category…</option>
                  {categories.map((c) => <option key={c.id} value={c.id}>{c.full_name || c.name}</option>)}
                </Select>
                <Button size="sm" disabled={!v.category || busy === 'category'} onClick={saveCategory}>{busy === 'category' ? <Loader2 className="h-4 w-4 animate-spin" /> : <Check className="h-4 w-4" />}Save</Button>
              </>}
              {k === 'collection' && (!brandId
                ? <p className="text-xs text-ms-muted">Set the brand first; collections belong to a brand.</p>
                : <>
                  <Select className="min-w-[12rem] flex-1" value={v.collection || ''} onChange={(e) => setV({ ...v, collection: e.target.value })}>
                    <option value="">Pick the collection…</option>
                    {collections.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
                    <option value="__new">+ A new collection…</option>
                  </Select>
                  {v.collection === '__new'
                    ? <><Input className="min-w-[10rem] flex-1" placeholder="New collection name" value={v.newCol || ''} onChange={(e) => setV({ ...v, newCol: e.target.value })} />
                      <Button size="sm" disabled={!v.newCol?.trim() || busy === 'collection'} onClick={addCollection}><Check className="h-4 w-4" />Make and set</Button></>
                    : <Button size="sm" disabled={!v.collection || busy === 'collection'} onClick={() => save('collection', { collection_id: v.collection }, 'Collection set.')}>{busy === 'collection' ? <Loader2 className="h-4 w-4 animate-spin" /> : <Check className="h-4 w-4" />}Save</Button>}
                </>)}
              {k === 'code' && <>
                <Input className="min-w-[10rem] flex-1 font-mono uppercase" placeholder={p.brand_id ? 'e.g. MS-REVA-2S' : 'Set the brand to get a suggestion'} value={v.code || ''} onChange={(e) => setV({ ...v, code: e.target.value })} />
                <Button size="sm" disabled={!v.code?.trim() || busy === 'code'} onClick={() => save('code', { code: v.code }, `Code ${v.code!.trim().toUpperCase()} saved.`)}>{busy === 'code' ? <Loader2 className="h-4 w-4 animate-spin" /> : <Check className="h-4 w-4" />}Save</Button>
                {p.legacy_code && <span className="text-xs text-ms-muted">Old Odoo code: {p.legacy_code}</span>}
              </>}
              {k === 'photo' && <>
                <input ref={file} type="file" accept="image/*" className="hidden" onChange={(e) => addPhoto(e.target.files?.[0])} />
                <Button size="sm" disabled={busy === 'photo'} onClick={() => file.current?.click()}>{busy === 'photo' ? <Loader2 className="h-4 w-4 animate-spin" /> : <ImagePlus className="h-4 w-4" />}{busy === 'photo' ? 'Uploading…' : 'Add a photo'}</Button>
                <span className="text-xs text-ms-muted">From the phone camera or a file.</span>
              </>}
              {k === 'size' && <Button size="sm" variant="ghost" onClick={goToSize}>Add the size</Button>}
            </div>
          </li>
        ))}
      </ul>
    </Card>
  );
}
