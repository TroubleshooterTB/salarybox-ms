'use client';

// The factory stock register's inward and consumption entries (Jan 2024 – 22 Dec 2026), kept for looking up:
// what came in from which vendor, and what was used for which factory PO. Today's stock starts from the 22 Dec closing figures.
import { useEffect, useState } from 'react';
import { Badge, Input, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { when } from '@/lib/sales';

interface Row {
  id: string; entry_date: string | null; kind: 'inward' | 'store_return' | 'consumption'; item_name: string; item_code: string | null;
  qty: number | null; unit: string | null; party_name: string | null; doc_no: string | null; invoice_no: string | null;
  po_ref: string | null; finished_item: string | null; customer_name: string | null; remark: string | null;
}
const KIND: Record<Row['kind'], [string, 'ok' | 'neutral' | 'warn']> = { inward: ['Came in', 'ok'], store_return: ['Returned to store', 'neutral'], consumption: ['Used', 'warn'] };

export default function StockHistoryPage() {
  const [rows, setRows] = useState<Row[]>([]);
  const [loading, setLoading] = useState(true);
  const [kind, setKind] = useState<'all' | Row['kind']>('all');
  const [q, setQ] = useState('');
  const [term, setTerm] = useState('');

  useEffect(() => { const t = setTimeout(() => setTerm(q.trim()), 350); return () => clearTimeout(t); }, [q]);
  useEffect(() => {
    setLoading(true);
    let qr = supabase.from('stock_history_list').select('*').order('entry_date', { ascending: false, nullsFirst: false }).limit(300);
    if (kind !== 'all') qr = qr.eq('kind', kind);
    if (term) {
      const t = term.replace(/[,()]/g, ' ');
      qr = qr.or(`item_name.ilike.%${t}%,party_name.ilike.%${t}%,po_ref.ilike.%${t}%,customer_name.ilike.%${t}%,finished_item.ilike.%${t}%,invoice_no.ilike.%${t}%`);
    }
    qr.then(({ data }) => { setRows((data as Row[]) || []); setLoading(false); });
  }, [kind, term]);

  return (
    <>
      <PageHeader title="Old stock register"
        subtitle="Everything the factory stock register recorded before the system: what came in from which vendor and what was used for which factory PO. Search by item, vendor, PO number or customer." />
      <div className="mb-4 flex flex-wrap items-center gap-2">
        {(['all', 'inward', 'consumption', 'store_return'] as const).map((k) => (
          <button key={k} onClick={() => setKind(k)}
            className={`rounded-ms border px-3 py-1.5 text-sm font-semibold ${kind === k ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>
            {k === 'all' ? 'All' : KIND[k][0]}
          </button>
        ))}
        <Input placeholder="Item, vendor, PO number or customer" value={q} onChange={(e) => setQ(e.target.value)} className="ml-auto max-w-sm" />
      </div>
      {loading ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? <p className="text-sm text-ms-muted">Nothing found.</p> : (
        <div className="overflow-x-auto rounded-ms border border-ms-line">
          <table className="w-full text-sm">
            <thead className="bg-ms-surface-2 text-left text-xs text-ms-muted">
              <tr><th className="px-3 py-2">Date</th><th className="px-3 py-2">What</th><th className="px-3 py-2">Item</th><th className="px-3 py-2 text-right">Qty</th>
                <th className="px-3 py-2">Vendor / for</th><th className="px-3 py-2">Papers</th></tr>
            </thead>
            <tbody>
              {rows.map((r) => (
                <tr key={r.id} className="border-t border-ms-line align-top">
                  <td className="whitespace-nowrap px-3 py-2">{r.entry_date ? when(r.entry_date, false) : '—'}</td>
                  <td className="px-3 py-2"><Badge tone={KIND[r.kind][1]}>{KIND[r.kind][0]}</Badge></td>
                  <td className="px-3 py-2">{r.item_name}{r.item_code && <div className="text-xs text-ms-muted">{r.item_code}</div>}</td>
                  <td className="whitespace-nowrap px-3 py-2 text-right">{r.qty ?? '—'} {r.unit || ''}</td>
                  <td className="px-3 py-2 text-xs">
                    {r.kind === 'consumption'
                      ? <>{r.po_ref ? `PO ${r.po_ref}` : ''}{r.customer_name ? ` · ${r.customer_name}` : ''}{r.finished_item ? <div className="text-ms-muted">{r.finished_item}</div> : null}</>
                      : r.party_name}
                    {r.remark && <div className="text-ms-muted">{r.remark}</div>}
                  </td>
                  <td className="px-3 py-2 text-xs text-ms-muted">{[r.doc_no && `DC/LR ${r.doc_no}`, r.invoice_no && `Bill ${r.invoice_no}`, r.kind !== 'consumption' && r.po_ref && `PO ${r.po_ref}`].filter(Boolean).join(' · ') || '—'}</td>
                </tr>
              ))}
            </tbody>
          </table>
          {rows.length === 300 && <p className="px-3 py-2 text-xs text-ms-muted">Showing the latest 300. Search to narrow down.</p>}
        </div>
      )}
    </>
  );
}
