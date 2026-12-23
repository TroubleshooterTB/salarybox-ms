'use client';

// Vehicles loading or on the road, and what was delivered in the last two weeks.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Card, PageHeader, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import ProductStrip from '@/components/orders/ProductStrip';
import { useLinePhotos } from '@/components/orders/useLinePhotos';
import { when } from '@/lib/sales';
import { SHIP_MODE, type Shipment } from '@/lib/dispatch';

export default function OnTheWay() {
  const [rows, setRows] = useState<Shipment[]>([]);
  const [loaded, setLoaded] = useState(false);
  useEffect(() => {
    const since = new Date(Date.now() - 14 * 864e5).toISOString();
    supabase.from('shipment_list').select('*').neq('status', 'cancelled').or(`status.neq.delivered,delivered_at.gte.${since}`)
      .order('booked_at', { ascending: false }).then(({ data }) => { setRows((data as Shipment[]) || []); setLoaded(true); });
  }, []);
  const photos = useLinePhotos('orders', rows.map((r) => r.order_id));
  const groups: { title: string; list: Shipment[]; empty: string }[] = [
    { title: 'Loading now', list: rows.filter((r) => r.status === 'booked'), empty: 'No vehicle loading.' },
    { title: 'On the road', list: rows.filter((r) => r.status === 'loaded'), empty: 'Nothing on the road.' },
    { title: 'Delivered, last 2 weeks', list: rows.filter((r) => r.status === 'delivered'), empty: 'Nothing delivered yet.' },
  ];
  return (
    <>
      <PageHeader title="On the way" subtitle="Vehicles loading or on the road. Open one to record the delivery, with a photo and the customer's signature." />
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : (
        <div className="grid gap-6">
          {groups.map((g) => (
            <Card key={g.title} title={`${g.title} (${g.list.length})`}>
              {g.list.length === 0 ? <p className="text-sm text-ms-muted">{g.empty}</p> : (
                <Table head={['Order', 'Going to', 'How', 'Driver', 'Boxes', 'When']}>
                  {g.list.map((s) => (
                    <tr key={s.id} className="border-t border-ms-line">
                      <td className="py-2 pr-3"><Link className="font-medium hover:underline" href={`/dispatch/${s.order_id}`}>{s.order_number}</Link>
                        <div className="text-xs text-ms-muted">{s.contact_name}</div><ProductStrip lines={photos[s.order_id]} max={4} /></td>
                      <td className="py-2 pr-3">{s.site_city || '—'}</td>
                      <td className="py-2 pr-3">{SHIP_MODE[s.mode]}{s.carrier && <div className="text-xs text-ms-muted">{s.carrier}{s.ref && ` · ${s.ref}`}</div>}</td>
                      <td className="py-2 pr-3">{s.driver_name || '—'}{s.vehicle && <div className="text-xs text-ms-muted">{s.vehicle}</div>}</td>
                      <td className="py-2 pr-3">{s.status === 'booked' ? <Badge tone="accent">{s.boxes_loaded}/{s.boxes}</Badge> : s.boxes}</td>
                      <td className="py-2 whitespace-nowrap text-ms-muted">{when(s.delivered_at || s.loaded_at || s.booked_at)}
                        {s.received_by_name && <div className="text-xs">to {s.received_by_name}</div>}</td>
                    </tr>
                  ))}
                </Table>
              )}
            </Card>
          ))}
        </div>
      )}
    </>
  );
}
