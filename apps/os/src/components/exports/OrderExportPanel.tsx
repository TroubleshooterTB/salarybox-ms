'use client';

// "Export" on the order page: for an export order, the next paper it needs and a link to its export page;
// for other orders, a way for the sales side, Operations or Accounts to make it an export order.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Button, Card } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { NEXT_TONE, type ExportRow } from '@/lib/exports';

export default function OrderExportPanel({ orderId }: { orderId: string }) {
  const [row, setRow] = useState<ExportRow | null | undefined>(undefined);
  const [canEdit, setCanEdit] = useState(false);
  useEffect(() => {
    Promise.all([
      supabase.from('export_list').select('*').eq('order_id', orderId).maybeSingle(),
      supabase.rpc('os_export_editor', { p_order: orderId }),
    ]).then(([a, b]) => { setRow((a.data as ExportRow) || null); setCanEdit(!!b.data); });
  }, [orderId]);
  if (row === undefined) return null;
  if (!row) {
    if (!canEdit) return null;
    return (
      <Card title="Export">
        <p className="text-sm text-ms-muted">Going abroad? Add the buyer, currency and delivery terms to get a proforma, export invoice and packing list.</p>
        <div className="mt-3"><Link href={`/orders/${orderId}/export`}><Button size="sm" variant="ghost">Export order</Button></Link></div>
      </Card>
    );
  }
  return (
    <Card title="Export" actions={<Link href={`/orders/${orderId}/export`}><Button size="sm" variant="ghost">Open</Button></Link>}>
      <div className="grid gap-1 text-sm">
        <div><b>{row.buyer_name}</b> · {row.buyer_country}</div>
        <div className="text-ms-muted">{row.currency} · {row.incoterm} · {row.lut ? 'Under LUT' : 'IGST paid'}</div>
        <div className="mt-1"><Badge tone={NEXT_TONE[row.next_step] || 'neutral'}>{row.next_step}</Badge></div>
      </div>
    </Card>
  );
}
