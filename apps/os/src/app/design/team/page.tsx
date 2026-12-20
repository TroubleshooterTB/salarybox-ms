'use client';

// Team board (Design Lead): each designer's load, and every open job with its designer and due date to move around.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { JOB_STATUS, JOB_TONE, type JobRow, dueLabel } from '@/lib/design';

interface Person { id: string; full_name: string; role_name: string; open_jobs: number; overdue_jobs: number }

export default function TeamBoardPage() {
  const [team, setTeam] = useState<Person[]>([]);
  const [jobs, setJobs] = useState<JobRow[]>([]);
  const [error, setError] = useState('');
  const [info, setInfo] = useState('');

  const load = useCallback(async () => {
    const [t, j] = await Promise.all([
      supabase.rpc('os_design_team'),
      supabase.from('design_job_list').select('*').not('status', 'in', '(frozen,cancelled)').order('due_at'),
    ]);
    setTeam((t.data as Person[]) || []);
    setJobs((j.data as JobRow[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);

  const run = async (fn: string, args: Record<string, unknown>, msg: string) => {
    setError(''); setInfo('');
    const { error: e } = await supabase.rpc(fn, args);
    if (e) { setError(rpcError(e)); return; }
    setInfo(msg);
    load();
  };
  const max = Math.max(1, ...team.map((p) => Number(p.open_jobs)));

  return (
    <>
      <PageHeader title="Team board" subtitle="New jobs go to the designer with the fewest open jobs. Move them here when someone is on leave or overloaded." />
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {info && <div className="mb-3"><Notice tone="ok">{info}</Notice></div>}
      <div className="grid gap-5 xl:grid-cols-[320px_1fr]">
        <Card title="Load">
          {team.length === 0 ? <p className="text-sm text-ms-muted">No designers set up.</p> : (
            <ul className="space-y-3">
              {team.map((p) => (
                <li key={p.id}>
                  <div className="flex justify-between text-sm"><span className="font-semibold">{p.full_name}</span>
                    <span>{p.open_jobs}{Number(p.overdue_jobs) > 0 && <span className="ml-1 font-semibold text-ms-bad">· {p.overdue_jobs} late</span>}</span></div>
                  <div className="text-[11px] text-ms-muted">{p.role_name}</div>
                  <div className="mt-1 h-1.5 overflow-hidden rounded-full bg-ms-surface-2">
                    <div className={`h-full ${Number(p.overdue_jobs) > 0 ? 'bg-ms-bad' : 'bg-ms-accent'}`} style={{ width: `${(Number(p.open_jobs) / max) * 100}%` }} />
                  </div>
                </li>
              ))}
            </ul>
          )}
        </Card>
        <Card title={`Open jobs (${jobs.length})`}>
          {jobs.length === 0 ? <p className="text-sm text-ms-muted">No open design jobs.</p> : (
            <ul className="divide-y divide-ms-line">
              {jobs.map((j) => <JobLine key={j.id} j={j} team={team} onRun={run} />)}
            </ul>
          )}
        </Card>
      </div>
    </>
  );
}

function JobLine({ j, team, onRun }: { j: JobRow; team: Person[]; onRun: (fn: string, a: Record<string, unknown>, m: string) => void }) {
  const [due, setDue] = useState(j.due_at?.slice(0, 10) || '');
  return (
    <li className="flex flex-col gap-2 py-3 lg:flex-row lg:items-center">
      <div className="min-w-0 flex-1">
        <Link href={`/design/jobs/${j.id}`} className="font-semibold hover:underline">{j.order_ref}</Link>
        <span className="text-sm text-ms-muted">{[j.contact_name, `${j.line_count} line${j.line_count === 1 ? '' : 's'}`].filter(Boolean).map((x) => ` · ${x}`)}</span>
        <div className="mt-0.5 flex flex-wrap items-center gap-2 text-xs">
          <Badge tone={JOB_TONE[j.status]}>{JOB_STATUS[j.status]}</Badge>
          <span className={j.overdue ? 'font-semibold text-ms-bad' : 'text-ms-muted'}>{dueLabel(j.due_at)}</span>
        </div>
      </div>
      <Select value={j.designer_id || ''} className="lg:w-52"
        onChange={(e) => e.target.value && onRun('os_design_assign', { p_job: j.id, p_user: e.target.value }, `${j.order_ref} handed over.`)}>
        <option value="">No designer</option>
        {team.map((p) => <option key={p.id} value={p.id}>{p.full_name} ({p.open_jobs})</option>)}
      </Select>
      <div className="flex gap-2">
        <Input type="date" value={due} onChange={(e) => setDue(e.target.value)} className="w-40" />
        <Button size="sm" variant="ghost" disabled={!due || due === j.due_at?.slice(0, 10)}
          onClick={() => onRun('os_design_set_due', { p_job: j.id, p_due: due }, `Due date moved for ${j.order_ref}.`)}>Set</Button>
      </div>
    </li>
  );
}
