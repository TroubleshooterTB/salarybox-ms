'use client';

// The basics of a product: what it is, where it sits in the catalogue, its size and (while a draft) its price.
import { useMemo } from 'react';
import { Field, Input, Select, Toggle } from '@ms/ui/components';
import { DIM_LABEL, TYPE_LABEL, type Dims, type Masters } from '@/lib/products';

export interface ProductDraft {
  name: string; code: string; brand_id: string; series_id: string; collection_id: string; category_id: string;
  product_type: string; mrp: string; price_includes_gst: boolean; gst_rate: string; hsn_code: string;
  dims: Record<keyof Dims, string>; lead_days: string; description: string; spec_text: string;
}
export const emptyDraft = (): ProductDraft => ({
  name: '', code: '', brand_id: '', series_id: '', collection_id: '', category_id: '', product_type: 'made', mrp: '',
  price_includes_gst: true, gst_rate: '18', hsn_code: '', dims: { l: '', w: '', h: '', sh: '', bh: '', dia: '' },
  lead_days: '', description: '', spec_text: '',
});

/** The JSON the save function takes. `withPrice` is false once the product is in the catalogue (price changes go to the GM). */
export function draftToJson(d: ProductDraft, withPrice: boolean) {
  const dims: Record<string, number> = {};
  for (const [k] of DIM_LABEL) { const v = Number(d.dims[k]); if (d.dims[k] !== '' && v > 0) dims[k] = Math.round(v); }
  const j: Record<string, unknown> = {
    name: d.name, code: d.code, brand_id: d.brand_id, series_id: d.series_id, collection_id: d.collection_id,
    category_id: d.category_id, product_type: d.product_type, price_includes_gst: d.price_includes_gst,
    gst_rate: d.gst_rate, hsn_code: d.hsn_code, dims, lead_days: d.lead_days, description: d.description, spec_text: d.spec_text,
  };
  if (withPrice) j.mrp = d.mrp;
  return j;
}

export default function ProductForm({ d, set, m, priceLocked }: {
  d: ProductDraft; set: (p: Partial<ProductDraft>) => void; m: Masters; priceLocked?: boolean;
}) {
  const series = useMemo(() => m.series.filter((s) => s.brand_id === d.brand_id), [m, d.brand_id]);
  const collections = useMemo(() => m.collections.filter((c) => c.brand_id === d.brand_id && c.is_active), [m, d.brand_id]);
  const pickCategory = (id: string) => {
    const c = m.categories.find((x) => x.id === id);
    set({ category_id: id, ...(c?.hsn_code && !d.hsn_code ? { hsn_code: c.hsn_code } : {}), ...(c?.gst_rate != null ? { gst_rate: String(c.gst_rate) } : {}) });
  };
  const area = 'w-full rounded-[10px] border border-ms-line bg-ms-surface px-3 py-2 text-sm text-ms-ink outline-none focus:border-ms-accent focus:ring-4 focus:ring-ms-accent-soft';

  return (
    <div className="space-y-5">
      <section className="grid gap-3 sm:grid-cols-2">
        <div className="sm:col-span-2"><Field label="Product name"><Input value={d.name} onChange={(e) => set({ name: e.target.value })} placeholder="e.g. Reva 2 seater sofa" /></Field></div>
        <Field label="Brand">
          <Select value={d.brand_id} onChange={(e) => set({ brand_id: e.target.value, series_id: '', collection_id: '' })}>
            <option value="">Choose…</option>
            {m.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
          </Select>
        </Field>
        <Field label="Series" hint="Sets the standard fabric, weave and frame">
          <Select value={d.series_id} onChange={(e) => set({ series_id: e.target.value })} disabled={!d.brand_id}>
            <option value="">—</option>
            {series.map((s) => <option key={s.id} value={s.id}>{s.display_name ? `${s.display_name} (${s.name})` : s.name}</option>)}
          </Select>
        </Field>
        <Field label="Collection">
          <Select value={d.collection_id} onChange={(e) => set({ collection_id: e.target.value })} disabled={!d.brand_id}>
            <option value="">—</option>
            {collections.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
          </Select>
        </Field>
        <Field label="Category">
          <Select value={d.category_id} onChange={(e) => pickCategory(e.target.value)}>
            <option value="">Choose…</option>
            {m.categories.filter((c) => c.is_active || c.id === d.category_id).map((c) => <option key={c.id} value={c.id}>{c.full_name || c.name}</option>)}
          </Select>
        </Field>
        <Field label="What kind">
          <Select value={d.product_type} onChange={(e) => set({ product_type: e.target.value })}>
            {Object.entries(TYPE_LABEL).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
          </Select>
        </Field>
        <Field label="Product code" hint="Leave empty and one is made when you send it for approval">
          <Input value={d.code} onChange={(e) => set({ code: e.target.value.toUpperCase() })} placeholder="MS-REVA-2S" className="font-mono" />
        </Field>
      </section>

      <section>
        <h3 className="mb-2 text-xs font-bold uppercase tracking-wide text-ms-muted">Size (mm)</h3>
        <div className="grid grid-cols-3 gap-3 sm:grid-cols-6">
          {DIM_LABEL.map(([k, label]) => (
            <Field key={k} label={label}>
              <Input inputMode="numeric" value={d.dims[k]} onChange={(e) => set({ dims: { ...d.dims, [k]: e.target.value.replace(/[^0-9]/g, '') } })} />
            </Field>
          ))}
        </div>
      </section>

      <section className="grid gap-3 sm:grid-cols-4">
        <Field label="MRP (₹)" hint={priceLocked ? 'In the catalogue: propose a new MRP in Price' : 'The GM approves it with the product'}>
          <Input inputMode="numeric" value={d.mrp} disabled={priceLocked} onChange={(e) => set({ mrp: e.target.value.replace(/[^0-9.]/g, '') })} />
        </Field>
        <Field label="GST %">
          <Select value={d.gst_rate} onChange={(e) => set({ gst_rate: e.target.value })}>
            {['0', '5', '12', '18', '28'].map((g) => <option key={g} value={g}>{g}%</option>)}
          </Select>
        </Field>
        <Field label="HSN code"><Input value={d.hsn_code} onChange={(e) => set({ hsn_code: e.target.value.replace(/[^0-9]/g, '') })} placeholder="9403" /></Field>
        <Field label="Usual making time (days)"><Input inputMode="numeric" value={d.lead_days} onChange={(e) => set({ lead_days: e.target.value.replace(/[^0-9]/g, '') })} placeholder="45" /></Field>
        <label className="flex items-center gap-2 text-sm text-ms-ink sm:col-span-4">
          <Toggle checked={d.price_includes_gst} onChange={(v) => set({ price_includes_gst: v })} label="MRP includes GST" /> MRP includes GST
        </label>
      </section>

      <section className="grid gap-3">
        <Field label="Short description" hint="Shown in catalogues and on the website">
          <textarea rows={2} className={area} value={d.description} onChange={(e) => set({ description: e.target.value })} />
        </Field>
        <Field label="Specification printed on quotes" hint="One line per material, e.g. “Frame: virgin Jindal aluminium, powder coated”">
          <textarea rows={4} className={area} value={d.spec_text} onChange={(e) => set({ spec_text: e.target.value })} />
        </Field>
      </section>
    </div>
  );
}
