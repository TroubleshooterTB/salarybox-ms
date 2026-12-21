'use client';

// Quality checks: finished pieces waiting to be checked. Failed pieces go to the Factory Manager to decide.
import Link from 'next/link';
import { useSearchParams } from 'next/navigation';
import { Suspense, useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import Attachments from '@/components/os/Attachments';
import { pcs, type Checklist, type ChecklistItem, type Inspection, type JobCard } from '@/lib/floor';

type Yield = { work_centre_id: string; work_centre_name: string; checked: number; passed: number; first_pass_pct: number | null; top_cause: string | null };

export default function ChecksPage() {
  return <Suspense fallback={null}><Checks /></Suspense>;
}

function Checks() {
  const params = useSearchParams();
  const [cards, setCards] = useState<JobCard[]>([]);
  const [lists, setLists] = useState<Checklist[]>([]);
  const [recent, setRecent] = useState<Inspection[]>([]);
  const [yields, setYields] = useState<Yield[]>([]);
  const [open, setOpen] = useState<string | null>(params.get('card'));
  const [done, setDone] = useState<string | null>(null);
  const [loaded, setLoaded] = useState(false);
  const [lastId, setLast] = useState<string | null>(null);

  const load = useCallback(async () => {
    const [a, b, c, d] = await Promise.all([
      supabase.from('job_card_list').select('*').gt('to_check_qty', 0).order('due_date', { ascending: true, nullsFirst: false }),
      supabase.from('qc_checklist_list').select('*').eq('is_active', true),
      supabase.from('qc_inspection_list').select('*').order('created_at', { ascending: false }).limit(15),
      supabase.from('qc_yield').select('*').order('work_centre_name'),
    ]);
    setCards((a.data as JobCard[]) || []); setLists((b.data as Checklist[]) || []);
    setRecent((c.data as Inspection[]) || []); setYields((d.data as Yield[]) || []); setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const card = cards.find((c) => c.id === open);
  return (
    <>
      <PageHeader title="Quality checks" subtitle="Check finished pieces before they go to the next step. Failed pieces go to the Factory Manager to decide." />
      {done && <div className="mb-4"><Notice tone="ok">{done}</Notice></div>}
      <div className="grid gap-4 lg:grid-cols-3">
        <div className="space-y-4 lg:col-span-2">
          {card ? <CheckForm key={card.id} card={card} lists={lists} onClose={() => setOpen(null)}
            onSaved={(id, failed) => { setOpen(null); setDone(failed > 0 ? 'Saved. The failed pieces are waiting for the Factory Manager.' : 'Saved. The pieces can go to the next step.'); load(); setLast(id); }} /> : null}
          <Card title={`Waiting for a check${cards.length ? ` (${cards.length})` : ''}`}>
            {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : cards.length === 0 ? <p className="text-sm text-ms-muted">Nothing to check right now.</p> : (
              <ul className="divide-y divide-ms-line">
                {cards.map((c) => (
                  <li key={c.id} className="flex flex-wrap items-center justify-between gap-2 py-3">
                    <div className="min-w-0">
                      <div className="font-semibold">{c.work_centre_name} · {c.description}</div>
                      <div className="text-xs text-ms-muted"><Link href={`/production/cards/${c.id}`} className="underline">{c.number}</Link>{c.order_number ? ` · ${c.order_number}` : ''}{c.late ? ' · late' : ''}</div>
                    </div>
                    <div className="flex items-center gap-2">
                      <Badge tone="warn">{pcs(c.to_check_qty)} to check</Badge>
                      {c.can_check && <Button size="sm" variant={open === c.id ? 'primary' : 'ghost'} onClick={() => setOpen(c.id)}>Check</Button>}
                    </div>
                  </li>
                ))}
              </ul>
            )}
          </Card>
          <Card title="Checked recently">
            {recent.length === 0 ? <p className="text-sm text-ms-muted">No checks yet.</p> : (
              <ul className="divide-y divide-ms-line text-sm">
                {recent.map((i) => (
                  <li key={i.id} className="py-2">
                    <div className="flex flex-wrap justify-between gap-2">
                      <span><span className="font-semibold">{i.work_centre_name}</span> · <Link href={`/production/cards/${i.job_card_id}`} className="underline">{i.card_number}</Link></span>
                      <span className="text-xs text-ms-muted">{i.inspected_by_name} · {when(i.created_at)}</span>
                    </div>
                    <div>{pcs(i.qty_passed)} passed{Number(i.qty_failed) > 0 && <span className="text-ms-bad"> · {pcs(i.qty_failed)} failed: {i.cause}</span>}</div>
                  </li>
                ))}
              </ul>
            )}
          </Card>
          {lastId && <Attachments entityType="qc_inspection" entityId={lastId} canAdd canRemove title="Photos of the last check" emptyText="Add photos of the pieces you just checked." />}
        </div>
        <Card title="Passed first time (30 days)">
          {yields.length === 0 ? <p className="text-sm text-ms-muted">No checks in the last 30 days.</p> : (
            <Table head={['Work centre', 'Passed']}>
              {yields.map((y) => (
                <tr key={y.work_centre_id}>
                  <td><div>{y.work_centre_name}</div>{y.top_cause && <div className="text-xs text-ms-muted">Most common: {y.top_cause}</div>}</td>
                  <td className="text-right"><Badge tone={Number(y.first_pass_pct) >= 95 ? 'ok' : Number(y.first_pass_pct) >= 85 ? 'warn' : 'bad'}>{y.first_pass_pct ?? '—'}%</Badge>
                    <div className="text-xs text-ms-muted">{pcs(y.passed)} of {pcs(y.checked)}</div></td>
                </tr>))}
            </Table>
          )}
        </Card>
      </div>
    </>
  );
}

type Answer = { ok: boolean | null; value: string };

function CheckForm({ card, lists, onClose, onSaved }: { card: JobCard; lists: Checklist[]; onClose: () => void; onSaved: (id: string, failed: number) => void }) {
  // The checklist for this work centre; the one for the product's category is picked by the server when several apply.
  const options = useMemo(() => lists.filter((l) => l.work_centre_id === card.work_centre_id), [lists, card.work_centre_id]);
  const [listId, setListId] = useState(options[0]?.id || '');
  const list = options.find((l) => l.id === listId);
  const [answers, setAnswers] = useState<Record<number, Answer>>({});
  const [checked, setChecked] = useState(String(card.to_check_qty));
  const [failed, setFailed] = useState('0');
  const [cause, setCause] = useState('');
  const [note, setNote] = useState('');
  const [err, setErr] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  const judge = (it: ChecklistItem, a?: Answer): boolean | null => {
    if (!a) return null;
    if (it.kind === 'measure') {
      if (a.value === '') return null;
      const v = Number(a.value);
      if (it.min_value != null && v < Number(it.min_value)) return false;
      if (it.max_value != null && v > Number(it.max_value)) return false;
      return true;
    }
    return a.ok;
  };
  const items = list?.items || [];
  const anyBad = items.some((it, n) => judge(it, answers[n]) === false);
  const missing = items.some((it, n) => it.required && it.kind !== 'photo' && judge(it, answers[n]) === null);

  const save = async () => {
    setErr(null); setBusy(true);
    const results = items.map((it, n) => ({ label: it.label, kind: it.kind, ok: judge(it, answers[n]) ?? true,
      value: it.kind === 'measure' && answers[n]?.value !== '' ? Number(answers[n]?.value) : null }));
    const { data, error } = await supabase.rpc('os_qc_inspect', { p_card: card.id, p: { qty_checked: checked, qty_failed: failed, cause, note, results, checklist_id: listId || null } });
    setBusy(false);
    if (error) { setErr(rpcError(error)); return; }
    onSaved(data as string, Number(failed));
  };

  const range = (it: ChecklistItem) => [it.min_value != null ? `from ${it.min_value}` : '', it.max_value != null ? `to ${it.max_value}` : '', it.unit || ''].filter(Boolean).join(' ');
  return (
    <Card title={`Check: ${card.work_centre_name} · ${card.description}`} actions={<Button size="sm" variant="ghost" onClick={onClose}>Close</Button>}>
      <div className="space-y-4">
        <p className="text-xs text-ms-muted">{card.number}{card.order_number ? ` · ${card.order_number}` : ''} · {pcs(card.to_check_qty)} piece(s) finished and not checked yet.</p>
        {options.length > 1 && (
          <div className="flex flex-wrap gap-1">{options.map((l) => <Button key={l.id} size="sm" variant={l.id === listId ? 'primary' : 'ghost'} onClick={() => { setListId(l.id); setAnswers({}); }}>{l.name}</Button>)}</div>
        )}
        {items.length > 0 && (
          <ul className="divide-y divide-ms-line rounded-ms border border-ms-line">
            {items.map((it, n) => {
              const a = answers[n]; const verdict = judge(it, a);
              return (
                <li key={n} className="flex flex-wrap items-center justify-between gap-2 p-3">
                  <div className="min-w-0">
                    <div className="font-semibold">{it.label}{!it.required && <span className="font-normal text-ms-muted"> (if needed)</span>}</div>
                    {it.kind === 'measure' && <div className="text-xs text-ms-muted">Should be {range(it)}</div>}
                    {it.kind === 'photo' && <div className="text-xs text-ms-muted">Add the photo below after saving</div>}
                  </div>
                  {it.kind === 'measure' ? (
                    <div className="flex items-center gap-2">
                      <Input className="w-28" type="number" step="any" value={a?.value || ''} onChange={(e) => setAnswers({ ...answers, [n]: { ok: null, value: e.target.value } })} />
                      {verdict !== null && <Badge tone={verdict ? 'ok' : 'bad'}>{verdict ? 'OK' : 'Out of range'}</Badge>}
                    </div>
                  ) : it.kind === 'pass' ? (
                    <div className="flex gap-1">
                      <Button size="sm" variant={verdict === true ? 'primary' : 'ghost'} onClick={() => setAnswers({ ...answers, [n]: { ok: true, value: '' } })}>OK</Button>
                      <Button size="sm" variant={verdict === false ? 'accent' : 'ghost'} onClick={() => setAnswers({ ...answers, [n]: { ok: false, value: '' } })}>Not OK</Button>
                    </div>
                  ) : null}
                </li>
              );
            })}
          </ul>
        )}
        <div className="grid gap-3 sm:grid-cols-2">
          <Field label="Pieces checked"><Input type="number" min="0" step="any" value={checked} onChange={(e) => setChecked(e.target.value)} /></Field>
          <Field label="Pieces that failed"><Input type="number" min="0" step="any" value={failed} onChange={(e) => setFailed(e.target.value)} /></Field>
        </div>
        {(anyBad || Number(failed) > 0) && (
          <Field label="Why did they fail?"><Input value={cause} onChange={(e) => setCause(e.target.value)} placeholder="e.g. Weld gap at the back leg" /></Field>
        )}
        <Field label="Note (optional)"><Input value={note} onChange={(e) => setNote(e.target.value)} /></Field>
        {anyBad && Number(failed) === 0 && <Notice tone="warn">A check item is not OK. Enter how many pieces failed.</Notice>}
        {err && <Notice tone="bad">{err}</Notice>}
        <Button disabled={busy || missing} onClick={save}>{busy ? 'Saving…' : 'Save the check'}</Button>
        {missing && <p className="text-xs text-ms-muted">Answer every item first.</p>}
      </div>
    </Card>
  );
}
