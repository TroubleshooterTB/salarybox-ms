'use client';

// Price a new size: under the size boxes of a catalogue item. When the size differs from the catalogue, the price for
// that size is worked out from the product's cost sheet (Costing checks the size rules once per product). Sales see
// the price only, never the cost. "Use this price" puts the price and the new-size cost sheet on the line.

import { useEffect, useState } from 'react';
import { Ruler } from 'lucide-react';
import { Button } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';

interface SizeQuote {
  status: 'same' | 'ok' | 'estimate' | 'too_far' | 'no_rule'; mrp?: number; catalogue_mrp?: number | null; change_pct?: number;
  limit_pct?: number; message?: string; size_text?: string;
}

const SIZE_KEYS = ['l', 'w', 'h', 'sh', 'bh', 'dia'];
const sizeOnly = (d: Record<string, string>) =>
  Object.fromEntries(SIZE_KEYS.filter((k) => Number(d[k]) > 0).map((k) => [k, Number(d[k])]));

export function SizePrice({ productId, dims, unitMrp, costSheetId, editable, costingHref, onUse }: {
  productId: string; dims: Record<string, string>; unitMrp: string | number | null; costSheetId?: string | null; editable: boolean;
  costingHref: string; onUse: (v: { unit_mrp: string; cost_sheet_id: string | null }) => void;
}) {
  const key = JSON.stringify(sizeOnly(dims));
  const [q, setQ] = useState<SizeQuote | null>(null);
  const [usedFor, setUsedFor] = useState<string>('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  useEffect(() => {
    let live = true;
    setError('');
    const t = setTimeout(async () => {
      const { data, error: e } = await supabase.rpc('os_size_price', { p_product: productId, p_dims: JSON.parse(key) });
      if (!live) return;
      if (e) { setQ(null); setError(rpcError(e)); return; }
      setQ(data as SizeQuote);
    }, 450);
    return () => { live = false; clearTimeout(t); };
  }, [productId, key]);

  if (!q || q.status === 'same') return error ? <p className="text-xs text-ms-bad">{error}</p> : null;

  const priced = q.status === 'ok' && !!costSheetId && Number(unitMrp) === Number(q.mrp) && (usedFor === key || usedFor === '');
  const use = async () => {
    setBusy(true); setError('');
    const { data, error: e } = await supabase.rpc('os_size_use', { p_product: productId, p_dims: JSON.parse(key) });
    setBusy(false);
    if (e) return setError(rpcError(e));
    const r = data as { sheet_id: string | null; mrp: number };
    setUsedFor(key);
    onUse({ unit_mrp: String(r.mrp), cost_sheet_id: r.sheet_id });
  };
  const diff = q.catalogue_mrp && q.mrp ? Math.round(((q.mrp - q.catalogue_mrp) / q.catalogue_mrp) * 100) : null;

  return (
    <div className={`rounded-ms border p-2.5 text-xs ${q.status === 'ok' ? 'border-ms-line bg-ms-surface' : 'border-ms-warn bg-ms-warn-soft'}`}>
      <div className="flex flex-wrap items-center gap-2">
        <Ruler className="h-3.5 w-3.5 text-ms-muted" />
        <span className="font-semibold">Price for this size</span>
        {q.mrp != null && (q.status === 'ok' || q.status === 'estimate') && (
          <span>
            <b className="text-sm">{money(q.mrp)}</b>{q.status === 'estimate' && ' (estimate)'}
            {q.catalogue_mrp ? <span className="text-ms-muted"> · catalogue {money(q.catalogue_mrp)}{diff != null && ` (${diff > 0 ? '+' : ''}${diff}%)`}</span> : null}
          </span>
        )}
        {priced && <span className="font-semibold text-ms-ok">✓ On this line</span>}
        {editable && q.status === 'ok' && !priced && <Button size="sm" onClick={use} disabled={busy}>{busy ? 'Pricing…' : 'Use this price'}</Button>}
        {editable && q.status !== 'ok' && <a href={costingHref} className="font-semibold text-ms-accent underline">Ask Costing</a>}
      </div>
      <p className="mt-1 text-ms-muted">{q.status === 'ok' && !priced && costSheetId && Number(unitMrp) !== Number(q.mrp)
        ? 'The size changed since this line was priced. Use the new price before sending.' : q.message}</p>
      {error && <p className="mt-1 text-ms-bad">{error}</p>}
    </div>
  );
}
