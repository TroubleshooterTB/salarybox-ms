'use client';

// Cost one new product: name it, then start from a similar approved product (its lines are copied, to be checked
// line by line) or blank. The costing itself happens in the cost editor, which saves by itself and works out every
// figure on the server from approved rates.

import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button, Card, Field, Input, Notice, PageHeader } from '@ms/ui/components';
import { Search } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { type SheetListRow, type SheetView, rupees } from '@/lib/costing';
import { rpcError } from '@/lib/sales';
import { useLang } from '@/lib/costingLang';

export default function CostOneProduct() {
  const { t } = useLang();
  const router = useRouter();
  const [v, setV] = useState({ name: '', type_label: '', size_label: '', notes: '' });
  const [q, setQ] = useState('');
  const [hits, setHits] = useState<SheetListRow[]>([]);
  const [base, setBase] = useState<SheetListRow | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  useEffect(() => {
    const s = q.trim().replace(/[,()]/g, ' ');
    if (s.length < 2) { setHits([]); return; }
    const h = setTimeout(async () => {
      const { data } = await supabase.from('cost_sheet_list').select('*').eq('status', 'approved').or(`name.ilike.%${s}%,type_label.ilike.%${s}%,product_name.ilike.%${s}%`).limit(12);
      setHits((data as SheetListRow[]) || []);
    }, 250);
    return () => clearTimeout(h);
  }, [q]);

  const create = async () => {
    setError('');
    if (!v.name.trim()) return setError('Give the product a name');
    setBusy(true);
    let lines: unknown[] = [];
    let extra: Record<string, unknown> = {};
    if (base) {
      const { data, error: e } = await supabase.rpc('os_cost_sheet_view', { p_sheet: base.id });
      if (e) { setBusy(false); return setError(rpcError(e)); }
      const s = data as SheetView;
      lines = s.lines.map((l) => (l.line_type === 'material'
        ? { line_type: 'material', material_id: l.material_id, qty: l.qty, wastage_pct: l.wastage_override, note: l.note }
        : { line_type: 'fixed', head_code: l.head_code, amount: l.cost, note: l.note }));
      extra = { brand_id: s.brand_id, category_id: s.category_id, price_group: s.price_group };
    }
    const notes = [v.notes.trim(), base ? `Started from "${base.name}${base.size_label ? ` · ${base.size_label}` : ''}": check every line against the new design.` : ''].filter(Boolean).join('\n');
    const { data, error: e } = await supabase.rpc('os_cost_sheet_save', { p_sheet: null, p: { ...extra, name: v.name.trim(), type_label: v.type_label, size_label: v.size_label, notes, lines } });
    if (e) { setBusy(false); return setError(rpcError(e)); }
    router.push(`/costing/sheets/${data as string}`);
  };

  return (
    <>
      <PageHeader title={t('new_product')} subtitle="Name it, pick the most similar product we already make, and adjust the weights and amounts. For a whole client pack, use a project instead."
        actions={<Link href="/costing/projects/new"><Button variant="ghost">{t('new_project')}</Button></Link>} />
      <div className="grid gap-5 lg:grid-cols-[1fr_1fr]">
        <Card title="The product">
          <div className="space-y-3">
            <Field label="Name"><Input value={v.name} onChange={(e) => setV({ ...v, name: e.target.value })} placeholder="e.g. Reva lounge chair, wider seat" /></Field>
            <div className="grid grid-cols-2 gap-3">
              <Field label="Type"><Input value={v.type_label} onChange={(e) => setV({ ...v, type_label: e.target.value })} placeholder="Lounge chair" /></Field>
              <Field label={t('size')}><Input value={v.size_label} onChange={(e) => setV({ ...v, size_label: e.target.value })} placeholder={'W 900 x D 850 x H 780 mm'} /></Field>
            </div>
            <Field label={t('notes')}><Input value={v.notes} onChange={(e) => setV({ ...v, notes: e.target.value })} /></Field>
          </div>
        </Card>
        <Card title={t('start_from')}>
          {base ? (
            <div className="flex items-start justify-between gap-2 rounded-ms border border-ms-ink p-3">
              <div><div className="font-semibold">{base.name}</div><div className="text-xs text-ms-muted">{[base.type_label, base.size_label].filter(Boolean).join(' · ')} · {rupees(base.unit_cost)}</div></div>
              <button className="text-xs text-ms-muted hover:text-ms-bad" onClick={() => setBase(null)}>✕</button>
            </div>
          ) : (
            <>
              <div className="flex items-center gap-1 rounded-ms border border-ms-line px-2"><Search className="h-4 w-4 text-ms-muted" />
                <input className="w-full bg-transparent py-2 text-sm outline-none" value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search our approved cost sheets…" /></div>
              {hits.length > 0 && (
                <ul className="mt-2 max-h-72 divide-y divide-ms-line overflow-y-auto rounded-ms border border-ms-line text-sm">
                  {hits.map((h) => <li key={h.id}><button onClick={() => { setBase(h); setQ(''); if (!v.type_label) setV({ ...v, type_label: h.type_label || '' }); }} className="flex w-full justify-between gap-2 px-3 py-2 text-left hover:bg-ms-surface-2">
                    <span className="truncate">{h.name} <span className="text-xs text-ms-muted">{[h.type_label, h.size_label].filter(Boolean).join(' · ')}</span></span>
                    <span className="shrink-0 tabular-nums">{rupees(h.unit_cost)}</span></button></li>)}
                </ul>
              )}
              <p className="mt-2 text-xs text-ms-muted">Leave empty to {t('start_blank').toLowerCase()}.</p>
            </>
          )}
        </Card>
      </div>
      {error && <div className="mt-3"><Notice tone="bad">{error}</Notice></div>}
      <div className="mt-4"><Button variant="accent" disabled={busy} onClick={create}>{base ? 'Copy and open the cost editor' : 'Open the cost editor'}</Button></div>
    </>
  );
}
