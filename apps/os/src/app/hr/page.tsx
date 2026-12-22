'use client';

// People: joining and leaving checklists, probations ending soon, and who still holds company items.
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { DoorOpen, Hourglass, UserPlus, Users } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';

interface Item { id: string; item: string; done_at: string | null; note: string | null }
interface Row {
  id: string; full_name: string; employee_id: string | null; department: string | null; job_title: string | null; joining_date: string | null; active: boolean;
  manager_name: string | null; role_name: string | null; joining: Item[] | null; leaving: Item[] | null;
  exit: { last_day: string; reason: string | null; kind: string; status: string } | null; assets_held: number;
}
interface Prob { profile_id: string; person: string; department: string | null; manager_name: string | null; ends_on: string; status: string; days_left: number; manager_note: string | null }

export default function PeoplePage() {
  const [rows, setRows] = useState<Row[]>([]);
  const [probs, setProbs] = useState<Prob[]>([]);
  const [q, setQ] = useState('');
  const [open, setOpen] = useState<string | null>(null);
  const [exitF, setExitF] = useState<Record<string, string>>({});
  const [pd, setPd] = useState<Record<string, string>>({});
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const [p, b] = await Promise.all([
      supabase.from('hr_people_list').select('*').order('full_name'),
      supabase.from('hr_probation_list').select('*').in('status', ['on', 'extended']).order('ends_on'),
    ]);
    setRows((p.data as Row[]) || []); setProbs((b.data as Prob[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  const run = async (fn: () => PromiseLike<{ error: { message?: string } | null }>, ok: string) => {
    setMsg(null);
    const { error } = await fn();
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok }); load(); }
  };

  const joining = rows.filter((r) => r.joining?.some((i) => !i.done_at));
  const leaving = rows.filter((r) => r.exit && r.exit.status === 'open');
  const list = useMemo(() => rows.filter((r) => r.active && (!q.trim() || `${r.full_name} ${r.department || ''} ${r.job_title || ''}`.toLowerCase().includes(q.trim().toLowerCase()))), [rows, q]);

  const Checklist = ({ r, kind }: { r: Row; kind: 'join' | 'exit' }) => {
    const items = (kind === 'join' ? r.joining : r.leaving) || [];
    return (
      <ul className="space-y-1 text-sm">
        {items.map((i) => (
          <li key={i.id} className="flex items-center gap-2">
            <input type="checkbox" checked={!!i.done_at} onChange={(e) => run(() => supabase.rpc('os_hr_check', { p_item: i.id, p_done: e.target.checked, p_note: null }), e.target.checked ? 'Ticked.' : 'Unticked.')} />
            <span className={i.done_at ? 'text-ms-muted line-through' : ''}>{i.item}</span>
            {i.done_at && <span className="text-xs text-ms-muted">{shortDate(i.done_at)}</span>}
          </li>
        ))}
      </ul>
    );
  };

  return (
    <>
      <PageHeader title="People" subtitle="Joining and leaving checklists, probations ending soon, and who still holds company items. Salaries and attendance stay in SalaryBox." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-4 grid gap-3 sm:grid-cols-4">
        <Stat label="People" value={String(rows.filter((r) => r.active).length)} icon={<Users />} />
        <Stat label="Joining in progress" value={String(joining.length)} icon={<UserPlus />} tone={joining.length ? 'accent' : 'neutral'} />
        <Stat label="Leaving" value={String(leaving.length)} icon={<DoorOpen />} tone={leaving.length ? 'warn' : 'neutral'} />
        <Stat label="Probation ends in 30 days" value={String(probs.filter((p) => p.days_left <= 30).length)} icon={<Hourglass />} />
      </div>

      {probs.length > 0 && (
        <Card title="On probation" className="mb-4">
          {probs.map((p) => (
            <div key={p.profile_id} className="flex flex-wrap items-center gap-2 border-b border-ms-line py-2 last:border-0">
              <div className="min-w-48 flex-1"><p className="font-medium">{p.person}</p><p className="text-xs text-ms-muted">{p.department} · manager {p.manager_name || '—'}</p></div>
              <Badge tone={p.days_left < 0 ? 'bad' : p.days_left <= 15 ? 'warn' : 'neutral'}>{p.days_left < 0 ? `Ended ${-p.days_left} days ago` : `Ends ${shortDate(p.ends_on)}`}</Badge>
              {p.status === 'extended' && <Badge>Extended</Badge>}
              <div className="w-64"><Input value={pd[p.profile_id] || ''} placeholder="How it went" onChange={(e) => setPd({ ...pd, [p.profile_id]: e.target.value })} /></div>
              <Button size="sm" onClick={() => run(() => supabase.rpc('os_probation_decide', { p_profile: p.profile_id, p_status: 'confirmed', p_note: pd[p.profile_id] || '', p_new_end: null }), 'Confirmed. The confirmation letter is waiting in Letters.')}>Confirm</Button>
              <div className="w-40"><Input type="date" value={pd['d' + p.profile_id] || ''} onChange={(e) => setPd({ ...pd, ['d' + p.profile_id]: e.target.value })} /></div>
              <Button size="sm" variant="ghost" onClick={() => run(() => supabase.rpc('os_probation_decide', { p_profile: p.profile_id, p_status: 'extended', p_note: pd[p.profile_id] || '', p_new_end: pd['d' + p.profile_id] || null }), 'Extended.')}>Extend</Button>
            </div>
          ))}
        </Card>
      )}

      {(joining.length > 0 || leaving.length > 0) && (
        <div className="mb-4 grid gap-4 sm:grid-cols-2">
          {joining.map((r) => <Card key={'j' + r.id} title={`Joining: ${r.full_name}`} actions={<span className="text-xs text-ms-muted">{r.job_title} · {shortDate(r.joining_date)}</span>}><Checklist r={r} kind="join" /></Card>)}
          {leaving.map((r) => (
            <Card key={'x' + r.id} title={`Leaving: ${r.full_name}`} actions={<span className="text-xs text-ms-muted">Last day {shortDate(r.exit?.last_day)}</span>}>
              {r.assets_held > 0 && <div className="mb-2"><Notice tone="warn">{r.assets_held} company item{r.assets_held === 1 ? '' : 's'} still with them. The final settlement waits until they are back.</Notice></div>}
              <Checklist r={r} kind="exit" />
              <Button size="sm" className="mt-3" onClick={() => run(() => supabase.rpc('os_hr_settle_exit', { p_profile: r.id }), 'Leaving closed.')}>Close leaving</Button>
            </Card>
          ))}
        </div>
      )}

      <Card title="Everyone" actions={<Input value={q} placeholder="Search" onChange={(e) => setQ(e.target.value)} />}>
        {list.map((r) => (
          <div key={r.id} className="border-b border-ms-line py-2 last:border-0">
            <div className="flex flex-wrap items-center gap-2">
              <div className="min-w-56 flex-1">
                <p className="font-medium">{r.full_name} {r.employee_id && <span className="text-xs text-ms-muted">#{r.employee_id}</span>}</p>
                <p className="text-xs text-ms-muted">{[r.job_title, r.department, r.manager_name ? `reports to ${r.manager_name}` : null].filter(Boolean).join(' · ')}</p>
              </div>
              {r.assets_held > 0 && <Badge tone="accent">{r.assets_held} item{r.assets_held === 1 ? '' : 's'}</Badge>}
              {r.exit?.status === 'open' && <Badge tone="warn">Leaving {shortDate(r.exit.last_day)}</Badge>}
              {(!r.joining || !r.exit) && <button type="button" className="text-sm font-semibold text-ms-muted hover:text-ms-accent" onClick={() => setOpen(open === r.id ? null : r.id)}>{open === r.id ? 'Close' : 'Joining or leaving…'}</button>}
            </div>
            {open === r.id && !r.joining && (
              <div className="mt-2"><Button size="sm" variant="ghost" onClick={() => run(() => supabase.rpc('os_hr_start_joining', { p_profile: r.id, p_candidate: null }), 'Joining checklist and probation started; job description sent for signing if one exists.')}>Start joining checklist</Button></div>
            )}
            {open === r.id && !r.exit && (
              <div className="mt-2 grid items-end gap-2 sm:grid-cols-4">
                <Field label="Last working day"><Input type="date" value={exitF.last_day || ''} onChange={(e) => setExitF({ ...exitF, last_day: e.target.value })} /></Field>
                <Field label="Why"><Select value={exitF.kind || 'resigned'} onChange={(e) => setExitF({ ...exitF, kind: e.target.value })}><option value="resigned">Resigned</option><option value="let_go">Asked to leave</option><option value="contract_end">Contract ended</option><option value="retired">Retired</option><option value="absconding">Stopped coming</option></Select></Field>
                <Field label="Note"><Input value={exitF.reason || ''} onChange={(e) => setExitF({ ...exitF, reason: e.target.value })} /></Field>
                <Button onClick={() => run(() => supabase.rpc('os_hr_start_exit', { p: { ...exitF, profile_id: r.id } }), 'Leaving checklist started.').then(() => { setOpen(null); setExitF({}); })}>Start leaving checklist</Button>
              </div>
            )}
          </div>
        ))}
        <p className="mt-2 text-xs text-ms-muted">New people are added in SalaryBox first (Admin → Staff); then start joining here. Handing a salesperson&apos;s customers to someone else is done in Sales.</p>
      </Card>
    </>
  );
}
