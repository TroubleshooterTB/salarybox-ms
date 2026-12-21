'use client';

// One machine: its services, breakdowns and repairs, with a sticker to print. The floor reports breakdowns from the tablet.
import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError, when } from '@/lib/sales';
import { dueText, shortDate } from '@/lib/purchase';
import { EVENT_KIND, MACHINE_STATUS, MACHINE_TONE, type Machine, type MachineEvent } from '@/lib/plan';
import { Qr } from '@/components/os/Qr';
import Attachments from '@/components/os/Attachments';
import { MachineForm, type MachineDraft } from '../MachineForm';

type Action = 'breakdown' | 'repair' | 'service' | 'hours';

export default function MachinePage() {
  const { id } = useParams<{ id: string }>();
  const [m, setM] = useState<Machine | null>(null);
  const [events, setEvents] = useState<MachineEvent[]>([]);
  const [missing, setMissing] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [edit, setEdit] = useState<MachineDraft | null>(null);
  const [act, setAct] = useState<Action | null>(null);
  const [form, setForm] = useState({ note: '', cost: '', hours: '', plan: '' });
  const [planForm, setPlanForm] = useState<{ task: string; every_days: string; every_hours: string } | null>(null);
  const [url, setUrl] = useState('');

  const load = useCallback(async () => {
    const [a, b] = await Promise.all([
      supabase.from('machine_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('machine_event_list').select('*').eq('machine_id', id).order('started_at', { ascending: false }).limit(100),
    ]);
    if (!a.data) { setMissing(true); return; }
    setM(a.data as Machine); setEvents((b.data as MachineEvent[]) || []);
  }, [id]);
  useEffect(() => { load(); setUrl(window.location.href); }, [load]);

  if (missing) return <Card><p className="text-sm text-ms-muted">Machine not found.</p></Card>;
  if (!m) return <p className="text-sm text-ms-muted">Loading…</p>;

  const record = async () => {
    const p: Record<string, unknown> = { kind: act, note: form.note || null, cost: form.cost || null, hours_reading: form.hours || null, plan_id: form.plan || null };
    const { error } = await supabase.rpc('os_machine_event', { p_machine: m.id, p });
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: act === 'breakdown' ? 'Marked down. The Factory Manager is told and today\'s plan has fewer hours.' : act === 'repair' ? 'Running again.' : 'Saved.' });
    setAct(null); setForm({ note: '', cost: '', hours: '', plan: '' }); load();
  };
  const savePlan = async () => {
    const { error } = await supabase.rpc('os_machine_plan_save', { p_machine: m.id, p: planForm });
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setPlanForm(null); load();
  };
  const stopPlan = async (planId: string, task: string) => {
    const { error } = await supabase.rpc('os_machine_plan_save', { p_machine: m.id, p: { id: planId, task, is_active: false, every_days: m.plans.find((p) => p.id === planId)?.every_days, every_hours: m.plans.find((p) => p.id === planId)?.every_hours } });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else load();
  };

  return (
    <>
      <PageHeader title={m.name} subtitle={<>{m.code}{m.work_centre_name ? ` · ${m.work_centre_name}` : ''}{m.plant_code ? ` · Plant ${m.plant_code}` : ''} · <Link href="/production/machines" className="underline">All machines</Link></>}
        actions={<div className="flex gap-2">
          <Badge tone={MACHINE_TONE[m.status]}>{MACHINE_STATUS[m.status]}</Badge>
          {m.can_edit && <Button size="sm" variant="ghost" onClick={() => setEdit({ id: m.id, code: m.code, name: m.name, work_centre_id: m.work_centre_id || '', plant_id: m.plant_id || '', make: m.make || '', model: m.model || '', serial_no: m.serial_no || '', bought_on: m.bought_on || '', hours_run: '', note: m.note || '', retired: false })}>Change</Button>}
          <Button size="sm" variant="ghost" onClick={() => window.print()}>Print sticker</Button>
        </div>} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {edit && <MachineForm draft={edit} setDraft={setEdit} onSaved={() => { setEdit(null); setMsg({ tone: 'ok', text: 'Saved.' }); load(); }} onError={(t) => setMsg({ tone: 'bad', text: t })} />}

      <div className="mb-4 grid gap-3 sm:grid-cols-4 print:hidden">
        <Stat label="Running hours" value={Number(m.hours_run).toLocaleString('en-IN')} />
        <Stat label="Next service" value={m.next_service ? shortDate(m.next_service) : '—'} note={m.next_service ? dueText(m.next_service) : undefined} />
        <Stat label="Breakdowns this year" value={m.breakdowns_year} note={m.down_hours_90 ? `${m.down_hours_90} h down in 90 days` : undefined} />
        {m.cost_year != null && <Stat label="Service and repair cost (year)" value={money(m.cost_year)} />}
      </div>

      <div className="grid gap-4 lg:grid-cols-[1fr_300px]">
        <div className="space-y-4 print:hidden">
          {m.can_record && (
            <Card title="Record">
              <div className="flex flex-wrap gap-1">
                {m.status === 'running' && <Button size="sm" variant={act === 'breakdown' ? 'accent' : 'ghost'} onClick={() => setAct('breakdown')}>It broke down</Button>}
                {m.status === 'down' && <Button size="sm" variant={act === 'repair' ? 'primary' : 'ghost'} onClick={() => setAct('repair')}>Repaired, running again</Button>}
                {m.plans.some((p) => p.is_active) && <Button size="sm" variant={act === 'service' ? 'primary' : 'ghost'} onClick={() => setAct('service')}>Service done</Button>}
                <Button size="sm" variant={act === 'hours' ? 'primary' : 'ghost'} onClick={() => setAct('hours')}>Hours reading</Button>
              </div>
              {act && (
                <div className="mt-3 grid gap-3 sm:grid-cols-3">
                  {act === 'service' && <Field label="Which service"><Select value={form.plan} onChange={(e) => setForm({ ...form, plan: e.target.value })}>
                    <option value="">Pick…</option>{m.plans.filter((p) => p.is_active).map((p) => <option key={p.id} value={p.id}>{p.task}</option>)}</Select></Field>}
                  {(act === 'service' || act === 'hours') && <Field label="Hours meter now"><Input type="number" value={form.hours} onChange={(e) => setForm({ ...form, hours: e.target.value })} /></Field>}
                  {(act === 'service' || act === 'repair') && <Field label="Cost (₹)" hint="Spares and the mechanic"><Input type="number" value={form.cost} onChange={(e) => setForm({ ...form, cost: e.target.value })} /></Field>}
                  {act !== 'hours' && <Field label={act === 'breakdown' ? 'What happened' : 'Note'}><Input value={form.note} onChange={(e) => setForm({ ...form, note: e.target.value })} /></Field>}
                  <div className="flex items-end gap-2"><Button size="sm" disabled={(act === 'service' && !form.plan) || (act === 'hours' && !form.hours)} onClick={record}>Save</Button>
                    <Button size="sm" variant="ghost" onClick={() => setAct(null)}>Cancel</Button></div>
                </div>
              )}
            </Card>
          )}

          <Card title="Service plan" actions={m.can_edit && !planForm ? <Button size="sm" variant="ghost" onClick={() => setPlanForm({ task: '', every_days: '', every_hours: '' })}>Add service</Button> : undefined}>
            {m.plans.length === 0 ? <p className="text-sm text-ms-muted">No services planned. Add one so the Factory Manager is reminded when it is due.</p> : (
              <Table head={['Service', 'Every', 'Last done', 'Due', '']}>
                {m.plans.map((p) => (
                  <tr key={p.id} className={`border-t border-ms-line ${p.is_active ? '' : 'text-ms-muted'}`}>
                    <td className="px-3 py-2">{p.task}</td>
                    <td className="px-3 py-2">{[p.every_days ? `${p.every_days} days` : '', p.every_hours ? `${p.every_hours} running hours` : ''].filter(Boolean).join(' or ')}</td>
                    <td className="px-3 py-2">{p.last_done_on ? shortDate(p.last_done_on) : '—'}{p.last_done_hours != null ? ` · at ${p.last_done_hours} h` : ''}</td>
                    <td className="px-3 py-2">{!p.is_active ? 'Stopped' : <>
                      {p.due_on && <span className={new Date(p.due_on) <= new Date() ? 'text-ms-bad' : ''}>{shortDate(p.due_on)} · {dueText(p.due_on)}</span>}
                      {p.hours_left != null && <span className={p.hours_left <= 0 ? 'text-ms-bad' : ''}>{p.due_on ? ' · ' : ''}{p.hours_left <= 0 ? 'due by hours' : `${p.hours_left} h left`}</span>}</>}</td>
                    <td className="px-3 py-2 text-right">{m.can_edit && p.is_active && <Button size="sm" variant="ghost" onClick={() => stopPlan(p.id, p.task)}>Stop</Button>}</td>
                  </tr>
                ))}
              </Table>
            )}
            {planForm && (
              <div className="mt-3 grid gap-3 sm:grid-cols-4">
                <Field label="Service"><Input value={planForm.task} onChange={(e) => setPlanForm({ ...planForm, task: e.target.value })} placeholder="e.g. Clean torch and liner" /></Field>
                <Field label="Every … days"><Input type="number" value={planForm.every_days} onChange={(e) => setPlanForm({ ...planForm, every_days: e.target.value })} /></Field>
                <Field label="or every … running hours"><Input type="number" value={planForm.every_hours} onChange={(e) => setPlanForm({ ...planForm, every_hours: e.target.value })} /></Field>
                <div className="flex items-end gap-2"><Button size="sm" disabled={!planForm.task || (!planForm.every_days && !planForm.every_hours)} onClick={savePlan}>Save</Button>
                  <Button size="sm" variant="ghost" onClick={() => setPlanForm(null)}>Cancel</Button></div>
              </div>
            )}
          </Card>

          <Card title="History">
            {events.length === 0 ? <p className="text-sm text-ms-muted">Nothing recorded yet.</p> : (
              <ul className="divide-y divide-ms-line text-sm">
                {events.map((e) => (
                  <li key={e.id} className="flex flex-wrap justify-between gap-2 py-2">
                    <span>
                      <b>{EVENT_KIND[e.kind] || e.kind}</b>{e.plan_task ? ` · ${e.plan_task}` : ''}{e.note ? ` · ${e.note}` : ''}
                      {e.kind === 'breakdown' && <span className="text-ms-muted"> · {e.ended_at ? `back after ${dur(e.started_at, e.ended_at)}` : 'still down'}</span>}
                      {e.problem_id && <span className="text-ms-muted"> · reported from the tablet</span>}
                    </span>
                    <span className="text-xs text-ms-muted">
                      {e.hours_reading != null ? `${e.hours_reading} h · ` : ''}{e.cost != null ? `${money(e.cost)} · ` : ''}{e.created_by_name || ''} · {when(e.started_at)}
                    </span>
                  </li>
                ))}
              </ul>
            )}
          </Card>
          <Attachments entityType="machine" entityId={m.id} canAdd={m.can_record} canRemove={m.can_edit} title="Photos and papers" emptyText="Bill, warranty card, manual or photos." />
        </div>

        <div className="rounded border border-ms-line p-4 text-center print:border-black">
          <Qr value={url} size={160} className="mx-auto" />
          <div className="mt-2 text-lg font-bold">{m.code}</div>
          <div className="text-sm">{m.name}</div>
          <div className="text-xs text-ms-muted">Scan to see its services and breakdowns</div>
        </div>
      </div>
    </>
  );
}

function dur(a: string, b: string) {
  const h = (new Date(b).getTime() - new Date(a).getTime()) / 3600000;
  return h < 24 ? `${Math.max(1, Math.round(h))} h` : `${Math.round(h / 24)} day(s)`;
}
