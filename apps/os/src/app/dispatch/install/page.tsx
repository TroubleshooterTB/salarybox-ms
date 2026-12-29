'use client';

// Installations: jobs waiting for a team and a date, ceilings to check before swings, and the week's calendar by team.
// Installers see their own jobs first.
import Link from 'next/link';
import { useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, PageHeader, Stat, Table } from '@ms/ui/components';
import { AlertTriangle, CalendarDays, ClipboardList, Search } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import ProductStrip from '@/components/orders/ProductStrip';
import { useLinePhotos } from '@/components/orders/useLinePhotos';
import { when } from '@/lib/sales';
import { INSTALL_STATUS, SITE_CHECK, SLOT, addDays, dayLabel, weekStart, ymd, type Installation, type Team } from '@/lib/install';

export default function Installations() {
  const [rows, setRows] = useState<Installation[]>([]);
  const photos = useLinePhotos('orders', rows.map((r) => r.order_id));
  const [teams, setTeams] = useState<Team[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [start, setStart] = useState(() => weekStart(new Date()));
  useEffect(() => {
    Promise.all([
      allPages(() => supabase.from('installation_list').select('*').neq('status', 'cancelled').order('scheduled_on', { ascending: true, nullsFirst: true }).order('id')),
      supabase.from('install_team_list').select('*').eq('is_active', true).order('name'),
    ]).then(([a, b]) => { setRows((a.data as Installation[]) || []); setTeams((b.data as Team[]) || []); setLoaded(true); });
  }, []);

  const today = ymd(new Date());
  const days = useMemo(() => Array.from({ length: 7 }, (_, i) => ymd(addDays(start, i))), [start]);
  const toPlan = rows.filter((r) => r.status === 'to_plan');
  const check = toPlan.filter((r) => r.site_check === 'needed' || r.site_check === 'failed');
  const open = rows.filter((r) => r.status === 'planned' || r.status === 'on_site');
  const late = open.filter((r) => r.scheduled_on && r.scheduled_on < today);
  const mine = open.filter((r) => r.is_mine);
  const planner = rows.some((r) => r.can_plan) || teams.some((t) => t.can_edit);
  const week = open.filter((r) => r.scheduled_on && r.scheduled_on >= days[0] && r.scheduled_on <= days[6]);

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  return (
    <>
      <PageHeader title="Installations"
        subtitle="Give each job a team and a date, check ceilings before swings are hung, and see who is where this week." />

      {mine.length > 0 && (
        <Card title={`My jobs (${mine.length})`} className="mb-4">
          <ul className="divide-y divide-ms-line">
            {mine.map((r) => (
              <li key={r.id}>
                <Link href={`/dispatch/install/${r.id}`} className="flex items-center justify-between gap-3 py-3 hover:bg-ms-surface-2">
                  <div>
                    <div className="font-semibold">{dayLabel(r.scheduled_on)}{r.slot && ` · ${SLOT[r.slot]}`}</div>
                    <div className="text-sm">{r.order_number} · {r.contact_name} · {r.site_city}</div>
                    <ProductStrip lines={photos[r.order_id]} />
                  </div>
                  <Badge tone={INSTALL_STATUS[r.status].tone}>{INSTALL_STATUS[r.status].label}</Badge>
                </Link>
              </li>
            ))}
          </ul>
        </Card>
      )}

      {planner && (
        <>
          <div className="mb-4 grid grid-cols-2 gap-3 md:grid-cols-4">
            <Stat label="To plan" value={String(toPlan.length)} icon={<ClipboardList />} tone={toPlan.length ? 'accent' : 'neutral'} />
            <Stat label="Site check first" value={String(check.length)} note="Ceilings for swings" icon={<Search />} tone={check.length ? 'warn' : 'neutral'} />
            <Stat label="This week" value={String(week.length)} icon={<CalendarDays />} tone="ok" />
            <Stat label="Date passed, not signed" value={String(late.length)} icon={<AlertTriangle />} tone={late.length ? 'bad' : 'neutral'} />
          </div>

          <Card title={`To plan (${toPlan.length})`} className="mb-4">
            {toPlan.length === 0 ? <p className="text-sm text-ms-muted">Every job has a date.</p> : (
              <Table head={['Order', 'Customer', 'Site', 'Status of goods', 'Before planning', '']}>
                {toPlan.map((r) => (
                  <tr key={r.id} className="border-t border-ms-line">
                    <td className="py-2 pr-3"><Link className="font-medium hover:underline" href={`/dispatch/install/${r.id}`}>{r.order_number}</Link>
                      <div className="text-xs text-ms-muted">{r.salesperson_name}</div></td>
                    <td className="py-2 pr-3">{r.contact_name}<ProductStrip lines={photos[r.order_id]} max={4} /></td>
                    <td className="py-2 pr-3">{r.site_city || '—'}</td>
                    <td className="py-2 pr-3 whitespace-nowrap text-sm">
                      {r.delivered_at ? `Delivered ${when(r.delivered_at, false)}` : r.dispatched_at ? 'On the way' : `Ready ${when(r.ready_at, false)}`}</td>
                    <td className="py-2 pr-3">{r.site_check === 'needed' || r.site_check === 'failed'
                      ? <Badge tone={r.site_check === 'failed' ? 'bad' : 'warn'}>{SITE_CHECK[r.site_check]}</Badge> : <span className="text-sm text-ms-muted">—</span>}</td>
                    <td className="py-2 text-right"><Link href={`/dispatch/install/${r.id}`}><Button size="sm" variant="ghost">Plan</Button></Link></td>
                  </tr>
                ))}
              </Table>
            )}
          </Card>

          <Card title={`Week of ${dayLabel(days[0])}`} actions={
            <div className="flex gap-2">
              <Button size="sm" variant="ghost" onClick={() => setStart(addDays(start, -7))}>Previous</Button>
              <Button size="sm" variant="ghost" onClick={() => setStart(weekStart(new Date()))}>This week</Button>
              <Button size="sm" variant="ghost" onClick={() => setStart(addDays(start, 7))}>Next</Button>
            </div>}>
            {teams.length === 0 ? <p className="text-sm text-ms-muted">No teams yet. Add them under Installation teams.</p> : (
              <div className="overflow-x-auto">
                <table className="w-full min-w-[820px] border-collapse text-sm">
                  <thead><tr>
                    <th className="w-36 p-2 text-left text-xs font-semibold uppercase tracking-wider text-ms-muted">Team</th>
                    {days.map((d) => <th key={d} className={`p-2 text-left text-xs font-semibold ${d === today ? 'text-[var(--ms-accent)]' : 'text-ms-muted'}`}>{dayLabel(d)}</th>)}
                  </tr></thead>
                  <tbody>
                    {teams.map((t) => (
                      <tr key={t.id} className="border-t border-ms-line align-top">
                        <td className="p-2"><div className="font-semibold">{t.name}</div>
                          <div className="text-xs text-ms-muted">{t.kind === 'contractor' ? 'Contractor' : `${t.members.length + (t.lead_id ? 1 : 0)} people`}{t.area && ` · ${t.area}`}</div></td>
                        {days.map((d) => {
                          const jobs = open.concat(rows.filter((r) => r.status === 'done')).filter((r) => r.team_id === t.id && r.scheduled_on === d);
                          return (
                            <td key={d} className={`p-1 ${d === today ? 'bg-ms-surface-2' : ''}`}>
                              {jobs.map((r) => (
                                <Link key={r.id} href={`/dispatch/install/${r.id}`}
                                  className={`mb-1 block rounded-ms border px-2 py-1 text-xs hover:border-ms-ink ${r.status === 'done' ? 'border-ms-line text-ms-muted' : r.scheduled_on! < today ? 'border-[var(--ms-bad)]' : 'border-ms-line bg-ms-surface'}`}>
                                  <div className="font-semibold">{r.order_number}</div>
                                  <div>{r.site_city}{r.slot && ` · ${SLOT[r.slot]}`}</div>
                                  {r.status !== 'planned' && <div className="text-[10px] uppercase tracking-wider">{INSTALL_STATUS[r.status].label}</div>}
                                </Link>
                              ))}
                            </td>
                          );
                        })}
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </Card>
        </>
      )}

      {!planner && mine.length === 0 && <p className="text-sm text-ms-muted">No installation jobs for you right now.</p>}
    </>
  );
}
