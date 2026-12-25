'use client';

// Sales incentives: each month, net sales booked (before GST, without delivery lines) against the personal target,
// and the incentive it earns by the GM's plan: rupees per ₹10 lakh by % of target reached, a minimum, a higher rate
// above target, a quarterly catch-up and the Sales Head's team bonus. Worked out on the 2nd for last month; the GM or
// MD approve it; it becomes payable as customers pay those orders. A salesperson sees only their own.
import { Fragment, useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Select, Stat, Table, Toggle } from '@ms/ui/components';
import { Coins, Target, TrendingUp, Wallet } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { money, moneyShort, rpcError } from '@/lib/sales';
import { COMMISSION_STATUS, lastMonths, monthLabel } from '@/lib/salesTools';
import { perLabel, planLine } from '@/components/sales/IncentiveCard';

interface OrderRow { order: string; date: string; net: number; counted: number; below_floor: boolean; paid_pct: number }
interface Row {
  id: string; user_id: string; full_name: string; month: string; target: number; collected: number; net_sales: number | null;
  achievement_pct: number; per_amount: number | null; amount: number; base_amount: number; above_amount: number; minimum_amount: number;
  catch_up_amount: number; team_bonus: number; released_amount: number; status: string; win_back_bonus: number | null;
  win_back_detail: { order_ref: string | null; customer: string | null; order_value: number; bonus: number }[] | null;
  team_detail: { team?: { pct: number; counted: number; target: number } | null; catch_up?: { quarter_pct?: number } } | null;
  detail: OrderRow[];
}
interface Plan {
  per: number; pro_rata: boolean; levels: { min: number; per_amount: number }[]; minimum: { min: number; amount: number } | null;
  above_target_per_amount: number | null; quarter_catch_up_min: number | null; below_floor_share_pct: number | null;
  pay_when_paid: boolean; team_bonus_role: string; team_bonus: { min: number; amount: number }[];
}
const num = (v: string) => (v.trim() === '' ? null : Number(v));

export default function CommissionPage() {
  const { session } = useStore();
  const me = session?.user?.id;
  const months = lastMonths(12);
  const [month, setMonth] = useState(months[1]);
  const [rows, setRows] = useState<Row[]>([]);
  const [open, setOpen] = useState<string | null>(null);
  const [plan, setPlan] = useState<Plan | null>(null);
  const [editing, setEditing] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const [r, p] = await Promise.all([
      supabase.from('commission_list').select('*').eq('month', month).order('amount', { ascending: false }),
      supabase.rpc('os_incentive_plan'),
    ]);
    setRows((r.data as Row[]) || []);
    if (p.data) setPlan(p.data as Plan);
  }, [month]);
  useEffect(() => { load(); }, [load]);

  const act = async (p: PromiseLike<{ error: { message?: string } | null }>, ok: string) => {
    setMsg(null);
    const { error } = await p;
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok }); load(); }
  };
  const mine = rows.find((r) => r.user_id === me);
  const toApprove = rows.filter((r) => r.status === 'to_approve');
  const team = rows.length > 1 || (rows.length === 1 && rows[0].user_id !== me);
  const per = plan?.per || 1000000;
  const setP = (patch: Partial<Plan>) => plan && setPlan({ ...plan, ...patch });

  return (
    <>
      <PageHeader title="Sales incentives" subtitle={`Net sales booked each month (before GST, without delivery and installation) against target, and the incentive per ${perLabel(per)} it earns.`} />
      <div className="mb-4 flex flex-wrap items-center gap-2">
        <Select className="w-48" value={month} onChange={(e) => setMonth(e.target.value)}>{months.map((m) => <option key={m} value={m}>{monthLabel(m)}</option>)}</Select>
        <Button size="sm" variant="ghost" onClick={() => act(supabase.rpc('os_commission_run', { p_month: month }), 'Worked out again for everyone with a target.')}>Work it out now</Button>
        {toApprove.length > 0 && <Button size="sm" onClick={() => act(supabase.rpc('os_commission_approve', { p_ids: toApprove.map((r) => r.id) }), 'Approved.')}>Approve {toApprove.length}</Button>}
        <Button size="sm" variant="ghost" onClick={() => setEditing(!editing)}>{editing ? 'Close the plan' : 'The plan'}</Button>
      </div>
      {plan && !editing && <p className="mb-3 text-xs text-ms-muted">{planLine({ ...plan, minimum_rule: plan.minimum })}</p>}
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {mine && (
        <div className="mb-4 grid grid-cols-2 gap-3 sm:grid-cols-4">
          <Stat label="My target" value={moneyShort(mine.target)} icon={<Target />} />
          <Stat icon={<TrendingUp />} tone={Number(mine.achievement_pct) >= 100 ? 'ok' : 'accent'} label="Net sales counted" value={moneyShort(mine.collected)} note={`${Number(mine.achievement_pct)}% of target`} />
          <Stat icon={<Coins />} tone="ok" label="My incentive" value={money(mine.amount)} note={COMMISSION_STATUS[mine.status]?.label} />
          <Stat icon={<Wallet />} label="Payable now" value={money(mine.released_amount)} note="grows as customers pay" />
        </div>
      )}
      {editing && plan && (
        <Card title="Incentive plan" subtitle="Only the GM or MD can change it. A change applies the next time a month is worked out; approved months stay as they are." className="mb-4">
          <div className="space-y-4 text-sm">
            <div className="grid gap-3 sm:grid-cols-3">
              <label>Rates are per (₹)<Input value={String(plan.per)} onChange={(e) => setP({ per: Number(e.target.value) || 0 })} /></label>
              <div className="flex items-center gap-2 self-end pb-2"><Toggle checked={plan.pro_rata} onChange={(v) => setP({ pro_rata: v })} label="Pay part amounts" /><span>Pay part amounts (₹15 lakh earns 1.5 times)</span></div>
              <div className="flex items-center gap-2 self-end pb-2"><Toggle checked={plan.pay_when_paid} onChange={(v) => setP({ pay_when_paid: v })} label="Pay out as customers pay" /><span>Pay out only as customers pay</span></div>
            </div>
            <div>
              <div className="mb-1 font-semibold">Levels: % of target reached → ₹ per {perLabel(plan.per)}</div>
              {plan.levels.map((l, i) => (
                <div key={i} className="mb-2 grid grid-cols-[1fr_1fr_auto] gap-2">
                  <Input placeholder="From % of target" value={String(l.min)} onChange={(e) => setP({ levels: plan.levels.map((x, k) => k === i ? { ...x, min: Number(e.target.value) } : x) })} />
                  <Input placeholder="₹ per amount" value={String(l.per_amount)} onChange={(e) => setP({ levels: plan.levels.map((x, k) => k === i ? { ...x, per_amount: Number(e.target.value) } : x) })} />
                  <Button size="sm" variant="ghost" onClick={() => setP({ levels: plan.levels.filter((_, k) => k !== i) })}>✕</Button>
                </div>
              ))}
              <Button size="sm" variant="ghost" onClick={() => setP({ levels: [...plan.levels, { min: 0, per_amount: 0 }] })}>Add a level</Button>
            </div>
            <div className="grid gap-3 sm:grid-cols-2">
              <label>Minimum incentive from % of target<Input value={plan.minimum?.min == null ? '' : String(plan.minimum.min)} onChange={(e) => { const v = num(e.target.value); setP({ minimum: v == null ? null : { min: v, amount: plan.minimum?.amount || 0 } }); }} /></label>
              <label>Minimum incentive (₹, once)<Input value={plan.minimum?.amount == null ? '' : String(plan.minimum.amount)} onChange={(e) => setP({ minimum: { min: plan.minimum?.min || 25, amount: Number(e.target.value) || 0 } })} /></label>
              <label>Above target: ₹ per {perLabel(plan.per)} (blank = same rate)<Input value={plan.above_target_per_amount == null ? '' : String(plan.above_target_per_amount)} onChange={(e) => setP({ above_target_per_amount: num(e.target.value) })} /></label>
              <label>Quarterly catch-up from % of quarter target (blank = off)<Input value={plan.quarter_catch_up_min == null ? '' : String(plan.quarter_catch_up_min)} onChange={(e) => setP({ quarter_catch_up_min: num(e.target.value) })} /></label>
              <label>Orders below the price floor count at (%)<Input value={plan.below_floor_share_pct == null ? '' : String(plan.below_floor_share_pct)} onChange={(e) => setP({ below_floor_share_pct: num(e.target.value) })} /></label>
            </div>
            <div>
              <div className="mb-1 font-semibold">Sales Head team bonus: % of the team&apos;s total target → ₹</div>
              {plan.team_bonus.map((l, i) => (
                <div key={i} className="mb-2 grid grid-cols-[1fr_1fr_auto] gap-2">
                  <Input placeholder="From % of team target" value={String(l.min)} onChange={(e) => setP({ team_bonus: plan.team_bonus.map((x, k) => k === i ? { ...x, min: Number(e.target.value) } : x) })} />
                  <Input placeholder="Bonus ₹" value={String(l.amount)} onChange={(e) => setP({ team_bonus: plan.team_bonus.map((x, k) => k === i ? { ...x, amount: Number(e.target.value) } : x) })} />
                  <Button size="sm" variant="ghost" onClick={() => setP({ team_bonus: plan.team_bonus.filter((_, k) => k !== i) })}>✕</Button>
                </div>
              ))}
              <Button size="sm" variant="ghost" onClick={() => setP({ team_bonus: [...plan.team_bonus, { min: 0, amount: 0 }] })}>Add a team level</Button>
            </div>
            <Button size="sm" onClick={() => act(supabase.rpc('os_incentive_plan_save', { p: plan }), 'Plan saved.')}>Save the plan</Button>
          </div>
        </Card>
      )}
      {team && (
        <Card title={monthLabel(month)} subtitle="Tap a person to see the orders counted.">
          {rows.length === 0 ? <p className="text-sm text-ms-muted">Nothing worked out for this month yet.</p> : (
            <Table head={['Person', 'Target', 'Net sales', 'Achieved', `Per ${perLabel(per)}`, 'Earned', 'Catch-up', 'Team bonus', 'Win-back', 'Total', 'Payable now', '']}>
              {rows.map((r) => (
                <Fragment key={r.id}>
                  <tr onClick={() => setOpen(open === r.id ? null : r.id)} className="cursor-pointer">
                    <td>{r.full_name}</td><td>{moneyShort(r.target)}</td><td>{moneyShort(r.collected)}</td>
                    <td>{Number(r.achievement_pct)}%</td><td>{r.per_amount ? money(r.per_amount) : r.minimum_amount ? 'minimum' : '—'}</td>
                    <td>{money(Number(r.base_amount) + Number(r.above_amount) + Number(r.minimum_amount))}</td>
                    <td>{Number(r.catch_up_amount) ? money(r.catch_up_amount) : '—'}</td>
                    <td>{Number(r.team_bonus) ? money(r.team_bonus) : '—'}</td>
                    <td>{Number(r.win_back_bonus) ? money(r.win_back_bonus) : '—'}</td>
                    <td className="font-semibold">{money(r.amount)}</td><td>{money(r.released_amount)}</td>
                    <td><Badge tone={COMMISSION_STATUS[r.status]?.tone || 'neutral'}>{COMMISSION_STATUS[r.status]?.label || r.status}</Badge></td>
                  </tr>
                  {open === r.id && (
                    <tr><td colSpan={12} className="bg-ms-surface-2 text-sm">
                      {r.detail.length === 0 ? 'No orders booked this month.' : r.detail.map((d, k) => (
                        <div key={k}>{d.date} · {d.order} · net {money(d.net)}{d.below_floor ? ` · below the price floor, counts ${money(d.counted)}` : ''} · customer paid {d.paid_pct}%</div>
                      ))}
                      {Number(r.above_amount) > 0 && <div className="mt-1">Above target: {money(r.above_amount)}</div>}
                      {r.team_detail?.catch_up?.quarter_pct != null && <div className="mt-1">Quarter: {r.team_detail.catch_up.quarter_pct}% of target{Number(r.catch_up_amount) ? ` · catch-up ${money(r.catch_up_amount)}` : ''}</div>}
                      {(r.win_back_detail || []).map((w, k) => <div key={'w' + k} className="mt-1">Win-back: {w.customer || 'customer'}{w.order_ref ? ` · ${w.order_ref}` : ''} · {money(w.order_value)} → {money(w.bonus)}</div>)}
                      {r.team_detail?.team && <div className="mt-1">Team: {moneyShort(r.team_detail.team.counted)} of {moneyShort(r.team_detail.team.target)} ({r.team_detail.team.pct}%)</div>}
                    </td></tr>
                  )}
                </Fragment>
              ))}
            </Table>
          )}
        </Card>
      )}
      {!team && !mine && <Card><p className="text-sm text-ms-muted">No incentives for this month yet. It is worked out on the 2nd of the next month for everyone with a target.</p></Card>}
    </>
  );
}
