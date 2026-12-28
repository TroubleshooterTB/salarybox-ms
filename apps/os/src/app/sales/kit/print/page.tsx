'use client';

// Catalogue and price list PDFs for staff, made from the live catalogue (MRP only; never costs or partner prices).
// Pick the brand, category and layout, then "Print / Save PDF". Scheduled MRP changes print with their date.
import { useEffect, useMemo, useState } from 'react';
import { Button, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { loadCompany, type CompanyProfile } from '@/lib/dispatch';
import CatalogueSheet, { type SheetItem } from '@/components/catalogue/CatalogueSheet';

interface Row {
  id: string; name: string; code: string | null; legacy_code: string | null; brand_id: string | null; brand_name: string | null;
  category_id: string | null; category_name: string | null; collection_name: string | null; dims: Record<string, unknown> | null;
  image_path: string | null; spec_text: string | null; mrp: number; pending_mrp: number | null; pending_from: string | null; pending_status: string | null;
}

export default function Catalogueprint() {
  const [rows, setRows] = useState<Row[]>([]);
  const [co, setCo] = useState<CompanyProfile | null>(null);
  const [brand, setBrand] = useState('');
  const [cat, setCat] = useState('');
  const [layout, setLayout] = useState<'catalogue' | 'list'>('catalogue');
  const [prices, setPrices] = useState(true);
  const [loaded, setLoaded] = useState(false);
  useEffect(() => {
    Promise.all([
      allPages(() => supabase.from('product_list').select('id, name, code, legacy_code, brand_id, brand_name, category_id, category_name, collection_name, dims, image_path, spec_text, mrp, pending_mrp, pending_from, pending_status')
        .eq('is_catalogue', true).eq('archived', false).eq('status', 'active').gt('mrp', 0).order('name').order('id')),
      loadCompany(),
    ]).then(([a, c]) => { setRows((a.data as Row[]) || []); setCo(c); setLoaded(true); });
  }, []);
  const brands = useMemo(() => [...new Map(rows.filter((r) => r.brand_id).map((r) => [r.brand_id!, r.brand_name || ''])).entries()].sort((a, b) => a[1].localeCompare(b[1])), [rows]);
  const cats = useMemo(() => [...new Map(rows.filter((r) => (!brand || r.brand_id === brand) && r.category_id).map((r) => [r.category_id!, r.category_name || ''])).entries()].sort((a, b) => a[1].localeCompare(b[1])), [rows, brand]);
  const items: SheetItem[] = rows.filter((r) => (!brand || r.brand_id === brand) && (!cat || r.category_id === cat))
    .sort((a, b) => (a.brand_name || '').localeCompare(b.brand_name || '') || (a.category_name || '').localeCompare(b.category_name || '') || a.name.localeCompare(b.name))
    .map((r) => ({ id: r.id, name: r.name, code: r.code || r.legacy_code, brand: brand ? null : r.brand_name, category: r.category_name, collection: r.collection_name,
      dims: r.dims, image_path: r.image_path, spec: r.spec_text, mrp: Number(r.mrp),
      next_mrp: r.pending_status === 'scheduled' ? r.pending_mrp : null, next_from: r.pending_status === 'scheduled' ? r.pending_from : null }));
  const bName = brands.find(([id]) => id === brand)?.[1];
  const cName = cats.find(([id]) => id === cat)?.[1];
  return (
    <>
      <div className="no-print mb-4 rounded-ms border border-ms-line bg-ms-surface p-4 print:hidden">
        <h1 className="text-lg font-bold">Catalogue and price list</h1>
        <p className="mb-3 text-sm text-ms-muted">Made from the live catalogue, so it is always up to date. MRP only; partners print their own list with their price from their portal.</p>
        <div className="flex flex-wrap items-center gap-3">
          <Select className="w-52" value={brand} onChange={(e) => { setBrand(e.target.value); setCat(''); }}>
            <option value="">All brands</option>{brands.map(([id, n]) => <option key={id} value={id}>{n}</option>)}
          </Select>
          <Select className="w-56" value={cat} onChange={(e) => setCat(e.target.value)}>
            <option value="">All categories</option>{cats.map(([id, n]) => <option key={id} value={id}>{n}</option>)}
          </Select>
          <Select className="w-52" value={layout} onChange={(e) => setLayout(e.target.value as 'catalogue' | 'list')}>
            <option value="catalogue">Catalogue (big photos)</option><option value="list">Price list (compact)</option>
          </Select>
          <Toggle checked={prices} onChange={setPrices} label="Show MRP" />
          <div className="flex-1" />
          <Button variant="accent" disabled={!loaded || !items.length} onClick={() => window.print()}>Print / Save PDF</Button>
        </div>
        {loaded && <p className="mt-2 text-xs text-ms-muted">{items.length} products. Products without a brand, category or photo print as they are; tidy them in Products.</p>}
      </div>
      {loaded && <CatalogueSheet title={[bName || 'Minimal Stroke', layout === 'list' ? 'Price list' : 'Catalogue'].join(' · ')} subtitle={cName}
        co={co} items={items} layout={layout} prices={prices} net={false} />}
    </>
  );
}
