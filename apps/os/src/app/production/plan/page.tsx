'use client';

// Daily plan: for each work centre, who is at work, the hours they have, the work planned for that day and how many days of work are waiting.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Notice, PageHeader, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { addDays, dayLabel, hours, type DailyPlan, type PlanCentre } from '@/lib/plan';

export default function DailyPlanPage() {
  const [day, setDay] = useState<string | null>(null);
  const [plan, setPlan] = useState<DailyPlan | null>(null);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('os_daily_plan', { p_day: day });
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setPlan(data as DailyPlan);
  }, [day]);
  useEffect(() => { load(); }, [load]);

  const replan = async () => {
    setBusy(true);
    const { data, error } = await supabase.rpc('os_plan_run');
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    const r = data as { cards: number; orders: number; late: number };
    setMsg({ tone: 'ok', text: `Plan updated: ${r.orders} order(s) worked out${r.late ? `, ${r.late} will be later than promised (the salesperson has a message ready)` : ''}.` });
    load();
  };

  const today = plan?.today;
  const days = today ? Array.from({ length: 7 }, (_, i) => addDays(today, i)) : [];
  const total = plan ? plan.centres.reduce((a, c) => ({ min: a.min + c.minutes, planned: a.planned + c.planned }), { min: 0, planned: 0 }) : null;
  const over = plan ? plan.centres.filter((c) => c.planned > c.minutes + 1).length : 0;

  return (
    <>
      <PageHeader title="Daily plan" subtitle="Who is at work in each work centre, the hours they have, and the work planned. Worked out from attendance, leave and the open job cards."
        actions={plan?.can_replan && <Button size="sm" disabled={busy} onClick={replan}>{busy ? 'Working it out…' : 'Re-plan now'}</Button>} />
      <div className="mb-4 flex flex-wrap gap-1">
        {days.map((d) => (
          <Button key={d} size="sm" variant={(day ?? today) === d ? 'primary' : 'ghost'} onClick={() => setDay(d === today ? null : d)}>{dayLabel(d, today!)}</Button>
        ))}
      </div>
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {!plan ? <p className="text-sm text-ms-muted">Loading…</p> : (
        <>
          <div className="mb-4 grid gap-3 sm:grid-cols-4">
            <Stat label="Hours available" value={hours(total!.min)} />
            <Stat label="Work planned" value={hours(total!.planned)} />
            <Stat label="Work centres over their hours" value={over} />
            <Stat label="Plan last worked out" value={plan.planned_at ? when(plan.planned_at) : '—'} note="Every morning, or with Re-plan now" />
          </div>
          <div className="grid gap-3 lg:grid-cols-2">
            {plan.centres.map((c) => <Centre key={c.id} c={c} isToday={plan.day === plan.today} shortPct={plan.short_pct} />)}
          </div>
        </>
      )}
    </>
  );
}

function Centre({ c, isToday, shortPct }: { c: PlanCentre; isToday: boolean; shortPct: number }) {
  const pct = c.minutes > 0 ? Math.round((c.planned / c.minutes) * 100) : c.planned > 0 ? 999 : 0;
  const away = c.people.filter((p) => p.day === 0).length;
  const short = c.listed > 0 && c.heads < c.listed * (1 - shortPct / 100);
  const tone = pct > 100 ? 'bg-ms-bad' : pct > 85 ? 'bg-ms-warn' : 'bg-ms-ok';
  return (
    <Card>
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div>
          <div className="font-semibold">{c.name}</div>
          <div className="text-xs text-ms-muted">
            {c.listed > 0 ? `${trim(c.heads)} of ${c.listed} people at work${away ? ` · ${away} away` : ''}` : 'Nobody listed yet: counted as 1 person'}
            {' · '}{c.open_cards === 0 ? 'No open job cards' : c.backlog_days > 0 ? `${c.open_cards} job card(s), the last planned to end in ${c.backlog_days} day(s)` : `${c.open_cards} job card(s), all planned for today`}
          </div>
        </div>
        <div className="flex flex-wrap gap-1">
          {pct > 100 && <Badge tone="bad">Over by {hours(c.planned - c.minutes)}</Badge>}
          {short && <Badge tone="warn">Short of people</Badge>}
          {c.machines_down > 0 && isToday && <Badge tone="bad">{c.machines_down} machine(s) down</Badge>}
        </div>
      </div>
      <div className="mt-3">
        <div className="flex justify-between text-xs"><span>Planned {hours(c.planned)}</span><span>Available {hours(c.minutes)}</span></div>
        <div className="mt-1 h-2 rounded bg-ms-line"><div className={`h-2 rounded ${tone}`} style={{ width: `${Math.min(pct, 100)}%` }} /></div>
      </div>
      {c.people.length > 0 && (
        <div className="mt-3 flex flex-wrap gap-1">
          {c.people.map((p) => (
            <span key={p.name} className={`rounded border border-ms-line px-2 py-0.5 text-xs ${p.day === 0 ? 'text-ms-muted line-through' : ''}`}>
              {p.name}{p.day === 0.5 ? ' (half day)' : ''}{p.level === 'trainee' ? ' · learning' : ''}
            </span>
          ))}
        </div>
      )}
      {c.cards.length > 0 ? (
        <ul className="mt-3 divide-y divide-ms-line border-t border-ms-line text-sm">
          {c.cards.map((k) => (
            <li key={k.id} className="flex flex-wrap items-center justify-between gap-2 py-1.5">
              <span className="min-w-0">
                <Link href={`/production/cards/${k.id}`} className="font-medium underline">{k.number}</Link>
                <span className="text-ms-muted"> · {k.order_number || 'no order'} · {k.description}</span>
              </span>
              <span className="flex items-center gap-1 text-xs">
                {k.priority >= 2 && <Badge tone="accent">Priority</Badge>}
                {k.late && <Badge tone="bad">Ends after its due date</Badge>}
                <span className="text-ms-muted">{trim(k.left)} left · {shortDate(k.plan_start)}{k.plan_finish !== k.plan_start ? `–${shortDate(k.plan_finish)}` : ''}</span>
              </span>
            </li>
          ))}
        </ul>
      ) : <p className="mt-3 text-xs text-ms-muted">No work planned here for this day.</p>}
      {c.machines.some((m) => m.status === 'down') && (
        <div className="mt-2 text-xs text-ms-bad">Down: {c.machines.filter((m) => m.status === 'down').map((m) => m.name).join(', ')}</div>
      )}
    </Card>
  );
}

function trim(n: number) { return Math.round(Number(n) * 10) / 10; }
