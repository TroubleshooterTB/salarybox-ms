'use client';

// One stock count: what stores counted against what the system expected. Lines waiting for approval can be accepted
// (the stock is corrected at average buying price) or sent back for a count again.

import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError, when } from '@/lib/sales';
import { COUNT_STATUS, COUNT_TONE, qty, shadeText, shortDate, type CountLine, type StockCount } from '@/lib/purchase';

const STATE: Record<CountLine['state'], { label: string; tone: 'neutral' | 'ok' | 'warn' | 'bad' | 'accent' }> = {
  to_count: { label: 'Not counted yet', tone: 'neutral' }, counted: { label: 'Counted, not handed in', tone: 'accent' },
  to_approve: { label: 'To approve', tone: 'warn' }, recount: { label: 'Counting again', tone: 'accent' }, posted: { label: 'Done', tone: 'ok' },
};

export default function CountPage() {
  const { id } = useParams<{ id: string }>();
  const [c, setC] = useState<StockCount | null>(null);
  const [lines, setLines] = useState<CountLine[]>([]);
  const [missing, setMissing] = useState(false);
  const [cancelWhy, setCancelWhy] = useState('');
  const [error, setError] = useState('');

  const load = useCallback(async () => {
    const [h, l] = await Promise.all([
      supabase.from('stock_count_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('stock_count_line_list').select('*').eq('count_id', id).order('sort'),
    ]);
    if (!h.data) { setMissing(true); return; }
    setC(h.data as StockCount);
    setLines((l.data as CountLine[]) || []);
  }, [id]);
  useEffect(() => { load(); }, [load]);

  if (missing) return <Notice>This count does not exist or you cannot see it.</Notice>;
  if (!c) return <p className="text-sm text-ms-muted">Loading…</p>;
  const waiting = lines.filter((l) => l.state === 'to_approve');
  const rest = lines.filter((l) => l.state !== 'to_approve');
  const cancel = async () => {
    const { error: e } = await supabase.rpc('os_count_cancel', { p_count: c.id, p_reason: cancelWhy });
    if (e) setError(rpcError(e)); else load();
  };

  return (
    <>
      <div className="mb-2 text-sm"><Link href="/purchase/counts" className="text-ms-muted hover:text-ms-ink">← Stock counts</Link></div>
      <PageHeader title={c.number} subtitle={[c.kind === 'full' ? 'Whole place' : 'Daily count', c.location_name, shortDate(c.count_date),
        c.submitted_at ? `handed in ${when(c.submitted_at)}${c.submitted_by_name ? ' by ' + c.submitted_by_name : ''}` : null, c.note].filter(Boolean).join(' · ')}
        actions={<Badge tone={COUNT_TONE[c.status]}>{COUNT_STATUS[c.status]}</Badge>} />
      {waiting.length > 0 && (
        <Card title="Differences to approve" className="mb-4">
          <p className="mb-3 text-sm text-ms-muted">Accept to correct the stock, or send the line back to stores to count again. Before accepting, the system rechecks what it expects in case stock moved since the count.</p>
          <ul className="space-y-2">{waiting.map((l) => <Decide key={l.id} l={l} canApprove={c.can_approve} onDone={load} />)}</ul>
        </Card>
      )}
      <Card title="All lines">
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead className="border-b border-ms-line text-left text-xs uppercase tracking-wide text-ms-muted">
              <tr><th className="py-2 pr-3">Item</th><th className="py-2 pr-3 text-right">System</th><th className="py-2 pr-3 text-right">Counted</th>
                <th className="py-2 pr-3 text-right">Difference</th><th className="py-2">Status</th></tr>
            </thead>
            <tbody className="divide-y divide-ms-line">
              {[...waiting, ...rest].map((l) => (
                <tr key={l.id}>
                  <td className="py-2 pr-3"><div className="font-semibold">{l.item_name}{l.added && <span className="ml-1 text-xs font-normal text-ms-muted">(found, not on list)</span>}</div>
                    <div className="text-xs text-ms-muted">{[l.item_code, shadeText(l.shade_code, l.shade_name), l.lot_no ? 'batch ' + l.lot_no : null, l.recounts ? `counted ${l.recounts + 1} times` : null].filter(Boolean).join(' · ')}</div></td>
                  <td className="py-2 pr-3 text-right">{l.system_qty != null ? qty(l.system_qty, l.unit) : '—'}</td>
                  <td className="py-2 pr-3 text-right">{l.counted_qty != null ? qty(l.counted_qty, l.unit) : '—'}</td>
                  <td className={`py-2 pr-3 text-right ${Number(l.diff_qty) < 0 ? 'text-ms-bad' : ''}`}>{l.diff_qty != null && Number(l.diff_qty) !== 0 ? qty(l.diff_qty, l.unit) : l.diff_qty != null ? '—' : ''}
                    {l.diff_value != null && Number(l.diff_value) !== 0 && <div className="text-xs">{money(Number(l.diff_value))}</div>}</td>
                  <td className="py-2"><Badge tone={STATE[l.state].tone}>{STATE[l.state].label}</Badge></td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </Card>
      {c.can_approve && ['open', 'to_approve'].includes(c.status) && (
        <div className="mt-4 flex flex-wrap items-center gap-2">
          <Input value={cancelWhy} onChange={(e) => setCancelWhy(e.target.value)} placeholder="Why stop this count?" className="w-64" />
          <Button variant="ghost" onClick={cancel} disabled={!cancelWhy.trim()}>Stop this count</Button>
          <span className="text-xs text-ms-muted">Lines already corrected stay corrected.</span>
        </div>
      )}
      {error && <div className="mt-3"><Notice tone="bad">{error}</Notice></div>}
    </>
  );
}

function Decide({ l, canApprove, onDone }: { l: CountLine; canApprove: boolean; onDone: () => void }) {
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const act = async (action: 'approve' | 'recount') => {
    setBusy(true); setError('');
    const { error: e } = await supabase.rpc('os_count_decide', { p_line: l.id, p_action: action, p_note: note || null });
    setBusy(false);
    if (e) setError(rpcError(e)); else onDone();
  };
  const loss = Number(l.diff_qty) < 0;
  return (
    <li className="rounded-ms border border-ms-line p-3">
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div className="min-w-0"><div className="font-semibold">{l.item_name}</div>
          <div className="text-xs text-ms-muted">{[shadeText(l.shade_code, l.shade_name), l.lot_no ? 'batch ' + l.lot_no : null, l.counted_by_name ? 'counted by ' + l.counted_by_name : null].filter(Boolean).join(' · ')}</div>
          {l.note && <div className="text-xs">“{l.note}”</div>}</div>
        <div className="text-right text-sm">
          <div>System {qty(l.system_qty, l.unit)} · counted <b>{qty(l.counted_qty, l.unit)}</b></div>
          <div className={loss ? 'font-semibold text-ms-bad' : 'font-semibold text-ms-ok'}>{loss ? '' : '+'}{qty(l.diff_qty, l.unit)}{l.diff_pct != null ? ` (${l.diff_pct}%)` : ''}{l.diff_value != null ? ` · ${money(Number(l.diff_value))}` : ''}</div>
        </div>
      </div>
      {canApprove && (
        <div className="mt-2 flex flex-wrap items-center gap-2">
          <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Note (optional), e.g. spillage, mislabelled batch" className="w-full sm:w-72" />
          <Button size="sm" onClick={() => act('approve')} disabled={busy}>Accept and correct stock</Button>
          <Button size="sm" variant="ghost" onClick={() => act('recount')} disabled={busy}>Count again</Button>
        </div>
      )}
      {loss && <p className="mt-1 text-xs text-ms-muted">If less is left than is kept aside for orders, the newest holds are released and planning orders the rest.</p>}
      {error && <div className="mt-2"><Notice tone="bad">{error}</Notice></div>}
    </li>
  );
}
