'use client';

// Spare parts needed for service tickets (cushions, covers, chains, hardware) with the shade to match, for Stores and
// Purchase to arrange.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Card, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { lineName } from '@/components/orders/ProductStrip';
import ProductPhoto from '@/components/products/ProductPhoto';
import { useLinePhotos } from '@/components/orders/useLinePhotos';
import { rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { SPARE, type SpareStatus } from '@/lib/service';

interface Spare {
  id: string; ticket_id: string; ticket_number: string; order_number: string | null; contact_name: string | null; site_city: string | null;
  description: string; shade: string | null; qty: number; spare_status: SpareStatus; visit_on: string | null; ticket_status: string;
}

export default function Spares() {
  const [rows, setRows] = useState<Spare[]>([]);
  const photos = useLinePhotos('tickets', rows.map((r) => r.ticket_id));
  const [loaded, setLoaded] = useState(false);
  const [show, setShow] = useState<'open' | 'fitted'>('open');
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    let q = supabase.from('service_spare_list').select('*').order('visit_on', { ascending: true, nullsFirst: false }).limit(300);
    q = show === 'open' ? q.neq('spare_status', 'fitted') : q.eq('spare_status', 'fitted');
    const { data } = await q;
    setRows((data as Spare[]) || []); setLoaded(true);
  }, [show]);
  useEffect(() => { load(); }, [load]);

  return (
    <>
      <PageHeader title="Spare parts" subtitle="Parts needed to fix customers' furniture, with the shade to match the original piece. Move each along until it is fitted." />
      {err && <div className="mb-4"><Notice tone="bad">{err}</Notice></div>}
      <div className="mb-4 max-w-xs">
        <Select value={show} onChange={(e) => setShow(e.target.value as 'open' | 'fitted')}>
          <option value="open">Still to fit</option><option value="fitted">Fitted</option>
        </Select>
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? (
        <Card><p className="text-sm text-ms-muted">{show === 'open' ? 'No spare parts waiting.' : 'None fitted yet.'}</p></Card>
      ) : (
        <Table head={['Part', 'Shade', 'Qty', 'For', 'Visit', 'Status']}>
          {rows.map((r) => (
            <tr key={r.id} className="border-t border-ms-line align-top">
              <td className="py-2 pr-3"><div className="flex items-center gap-2">{photos[r.ticket_id]?.length === 1 && <ProductPhoto own={photos[r.ticket_id][0].image_path} catalogue={photos[r.ticket_id][0].product?.image_path} name={lineName(photos[r.ticket_id][0])} size="xs" rounded="rounded-md" />}<span>{r.description}</span></div></td>
              <td className="py-2 pr-3">{r.shade || '—'}</td>
              <td className="py-2 pr-3">{Number(r.qty)}</td>
              <td className="py-2 pr-3"><Link className="underline" href={`/service/${r.ticket_id}`}>{r.ticket_number}</Link>
                <div className="text-xs text-ms-muted">{r.contact_name}{r.site_city ? ` · ${r.site_city}` : ''}</div></td>
              <td className="py-2 pr-3 whitespace-nowrap">{r.visit_on ? shortDate(r.visit_on) : '—'}</td>
              <td className="py-2 pr-3">
                {r.spare_status === 'fitted' ? <Badge tone="ok">Fitted</Badge> : (
                  <select className="rounded-ms border border-ms-line bg-ms-bg px-1 py-0.5 text-sm" value={r.spare_status} aria-label="Status"
                    onChange={async (e) => {
                      setErr('');
                      const { error } = await supabase.rpc('os_service_act', { p_id: r.ticket_id, p_action: 'spare', p: { line_id: r.id, status: e.target.value } });
                      if (error) setErr(rpcError(error)); else load();
                    }}>
                    {(Object.keys(SPARE) as SpareStatus[]).map((s) => <option key={s} value={s}>{SPARE[s]}</option>)}
                  </select>
                )}
              </td>
            </tr>
          ))}
        </Table>
      )}
    </>
  );
}
