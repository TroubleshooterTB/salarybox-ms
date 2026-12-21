'use client';

// MRP changes: approved new MRPs and the date they take effect. Quotes already sent and booked orders keep their
// price; the catalogue switches on the date (the 5-minute sweep applies it).

import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Notice, PageHeader, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rupees, pct } from '@/lib/costing';
import { rpcError, when } from '@/lib/sales';

interface Row { id: string; product_id: string; product_name: string; product_code: string | null; brand_code: string | null; current_mrp: number | null;
  old_mrp: number | null; new_mrp: number; effective_on: string; status: 'scheduled' | 'applied' | 'cancelled'; note: string | null;
  created_by_name: string | null; created_at: string; applied_at: string | null }

export default function PriceChanges() {
  const [rows, setRows] = useState<Row[] | null>(null);
  const [top, setTop] = useState(false);
  const [error, setError] = useState('');

  const load = useCallback(async () => {
    const [r, t] = await Promise.all([
      supabase.from('price_change_list').select('*').order('effective_on', { ascending: false }).limit(300),
      supabase.rpc('os_is_top_exec'),
    ]);
    setRows((r.data as Row[]) || []);
    setTop(t.data === true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const cancel = async (id: string) => {
    const { error: e } = await supabase.rpc('os_price_change_cancel', { p_id: id });
    if (e) return setError(rpcError(e));
    load();
  };

  return (
    <>
      <PageHeader title="MRP changes" subtitle="Approved from a cost sheet by the GM or MD. Sent quotes keep their price until they expire." />
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {!rows ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? <Notice>No MRP changes yet.</Notice> : (
        <Table head={['Product', 'Old MRP', 'New MRP', 'Change', 'From', 'Status', '']}>
          {rows.map((r) => (
            <tr key={r.id}>
              <td><div className="font-semibold">{r.product_name}</div><div className="text-xs text-ms-muted">{[r.brand_code, r.product_code, r.created_by_name].filter(Boolean).join(' · ')}</div></td>
              <td className="tabular-nums">{rupees(r.old_mrp)}</td>
              <td className="tabular-nums font-semibold">{rupees(r.new_mrp)}</td>
              <td className={`tabular-nums ${r.old_mrp && r.new_mrp > Number(r.old_mrp) ? 'text-ms-bad' : 'text-ms-ok'}`}>{r.old_mrp ? pct((r.new_mrp / Number(r.old_mrp) - 1) * 100) : '—'}</td>
              <td>{when(r.effective_on, false)}</td>
              <td><Badge tone={r.status === 'applied' ? 'ok' : r.status === 'cancelled' ? 'bad' : 'warn'}>{r.status === 'scheduled' ? 'Scheduled' : r.status === 'applied' ? 'Applied' : 'Cancelled'}</Badge></td>
              <td className="text-right">{top && r.status === 'scheduled' && <Button size="sm" variant="ghost" onClick={() => cancel(r.id)}>Cancel</Button>}</td>
            </tr>
          ))}
        </Table>
      )}
    </>
  );
}
