'use client';

// Sign-off by the GM or MD on a purchase order or bill: shown when the amount is over a limit or takes a budget over.
// While one waits, the normal approver can do nothing more; the GM or MD signs it off or refuses it here or in Approvals.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Field, Input, Notice } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, money } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';

export interface SignoffRow {
  id: string; doc_type: string; doc_id: string; doc_number: string | null; title: string; amount: number; head_code: string | null;
  head_name: string | null; level: 'gm' | 'md'; zone: 'yellow' | 'red'; reasons: string[]; justification: string | null;
  status: 'pending' | 'approved' | 'declined' | 'cancelled'; asked_by_name: string | null; asked_at: string;
  decided_by_name: string | null; decided_at: string | null; decision_note: string | null; href: string; can_decide: boolean;
}

export const levelName = (l: string) => (l === 'md' ? 'MD' : 'GM');

export function ZoneBadge({ zone }: { zone: string }) {
  return <Badge tone={zone === 'red' ? 'bad' : zone === 'yellow' ? 'warn' : zone === 'green' ? 'ok' : 'neutral'}>
    {zone === 'red' ? 'Red zone' : zone === 'yellow' ? 'Yellow zone' : zone === 'green' ? 'Within budget' : 'No budget'}</Badge>;
}

const HEADS: { code: string; name: string }[] = [
  { code: 'materials', name: 'Raw materials and bought items' }, { code: 'job_work', name: 'Job work' },
  { code: 'installation', name: 'Installation contractors' }, { code: 'marketing', name: 'Marketing' }, { code: 'overheads', name: 'Office and other bills' },
];

export default function SignoffPanel({ docType, docId, status, onChange, onPending }: {
  docType: 'purchase_order' | 'vendor_bill'; docId: string; status: string; onChange?: () => void;
  /** Pass a state setter (stable), told whether a sign-off waits. */
  onPending?: (pending: boolean) => void;
}) {
  const [rows, setRows] = useState<SignoffRow[]>([]);
  const [hd, setHd] = useState<{ head: string | null; usual: string | null; can_set: boolean } | null>(null);
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const [a, b] = await Promise.all([
      supabase.from('signoff_list').select('*').eq('doc_type', docType).eq('doc_id', docId).order('asked_at', { ascending: false }),
      supabase.rpc('os_doc_budget_head', { p_type: docType, p_id: docId }),
    ]);
    const r = (a.data as SignoffRow[]) || [];
    setRows(r); onPending?.(r.some((x) => x.status === 'pending'));
    setHd((b.data as typeof hd) || null);
  }, [docType, docId, onPending]);
  useEffect(() => { load(); }, [load, status]);

  const decide = async (approve: boolean) => {
    const p = rows.find((x) => x.status === 'pending');
    if (!p) return;
    if (!approve && !note.trim()) { setErr('Say why it is refused; the person is told.'); return; }
    setBusy(true); setErr('');
    const { error } = await supabase.rpc('os_signoff_decide', { p_id: p.id, p_approve: approve, p_note: note.trim() || null });
    setBusy(false);
    if (error) { setErr(rpcError(error)); return; }
    setNote(''); load(); onChange?.();
  };
  const setHead = async (code: string) => {
    setErr('');
    const { error } = await supabase.rpc('os_set_budget_head', { p_type: docType, p_id: docId, p_head: code || null });
    if (error) setErr(rpcError(error)); else { load(); onChange?.(); }
  };

  const pending = rows.find((x) => x.status === 'pending');
  const last = rows[0];
  const showHead = !!hd?.can_set && !pending;
  const head = hd?.head || null; const defaultHead = hd?.usual || null;

  return (
    <>
      {showHead && (
        <div className="mb-3 flex flex-wrap items-center gap-2 text-sm">
          <span className="text-ms-muted">Counts against the budget for</span>
          <select className="rounded-[10px] border border-ms-line bg-ms-surface px-2 py-1 text-sm" value={head || ''} onChange={(e) => setHead(e.target.value)}>
            <option value="">{HEADS.find((h) => h.code === defaultHead)?.name || 'Not counted (follows its PO)'} (usual)</option>
            {HEADS.filter((h) => h.code !== defaultHead).map((h) => <option key={h.code} value={h.code}>{h.name}</option>)}
          </select>
        </div>
      )}
      {pending && (
        <div className="mb-4 rounded-ms border border-ms-warn/40 bg-ms-warn-soft px-4 py-3">
          <div className="flex flex-wrap items-center gap-2 text-sm font-bold text-ms-ink">
            Waiting for the {levelName(pending.level)} to sign off <ZoneBadge zone={pending.zone} />
          </div>
          <div className="mt-1 text-xs text-ms-muted">Checked by {pending.asked_by_name || '—'} on {shortDate(pending.asked_at.slice(0, 10))} · {money(pending.amount)}</div>
          <ul className="ml-4 mt-2 list-disc text-sm">{pending.reasons.map((r) => <li key={r}>{r}</li>)}</ul>
          {pending.justification && <p className="mt-2 text-sm"><b>Why it is needed:</b> {pending.justification}</p>}
          {pending.can_decide && (
            <div className="mt-3 grid gap-2 sm:grid-cols-[1fr_auto_auto] sm:items-end">
              <Field label="Note" hint="Needed to refuse"><Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="e.g. Fine for this month" /></Field>
              <Button disabled={busy} onClick={() => decide(true)}>Sign off</Button>
              <Button variant="ghost" disabled={busy} onClick={() => decide(false)}>Refuse</Button>
            </div>
          )}
        </div>
      )}
      {!pending && last && last.status === 'approved' && (
        <div className="mb-4"><Notice tone="ok">Signed off by {last.decided_by_name || 'the ' + levelName(last.level)}{last.decided_at ? ` on ${shortDate(last.decided_at.slice(0, 10))}` : ''}: {last.reasons.join('; ')}{last.decision_note ? ` · “${last.decision_note}”` : ''}</Notice></div>
      )}
      {!pending && last && last.status === 'declined' && status === 'draft' && (
        <div className="mb-4"><Notice tone="bad">The {levelName(last.level)} refused the sign-off{last.decided_by_name ? ` (${last.decided_by_name})` : ''}: {last.decision_note}</Notice></div>
      )}
      {err && <div className="mb-4"><Notice tone="bad">{err}</Notice></div>}
    </>
  );
}
