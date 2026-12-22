'use client';

// Monthly scorecards: each person's figures against their targets, worked out from the system, plus the manager's
// rating (1 to 5). The GM approves the month. Everyone sees their own; managers see their team; HR and the GM see all.
import { Fragment, useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';
import { SC_STATUS, monthName, monthStart, pct, type Scorecard } from '@/lib/mis';

type KpiTarget = { id: string; role_code: string; role_name: string | null; metric: string; label: string; target: number | null; weight: number; active: boolean };
const RUPEES = new Set(['sales_booked', 'collections']);
const fmt = (metric: string, v: number | null) => (v == null ? '—' : RUPEES.has(metric) ? money(v) : pct(v));

export default function ScorecardsPage() {
  const [month, setMonth] = useState(() => { const d = new Date(); d.setMonth(d.getMonth() - 1); return monthStart(d); });
  const [rows, setRows] = useState<Scorecard[] | null>(null);
  const [open, setOpen] = useState<string | null>(null);
  const [rate, setRate] = useState<{ rating: string; note: string }>({ rating: '', note: '' });
  const [hr, setHr] = useState(false);
  const [top, setTop] = useState(false);
  const [kt, setKt] = useState<KpiTarget[]>([]);
  const [showKt, setShowKt] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const { data } = await supabase.from('kpi_scorecard_list').select('*').eq('month', month).order('full_name');
    setRows((data as Scorecard[]) || []);
  }, [month]);
  useEffect(() => { load(); }, [load]);
  useEffect(() => {
    Promise.all([supabase.rpc('os_is_top_exec'), supabase.rpc('os_my_role_code'), supabase.from('kpi_target_list').select('*').order('role_name')])
      .then(([a, b, c]) => { setTop(!!a.data); setHr(!!a.data || b.data === 'hr_manager'); setKt((c.data as KpiTarget[]) || []); });
  }, []);

  const run = async (fn: string, args: Record<string, unknown>, ok: (d: unknown) => string) => {
    setMsg(null);
    const { data, error } = await supabase.rpc(fn, args);
    setMsg(error ? { tone: 'bad', text: rpcError(error) } : { tone: 'ok', text: ok(data) });
    if (!error) load();
    return !error;
  };
  const shift = (n: number) => { const d = new Date(month + 'T00:00:00'); d.setMonth(d.getMonth() + n); setMonth(monthStart(d)); };
  const reviewed = rows?.filter((r) => r.status === 'reviewed').length || 0;

  return (
    <>
      <PageHeader title="Scorecards" subtitle="How each person did in the month: their figures from the system against target, and their manager's rating."
        actions={hr ? <Button size="sm" variant="ghost" onClick={() => run('os_kpi_generate', { p_month: month }, (n) => `${n} scorecards worked out for ${monthName(month)}.`)}>Work out this month</Button> : undefined} />
      <div className="mb-4 flex flex-wrap items-center gap-2">
        <Button size="sm" variant="ghost" onClick={() => shift(-1)}>← Earlier</Button>
        <b className="min-w-[140px] text-center">{monthName(month)}</b>
        <Button size="sm" variant="ghost" onClick={() => shift(1)}>Later →</Button>
        {top && reviewed > 0 && <Button size="sm" className="ml-auto"
          onClick={() => run('os_scorecard_approve', { p_month: month, p_id: null }, (n) => `${n} scorecards approved.`)}>Approve {reviewed} rated scorecards</Button>}
      </div>
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {!rows ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? (
        <Notice tone="neutral">No scorecards for {monthName(month)} yet. They are worked out on the 1st of the next month{hr ? ', or press “Work out this month”' : ''}.</Notice>
      ) : (
        <Card>
          <Table head={['Person', 'Role', 'From the figures', "Manager's rating", 'Score', 'Status']}>
            {rows.map((r) => (
              <Fragment key={r.id}>
                <tr className="cursor-pointer border-t border-ms-line hover:bg-ms-surface-2" onClick={() => { setOpen(open === r.id ? null : r.id); setRate({ rating: '', note: '' }); }}>
                  <td className="py-2 pr-3 font-medium">{r.full_name}<div className="text-xs text-ms-muted">{r.manager_name ? `Manager: ${r.manager_name}` : 'No manager set'}</div></td>
                  <td className="py-2 pr-3">{r.role_name || r.role_code}</td>
                  <td className="py-2 pr-3">{r.auto_score ?? '—'}</td>
                  <td className="py-2 pr-3">{r.rating ? `${r.rating} of 5` : '—'}</td>
                  <td className="py-2 pr-3 text-lg font-bold">{r.score ?? '—'}</td>
                  <td className="py-2"><Badge tone={SC_STATUS[r.status].tone}>{SC_STATUS[r.status].label}</Badge></td>
                </tr>
                {open === r.id && (
                  <tr className="bg-ms-surface-2">
                    <td colSpan={6} className="p-3">
                      <Table head={['Measure', 'Actual', 'Target', 'Weight', 'Score']}>
                        {r.metrics.map((m) => (
                          <tr key={m.metric} className="border-t border-ms-line">
                            <td className="py-1 pr-3">{m.label}</td><td className="py-1 pr-3">{fmt(m.metric, m.actual)}</td>
                            <td className="py-1 pr-3">{m.target == null ? <span className="text-ms-muted">Not set</span> : fmt(m.metric, m.target)}</td>
                            <td className="py-1 pr-3">{m.weight}%</td><td className="py-1">{m.score ?? <span className="text-ms-muted">Nothing to measure</span>}</td>
                          </tr>
                        ))}
                      </Table>
                      {r.rating_note && <p className="mt-2 text-sm"><b>{r.rated_by_name}:</b> {r.rating_note}</p>}
                      {r.can_rate && (
                        <div className="mt-3 grid gap-2 sm:grid-cols-[140px_1fr_auto] sm:items-end">
                          <Field label="Your rating"><Select value={rate.rating} onChange={(e) => setRate({ ...rate, rating: e.target.value })}>
                            <option value="">Choose</option>
                            {[[5, 'Excellent'], [4, 'Good'], [3, 'As expected'], [2, 'Below expected'], [1, 'Poor']].map(([v, l]) => <option key={v} value={v}>{v} · {l}</option>)}
                          </Select></Field>
                          <Field label="Comment (needed for a 1 or a 5)"><Input value={rate.note} onChange={(e) => setRate({ ...rate, note: e.target.value })} /></Field>
                          <Button disabled={!rate.rating} onClick={() => run('os_scorecard_rate', { p_id: r.id, p_rating: Number(rate.rating), p_note: rate.note || null }, () => `Rating saved for ${r.full_name}.`)}>Save rating</Button>
                        </div>
                      )}
                    </td>
                  </tr>
                )}
              </Fragment>
            ))}
          </Table>
          <p className="mt-3 text-xs text-ms-muted">The score is the figures (weighted by the targets below) with the manager's rating counting one fifth. Click a person to see the detail.</p>
        </Card>
      )}
      {hr && (
        <div className="mt-6">
          <Card title="What counts on each role's scorecard" actions={<Button size="sm" variant="ghost" onClick={() => setShowKt(!showKt)}>{showKt ? 'Hide' : 'Show'}</Button>}>
            {showKt && (
              <Table head={['Role', 'Measure', 'Target', 'Weight (%)', 'In use']}>
                {kt.map((k) => (
                  <tr key={k.id} className="border-t border-ms-line">
                    <td className="py-2 pr-3">{k.role_name || k.role_code}</td>
                    <td className="py-2 pr-3">{k.label}</td>
                    <td className="py-2 pr-3">{k.metric === 'sales_booked' ? <span className="text-xs text-ms-muted">The person's sales target</span> :
                      <Input type="number" className="w-28" defaultValue={k.target ?? ''} onBlur={(e) => { if (String(k.target ?? '') !== e.target.value)
                        run('os_kpi_target_save', { p: { ...k, target: e.target.value } }, () => 'Saved. It counts from the next time scorecards are worked out.'); }} />}</td>
                    <td className="py-2 pr-3"><Input type="number" className="w-20" defaultValue={k.weight} onBlur={(e) => { if (String(k.weight) !== e.target.value)
                      run('os_kpi_target_save', { p: { ...k, weight: Number(e.target.value) } }, () => 'Saved.'); }} /></td>
                    <td className="py-2"><input type="checkbox" defaultChecked={k.active} onChange={(e) => run('os_kpi_target_save', { p: { ...k, active: e.target.checked } }, () => 'Saved.')} /></td>
                  </tr>
                ))}
              </Table>
            )}
          </Card>
        </div>
      )}
    </>
  );
}
