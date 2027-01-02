'use client';

// Approvals: everything waiting for my decision, from every area, in one list. Swipe right (or tap Approve) to approve.
// "Approve all routine ones" approves only items with nothing unusual flagged. Each decision can be taken back from the
// item's own page where that area allows it; the server checks every decision as usual.
import Link from 'next/link';
import { useCallback, useEffect, useRef, useState } from 'react';
import { Badge, Button, Card, EmptyState, Input, Notice, PageHeader } from '@ms/ui/components';
import { CheckCircle2, ChevronRight } from 'lucide-react';
import useStore from '@/store';
import { type ApprovalItem, loadApprovals } from '@/lib/approvals';
import { ago, money } from '@/lib/sales';
import { showToast } from '@/components/os/Toast';

const KIND_TONE: Record<string, 'accent' | 'warn' | 'neutral' | 'ok' | 'bad'> = { discount: 'accent', po: 'neutral', bill: 'neutral', costing: 'warn', signoff: 'warn', signoff_md: 'bad', rework: 'warn', leave: 'ok', expense: 'ok' };

function Row({ a, onDone }: { a: ApprovalItem; onDone: (key: string, msg: string) => void }) {
  const [busy, setBusy] = useState(false);
  const [declining, setDeclining] = useState(false);
  const [note, setNote] = useState('');
  const [err, setErr] = useState('');
  const [dx, setDx] = useState(0);
  const start = useRef<number | null>(null);
  const go = async (approve: boolean) => {
    if (!a.decide) return;
    if (!approve && !note.trim()) { setDeclining(true); return; }
    setBusy(true); setErr('');
    const e = await a.decide(approve, note.trim() || null);
    setBusy(false);
    if (e) { setErr(e); setDx(0); return; }
    onDone(a.key, `${approve ? 'Approved' : 'Declined'}: ${a.title}`);
  };
  return (
    <li className="relative overflow-hidden rounded-[12px] border border-ms-line/70">
      {a.decide && <div className="absolute inset-0 flex items-center bg-ms-ok-soft pl-5 text-sm font-bold text-ms-ok">Approve</div>}
      <div className="relative bg-ms-surface px-4 py-3 transition-transform" style={{ transform: `translateX(${dx}px)` }}
        onTouchStart={(e) => { if (a.decide && !declining) start.current = e.touches[0].clientX; }}
        onTouchMove={(e) => { if (start.current != null) setDx(Math.max(0, Math.min(160, e.touches[0].clientX - start.current))); }}
        onTouchEnd={() => { const far = dx > 110; start.current = null; if (far) { setDx(160); go(true); } else setDx(0); }}>
        <div className="flex flex-wrap items-start justify-between gap-3">
          <div className="min-w-0 flex-1">
            <div className="flex flex-wrap items-center gap-2">
              <Badge tone={KIND_TONE[a.kind] || 'neutral'}>{a.kindLabel}</Badge>
              {a.why && <Badge tone="warn">Check</Badge>}
              <span className="text-xs text-ms-muted">{a.at ? ago(a.at) : ''}</span>
            </div>
            <Link href={a.href} className="mt-1 flex items-center gap-1 text-sm font-semibold hover:underline">{a.title}<ChevronRight className="h-3.5 w-3.5 text-ms-muted" /></Link>
            <div className="text-xs text-ms-muted">{a.sub}</div>
            {a.why && <div className="mt-1 text-xs font-semibold text-ms-warn">{a.why}</div>}
          </div>
          <div className="flex items-center gap-2">
            {a.amount != null && <span className="text-sm font-bold tabular-nums">{money(a.amount)}</span>}
            {a.decide ? (
              <>
                <Button size="sm" variant="ghost" disabled={busy} onClick={() => go(false)}>Decline</Button>
                <Button size="sm" disabled={busy} onClick={() => go(true)}>{busy ? '…' : 'Approve'}</Button>
              </>
            ) : <Link href={a.href}><Button size="sm" variant="ghost">Open</Button></Link>}
          </div>
        </div>
        {declining && (
          <div className="mt-2 flex gap-2">
            <Input autoFocus value={note} onChange={(e) => setNote(e.target.value)} placeholder="Why? The person is told." />
            <Button size="sm" variant="ghost" disabled={!note.trim() || busy} onClick={() => go(false)}>Decline</Button>
          </div>
        )}
        {err && <div className="mt-2"><Notice tone="bad">{err}</Notice></div>}
      </div>
    </li>
  );
}

export default function Approvals() {
  const { session } = useStore();
  const [items, setItems] = useState<ApprovalItem[] | null>(null);
  const [bulk, setBulk] = useState('');
  const load = useCallback(async () => setItems(await loadApprovals(session?.user?.id)), [session]);
  useEffect(() => { load(); }, [load]);
  const done = (key: string, msg: string) => { setItems((x) => (x || []).filter((y) => y.key !== key)); showToast(msg); };
  const routine = (items || []).filter((a) => a.routine && a.decide);
  const approveRoutine = async () => {
    setBulk('Approving…');
    let ok = 0; const fails: string[] = [];
    for (const a of routine) { const e = await a.decide!(true, 'Approved from the approvals list'); if (e) fails.push(`${a.title}: ${e}`); else ok++; }
    setBulk(''); showToast(`Approved ${ok} routine item${ok === 1 ? '' : 's'}${fails.length ? `; ${fails.length} need a look` : ''}`);
    load();
  };
  return (
    <>
      <PageHeader title="Approvals" subtitle="Everything waiting for your decision, from every area. Swipe right on a phone, or tap Approve."
        actions={routine.length > 1 ? <Button onClick={approveRoutine} disabled={!!bulk}>{bulk || `Approve all ${routine.length} routine ones`}</Button> : undefined} />
      {routine.length > 1 && <p className="-mt-3 mb-4 text-xs text-ms-muted">Routine means nothing unusual is flagged: a discount within the rules, a purchase order or bill at the agreed rates. Flagged items always need your own look.</p>}
      {items === null ? <p className="text-sm text-ms-muted">Loading…</p> : items.length === 0 ? (
        <Card><EmptyState icon={<CheckCircle2 />} title="Nothing waiting">You have no approvals pending.</EmptyState></Card>
      ) : <ul className="space-y-2">{items.map((a) => <Row key={a.key} a={a} onDone={done} />)}</ul>}
    </>
  );
}
