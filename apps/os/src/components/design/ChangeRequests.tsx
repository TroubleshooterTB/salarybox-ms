'use client';

// Change requests on a released order: anyone on the order raises one; Operations approves or declines.
// After design freeze an approved change reopens design and needs the price or cost impact noted.

import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { CHANGE_STATUS, type ChangeRow } from '@/lib/design';

export default function ChangeRequests({ orderId, lines, canRaise, frozen, onChanged }: {
  orderId: string; lines: { id: string; description: string | null }[]; canRaise: boolean; frozen: boolean;
  onChanged?: () => void;
}) {
  const [rows, setRows] = useState<ChangeRow[]>([]);
  const [line, setLine] = useState('');
  const [text, setText] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [info, setInfo] = useState('');

  const load = useCallback(async () => {
    const { data } = await supabase.from('order_change_request_list').select('*').eq('order_id', orderId).order('raised_at', { ascending: false });
    setRows((data as ChangeRow[]) || []);
  }, [orderId]);
  useEffect(() => { load(); }, [load]);

  const run = async (fn: string, args: Record<string, unknown>, msg: string) => {
    setBusy(true); setError(''); setInfo('');
    const { error: e } = await supabase.rpc(fn, args);
    setBusy(false);
    if (e) { setError(rpcError(e)); return false; }
    setInfo(msg);
    await load();
    onChanged?.();
    return true;
  };

  return (
    <Card title={`Change requests${rows.some((r) => r.status === 'open') ? ` (${rows.filter((r) => r.status === 'open').length} open)` : ''}`}>
      {rows.length === 0 && <p className="text-sm text-ms-muted">None. Customer or factory changes after release go here, so nothing is changed quietly.</p>}
      <ul className="space-y-3">
        {rows.map((r) => (
          <li key={r.id} className="border-b border-ms-line pb-3 text-sm last:border-0 last:pb-0">
            <div className="flex flex-wrap items-center gap-2">
              <Badge tone={r.status === 'open' ? 'warn' : r.status === 'approved' ? 'ok' : 'neutral'}>{CHANGE_STATUS[r.status]}</Badge>
              {r.after_freeze && <Badge tone="bad">After final sign-off</Badge>}
              {r.line_description && <span className="text-xs text-ms-muted">{r.line_description}</span>}
            </div>
            <p className="mt-1">{r.description}</p>
            <p className="text-xs text-ms-muted">{r.raised_by_name} · {when(r.raised_at)}</p>
            {r.status !== 'open' && (
              <p className="mt-1 text-xs">{r.decided_by_name}: {r.decision_note || CHANGE_STATUS[r.status]}{r.cost_note ? ` · Cost: ${r.cost_note}` : ''}</p>
            )}
            {r.status === 'open' && r.can_decide && <Decide row={r} frozen={frozen} busy={busy}
              onDecide={(ok, note, cost) => run('os_change_request_decide', { p_id: r.id, p_approve: ok, p_note: note || null, p_cost_note: cost || null },
                ok ? (frozen ? 'Change approved. Design is reopened.' : 'Change approved. The designer was told.') : 'Change declined.')} />}
          </li>
        ))}
      </ul>
      {canRaise && (
        <div className="mt-3 space-y-2 border-t border-ms-line pt-3">
          <div className="text-xs font-semibold text-ms-muted">Raise a change{frozen ? ' (design is signed off: Operations will weigh the cost)' : ''}</div>
          <Select value={line} onChange={(e) => setLine(e.target.value)}>
            <option value="">Whole order</option>
            {lines.map((l) => <option key={l.id} value={l.id}>{l.description}</option>)}
          </Select>
          <div className="flex flex-col gap-2 sm:flex-row">
            <Input value={text} onChange={(e) => setText(e.target.value)} placeholder="What should change, and who asked" />
            <Button size="sm" variant="ghost" className="shrink-0" disabled={busy || !text.trim()}
              onClick={async () => { if (await run('os_change_request_raise', { p_order: orderId, p_line: line || null, p_description: text.trim() }, 'Change request sent to Operations.')) { setText(''); setLine(''); } }}>
              Raise change
            </Button>
          </div>
        </div>
      )}
      {error && <p className="mt-2 text-xs text-ms-bad">{error}</p>}
      {info && <p className="mt-2 text-xs text-ms-ok">{info}</p>}
    </Card>
  );
}

function Decide({ row, frozen, busy, onDecide }: { row: ChangeRow; frozen: boolean; busy: boolean; onDecide: (ok: boolean, note: string, cost: string) => void }) {
  const [note, setNote] = useState('');
  const [cost, setCost] = useState('');
  const needCost = frozen || row.after_freeze;
  return (
    <div className="mt-2 space-y-2 rounded-ms bg-ms-surface-2 p-2">
      <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Decision note (needed to decline)" className="h-8" />
      {needCost && <Input value={cost} onChange={(e) => setCost(e.target.value)} placeholder="Price or cost impact (or “none”)" className="h-8" />}
      <div className="flex gap-2">
        <Button size="sm" disabled={busy || (needCost && !cost.trim())} onClick={() => onDecide(true, note, cost)}>Approve</Button>
        <Button size="sm" variant="ghost" disabled={busy || !note.trim()} onClick={() => onDecide(false, note, cost)}>Decline</Button>
      </div>
    </div>
  );
}
