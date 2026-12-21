'use client';

// My tasks: kickoff work for released orders, for every department (purchase, production, logistics, installation,
// operations). Shows what the order is without prices, so departments without order access still know what to do.

import { useCallback, useEffect, useMemo, useState } from 'react';
import { Notice, PageHeader, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { DEPARTMENT, type TaskRow } from '@/lib/design';
import TaskItem from '@/components/design/TaskItem';

type Tab = 'mine' | 'team' | 'all' | 'closed';

export default function MyTasksPage() {
  const [rows, setRows] = useState<TaskRow[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [tab, setTab] = useState<Tab>('mine');
  const [dept, setDept] = useState('');
  const [msg, setMsg] = useState('');

  const load = useCallback(async () => {
    const { data } = await supabase.from('order_task_list').select('*').order('due_at').limit(500);
    setRows((data as TaskRow[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const manager = rows.some((r) => r.can_manage);
  const open = rows.filter((r) => r.status === 'open');
  const lists: Record<Tab, TaskRow[]> = useMemo(() => ({
    mine: open.filter((r) => r.mine),
    team: open.filter((r) => !r.mine && r.can_close),
    all: open,
    closed: rows.filter((r) => r.status !== 'open').sort((a, b) => (b.done_at || '').localeCompare(a.done_at || '')).slice(0, 100),
  }), [rows, open]);
  const shown = lists[tab].filter((r) => !dept || r.department_code === dept);
  const depts = [...new Set(rows.map((r) => r.department_code))];

  const tabs: [Tab, string][] = [['mine', 'Mine'], ['team', 'My team'], ...(manager ? [['all', 'All open'] as [Tab, string]] : []), ['closed', 'Done']];

  return (
    <>
      <PageHeader title="My tasks" subtitle="Start-up work for orders that have started. Mark each task done when it is, so Operations sees the order move." />
      <div className="mb-5 grid grid-cols-2 gap-3 sm:grid-cols-3">
        <Stat label="Mine, open" value={lists.mine.length} />
        <Stat label="Overdue" value={lists.mine.filter((r) => r.overdue).length} />
        <Stat label="Due in 2 days" value={lists.mine.filter((r) => r.due_at && new Date(r.due_at).getTime() - Date.now() < 2 * 86400000 && !r.overdue).length} />
      </div>
      <div className="mb-4 flex flex-wrap items-center gap-2">
        {tabs.map(([k, label]) => (
          <button key={k} onClick={() => setTab(k)}
            className={`rounded-ms border px-3 py-1.5 text-sm font-semibold ${tab === k ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>
            {label}{k !== 'closed' ? ` (${lists[k].length})` : ''}
          </button>
        ))}
        {manager && depts.length > 1 && (
          <select value={dept} onChange={(e) => setDept(e.target.value)} className="ml-auto rounded-ms border border-ms-line bg-ms-surface px-2 py-1.5 text-sm">
            <option value="">All departments</option>
            {depts.map((d) => <option key={d} value={d}>{DEPARTMENT[d] || d}</option>)}
          </select>
        )}
      </div>
      {msg && <div className="mb-3"><Notice tone="ok">{msg}</Notice></div>}
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? (
        <Notice>{tab === 'mine' ? 'Nothing waiting on you. New tasks arrive here when an order is released or its final design is signed off.' : 'Nothing here.'}</Notice>
      ) : (
        <ul className="space-y-2">
          {shown.map((t) => <TaskItem key={t.id} t={t} showOrder onChanged={(m) => { setMsg(m); load(); }} />)}
        </ul>
      )}
    </>
  );
}
