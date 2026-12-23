'use client';

// Your orders and where each one is: being priced, on hold for payment, being made, on the way, delivered.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Card, PageHeader, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import ProductStrip from '@/components/orders/ProductStrip';
import { useLinePhotos } from '@/components/orders/useLinePhotos';
import { money } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { ORDER_STATUS, orderProgress, type PartnerOrderRow } from '@/lib/partners';
import { usePartner } from '../PartnerShell';

export default function PortalOrders() {
  const { home } = usePartner();
  const [rows, setRows] = useState<PartnerOrderRow[]>([]);
  const [loaded, setLoaded] = useState(false);
  const photos = useLinePhotos('partner_orders', rows.map((o) => o.id));
  useEffect(() => {
    supabase.from('partner_order_list').select('*').order('created_at', { ascending: false }).limit(200)
      .then(({ data }) => { setRows((data as PartnerOrderRow[]) || []); setLoaded(true); });
  }, []);
  return (
    <>
      <PageHeader title="Orders" subtitle="Every order you placed and where it is now." />
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? <Card><p className="text-sm text-ms-muted">No orders yet.</p></Card> : (
        <Table head={['Order', 'Placed', 'For', 'Status', 'Where it is', ...(home.owner ? ['Value'] : [])]}>
          {rows.map((o) => (
            <tr key={o.id} className="border-t border-ms-line align-top">
              <td className="py-2 pr-3"><Link className="font-medium underline" href={`/p/orders/${o.id}`}>{o.number || 'Not sent yet'}</Link>
                <div className="text-xs text-ms-muted">{o.lines} items</div><ProductStrip lines={photos[o.id]} max={4} /></td>
              <td className="py-2 pr-3 text-xs">{shortDate(o.submitted_at || o.created_at)}</td>
              <td className="py-2 pr-3 text-xs">{o.deliver_to === 'customer' ? (o.customer_name || 'My customer') : 'My store'}</td>
              <td className="py-2 pr-3"><Badge tone={ORDER_STATUS[o.status].tone}>{ORDER_STATUS[o.status].label}</Badge>
                {o.status === 'on_hold' && o.hold_reason && <div className="mt-1 max-w-[220px] text-xs text-ms-muted">{o.hold_reason}</div>}</td>
              <td className="py-2 pr-3 text-xs">{o.order_status ? orderProgress(o.order_status) : '—'}
                {(o.forecast_date || o.promised_date) && !o.delivered_at && <div className="text-ms-muted">ready by {shortDate(o.forecast_date || o.promised_date)}</div>}</td>
              {home.owner && <td className="py-2 pr-3">{money(o.total)}</td>}
            </tr>
          ))}
        </Table>
      )}
    </>
  );
}
