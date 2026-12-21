'use client';

// For one order: each stocked material it needs, how much is ready in the store (kept aside or already given to
// the factory), what is still short, and when the vendor is due to deliver it. Quantities only, never prices.

import { useEffect, useState } from 'react';
import { Badge, Card } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { qty, shadeText, shortDate, type MaterialStatus as Row } from '@/lib/purchase';

export default function MaterialStatus({ orderId, locked }: { orderId: string; locked: boolean }) {
  const [rows, setRows] = useState<Row[] | null>(null);
  useEffect(() => {
    supabase.from('order_material_status').select('*').eq('order_id', orderId).order('item_name')
      .then(({ data }) => setRows((data as Row[]) || []));
  }, [orderId]);
  if (rows === null) return null;
  if (rows.length === 0) {
    return locked ? null : (
      <Card title="Materials">
        <p className="text-sm text-ms-muted">Worked out once the order&apos;s materials list is locked.</p>
      </Card>
    );
  }
  const short = rows.filter((r) => Number(r.short_qty) > 0);
  return (
    <Card title="Materials" actions={short.length === 0 ? <Badge tone="ok">All ready</Badge> : <Badge tone="warn">{short.length} waiting</Badge>}>
      <ul className="divide-y divide-ms-line text-sm">
        {rows.map((r) => {
          const ready = Number(r.reserved_qty) + Number(r.issued_qty);
          return (
            <li key={r.item_id + (r.finish_option_id || '')} className="flex flex-wrap items-center justify-between gap-2 py-2">
              <div className="min-w-0">
                <div className="font-semibold">{r.item_name}</div>
                <div className="text-xs text-ms-muted">{[shadeText(r.shade_code, r.shade_name), r.lots ? 'batch ' + r.lots : null].filter(Boolean).join(' · ') || ' '}</div>
              </div>
              <div className="text-right text-xs">
                <div>needs <b>{qty(r.need_qty, r.unit)}</b> · ready {qty(ready, r.unit)}{Number(r.issued_qty) > 0 ? ` (${qty(r.issued_qty, r.unit)} given to factory)` : ''}</div>
                {Number(r.short_qty) > 0 && (
                  <div className="text-ms-warn">{qty(r.short_qty, r.unit)} short{Number(r.on_po_qty) > 0 ? (r.po_not_approved ? ' · purchase order waiting for approval' : ` · vendor due ${shortDate(r.po_due)}`) : ' · not ordered yet'}</div>
                )}
              </div>
            </li>
          );
        })}
      </ul>
    </Card>
  );
}
