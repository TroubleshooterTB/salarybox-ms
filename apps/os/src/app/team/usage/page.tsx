'use client';

// OS use by the team: who opens the OS, how often and which areas, and who has a login but does not use it. Only the
// screens opened are counted (once per screen per day), nothing typed. The GM, MD and HR see everyone; a team leader
// sees their own team.
import { useEffect, useMemo, useState } from 'react';
import { Badge, Card, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { Activity, GraduationCap, UserX, Users } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { areaLabel } from '@/lib/training';

interface Person { user_id: string; name: string; role: string | null; department: string | null; last_at: string | null; active_days: number; views: number; areas: string[] | null; must_total: number; must_done: number }
interface Report {
  from: string; to: string; days: number; all: boolean;
  summary: { people: number; active_7: number; active_period: number; never: number; views: number };
  people: Person[]; areas: { area: string; people: number; views: number }[]; screens: { screen: string; people: number; views: number }[];
  daily: { day: string; people: number }[];
}
const ago = (iso: string | null) => {
  if (!iso) return null;
  return Math.floor((Date.now() - new Date(iso).getTime()) / 86400000);
};

export default function Usage() {
  const [days, setDays] = useState(30);
  const [r, setR] = useState<Report | null>(null);
  const [err, setErr] = useState('');
  const [filter, setFilter] = useState<'all' | 'quiet' | 'never' | 'training'>('all');
  const [dept, setDept] = useState('');
  useEffect(() => {
    supabase.rpc('os_usage_report', { p_days: days }).then(({ data, error }) => { if (error) setErr(rpcError(error)); else { setR(data as Report); setErr(''); } });
  }, [days]);
  const depts = useMemo(() => [...new Set((r?.people || []).map((p) => p.department).filter(Boolean) as string[])].sort(), [r]);
  if (err) return <Notice tone="bad">{err}</Notice>;
  if (!r) return <p className="text-sm text-ms-muted">Loading…</p>;

  const list = r.people.filter((p) => (!dept || p.department === dept) && (
    filter === 'all' ? true : filter === 'never' ? !p.last_at : filter === 'quiet' ? (ago(p.last_at) ?? 999) >= 7 : p.must_total > p.must_done));
  const top = Math.max(1, ...r.daily.map((d) => d.people));
  const mustLeft = r.people.filter((p) => p.must_total > p.must_done).length;

  return (
    <>
      <PageHeader title="OS use by the team" subtitle={`${r.all ? 'Everyone with an OS login' : 'Your team'}, ${when(r.from, false)} to ${when(r.to, false)}. Only screens opened are counted, nothing typed.`}
        actions={<Select value={days} onChange={(e) => setDays(Number(e.target.value))}><option value={7}>Last 7 days</option><option value={30}>Last 30 days</option><option value={90}>Last 90 days</option></Select>} />

      <div className="mb-4 grid grid-cols-2 gap-3 lg:grid-cols-4">
        <Stat icon={<Users />} label="People with a login" value={String(r.summary.people)} />
        <Stat icon={<Activity />} tone={r.summary.active_7 >= r.summary.people * 0.8 ? 'ok' : 'warn'} label="Used it in the last 7 days" value={`${r.summary.active_7}`}
          note={r.summary.people ? `${Math.round((r.summary.active_7 / r.summary.people) * 100)}% of them` : ''} />
        <Stat icon={<UserX />} tone={r.summary.never ? 'bad' : 'ok'} label="Never opened it" value={String(r.summary.never)} />
        <Stat icon={<GraduationCap />} tone={mustLeft ? 'warn' : 'ok'} label="Must-watch training left" value={String(mustLeft)} note="people" />
      </div>

      <Card title="People using it each day" className="mb-5">
        <div className="flex h-28 items-end gap-0.5">
          {r.daily.map((d) => (
            <div key={d.day} title={`${when(d.day, false)}: ${d.people}`} className="flex-1 rounded-t bg-ms-accent/80" style={{ height: Math.max(2, Math.round((d.people / top) * 100)) }} />
          ))}
        </div>
        <div className="mt-1 flex justify-between text-[10px] text-ms-muted"><span>{when(r.from, false)}</span><span>{when(r.to, false)}</span></div>
      </Card>

      <div className="mb-3 flex flex-wrap items-center gap-2">
        {([['all', 'Everyone'], ['quiet', 'Not in 7 days'], ['never', 'Never opened'], ['training', 'Training left']] as const).map(([k, l]) => (
          <button key={k} onClick={() => setFilter(k)} className={`rounded-full border px-3 py-1 text-xs ${filter === k ? 'border-ms-ink bg-ms-ink text-white' : 'border-ms-line hover:bg-ms-surface-2'}`}>{l}</button>
        ))}
        {depts.length > 1 && <Select value={dept} onChange={(e) => setDept(e.target.value)} className="w-44"><option value="">All departments</option>{depts.map((x) => <option key={x}>{x}</option>)}</Select>}
      </div>

      <div className="mb-5 overflow-x-auto rounded-ms border border-ms-line">
        <table className="w-full text-sm">
          <thead className="bg-ms-surface-2 text-left text-xs text-ms-muted"><tr>
            <th className="p-2">Person</th><th className="p-2">Last used</th><th className="p-2 text-right">Days used</th><th className="p-2 text-right">Screens opened</th><th className="p-2">Mostly in</th><th className="p-2">Must-watch training</th></tr></thead>
          <tbody>
            {list.map((p) => {
              const a = ago(p.last_at);
              return (
                <tr key={p.user_id} className="border-t border-ms-line/70">
                  <td className="p-2 text-xs"><b>{p.name}</b><div className="text-ms-muted">{[p.role, p.department].filter(Boolean).join(' · ')}</div></td>
                  <td className="p-2 text-xs">{p.last_at ? <><span className={a !== null && a >= 7 ? 'text-ms-bad' : ''}>{when(p.last_at)}</span></> : <Badge tone="bad">Never</Badge>}</td>
                  <td className="p-2 text-right text-xs">{p.active_days} of {r.days}</td>
                  <td className="p-2 text-right text-xs">{p.views}</td>
                  <td className="p-2 text-xs">{(p.areas || []).map(areaLabel).join(', ') || '—'}</td>
                  <td className="p-2 text-xs">{p.must_total ? <Badge tone={p.must_done >= p.must_total ? 'ok' : 'warn'}>{p.must_done} of {p.must_total}</Badge> : <span className="text-ms-muted">none set</span>}</td>
                </tr>
              );
            })}
            {!list.length && <tr><td colSpan={6} className="p-4 text-center text-sm text-ms-muted">Nobody here.</td></tr>}
          </tbody>
        </table>
      </div>

      <div className="grid gap-5 lg:grid-cols-2">
        <Card title="Areas used">
          <ul className="space-y-1 text-sm">{r.areas.map((a) => <li key={a.area} className="flex justify-between"><span>{areaLabel(a.area)}</span><span className="text-xs text-ms-muted">{a.people} people · {a.views} screens</span></li>)}
            {!r.areas.length && <li className="text-ms-muted">Nothing yet.</li>}</ul>
        </Card>
        <Card title="Most opened screens">
          <ul className="space-y-1 text-sm">{r.screens.slice(0, 15).map((s) => <li key={s.screen} className="flex justify-between gap-2"><span className="truncate font-mono text-xs">{s.screen.replace(/\/:id/g, '/…').replace(/\/:n/g, '/…')}</span><span className="shrink-0 text-xs text-ms-muted">{s.people} people · {s.views}</span></li>)}
            {!r.screens.length && <li className="text-ms-muted">Nothing yet.</li>}</ul>
        </Card>
      </div>
    </>
  );
}
