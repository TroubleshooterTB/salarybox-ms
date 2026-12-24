'use client';

// Speed helpers for the quote builder: sizes made before (with a Costing price for that size), ready colour combos,
// and what this customer was quoted before.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { supabase } from '@/lib/supabase';
import { money, rpcError, when } from '@/lib/sales';
import { sizeText } from '@/lib/quoteGuard';

export interface Memory {
  mine: string[];
  customer: { product_id: string; name: string; unit_mrp: number | null; discount_pct: number; number: string | null; state: string; quote_date: string | null; quote_id: string }[];
  customer_quotes: number; customer_orders: number;
}
export function useQuoteMemory(quoteId: string) {
  const [m, setM] = useState<Memory | null>(null);
  useEffect(() => { supabase.rpc('os_quote_memory', { p_quote: quoteId }).then(({ data }) => setM((data as Memory) || null)); }, [quoteId]);
  return m;
}

/** On a line: what this customer was quoted for the same product before */
export function PastPrice({ past, onUse, editable }: { past?: Memory['customer'][number]; onUse: (disc: number) => void; editable: boolean }) {
  if (!past) return null;
  return (
    <p className="flex flex-wrap items-center gap-2 text-[11px] text-ms-muted">
      <span>This customer before: <b className="text-ms-ink">{money(past.unit_mrp)}</b>{Number(past.discount_pct) ? ` at ${Number(past.discount_pct)}% off` : ''} on{' '}
        <Link href={`/sales/quotes/${past.quote_id}`} className="text-ms-accent hover:underline">{past.number || 'an earlier quote'}</Link>
        {past.state === 'confirmed' ? ' (ordered)' : ''} · {when(past.quote_date)}</span>
      {editable && Number(past.discount_pct) > 0 && <button className="font-semibold text-ms-accent hover:underline" onClick={() => onUse(Number(past.discount_pct))}>Same discount</button>}
    </p>
  );
}

interface SizeRow { dims: Record<string, number>; times: number; last_date: string | null; ordered: boolean;
  costing: { cost_sheet_id: string; costing_request_id: string | null; mrp: number | null; approved_at: string | null; sheet: string | null } | null }

/** Sizes this product was quoted in before; one with an approved Costing price can take that price in one tap. */
export function SizeMemory({ productId, current, onUse }: {
  productId: string; current: Record<string, string>;
  onUse: (dims: Record<string, string>, costing: SizeRow['costing']) => void;
}) {
  const [open, setOpen] = useState(false);
  const [rows, setRows] = useState<SizeRow[] | null>(null);
  useEffect(() => {
    if (!open || rows) return;
    supabase.rpc('os_product_size_memory', { p_product: productId }).then(({ data }) => setRows((data as SizeRow[]) || []));
  }, [open, rows, productId]);
  const same = (d: Record<string, number>) => Object.entries(d).every(([k, v]) => Number(current[k]) === Number(v));
  return (
    <div className="text-[11px]">
      <button className="font-semibold text-ms-muted hover:text-ms-ink hover:underline" onClick={() => setOpen(!open)}>{open ? 'Hide sizes made before' : 'Sizes made before'}</button>
      {open && (
        <div className="mt-1 flex flex-wrap gap-1.5">
          {!rows ? <span className="text-ms-muted">Loading…</span> : rows.length === 0 ? <span className="text-ms-muted">Not quoted in another size yet.</span> :
            rows.map((r, i) => (
              <button key={i} onClick={() => onUse(Object.fromEntries(Object.entries(r.dims).map(([k, v]) => [k, String(v)])), r.costing)}
                className={`rounded-full border px-2.5 py-1 text-left ${same(r.dims) ? 'border-ms-accent bg-ms-accent-soft' : 'border-ms-line hover:border-ms-ink'}`}>
                <b>{sizeText(r.dims)}</b> <span className="text-ms-muted">· {r.times}×{r.ordered ? ', ordered' : ''}</span>
                {r.costing?.mrp ? <span className="ml-1 font-semibold text-ms-ok">· Costing {money(r.costing.mrp)}</span> : null}
              </button>
            ))}
        </div>
      )}
    </div>
  );
}

export interface Combo { id: string; name: string; note: string | null; mine: boolean; by: string | null; choices: Record<string, string>;
  finishes: { slot: string; id: string; name: string; code: string | null; family_code: string; maker: string | null; image_path: string | null; active: boolean }[] }

export function useCombos(brandId: string | null | undefined) {
  const [list, setList] = useState<Combo[]>([]);
  const reload = () => supabase.rpc('os_finish_combo_list', { p_brand: brandId || null }).then(({ data }) => setList((data as Combo[]) || []));
  useEffect(() => { reload(); }, [brandId]); // eslint-disable-line react-hooks/exhaustive-deps
  return { list, reload };
}

/** Under a finish choice: apply a ready combo, or save the current choices as one. */
export function ComboBar({ combos, choices, brandId, onApply, onSaved }: {
  combos: Combo[]; choices: Record<string, string>; brandId: string | null | undefined;
  onApply: (c: Combo) => void; onSaved: () => void;
}) {
  const [err, setErr] = useState('');
  const save = async () => {
    const name = prompt('Name for this colour combo (e.g. "Teak and sand")');
    if (!name?.trim()) return;
    const { error } = await supabase.rpc('os_finish_combo_save', { p: { name, brand_id: brandId || null, choices } });
    if (error) setErr(rpcError(error)); else { setErr(''); onSaved(); }
  };
  return (
    <div className="mt-2 flex flex-wrap items-center gap-2 text-xs">
      {combos.length > 0 && (
        <select value="" onChange={(e) => { const c = combos.find((x) => x.id === e.target.value); if (c) onApply(c); }}
          className="h-7 rounded-ms border border-ms-line bg-ms-surface px-2 text-xs">
          <option value="">Ready colour combo…</option>
          {combos.map((c) => <option key={c.id} value={c.id}>{c.name}{c.mine ? '' : c.by ? ` · ${c.by}` : ''} ({c.finishes.map((f) => f.name).join(', ').slice(0, 60)})</option>)}
        </select>
      )}
      {Object.keys(choices).length > 0 && <button className="font-semibold text-ms-accent hover:underline" onClick={save}>Save as a combo</button>}
      {err && <span className="text-ms-bad">{err}</span>}
    </div>
  );
}
