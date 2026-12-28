'use client';

// One job card: the pieces to make at one work centre for one order item, who worked on it and for how long,
// its checks, scrap and offcuts. Supervisors record work for people without the tablet.

import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Steps } from '@ms/ui/components';
import { ArrowRight, MoreHorizontal } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { money, rpcError, when } from '@/lib/sales';
import { qty, shortDate, type OnHand, type StockItem } from '@/lib/purchase';
import Attachments from '@/components/os/Attachments';
import OrderProgress from '@/components/production/OrderProgress';
import { CARD_STATUS, CARD_TONE, hm, pcs, type FloorWorker, type Inspection, type JobCard, type TimeLog } from '@/lib/floor';
import MoForOrders from '@/components/factory/MoForOrders';

type Msg = { tone: 'ok' | 'bad'; text: string } | null;

export default function JobCardPage() {
  const { id } = useParams<{ id: string }>();
  const [c, setC] = useState<JobCard | null>(null);
  const [logs, setLogs] = useState<TimeLog[]>([]);
  const [checks, setChecks] = useState<Inspection[]>([]);
  const [workers, setWorkers] = useState<FloorWorker[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [msg, setMsg] = useState<Msg>(null);

  const load = useCallback(async () => {
    const [a, b, d] = await Promise.all([
      supabase.from('job_card_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('job_time_log_list').select('*').eq('job_card_id', id).order('started_at', { ascending: false }),
      supabase.from('qc_inspection_list').select('*').eq('job_card_id', id).order('created_at', { ascending: false }),
    ]);
    setC(a.data as JobCard | null);
    setLogs((b.data as TimeLog[]) || []);
    setChecks((d.data as Inspection[]) || []);
    setLoaded(true);
  }, [id]);
  useEffect(() => { load(); }, [load]);
  useEffect(() => {
    if (c?.can_run) supabase.rpc('os_floor_workers', { p_q: '' }).then(({ data }) => setWorkers((data as FloorWorker[]) || []));
  }, [c?.can_run]);

  const rpc = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setMsg(null);
    const { error } = await supabase.rpc(fn, args);
    setMsg(error ? { tone: 'bad', text: rpcError(error) } : { tone: 'ok', text: ok });
    if (!error) load();
    return !error;
  };

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!c) return <Notice>This job card was not found, or you cannot see it.</Notice>;
  const live = !['done', 'cancelled'].includes(c.status);
  const room = Math.max(Number(c.available_qty) - Number(c.done_qty), 0);
  const seesCost = logs.some((l) => l.cost != null);
  const running = logs.filter((l) => !l.ended_at);

  return (
    <>
      <div className="mb-2 text-sm"><Link href="/production/floor" className="text-ms-muted hover:text-ms-ink">← Floor today</Link></div>
      <PageHeader title={`${c.kind === 'rework' ? 'Rework: ' : ''}${c.work_centre_name} · ${c.description.replace(/^Rework: /, '')}`}
        subtitle={[c.number, c.order_number, c.plant_code ? `Plant ${c.plant_code}` : null, c.note].filter(Boolean).join(' · ')}
        actions={<div className="flex items-center gap-2"><Badge tone={c.late ? 'bad' : CARD_TONE[c.status]}>{c.late ? 'Late' : CARD_STATUS[c.status]}</Badge>
          <Link href={`/production/cards/${c.id}/print`}><Button size="sm" variant="ghost">Print card</Button></Link></div>} />
      {c.order_id && <div className="mb-3"><MoForOrders orderIds={[c.order_id]} /></div>}
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {(() => {
        const steps = c.needs_check ? ['Waiting for the step before', 'Ready to start', 'Being made', 'Quality check', 'Done'] : ['Waiting for the step before', 'Ready to start', 'Being made', 'Done'];
        const toCheck = Number(c.to_check_qty) > 0;
        const at = c.status === 'done' ? steps.length : c.status === 'waiting' ? 0 : c.status === 'ready' ? 1
          : c.needs_check && toCheck && Number(c.done_qty) >= Number(c.qty) ? 3 : 2;
        const pct = Number(c.qty) ? Math.min(100, (Number(c.done_qty) / Number(c.qty)) * 100) : 0;
        const next = c.status === 'cancelled' ? 'This card was cancelled.'
          : c.status === 'done' ? 'All pieces are finished and handed on.'
          : c.status === 'waiting' ? `Waiting for ${c.prev_step_name || 'the step before'} to finish pieces. Work can start as soon as the first ones are ready.`
          : toCheck ? `${pcs(c.to_check_qty)} piece(s) are waiting for the quality check.`
          : running.length ? `${running.map((l) => l.worker_name).join(', ')} working on it now. ${pcs(c.done_qty)} of ${pcs(c.qty)} finished.`
          : c.status === 'ready' ? `${pcs(c.kind === 'rework' ? c.qty : c.available_qty)} piece(s) ready. Start it on the ${c.work_centre_name} tablet, or press Start now.`
          : `${pcs(c.done_qty)} of ${pcs(c.qty)} finished. Carry on from the tablet.`;
        return (
          <div className="mb-5 rounded-ms border border-ms-line/70 bg-ms-surface px-5 pb-4 pt-5 shadow-ms">
            {c.status !== 'cancelled' && <Steps steps={steps} current={at} />}
            <div className="mt-4 grid gap-3 sm:grid-cols-[1fr_auto] sm:items-center">
              <div className="flex items-center gap-3 rounded-[12px] bg-ms-accent-soft px-4 py-3">
                <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-ms-accent text-white"><ArrowRight className="h-4 w-4" /></span>
                <div className="text-sm"><span className="font-bold text-ms-accent">Next step: </span><span className="font-semibold text-ms-ink">{next}</span></div>
              </div>
              <div className="min-w-[220px]">
                <div className="flex justify-between text-xs text-ms-muted"><span>{pcs(c.done_qty)} of {pcs(c.qty)} finished</span><span>{hm(c.minutes_total)} spent</span></div>
                <div className="mt-1 h-2.5 overflow-hidden rounded-full bg-ms-surface-2"><div className={`h-full rounded-full ${c.late ? 'bg-ms-bad' : 'bg-ms-ok'}`} style={{ width: `${pct}%` }} /></div>
                <div className="mt-1 text-xs text-ms-muted">{c.needs_check ? `${pcs(c.good_qty)} passed the check` : `${pcs(c.good_qty)} handed on`}{c.kind !== 'rework' ? ` · ${pcs(c.available_qty)} ready from the step before` : ''}</div>
              </div>
            </div>
          </div>
        );
      })()}
      {c.parent_card_id && <div className="mb-4"><Notice>Rework of <Link href={`/production/cards/${c.parent_card_id}`} className="font-semibold underline">{c.parent_number}</Link>. Pieces finished here count as passed on that card.</Notice></div>}
      <div className="grid gap-4 lg:grid-cols-3">
        <div className="space-y-4 lg:col-span-2">
          {c.order_id && c.kind === 'make' && <OrderProgress orderId={c.order_id} linkCards />}
          <Card title="Who worked on it" actions={running.length ? <Badge tone="warn">{running.length} working now</Badge> : undefined}>
            {logs.length === 0 ? <p className="text-sm text-ms-muted">Nobody yet. Workers start this card on the tablet by scanning their badge.</p> : (
              <ul className="divide-y divide-ms-line text-sm">
                {logs.map((l) => (
                  <li key={l.id} className="flex flex-wrap items-center justify-between gap-2 py-2">
                    <div className="min-w-0">
                      <div className="font-semibold">{l.worker_name}{!l.ended_at && <Badge tone="warn">Working now</Badge>}</div>
                      <div className="text-xs text-ms-muted">{when(l.started_at)} · {l.via === 'tablet' ? `tablet${l.kiosk_name ? ' ' + l.kiosk_name : ''}` : l.via === 'supervisor' ? 'entered by a supervisor' : 'stopped by the system'}{l.note ? ` · ${l.note}` : ''}</div>
                    </div>
                    <div className="text-right"><div className="font-semibold">{hm(l.minutes)} · {pcs(l.pieces)} pcs</div>
                      {seesCost && l.cost != null && <div className="text-xs text-ms-muted">{money(l.cost)}</div>}</div>
                  </li>
                ))}
              </ul>
            )}
            {seesCost && <p className="mt-2 text-xs text-ms-muted">Costs are from salaries and shown only to costing.</p>}
          </Card>
          <Card title="Quality checks">
            {!c.needs_check && checks.length === 0 ? <p className="text-sm text-ms-muted">No checklist for this work centre. Finished pieces go straight to the next step.</p>
              : checks.length === 0 ? <p className="text-sm text-ms-muted">Not checked yet.{Number(c.to_check_qty) > 0 ? ` ${pcs(c.to_check_qty)} piece(s) waiting.` : ''}</p> : (
              <ul className="divide-y divide-ms-line text-sm">
                {checks.map((i) => (
                  <li key={i.id} className="py-2">
                    <div className="flex items-center justify-between gap-2">
                      <span className="font-semibold">{pcs(i.qty_passed)} passed{Number(i.qty_failed) > 0 && <span className="text-ms-bad"> · {pcs(i.qty_failed)} failed</span>}</span>
                      <span className="text-xs text-ms-muted">{i.inspected_by_name} · {when(i.created_at)}</span>
                    </div>
                    {i.cause && <div className="text-xs text-ms-bad">{i.cause}</div>}
                    {i.note && <div className="text-xs text-ms-muted">{i.note}</div>}
                  </li>
                ))}
              </ul>
            )}
            {c.can_check && Number(c.to_check_qty) > 0 && <div className="mt-3"><Link href={`/production/checks?card=${c.id}`}><Button size="sm">Check {pcs(c.to_check_qty)} piece(s)</Button></Link></div>}
          </Card>
          <Attachments entityType="job_card" entityId={c.id} canAdd={c.can_run} canRemove={c.can_run} title="Drawings and photos" emptyText="No drawings or photos on this card." />
        </div>
        <div className="space-y-4">
          {c.can_run && live && <RecordWork card={c} room={room} workers={workers} running={running} rpc={rpc} />}
          <Card title="Dates">
            <dl className="space-y-1 text-sm">
              <div className="flex justify-between"><dt className="text-ms-muted">Planned start</dt><dd>{c.planned_start ? shortDate(c.planned_start) : '—'}</dd></div>
              <div className="flex justify-between"><dt className="text-ms-muted">Due</dt><dd className={c.late ? 'font-semibold text-ms-bad' : ''}>{c.due_date ? shortDate(c.due_date) : '—'}</dd></div>
              {c.started_at && <div className="flex justify-between"><dt className="text-ms-muted">Started</dt><dd>{when(c.started_at)}</dd></div>}
              {c.finished_at && <div className="flex justify-between"><dt className="text-ms-muted">Finished</dt><dd>{when(c.finished_at)}</dd></div>}
            </dl>
          </Card>
          {c.can_run && (
            <details className="group rounded-ms border border-ms-line/70 bg-ms-surface shadow-ms">
              <summary className="flex cursor-pointer list-none items-center gap-2 px-5 py-4 text-[15px] font-bold">
                <MoreHorizontal className="h-4 w-4 text-ms-muted" /> More for this card
              </summary>
              <div className="space-y-4 px-3 pb-3 [&>section]:shadow-none">
          {c.can_run && live && <CardSettings card={c} workers={workers} rpc={rpc} />}
          {c.can_run && c.order_id && <Scrap card={c} rpc={rpc} />}
          {c.can_run && live && <AskMaterial card={c} rpc={rpc} />}
              </div>
            </details>
          )}
        </div>
      </div>
    </>
  );
}

type Rpc = (fn: string, args: Record<string, unknown>, ok: string) => Promise<boolean>;

function RecordWork({ card, room, workers, running, rpc }: { card: JobCard; room: number; workers: FloorWorker[]; running: TimeLog[]; rpc: Rpc }) {
  const [worker, setWorker] = useState('');
  const [minutes, setMinutes] = useState('');
  const [pieces, setPieces] = useState('');
  const go = async (action: 'start' | 'stop' | 'add', who = worker) => {
    const ok = await rpc('os_job_card_record', { p_card: card.id, p: { worker_id: who, action, minutes, pieces } },
      action === 'start' ? 'Started.' : action === 'stop' ? 'Stopped.' : 'Work recorded.');
    if (ok) { setMinutes(''); setPieces(''); }
  };
  return (
    <Card title="Record work">
      <div className="space-y-3">
        <p className="text-xs text-ms-muted">For someone without the tablet. {room > 0 ? `${pcs(room)} piece(s) can be finished now.` : 'No pieces ready yet.'}</p>
        {running.map((l) => (
          <div key={l.id} className="flex items-center justify-between gap-2 rounded-ms border border-ms-line p-2 text-sm">
            <span>{l.worker_name} · {hm(l.minutes)}</span>
            <Button size="sm" variant="ghost" onClick={() => go('stop', l.worker_id)}>Stop{pieces ? ` with ${pieces}` : ''}</Button>
          </div>
        ))}
        <Field label="Worker">
          <Select value={worker} onChange={(e) => setWorker(e.target.value)}>
            <option value="">Pick a person</option>
            {workers.map((w) => <option key={w.id} value={w.id}>{w.full_name}{w.department ? ` · ${w.department}` : ''}</option>)}
          </Select>
        </Field>
        <div className="grid grid-cols-2 gap-2">
          <Field label="Minutes worked"><Input type="number" min="1" value={minutes} onChange={(e) => setMinutes(e.target.value)} /></Field>
          <Field label="Pieces finished"><Input type="number" min="0" step="any" value={pieces} onChange={(e) => setPieces(e.target.value)} /></Field>
        </div>
        <div className="flex flex-wrap gap-2">
          <Button size="sm" disabled={!worker || !minutes} onClick={() => go('add')}>Add finished work</Button>
          <Button size="sm" variant="ghost" disabled={!worker || room <= 0} onClick={() => go('start')}>Start now</Button>
        </div>
      </div>
    </Card>
  );
}

function CardSettings({ card, workers, rpc }: { card: JobCard; workers: FloorWorker[]; rpc: Rpc }) {
  const [f, setF] = useState({ assigned_to: card.assigned_to || '', priority: String(card.priority), note: card.note || '', due_date: card.due_date || '' });
  return (
    <Card title="Who, when, how urgent">
      <div className="space-y-3">
        <Field label="For (optional)" hint="Shown first on this person's tablet list">
          <Select value={f.assigned_to} onChange={(e) => setF({ ...f, assigned_to: e.target.value })}>
            <option value="">Anyone at this work centre</option>
            {workers.map((w) => <option key={w.id} value={w.id}>{w.full_name}</option>)}
          </Select>
        </Field>
        <div className="grid grid-cols-2 gap-2">
          <Field label="Urgency"><Select value={f.priority} onChange={(e) => setF({ ...f, priority: e.target.value })}>
            <option value="0">Normal</option><option value="1">Urgent</option><option value="2">Very urgent</option></Select></Field>
          <Field label="Due"><Input type="date" value={f.due_date} onChange={(e) => setF({ ...f, due_date: e.target.value })} /></Field>
        </div>
        <Field label="Instructions"><Input value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} placeholder="e.g. Colour: Text Brown DK" /></Field>
        <Button size="sm" onClick={() => rpc('os_job_card_update', { p_card: card.id, p: f }, 'Saved.')}>Save</Button>
      </div>
    </Card>
  );
}

function Scrap({ card, rpc }: { card: JobCard; rpc: Rpc }) {
  const [items, setItems] = useState<StockItem[]>([]);
  const [batches, setBatches] = useState<OnHand[]>([]);
  const [f, setF] = useState({ item_id: '', lot_id: '', qty: '', kind: 'scrap', note: '' });
  useEffect(() => {
    allPages(() => supabase.from('stock_item_list').select('id, name, unit, track_lots, is_stocked').eq('is_stocked', true).order('name').order('id'))
      .then(({ data }) => setItems((data as StockItem[]) || []));
  }, []);
  useEffect(() => {
    if (!f.item_id) { setBatches([]); return; }
    supabase.from('stock_on_hand').select('*').eq('item_id', f.item_id).like('location_code', '%-WIP').then(({ data }) => setBatches((data as OnHand[]) || []));
  }, [f.item_id]);
  const item = items.find((i) => i.id === f.item_id);
  const save = async () => { if (await rpc('os_job_card_scrap', { p_card: card.id, p: f }, f.kind === 'scrap' ? 'Scrap recorded.' : 'Offcut sent back to the store.')) setF({ ...f, qty: '', note: '' }); };
  return (
    <Card title="Scrap and offcuts">
      <div className="space-y-3">
        <div className="flex gap-1">
          <Button size="sm" variant={f.kind === 'scrap' ? 'primary' : 'ghost'} onClick={() => setF({ ...f, kind: 'scrap' })}>Scrap</Button>
          <Button size="sm" variant={f.kind === 'offcut' ? 'primary' : 'ghost'} onClick={() => setF({ ...f, kind: 'offcut' })}>Reusable offcut</Button>
        </div>
        <Field label="Material"><Select value={f.item_id} onChange={(e) => setF({ ...f, item_id: e.target.value, lot_id: '' })}>
          <option value="">Pick the material</option>{items.map((i) => <option key={i.id} value={i.id}>{i.name}</option>)}</Select></Field>
        {batches.some((b) => b.lot_id) && (
          <Field label="Batch"><Select value={f.lot_id} onChange={(e) => setF({ ...f, lot_id: e.target.value })}>
            <option value="">Pick the batch</option>
            {batches.filter((b) => b.lot_id).map((b) => <option key={b.lot_id!} value={b.lot_id!}>{b.lot_no} · {qty(b.qty, b.unit)} on the floor</option>)}</Select></Field>
        )}
        <Field label={`Quantity${item ? ` (${item.unit})` : ''}`}><Input type="number" min="0" step="any" value={f.qty} onChange={(e) => setF({ ...f, qty: e.target.value })} /></Field>
        <Field label="Why / what"><Input value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} placeholder={f.kind === 'scrap' ? 'e.g. Tube bent while cutting' : 'e.g. 1.2 m length, good for small frames'} /></Field>
        <p className="text-xs text-ms-muted">{f.kind === 'scrap' ? 'Goes to the scrap place and still counts as used on this order.' : 'Goes back to the store as its own batch and is taken off this order’s cost.'}</p>
        <Button size="sm" disabled={!f.item_id || !f.qty} onClick={save}>Record</Button>
      </div>
    </Card>
  );
}

function AskMaterial({ card, rpc }: { card: JobCard; rpc: Rpc }) {
  const [f, setF] = useState({ description: '', qty: '', unit: '', note: '' });
  const save = async () => { if (await rpc('os_material_request_add', { p: { ...f, job_card_id: card.id } }, 'The stores have been told.')) setF({ description: '', qty: '', unit: '', note: '' }); };
  return (
    <Card title="Ask the stores for material">
      <div className="space-y-2">
        <Input value={f.description} onChange={(e) => setF({ ...f, description: e.target.value })} placeholder="What is needed" />
        <div className="grid grid-cols-2 gap-2">
          <Input type="number" min="0" step="any" value={f.qty} onChange={(e) => setF({ ...f, qty: e.target.value })} placeholder="How much" />
          <Input value={f.unit} onChange={(e) => setF({ ...f, unit: e.target.value })} placeholder="kg, m, nos" />
        </div>
        <Button size="sm" variant="ghost" disabled={!f.description} onClick={save}>Send to the stores</Button>
      </div>
    </Card>
  );
}
