'use client';

import { chips, type OrderRow } from '@/lib/orders';

/** Four small kickoff checks: green done, amber waiting for someone to verify, grey open. */
export default function GateChips({ order, size = 'sm' }:
  { order: Pick<OrderRow, 'advance_ok' | 'po_ok' | 'materials_ok' | 'site_ok' | 'po_status' | 'payments_pending'>; size?: 'sm' | 'md' }) {
  return (
    <div className="flex flex-wrap gap-1">
      {chips(order).map((c) => (
        <span key={c.key} title={c.ok ? 'Done' : c.waiting ? 'Waiting for verification' : 'Open'}
          className={`inline-flex items-center gap-1 rounded-full border font-semibold ${size === 'sm' ? 'px-2 py-0.5 text-[11px]' : 'px-2.5 py-1 text-xs'} ${
            c.ok ? 'border-ms-ok bg-ms-surface text-ms-ok'
              : c.waiting ? 'border-ms-warn bg-ms-surface text-ms-warn'
                : 'border-ms-line bg-ms-surface-2 text-ms-muted'}`}>
          <span aria-hidden>{c.ok ? '✓' : c.waiting ? '…' : '○'}</span>{c.label}
        </span>
      ))}
    </div>
  );
}
