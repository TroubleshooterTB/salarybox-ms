'use client';

// Approvals waiting for the signed-in manager: discounts above the salesperson's limit, and prices below the
// margin floor (GM / MD only, who see the margin per line), and payment terms that are not usual for the
// segment (Sales Head, GM, MD). Approve in one tap; declining needs a reason.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { QUOTE_TYPE, ago, money, rpcError } from '@/lib/sales';

interface Row {
  approval_id: string; quote_id: string; quote_number: string | null; quote_type: string | null; brand_code: string | null;
  salesperson_name: string | null; contact_name: string | null; amount_total: number | null; total_mrp: number | null;
  requested_pct: number; request_note: string | null; requested_at: string; can_decide: boolean;
  reason: 'discount' | 'pricing' | 'both'; is_top_exec: boolean;
}
interface Margin { line_id: string; description: string | null; qty: number; net_amount: number; unit_cost: number | null; cost_total: number | null;
  margin_pct: number | null; floor_pct: number | null; below: boolean; has_cost: boolean; from_request: boolean }

interface TermsRow { quote_id: string; quote_number: string | null; contact_name: string | null; salesperson_name: string | null; segment_code: string | null;
  amount_total: number | null; schedule_name: string; usual_name: string | null; request_note: string | null; asked_at: string }

export default function Approvals() {
  const [terms, setTerms] = useState<TermsRow[]>([]);
  const [rows, setRows] = useState<Row[] | null>(null);
  const [notes, setNotes] = useState<Record<string, string>>({});
  const [limit, setLimit] = useState<number | null>(null);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState<string | null>(null);
  const [margins, setMargins] = useState<Record<string, Margin[]>>({});

  const load = useCallback(async () => {
    const [a, l, t] = await Promise.all([supabase.rpc('os_my_quote_approvals'), supabase.rpc('os_discount_limit'), supabase.rpc('os_my_terms_approvals')]);
    setTerms((t.data as TermsRow[]) || []);
    if (a.error) setError(a.error.message);
    const list = (a.data as Row[]) || [];
    setRows(list);
    const tops = list.filter((r) => r.is_top_exec && r.reason !== 'discount');
    const res = await Promise.all(tops.map((r) => supabase.rpc('os_quote_margin', { p_quote: r.quote_id })));
    setMargins(Object.fromEntries(tops.map((r, i) => [r.quote_id, (res[i].data as Margin[]) || []])));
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

  const decideTerms = async (t: TermsRow, approve: boolean) => {
    setBusy(t.quote_id); setError('');
    const { error: e } = await supabase.rpc('os_quote_terms_decide', { p_quote: t.quote_id, p_approve: approve, p_note: notes[t.quote_id] || null });
    setBusy(null);
    if (e) return setError(rpcError(e));
    load();
  };

  return (
    <>
      <PageHeader title="Approvals" subtitle={`Discount, pricing and payment terms requests from your team.${limit != null ? ` You can approve discounts up to ${limit}%.` : ''}`} />
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {terms.length > 0 && (
        <div className="mb-5 grid gap-4 lg:grid-cols-2">
          {terms.map((t) => (
            <Card key={t.quote_id}>
              <div className="flex items-start justify-between gap-3">
                <div>
                  <Link href={`/sales/quotes/${t.quote_id}`} className="font-bold hover:underline">{t.quote_number}</Link>
                  <div className="text-sm text-ms-muted">{t.contact_name} · {money(t.amount_total)}</div>
                  <div className="text-xs text-ms-muted">{t.salesperson_name} · asked {ago(t.asked_at)}</div>
                </div>
                <Badge tone="warn">Payment terms</Badge>
              </div>
              <p className="mt-3 text-sm"><b>{t.schedule_name}</b>{t.usual_name ? <span className="text-ms-muted"> instead of the usual “{t.usual_name}”</span> : null}</p>
              {t.request_note && <p className="mt-2 rounded-ms bg-ms-surface-2 px-3 py-2 text-sm">“{t.request_note}”</p>}
              <div className="mt-3 space-y-2">
                <Input placeholder="Note (needed to decline)" value={notes[t.quote_id] || ''} onChange={(e) => setNotes({ ...notes, [t.quote_id]: e.target.value })} />
                <div className="flex gap-2">
                  <Button variant="accent" disabled={busy === t.quote_id} onClick={() => decideTerms(t, true)}>Approve terms</Button>
                  <Button variant="ghost" disabled={busy === t.quote_id} onClick={() => decideTerms(t, false)}>Decline</Button>
                </div>
              </div>
            </Card>
          ))}
        </div>
      )}
      {!rows ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? (
        terms.length ? null : <Notice>Nothing waiting for you.</Notice>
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
                <div className="flex flex-col items-end gap-1">
                  {r.reason !== 'pricing' && <Badge tone={r.can_decide ? 'warn' : 'bad'}>{r.requested_pct}% off</Badge>}
                  {r.reason !== 'discount' && <Badge tone="bad">Pricing: below margin floor</Badge>}
                </div>
              </div>
              <div className="mt-3 grid grid-cols-2 gap-2 text-sm">
                <div><div className="text-xs text-ms-muted">MRP</div>{money(r.total_mrp)}</div>
                <div><div className="text-xs text-ms-muted">Quote total</div><span className="font-semibold">{money(r.amount_total)}</span></div>
              </div>
              {margins[r.quote_id]?.length > 0 && (
                <table className="mt-3 w-full text-xs">
                  <thead><tr className="text-left text-ms-muted"><th className="py-1">Line</th><th className="py-1 text-right">Net</th><th className="py-1 text-right">Cost</th><th className="py-1 text-right">Margin</th></tr></thead>
                  <tbody>
                    {margins[r.quote_id].map((m) => (
                      <tr key={m.line_id} className="border-t border-ms-line">
                        <td className="max-w-[180px] truncate py-1">{m.description}{m.from_request ? ' (costed)' : ''}</td>
                        <td className="py-1 text-right tabular-nums">{money(m.net_amount)}</td>
                        <td className="py-1 text-right tabular-nums">{m.has_cost ? money(m.cost_total) : <span className="text-ms-warn">no cost sheet</span>}</td>
                        <td className={`py-1 text-right font-semibold tabular-nums ${m.below ? 'text-ms-bad' : 'text-ms-ok'}`}>{m.margin_pct != null ? `${Number(m.margin_pct).toFixed(1)}%` : '—'}{m.floor_pct != null && <span className="font-normal text-ms-muted"> / {Number(m.floor_pct)}%</span>}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              )}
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
                <p className="mt-3 text-xs text-ms-muted">{r.reason !== 'discount' && !r.is_top_exec ? 'Prices below the margin floor need the GM or MD.' : 'Above your limit, or your own request. It needs someone higher up.'}</p>
              )}
            </Card>
          ))}
        </div>
      )}
    </>
  );
}
