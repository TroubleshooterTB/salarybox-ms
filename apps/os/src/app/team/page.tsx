'use client';

// My team: the people who report to me (everyone, for the GM and MD), who is in today, who is on leave, and whose work
// is late, so a manager sees where to help without asking around.
import { useEffect, useState } from 'react';
import { Badge, Card, EmptyState, PageHeader, Stat } from '@ms/ui/components';
import { AlarmClock, UserCheck, UserX, UsersRound } from 'lucide-react';
import { supabase } from '@/lib/supabase';

interface P { id: string; full_name: string; job_title: string | null; department: string | null; branch: string | null; in_at: string | null; out_at: string | null;
  on_leave: boolean; open_tasks: number; late_tasks: number; late_followups: number; job_cards: number }
const hm = (t: string | null) => (t ? new Date(`2000-01-01T${t}`).toLocaleTimeString('en-IN', { hour: 'numeric', minute: '2-digit' }) : '');

export default function Team() {
  const [rows, setRows] = useState<P[] | null>(null);
  const [filter, setFilter] = useState<'all' | 'out' | 'late'>('all');
  useEffect(() => { supabase.from('team_today_list').select('*').order('full_name').then(({ data }) => setRows((data as P[]) || [])); }, []);
  if (rows === null) return <p className="text-sm text-ms-muted">Loading…</p>;
  const isIn = (p: P) => !!p.in_at && !p.out_at;
  const late = (p: P) => p.late_tasks + p.late_followups;
  const shown = rows.filter((p) => filter === 'all' || (filter === 'out' ? !p.in_at && !p.on_leave : late(p) > 0))
    .sort((a, b) => late(b) - late(a) || a.full_name.localeCompare(b.full_name));
  const tab = (k: typeof filter, label: string) => (
    <button onClick={() => setFilter(k)} className={`rounded-full border px-3 py-1 text-xs font-semibold ${filter === k ? 'border-ms-ink bg-ms-primary text-ms-on-primary' : 'border-ms-line text-ms-muted'}`}>{label}</button>
  );
  return (
    <>
      <PageHeader title="My team" subtitle="Who reports to you, who is in today and whose work is running late." />
      {rows.length === 0 ? <Card><EmptyState icon={<UsersRound />} title="No one reports to you">The Super Admin sets who reports to whom in Admin Studio → Users &amp; access.</EmptyState></Card> : (
        <>
          <div className="mb-5 grid grid-cols-2 gap-3 lg:grid-cols-4">
            <Stat icon={<UsersRound />} label="In the team" value={rows.length} />
            <Stat icon={<UserCheck />} tone="ok" label="In today" value={rows.filter((p) => p.in_at).length} note={`${rows.filter(isIn).length} still at work`} />
            <Stat icon={<UserX />} tone="warn" label="On leave or not in" value={rows.filter((p) => !p.in_at).length} note={`${rows.filter((p) => p.on_leave).length} on leave`} />
            <Stat icon={<AlarmClock />} tone="bad" label="Have late work" value={rows.filter((p) => late(p) > 0).length} />
          </div>
          <div className="mb-3 flex gap-2">{tab('all', 'Everyone')}{tab('out', 'Not in yet')}{tab('late', 'Late work')}</div>
          <Card>
            <ul className="divide-y divide-ms-line/70">
              {shown.map((p) => (
                <li key={p.id} className="flex flex-wrap items-center justify-between gap-3 py-2.5">
                  <div className="min-w-0">
                    <div className="text-sm font-semibold">{p.full_name}</div>
                    <div className="text-xs text-ms-muted">{[p.job_title, p.department, p.branch].filter(Boolean).join(' · ')}</div>
                  </div>
                  <div className="flex flex-wrap items-center gap-1.5 text-xs">
                    {p.on_leave ? <Badge tone="warn">On leave</Badge> : p.in_at ? <Badge tone="ok">In {hm(p.in_at)}{p.out_at ? ` · out ${hm(p.out_at)}` : ''}</Badge> : <Badge>Not in yet</Badge>}
                    {p.open_tasks > 0 && <Badge>{p.open_tasks} task{p.open_tasks === 1 ? '' : 's'}</Badge>}
                    {p.job_cards > 0 && <Badge>{p.job_cards} job card{p.job_cards === 1 ? '' : 's'}</Badge>}
                    {p.late_tasks > 0 && <Badge tone="bad">{p.late_tasks} late task{p.late_tasks === 1 ? '' : 's'}</Badge>}
                    {p.late_followups > 0 && <Badge tone="bad">{p.late_followups} late follow-up{p.late_followups === 1 ? '' : 's'}</Badge>}
                  </div>
                </li>
              ))}
              {shown.length === 0 && <li className="py-6 text-center text-sm text-ms-muted">No one here.</li>}
            </ul>
          </Card>
        </>
      )}
    </>
  );
}
