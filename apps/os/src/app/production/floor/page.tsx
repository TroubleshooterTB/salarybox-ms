'use client';

// Floor today: every open job card by work centre, who is on it, what is late, and problems reported from the tablets.

import Link from 'next/link';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { AlertTriangle, Clock, Hammer, PlayCircle, Tv } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { rpcError, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { CARD_SHORT, CARD_TONE, pcs, PROBLEM_KIND, type JobCard, type Problem } from '@/lib/floor';

export default function FloorToday() {
  const [cards, setCards] = useState<JobCard[]>([]);
  const [problems, setProblems] = useState<Problem[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [plant, setPlant] = useState('');
  const [show, setShow] = useState<'open' | 'late' | 'working'>('open');
  const [q, setQ] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const [c, p] = await Promise.all([
      allPages(() => supabase.from('job_card_list').select('*').in('status', ['waiting', 'ready', 'in_progress']).order('due_date', { ascending: true, nullsFirst: false }).order('id')),
      supabase.from('production_problem_list').select('*').eq('status', 'open').order('created_at', { ascending: false }).limit(50),
    ]);
    setCards((c.data as JobCard[]) || []);
    setProblems((p.data as Problem[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); const t = setInterval(load, 60000); return () => clearInterval(t); }, [load]);

  const closeProblem = async (id: string) => {
    const note = window.prompt('What was done? (optional)') ?? null;
    const { error } = await supabase.rpc('os_problem_close', { p_id: id, p_note: note });
    setMsg(error ? { tone: 'bad', text: rpcError(error) } : { tone: 'ok', text: 'Problem closed.' });
    load();
  };

  const plants = [...new Set(cards.map((c) => c.plant_code).filter(Boolean))] as string[];
  const s = q.trim().toLowerCase();
  const shown = cards.filter((c) => (!plant || c.plant_code === plant)
    && (show === 'open' || (show === 'late' && c.late) || (show === 'working' && c.status === 'in_progress'))
    && (!s || [c.number, c.order_number, c.description, c.assigned_name, c.working_now].some((x) => x?.toLowerCase().includes(s))));
  const centres = useMemo(() => {
    const m = new Map<string, { name: string; rows: JobCard[] }>();
    for (const c of shown) { if (!m.has(c.work_centre_id)) m.set(c.work_centre_id, { name: c.work_centre_name, rows: [] }); m.get(c.work_centre_id)!.rows.push(c); }
    return [...m.entries()];
  }, [shown]);

  return (
    <>
      <PageHeader title="Floor today" subtitle="Each work centre: late cards first, then what is being made, then what is ready. Refreshes every minute."
        actions={<Link href="/tv" target="_blank"><Button variant="ghost"><Tv className="mr-1.5 h-4 w-4" />Open the TV board</Button></Link>} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-4 grid grid-cols-2 gap-3 md:grid-cols-4">
        <Stat icon={<Hammer />} tone="accent" label="Being made now" value={cards.filter((c) => c.status === 'in_progress').length} />
        <Stat icon={<PlayCircle />} tone="ok" label="Ready to start" value={cards.filter((c) => c.status === 'ready').length} />
        <Stat icon={<Clock />} tone={cards.some((c) => c.late) ? 'bad' : 'neutral'} label="Late" value={cards.filter((c) => c.late).length} />
        <Stat icon={<AlertTriangle />} tone={problems.length ? 'warn' : 'neutral'} label="Problems open" value={problems.length} />
      </div>
      {problems.length > 0 && (
        <Card title="Problems from the floor" className="mb-4">
          <ul className="divide-y divide-ms-line text-sm">
            {problems.map((p) => (
              <li key={p.id} className="flex flex-wrap items-center justify-between gap-2 py-2">
                <div className="min-w-0">
                  <div className="font-semibold"><Badge tone={p.kind === 'machine' ? 'bad' : 'warn'}>{PROBLEM_KIND[p.kind] || p.kind}</Badge> {p.work_centre_name}
                    {p.card_number && <Link href={`/production/cards/${p.job_card_id}`} className="font-normal text-ms-muted hover:text-ms-accent"> · {p.card_number}</Link>}</div>
                  <div className="text-xs text-ms-muted">{p.note ? `“${p.note}” · ` : ''}{p.reported_by_name} · {p.kiosk_name} · {when(p.created_at)}</div>
                </div>
                {p.can_close && <Button size="sm" variant="ghost" onClick={() => closeProblem(p.id)}>Sorted out</Button>}
              </li>
            ))}
          </ul>
        </Card>
      )}
      <div className="mb-4 flex flex-wrap items-center gap-3">
        <div className="flex gap-1">
          {([['open', 'All open'], ['working', 'Being made'], ['late', 'Late']] as const).map(([k, v]) => (
            <Button key={k} size="sm" variant={show === k ? 'primary' : 'ghost'} onClick={() => setShow(k)}>{v}</Button>
          ))}
        </div>
        {plants.length > 1 && (
          <Select value={plant} onChange={(e) => setPlant(e.target.value)} className="w-40">
            <option value="">Both plants</option>{plants.map((p) => <option key={p} value={p}>Plant {p}</option>)}
          </Select>
        )}
        <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search card, order, item or person" className="w-full sm:w-72" />
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : centres.length === 0 ? <Notice>No open job cards. Cards appear when an order&apos;s materials lists are locked.</Notice> : (
        <div className="grid gap-4 lg:grid-cols-2">
          {centres.map(([id, g]) => <Centre key={id} name={g.name} rows={g.rows} />)}
        </div>
      )}
    </>
  );
}

const RANK: Record<string, number> = { in_progress: 1, ready: 2, waiting: 3 };

/** One work centre: late first, then being made, ready, waiting; the first six with "Show all". */
function Centre({ name, rows }: { name: string; rows: JobCard[] }) {
  const [all, setAll] = useState(false);
  const sorted = [...rows].sort((a, b) => (a.late === b.late ? 0 : a.late ? -1 : 1) || (RANK[a.status] || 9) - (RANK[b.status] || 9)
    || String(a.due_date || '').localeCompare(String(b.due_date || '')));
  const shown = all ? sorted : sorted.slice(0, 6);
  const making = rows.filter((r) => r.status === 'in_progress').length, late = rows.filter((r) => r.late).length;
  return (
    <Card title={name} subtitle={`${rows.length} open · ${making} being made${late ? ` · ${late} late` : ''}`}>
      <ul className="divide-y divide-ms-line/70 text-sm">
        {shown.map((c) => {
          const pct = Number(c.qty) ? Math.min(100, (Number(c.done_qty) / Number(c.qty)) * 100) : 0;
          return (
            <li key={c.id}>
              <Link href={`/production/cards/${c.id}`} className="flex items-center justify-between gap-3 py-2.5 hover:text-ms-accent">
                <div className="min-w-0 flex-1">
                  <div className="truncate font-semibold">{c.kind === 'rework' && <Badge tone="bad">Rework</Badge>} {c.description}</div>
                  <div className="truncate text-xs text-ms-muted">
                    {c.number}{c.order_number ? ` · ${c.order_number}` : ''}{c.note ? ` · ${c.note}` : ''}
                    {c.working_now ? <span className="font-semibold text-ms-info"> · {c.working_now} on it</span> : c.assigned_name ? ` · for ${c.assigned_name}` : ''}
                    {c.status === 'waiting' && c.prev_step_name ? ` · after ${c.prev_step_name}` : ''}
                  </div>
                  <div className="mt-1.5 h-1.5 w-full max-w-[220px] overflow-hidden rounded-full bg-ms-surface-2">
                    <div className={`h-full rounded-full ${c.late ? 'bg-ms-bad' : 'bg-ms-ok'}`} style={{ width: `${pct}%` }} />
                  </div>
                </div>
                <div className="shrink-0 text-right">
                  <Badge tone={c.late ? 'bad' : CARD_TONE[c.status]}>{c.late ? 'Late' : CARD_SHORT[c.status]}</Badge>
                  <div className="mt-0.5 text-xs text-ms-muted">{pcs(c.done_qty)} of {pcs(c.qty)} done{c.due_date ? ` · ${shortDate(c.due_date)}` : ''}</div>
                </div>
              </Link>
            </li>
          );
        })}
      </ul>
      {rows.length > 6 && (
        <button onClick={() => setAll(!all)} className="mt-2 text-sm font-bold text-ms-accent hover:underline">{all ? 'Show fewer' : `Show all ${rows.length}`}</button>
      )}
    </Card>
  );
}
