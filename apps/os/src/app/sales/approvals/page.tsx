'use client';

// Discount approvals waiting for the signed-in manager. Approve in one tap; declining needs a reason.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { QUOTE_TYPE, ago, money, rpcError } from '@/lib/sales';

interface Row {
  approval_id: string; quote_id: string; quote_number: string | null; quote_type: string | null; brand_code: string | null;
  salesperson_name: string | null; contact_name: string | null; amount_total: number | null; total_mrp: number | null;
  requested_pct: number; request_note: string | null; requested_at: string; can_decide: boolean;
}

export default function Approvals() {
  const [rows, setRows] = useState<Row[] | null>(null);
  const [notes, setNotes] = useState<Record<string, string>>({});
  const [limit, setLimit] = useState<number | null>(null);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState<string | null>(null);

  const load = useCallback(async () => {
    const [a, l] = await Promise.all([supabase.rpc('os_my_quote_approvals'), supabase.rpc('os_discount_limit')]);
    if (a.error) setError(a.error.message);
    setRows((a.data as Row[]) || []);
    setLimit(l.data != null ? Number(l.data) : null);
  }, []);
  useEffect(() => { load(); }, [load]);

  const decide = async (r: Row, approve: boolean) => {
    setBusy(r.approval_id); setError('');
    const { error: e } = await supabase.rpc('os_quote_decide', { p_approval: r.approval_id, p_approve: approve, p_note: notes[r.approval_id] || null });
    setBusy(null);
    if (e) return setError(rpcError(e));
    load();
  };

  return (
    <>
      <PageHeader title="Approvals" subtitle={`Discount requests from your team.${limit != null ? ` You can approve up to ${limit}%.` : ''}`} />
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {!rows ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? (
        <Notice>Nothing waiting for you.</Notice>
      ) : (
        <div className="grid gap-4 lg:grid-cols-2">
          {rows.map((r) => (
            <Card key={r.approval_id}>
              <div className="flex items-start justify-between gap-3">
                <div>
                  <Link href={`/sales/quotes/${r.quote_id}`} className="font-bold hover:underline">{r.quote_number}</Link>
                  <div className="text-sm text-ms-muted">{r.contact_name} · {QUOTE_TYPE[r.quote_type || ''] || 'Quote'} · {r.brand_code}</div>
                  <div className="text-xs text-ms-muted">{r.salesperson_name} · asked {ago(r.requested_at)}</div>
                </div>
                <Badge tone={r.can_decide ? 'warn' : 'bad'}>{r.requested_pct}% off</Badge>
              </div>
              <div className="mt-3 grid grid-cols-2 gap-2 text-sm">
                <div><div className="text-xs text-ms-muted">MRP</div>{money(r.total_mrp)}</div>
                <div><div className="text-xs text-ms-muted">Quote total</div><span className="font-semibold">{money(r.amount_total)}</span></div>
              </div>
              {r.request_note && <p className="mt-2 rounded-ms bg-ms-surface-2 px-3 py-2 text-sm">“{r.request_note}”</p>}
              {r.can_decide ? (
                <div className="mt-3 space-y-2">
                  <Input placeholder="Note (needed to decline)" value={notes[r.approval_id] || ''} onChange={(e) => setNotes({ ...notes, [r.approval_id]: e.target.value })} />
                  <div className="flex gap-2">
                    <Button variant="accent" disabled={busy === r.approval_id} onClick={() => decide(r, true)}>Approve</Button>
                    <Button variant="ghost" disabled={busy === r.approval_id} onClick={() => decide(r, false)}>Decline</Button>
                  </div>
                </div>
              ) : (
                <p className="mt-3 text-xs text-ms-muted">Above your limit, or your own request. It needs someone higher up.</p>
              )}
            </Card>
          ))}
        </div>
      )}
    </>
  );
}
