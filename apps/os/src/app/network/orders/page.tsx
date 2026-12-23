'use client';

// Partner orders: what dealers and franchises ordered. Custom items wait for our price (same working day); orders over
// the credit limit or with overdue bills wait for payment or the GM. Catalogue orders within credit book by themselves.
import Link from 'next/link';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, PageHeader, Stat, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import ProductStrip from '@/components/orders/ProductStrip';
import { useLinePhotos } from '@/components/orders/useLinePhotos';
import { money, ago } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { ORDER_STATUS, orderProgress, type PartnerOrderRow } from '@/lib/partners';

type Tab = 'waiting' | 'booked' | 'all';

export default function PartnerOrdersPage() {
  const [rows, setRows] = useState<PartnerOrderRow[]>([]);
  const photos = useLinePhotos('partner_orders', rows.map((o) => o.id));
  const [loaded, setLoaded] = useState(false);
  const [tab, setTab] = useState<Tab>('waiting');
  const load = useCallback(async () => {
    const { data } = await supabase.from('partner_order_list').select('*').neq('status', 'draft').order('submitted_at', { ascending: false }).limit(300);
    setRows((data as PartnerOrderRow[]) || []); setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);
  const shown = useMemo(() => rows.filter((r) => tab === 'all' ? true : tab === 'waiting'
    ? r.status === 'to_review' || r.status === 'on_hold' : r.status === 'accepted'), [rows, tab]);
  const review = rows.filter((r) => r.status === 'to_review');
  const hold = rows.filter((r) => r.status === 'on_hold');
  return (
    <>
      <PageHeader title="Partner orders"
        subtitle="Custom items wait for our price the same working day. Held orders go ahead by themselves once the partner pays, or when the GM releases them." />
      <div className="mb-4 grid grid-cols-2 gap-3 sm:grid-cols-4">
        <Stat label="To price" value={review.length} note={review.length ? `oldest ${ago(review[review.length - 1].submitted_at)}` : undefined} />
        <Stat label="On hold for payment" value={hold.length} />
        <Stat label="Booked this month" value={rows.filter((r) => r.status === 'accepted' && (r.submitted_at || '') >= new Date().toISOString().slice(0, 8) + '01').length} />
        <Stat label="Value booked this month" value={money(rows.filter((r) => r.status === 'accepted' && (r.submitted_at || '') >= new Date().toISOString().slice(0, 8) + '01').reduce((s, r) => s + Number(r.total || 0), 0))} />
      </div>
      <div className="mb-4 flex gap-2">
        {(['waiting', 'booked', 'all'] as Tab[]).map((t) => (
          <Button key={t} size="sm" variant={tab === t ? 'primary' : 'ghost'} onClick={() => setTab(t)}>
            {t === 'waiting' ? 'Waiting for us' : t === 'booked' ? 'Booked' : 'All'}
          </Button>
        ))}
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? (
        <Card><p className="text-sm text-ms-muted">{tab === 'waiting' ? 'Nothing waiting. Catalogue orders within credit book by themselves.' : 'No orders here.'}</p></Card>
      ) : (
        <Table head={['Order', 'Partner', 'Deliver to', 'Status', 'Where it is', 'Value']}>
          {shown.map((r) => (
            <tr key={r.id} className="border-t border-ms-line align-top">
              <td className="py-2 pr-3"><Link className="font-medium underline" href={`/network/orders/${r.id}`}>{r.number}</Link>
                <div className="text-xs text-ms-muted">{shortDate(r.submitted_at)} · {r.lines} items{r.custom_lines ? ` · ${r.custom_lines} custom` : ''}</div><ProductStrip lines={photos[r.id]} max={4} /></td>
              <td className="py-2 pr-3">{r.partner_name}</td>
              <td className="py-2 pr-3 text-xs">{r.deliver_to === 'customer' ? `Their customer${r.customer_name ? `: ${r.customer_name}` : ''}${r.site_city ? `, ${r.site_city}` : ''}` : 'Their store'}</td>
              <td className="py-2 pr-3"><Badge tone={ORDER_STATUS[r.status].tone}>{ORDER_STATUS[r.status].label}</Badge>
                {r.hold_reason && <div className="mt-1 max-w-[240px] text-xs text-ms-muted">{r.hold_reason}</div>}</td>
              <td className="py-2 pr-3 text-xs">{r.order_number ? <><Link className="underline" href={`/orders/${r.order_id}`}>{r.order_number}</Link><div>{orderProgress(r.order_status)}</div></> : '—'}</td>
              <td className="py-2 pr-3">{money(r.total)}</td>
            </tr>
          ))}
        </Table>
      )}
    </>
  );
}
