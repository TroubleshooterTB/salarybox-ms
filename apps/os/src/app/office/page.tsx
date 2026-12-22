'use client';

// Filing and payment deadlines: GST, TDS, PF, ESI, PT, ITC-04, ROC and any licence renewals, each with an owner who
// is reminded 7, 3 and 1 day before. Marking one done needs the challan or acknowledgement number, or the proof.
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { AlertTriangle, CalendarClock, CheckCircle2 } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { KIND, MONTHS, REPEAT, dueText, dueTone, openStored, uploadOfficeFile, useStaff } from '@/lib/office';

interface Task { id: string; rule_id: string | null; title: string; period: string | null; due_on: string; owner_id: string | null; owner_name: string | null; status: string; reference: string | null; proof_path: string | null; note: string | null; done_at: string | null; done_by_name: string | null; kind: string | null; rule_note: string | null; days_left: number }
interface Rule { id: string; title: string; kind: string; repeat: string; due_day: number; due_months: number[]; once_on: string | null; owner_role: string | null; owner_role_name: string | null; owner_id: string | null; owner_name: string | null; note: string | null; active: boolean }

export default function DeadlinesPage() {
  const access = useWorkspaceAccess();
  const staffOk = access.can('office', 'edit');
  const staff = useStaff();
  const [tasks, setTasks] = useState<Task[]>([]);
  const [rules, setRules] = useState<Rule[]>([]);
  const [open, setOpen] = useState<string | null>(null);
  const [x, setX] = useState<Record<string, string>>({});
  const [file, setFile] = useState<File | null>(null);
  const [edit, setEdit] = useState<Record<string, unknown> | null>(null);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const [t, r] = await Promise.all([
      supabase.from('compliance_task_list').select('*').order('due_on'),
      supabase.from('compliance_rule_list').select('*').order('title'),
    ]);
    setTasks((t.data as Task[]) || []); setRules((r.data as Rule[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  const openTasks = useMemo(() => tasks.filter((t) => t.status === 'open'), [tasks]);
  const done = useMemo(() => tasks.filter((t) => t.status !== 'open').sort((a, b) => (b.done_at || '').localeCompare(a.done_at || '')).slice(0, 12), [tasks]);

  const finish = async (t: Task, status: 'done' | 'not_needed') => {
    setMsg(null);
    try {
      const proof = file ? await uploadOfficeFile('proofs', file) : null;
      const { error } = await supabase.rpc('os_compliance_done', { p_id: t.id, p_status: status, p_reference: x.reference || null, p_proof: proof, p_note: x.note || null });
      if (error) throw error;
      setMsg({ tone: 'ok', text: status === 'done' ? `${t.title} marked done.` : 'Marked not needed this time.' });
      setOpen(null); setX({}); setFile(null); load();
    } catch (e) { setMsg({ tone: 'bad', text: rpcError(e as { message?: string }) }); }
  };
  const saveRule = async () => {
    if (!edit) return;
    setMsg(null);
    const { error } = await supabase.rpc('os_compliance_rule_save', { p: edit });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: 'Saved. The dates for the next 45 days are planned.' }); setEdit(null); load(); }
  };
  const months = (edit?.due_months as number[]) || [];

  return (
    <>
      <PageHeader title="Deadlines" subtitle="Filing and payment due dates (GST, TDS, PF, ESI, ROC, licences). Each has an owner who is reminded 7, 3 and 1 day before; a missed one goes to the GM." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-4 grid gap-3 sm:grid-cols-3">
        <Stat label="Late" value={String(openTasks.filter((t) => t.days_left < 0).length)} icon={<AlertTriangle />} tone={openTasks.some((t) => t.days_left < 0) ? 'bad' : 'ok'} />
        <Stat label="Due in 7 days" value={String(openTasks.filter((t) => t.days_left >= 0 && t.days_left <= 7).length)} icon={<CalendarClock />} tone="accent" />
        <Stat icon={<CheckCircle2 />} label="Done this month" value={String(tasks.filter((t) => t.status === 'done' && (t.done_at || '').slice(0, 7) === new Date().toISOString().slice(0, 7)).length)} />
      </div>

      <Card title="Coming up">
        {openTasks.length === 0 && <p className="text-sm text-ms-muted">Nothing due in the next 45 days.</p>}
        <div className="divide-y divide-ms-line">
          {openTasks.map((t) => (
            <div key={t.id} className="py-2.5">
              <div className="flex flex-wrap items-center gap-2">
                <div className="min-w-0 flex-1">
                  <div className="text-sm font-semibold">{t.title} <span className="font-normal text-ms-muted">· {t.period}</span></div>
                  <div className="text-xs text-ms-muted">{shortDate(t.due_on)} · {t.owner_name || 'No owner'}{t.rule_note ? ` · ${t.rule_note}` : ''}</div>
                </div>
                <Badge tone={dueTone(t.days_left)}>{dueText(t.days_left)}</Badge>
                <Button size="sm" variant="ghost" onClick={() => { setOpen(open === t.id ? null : t.id); setX({}); setFile(null); }}>{open === t.id ? 'Close' : 'Mark done'}</Button>
              </div>
              {open === t.id && (
                <div className="mt-2 grid items-end gap-2 sm:grid-cols-[1fr_1fr_1fr_auto_auto]">
                  <Field label="Challan / acknowledgement no."><Input value={x.reference || ''} placeholder="e.g. ARN AA2701260012345" onChange={(e) => setX({ ...x, reference: e.target.value })} /></Field>
                  <Field label="Proof (optional)"><Input type="file" accept="image/*,application/pdf" onChange={(e) => setFile(e.target.files?.[0] || null)} /></Field>
                  <Field label="Note" hint="Needed for not needed"><Input value={x.note || ''} onChange={(e) => setX({ ...x, note: e.target.value })} /></Field>
                  <Button onClick={() => finish(t, 'done')}>Done</Button>
                  <Button variant="ghost" onClick={() => finish(t, 'not_needed')}>Not needed</Button>
                </div>
              )}
            </div>
          ))}
        </div>
      </Card>

      <div className="mt-4 grid gap-4 lg:grid-cols-2">
        <Card title="Done recently">
          {done.length === 0 && <p className="text-sm text-ms-muted">Nothing yet.</p>}
          <div className="divide-y divide-ms-line">
            {done.map((t) => (
              <div key={t.id} className="flex items-center gap-2 py-2 text-sm">
                <div className="min-w-0 flex-1">
                  <div className="font-semibold">{t.title} <span className="font-normal text-ms-muted">· {t.period}</span></div>
                  <div className="text-xs text-ms-muted">{t.status === 'done' ? `${t.reference || 'Proof attached'} · ${t.done_by_name || ''}` : `Not needed: ${t.note}`}</div>
                </div>
                {t.proof_path && <Button size="sm" variant="ghost" onClick={() => openStored(t.proof_path!)}>Proof</Button>}
                <Badge tone={t.status === 'done' ? 'ok' : 'neutral'}>{t.status === 'done' ? 'Done' : 'Not needed'}</Badge>
              </div>
            ))}
          </div>
        </Card>

        <Card title="Deadlines we track" actions={staffOk && <Button size="sm" variant="ghost" onClick={() => setEdit(edit ? null : { repeat: 'monthly', kind: 'other', due_day: 10 })}>{edit ? 'Close' : 'Add a deadline'}</Button>}>
          {edit && (
            <div className="mb-3 space-y-2 rounded-ms border border-ms-line p-3">
              <div className="grid gap-2 sm:grid-cols-2">
                <Field label="Name"><Input value={(edit.title as string) || ''} placeholder="Factory licence renewal" onChange={(e) => setEdit({ ...edit, title: e.target.value })} /></Field>
                <Field label="Kind"><Select value={(edit.kind as string) || 'other'} onChange={(e) => setEdit({ ...edit, kind: e.target.value })}>{Object.entries(KIND).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</Select></Field>
                <Field label="How often"><Select value={(edit.repeat as string) || 'monthly'} onChange={(e) => setEdit({ ...edit, repeat: e.target.value })}>{Object.entries(REPEAT).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</Select></Field>
                {edit.repeat === 'once'
                  ? <Field label="Date"><Input type="date" value={(edit.once_on as string) || ''} onChange={(e) => setEdit({ ...edit, once_on: e.target.value })} /></Field>
                  : <Field label="Day of the month"><Input type="number" min={1} max={31} value={String(edit.due_day ?? '')} onChange={(e) => setEdit({ ...edit, due_day: e.target.value })} /></Field>}
                <Field label="Owner"><Select value={(edit.owner_id as string) || ''} onChange={(e) => setEdit({ ...edit, owner_id: e.target.value })}>
                  <option value="">{edit.owner_role ? 'By role' : 'Choose'}</option>{staff.map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}</Select></Field>
                <Field label="Note"><Input value={(edit.note as string) || ''} onChange={(e) => setEdit({ ...edit, note: e.target.value })} /></Field>
              </div>
              {['quarterly', 'half_yearly', 'yearly'].includes(edit.repeat as string) && (
                <div className="flex flex-wrap gap-1.5">
                  <span className="mr-1 text-xs font-semibold text-ms-muted">Falls due in</span>
                  {MONTHS.map((m, i) => {
                    const on = months.includes(i + 1);
                    return <button key={m} type="button" onClick={() => setEdit({ ...edit, due_months: on ? months.filter((n) => n !== i + 1) : [...months, i + 1] })}
                      className={`rounded-ms border px-2 py-0.5 text-xs font-semibold ${on ? 'border-ms-accent bg-ms-accent-soft text-ms-accent' : 'border-ms-line text-ms-muted'}`}>{m}</button>;
                  })}
                </div>
              )}
              <Button onClick={saveRule}>Save</Button>
            </div>
          )}
          <div className="divide-y divide-ms-line">
            {rules.map((r) => (
              <div key={r.id} className="flex items-center gap-2 py-2 text-sm">
                <div className="min-w-0 flex-1">
                  <div className="font-semibold">{r.title}{!r.active && <span className="font-normal text-ms-muted"> · paused</span>}</div>
                  <div className="text-xs text-ms-muted">{REPEAT[r.repeat]}{r.repeat === 'once' ? ` · ${shortDate(r.once_on)}` : ` · day ${r.due_day}${r.due_months.length ? ' of ' + r.due_months.map((m) => MONTHS[m - 1]).join(', ') : ''}`} · {r.owner_name || r.owner_role_name || 'No owner'}</div>
                </div>
                <Badge>{KIND[r.kind]}</Badge>
                {staffOk && <Button size="sm" variant="ghost" onClick={() => setEdit({ ...r })}>Change</Button>}
              </div>
            ))}
          </div>
        </Card>
      </div>
    </>
  );
}
