'use client';

// Catalogue of the brands you sell, with MRP (and your price, for owners). Add items to the cart with the finish
// you want; anything not in the catalogue can be added in the cart as a custom item for us to price.
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Button, Card, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money } from '@/lib/sales';
import { useSignedUrls } from '@/lib/files';
import { dimsText, readCart, writeCart, type CatalogueItem } from '@/lib/partners';
import { usePartner } from '../PartnerShell';

export default function CataloguePage() {
  const { home } = usePartner();
  const [rows, setRows] = useState<CatalogueItem[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [q, setQ] = useState('');
  const [brand, setBrand] = useState('');
  const [added, setAdded] = useState('');
  const load = useCallback(async () => {
    const { data } = await supabase.rpc('os_partner_catalogue', { p_search: q.trim() || null, p_brand: brand || null });
    setRows((data as CatalogueItem[]) || []); setLoaded(true);
  }, [q, brand]);
  useEffect(() => { const t = setTimeout(load, 250); return () => clearTimeout(t); }, [load]);
  const urls = useSignedUrls('os-catalogue', useMemo(() => rows.map((r) => r.image_path), [rows]));
  const add = (r: CatalogueItem, qty: number, note: string) => {
    const cart = readCart();
    cart.push({ product_id: r.id, description: r.name, qty, finish_note: note || undefined, mrp: r.mrp, net: r.net, image_path: r.image_path });
    writeCart(cart); setAdded(r.name);
  };
  return (
    <>
      <PageHeader title="Catalogue" subtitle={home.owner ? 'MRP and your price after your discount. Your staff see MRP only.' : 'Prices are MRP.'} />
      <div className="mb-4 flex flex-wrap gap-2">
        <Input className="max-w-xs" value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search name or code" />
        {home.brands.length > 1 && (
          <Select className="max-w-[200px]" value={brand} onChange={(e) => setBrand(e.target.value)}>
            <option value="">All my brands</option>
            {home.brands.map((b) => <option key={b.brand_id} value={b.brand_id}>{b.brand}</option>)}
          </Select>
        )}
      </div>
      {added && <div className="mb-4"><Notice tone="ok">{added} added to the cart.</Notice></div>}
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? <Card><p className="text-sm text-ms-muted">Nothing matches.</p></Card> : (
        <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
          {rows.map((r) => <Item key={r.id} r={r} url={r.image_path ? urls[r.image_path] : undefined} owner={home.owner} onAdd={add} />)}
        </div>
      )}
    </>
  );
}

function Item({ r, url, owner, onAdd }: { r: CatalogueItem; url?: string; owner: boolean; onAdd: (r: CatalogueItem, qty: number, note: string) => void }) {
  const [qty, setQty] = useState('1');
  const [note, setNote] = useState('');
  return (
    <div className="flex flex-col overflow-hidden rounded-ms border border-ms-line bg-ms-surface">
      <div className="flex aspect-[4/3] items-center justify-center bg-ms-surface-2">
        {/* eslint-disable-next-line @next/next/no-img-element */}
        {url ? <img src={url} alt={r.name} className="h-full w-full object-cover" /> : <span className="text-xs text-ms-muted">No photo yet</span>}
      </div>
      <div className="flex flex-1 flex-col gap-2 p-3">
        <div>
          <div className="text-xs uppercase tracking-wide text-ms-muted">{r.brand}{r.code ? ` · ${r.code}` : ''}</div>
          <div className="font-semibold">{r.name}</div>
          {dimsText(r.dims) && <div className="text-xs text-ms-muted">{dimsText(r.dims)}</div>}
        </div>
        <div className="text-sm">MRP {money(r.mrp)}{owner && r.net != null && <span className="ml-2 font-semibold">· your price {money(r.net)}</span>}</div>
        <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Finish: fabric, weave, coat colour" />
        <div className="mt-auto flex gap-2">
          <Input className="w-16" value={qty} onChange={(e) => setQty(e.target.value)} inputMode="numeric" aria-label="Quantity" />
          <Button size="sm" onClick={() => { onAdd(r, Math.max(1, Number(qty) || 1), note); setNote(''); setQty('1'); }}>Add to cart</Button>
        </div>
      </div>
    </div>
  );
}
