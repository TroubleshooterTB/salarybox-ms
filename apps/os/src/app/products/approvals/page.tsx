'use client';

// What waits for the GM or MD: new products and new MRPs. One tap to approve; sending back needs a note.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Check } from 'lucide-react';
import { Badge, Button, Card, Input, Notice, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import ProductPhoto from '@/components/products/ProductPhoto';
import { dimsText, rupees, type ProductRow } from '@/lib/products';

interface PriceWait { id: string; product_id: string; old_mrp: number | null; new_mrp: number; effective_on: string; note: string | null; created_at: string; proposed_by_name: string | null }

export default function ProductApprovals() {
  const [top, setTop] = useState<boolean | null>(null);
  const [products, setProducts] = useState<ProductRow[]>([]);
  const [prices, setPrices] = useState<(PriceWait & { p?: ProductRow })[]>([]);
  const [notes, setNotes] = useState<Record<string, string>>({});
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const [a, b] = await Promise.all([
      supabase.from('product_list').select('*').eq('status', 'to_approve').order('submitted_at'),
      supabase.from('product_price_history').select('*').eq('status', 'proposed').order('created_at'),
    ]);
    setProducts((a.data as ProductRow[]) || []);
    const waits = (b.data as PriceWait[]) || [];
    const ids = [...new Set(waits.map((w) => w.product_id))];
    const { data: ps } = ids.length ? await supabase.from('product_list').select('*').in('id', ids) : { data: [] };
    const byId = new Map(((ps as ProductRow[]) || []).map((x) => [x.id, x]));
    setPrices(waits.map((w) => ({ ...w, p: byId.get(w.product_id) })));
  }, []);
  useEffect(() => { load(); supabase.rpc('os_is_top_exec').then(({ data }) => setTop(!!data)); }, [load]);

  const decide = async (fn: string, id: string, approve: boolean, ok: string) => {
    const note = notes[id]?.trim() || null;
    const { error } = await supabase.rpc(fn, { p_id: id, p_approve: approve, p_note: note });
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: ok }); setNotes((n) => ({ ...n, [id]: '' })); load();
  };

  return (
    <>
      <PageHeader title="Products to approve" subtitle="New products and price changes that Design, Marketing or Costing sent. Sales can use them only after you approve." />
      {top === false && <div className="mb-3"><Notice tone="neutral">Only the GM or MD decide these. You can see what is waiting.</Notice></div>}
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}

      <Card title={`New products (${products.length})`}>
        {!products.length && <p className="text-sm text-ms-muted">Nothing waiting.</p>}
        <div className="divide-y divide-ms-line">
          {products.map((p) => (
            <div key={p.id} className="flex flex-wrap items-start gap-4 py-3">
              <ProductPhoto catalogue={p.image_path} name={p.name} size="xl" />
              <div className="min-w-[14rem] flex-1">
                <Link href={`/products/${p.id}`} className="text-base font-semibold text-ms-ink hover:text-ms-primary">{p.name}</Link>
                <div className="text-xs text-ms-muted">{[p.code, p.brand_name, p.series_name, p.collection_name, p.category_name].filter(Boolean).join(' · ')}</div>
                <div className="mt-1 text-lg font-bold">{rupees(p.proposed_mrp ?? p.mrp)} <span className="text-xs font-medium text-ms-muted">{p.price_includes_gst ? 'incl. GST' : '+ GST'}</span></div>
                <div className="text-xs text-ms-muted">{dimsText(p.dims) || 'No size given'} · {p.photos} photo{p.photos === 1 ? '' : 's'} · sent by {p.submitted_by_name || '—'}</div>
                {p.spec_text && <p className="mt-1 line-clamp-3 whitespace-pre-line text-xs text-ms-ink">{p.spec_text}</p>}
              </div>
              {top && <div className="w-full space-y-2 sm:w-64">
                <Input placeholder="Note (needed to send back)" value={notes[p.id] || ''} onChange={(e) => setNotes((n) => ({ ...n, [p.id]: e.target.value }))} />
                <div className="flex gap-2">
                  <Button onClick={() => decide('os_product_decide', p.id, true, `${p.name} approved.`)}><Check className="h-4 w-4" />Approve</Button>
                  <Button variant="ghost" disabled={!notes[p.id]?.trim()} onClick={() => decide('os_product_decide', p.id, false, `${p.name} sent back.`)}>Send back</Button>
                </div>
              </div>}
            </div>
          ))}
        </div>
      </Card>

      <div className="mt-4">
        <Card title={`New MRPs (${prices.length})`}>
          {!prices.length && <p className="text-sm text-ms-muted">Nothing waiting.</p>}
          <div className="divide-y divide-ms-line">
            {prices.map((r) => {
              const pct = r.old_mrp ? ((r.new_mrp - r.old_mrp) / r.old_mrp) * 100 : null;
              return (
                <div key={r.id} className="flex flex-wrap items-center gap-4 py-3">
                  <ProductPhoto catalogue={r.p?.image_path} name={r.p?.name} size="md" />
                  <div className="min-w-[14rem] flex-1">
                    <Link href={`/products/${r.product_id}`} className="font-semibold text-ms-ink hover:text-ms-primary">{r.p?.name || 'Product'}</Link>
                    <div className="text-sm">{rupees(r.old_mrp)} → <b>{rupees(r.new_mrp)}</b>{pct != null && <span className="ml-2"><Badge tone={pct > 0 ? 'warn' : 'ok'}>{pct > 0 ? '+' : ''}{pct.toFixed(1)}%</Badge></span>}</div>
                    <div className="text-xs text-ms-muted">from {new Date(r.effective_on).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })} · {r.proposed_by_name || '—'} · {r.note}</div>
                  </div>
                  {top && <div className="w-full space-y-2 sm:w-64">
                    <Input placeholder="Note (needed to decline)" value={notes[r.id] || ''} onChange={(e) => setNotes((n) => ({ ...n, [r.id]: e.target.value }))} />
                    <div className="flex gap-2">
                      <Button onClick={() => decide('os_price_change_decide', r.id, true, 'New MRP approved.')}><Check className="h-4 w-4" />Approve</Button>
                      <Button variant="ghost" disabled={!notes[r.id]?.trim()} onClick={() => decide('os_price_change_decide', r.id, false, 'Declined.')}>Decline</Button>
                    </div>
                  </div>}
                </div>
              );
            })}
          </div>
        </Card>
      </div>
    </>
  );
}
