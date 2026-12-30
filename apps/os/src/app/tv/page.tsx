'use client';

// Factory TV board: a big-screen view of the floor for a TV in the factory, signed in once as a supervisor.
// Updates itself every minute. Shows work, people and problems only: no prices, costs or customer phones.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import type { JobCard, Problem } from '@/lib/floor';
import { PROBLEM_KIND } from '@/lib/floor';
import type { DailyPlan } from '@/lib/plan';

interface Board { cards: JobCard[]; problems: Problem[]; plan: DailyPlan | null; ready: number | null; at: Date }

const ymd = (d: Date) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
const ago = (iso: string) => {
  const m = Math.max(0, Math.round((Date.now() - new Date(iso).getTime()) / 60000));
  return m < 60 ? `${m} min ago` : m < 1440 ? `${Math.round(m / 60)} h ago` : `${Math.round(m / 1440)} days ago`;
};
const dueText = (d: string | null) => {
  if (!d) return '';
  const days = Math.round((new Date(ymd(new Date()) + 'T00:00').getTime() - new Date(d + 'T00:00').getTime()) / 864e5);
  return days > 0 ? `${days} ${days === 1 ? 'day' : 'days'} late` : days === 0 ? 'due today' : `due ${new Date(d + 'T00:00').toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })}`;
};

export default function FactoryTv() {
  const [b, setB] = useState<Board | null>(null);
  const [signedOut, setSignedOut] = useState(false);
  const [now, setNow] = useState(new Date());

  const load = useCallback(async () => {
    const { data: s } = await supabase.auth.getSession();
    if (!s.session) { setSignedOut(true); return; }
    const [c, p, plan, ready] = await Promise.all([
      allPages(() => supabase.from('job_card_list').select('*').in('status', ['waiting', 'ready', 'in_progress'])
        .order('due_date', { ascending: true, nullsFirst: false }).order('id')),
      supabase.from('production_problem_list').select('*').eq('status', 'open').order('created_at', { ascending: false }).limit(8),
      supabase.rpc('os_daily_plan', { p_day: ymd(new Date()) }),
      supabase.from('dispatch_order_list').select('order_id', { count: 'exact', head: true }).eq('status', 'ready'),
    ]);
    setB({ cards: (c.data as JobCard[]) || [], problems: (p.data as Problem[]) || [], plan: (plan.data as DailyPlan) || null,
      ready: ready.error ? null : ready.count ?? 0, at: new Date() });
  }, []);
  useEffect(() => { load(); const t = setInterval(load, 60000); return () => clearInterval(t); }, [load]);
  useEffect(() => { const t = setInterval(() => setNow(new Date()), 15000); return () => clearInterval(t); }, []);

  if (signedOut) return (
    <div className="grid min-h-screen place-items-center p-8 text-center">
      <div><div className="text-3xl font-extrabold">Factory board</div>
        <p className="mt-3 text-lg text-ms-muted">Sign in once on this TV with a supervisor&apos;s account. Then open this page again: the board stays open and updates itself.</p>
        <Link href="/login" className="mt-6 inline-block rounded-ms bg-ms-accent px-6 py-3 text-lg font-bold text-white">Sign in</Link></div>
    </div>
  );
  if (!b) return <div className="grid min-h-screen place-items-center text-2xl text-ms-muted">Loading the factory board…</div>;

  const working = b.cards.filter((c) => c.working_now);
  const late = b.cards.filter((c) => c.late);
  const toCheck = b.cards.filter((c) => c.to_check_qty > 0);
  const checkPcs = toCheck.reduce((a, c) => a + c.to_check_qty, 0);
  const centres = (b.plan?.centres || []).filter((c) => c.open_cards > 0 || c.listed > 0);
  const byCentre = (id: string) => b.cards.filter((c) => c.work_centre_id === id);

  return (
    <div className="flex min-h-screen flex-col gap-5 p-5 lg:p-8">
      <header className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <div className="text-sm font-semibold uppercase tracking-widest text-ms-muted">Minimal Stroke · Factory today / आज की फैक्ट्री</div>
          <div className="text-3xl font-extrabold lg:text-4xl">{now.toLocaleDateString('en-IN', { weekday: 'long', day: 'numeric', month: 'long' })}</div>
        </div>
        <div className="text-right">
          <div className="text-4xl font-extrabold tabular-nums lg:text-5xl">{now.toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit' })}</div>
          <div className="text-xs text-ms-muted">Updated {b.at.toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit' })} · updates every minute</div>
        </div>
      </header>

      <section className="grid grid-cols-2 gap-4 md:grid-cols-5">
        <Tile label="Being worked on now" sub="अभी चल रहा है" value={working.length} />
        <Tile label="Late job cards" sub="देरी से" value={late.length} tone={late.length ? 'bad' : 'ok'} />
        <Tile label="Pieces waiting for a check" sub="जाँच बाकी" value={checkPcs} tone={checkPcs ? 'warn' : 'ok'} />
        <Tile label="Open problems" sub="समस्याएँ" value={b.problems.length} tone={b.problems.length ? 'bad' : 'ok'} />
        <Tile label="Orders ready to ship" sub="भेजने के लिए तैयार" value={b.ready ?? '—'} tone="ok" />
      </section>

      <section className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
        {centres.length === 0 && <p className="text-lg text-ms-muted">No work centres with open job cards.</p>}
        {centres.map((c) => {
          const cards = byCentre(c.id);
          const lateN = cards.filter((x) => x.late).length;
          const now = cards.filter((x) => x.working_now);
          const load = c.minutes > 0 ? Math.round((c.planned / c.minutes) * 100) : 0;
          return (
            <div key={c.id} className={`rounded-ms border p-4 ${lateN ? 'border-ms-bad/60' : 'border-ms-line'} bg-ms-surface`}>
              <div className="flex items-start justify-between gap-2">
                <div className="text-xl font-bold leading-tight">{c.name}</div>
                {c.machines_down > 0 && <span className="rounded-full bg-ms-bad px-2 py-0.5 text-xs font-bold text-white">Machine down</span>}
              </div>
              <div className="mt-1 text-sm text-ms-muted">{c.listed ? `${Math.round(c.heads)} of ${c.listed} people at work` : 'No workers listed here yet'}</div>
              <div className="mt-3 grid grid-cols-3 gap-2 text-center">
                <Mini n={cards.length} label="open" />
                <Mini n={now.length} label="working" />
                <Mini n={lateN} label="late" tone={lateN ? 'bad' : undefined} />
              </div>
              {c.planned > 0 && (<>
                <div className="mt-3 h-2 overflow-hidden rounded-full bg-ms-surface-2">
                  <div className={`h-full ${load > 100 ? 'bg-ms-bad' : load > 85 ? 'bg-ms-warn' : 'bg-ms-ok'}`} style={{ width: `${Math.min(load, 100)}%` }} />
                </div>
                <div className="mt-1 text-xs text-ms-muted">Today&apos;s work: {load}% of the hours available</div>
              </>)}
              {now.length > 0 && <div className="mt-2 truncate text-sm">{now.slice(0, 3).map((x) => x.working_now).join(', ')}</div>}
            </div>
          );
        })}
      </section>

      <section className="grid flex-1 grid-cols-1 gap-4 lg:grid-cols-2">
        <div className="rounded-ms border border-ms-line bg-ms-surface p-4">
          <div className="mb-2 text-xl font-bold">Late job cards <span className="text-base font-semibold text-ms-muted">· देरी से</span></div>
          {late.length === 0 ? <p className="text-lg text-ms-ok">Nothing late. Well done.</p> : (
            <ul className="divide-y divide-ms-line">
              {late.slice(0, 8).map((c) => (
                <li key={c.id} className="flex items-baseline justify-between gap-3 py-2 text-lg">
                  <span className="min-w-0 truncate"><b>{c.number}</b> · {c.work_centre_name} · {c.description}</span>
                  <span className="shrink-0 font-semibold text-ms-bad">{dueText(c.due_date)}</span>
                </li>
              ))}
              {late.length > 8 && <li className="py-2 text-ms-muted">and {late.length - 8} more</li>}
            </ul>
          )}
        </div>
        <div className="rounded-ms border border-ms-line bg-ms-surface p-4">
          <div className="mb-2 text-xl font-bold">Problems reported <span className="text-base font-semibold text-ms-muted">· समस्याएँ</span></div>
          {b.problems.length === 0 ? <p className="text-lg text-ms-ok">No open problems.</p> : (
            <ul className="divide-y divide-ms-line">
              {b.problems.map((p) => (
                <li key={p.id} className="flex items-baseline justify-between gap-3 py-2 text-lg">
                  <span className="min-w-0 truncate"><b>{PROBLEM_KIND[p.kind] || p.kind}</b>{p.work_centre_name ? ` · ${p.work_centre_name}` : ''}{p.note ? ` · ${p.note}` : ''}</span>
                  <span className="shrink-0 text-ms-muted">{ago(p.created_at)}</span>
                </li>
              ))}
            </ul>
          )}
        </div>
      </section>
    </div>
  );
}

function Tile({ label, sub, value, tone }: { label: string; sub: string; value: number | string; tone?: 'ok' | 'warn' | 'bad' }) {
  const c = tone === 'bad' ? 'text-ms-bad' : tone === 'warn' ? 'text-ms-warn' : tone === 'ok' ? 'text-ms-ok' : 'text-ms-ink';
  return (
    <div className="rounded-ms border border-ms-line bg-ms-surface p-4">
      <div className={`text-5xl font-extrabold tabular-nums lg:text-6xl ${c}`}>{value}</div>
      <div className="mt-1 text-base font-semibold leading-tight">{label}</div>
      <div className="text-sm text-ms-muted">{sub}</div>
    </div>
  );
}
function Mini({ n, label, tone }: { n: number; label: string; tone?: 'bad' }) {
  return <div className="rounded-ms bg-ms-surface-2 py-2"><div className={`text-2xl font-extrabold ${tone === 'bad' ? 'text-ms-bad' : ''}`}>{n}</div><div className="text-xs text-ms-muted">{label}</div></div>;
}
