'use client';

// 13-week cash forecast: money expected in and out each week and the bank balance at the end of it, from booked orders,
// open enquiries, vendor bills, purchase orders, salaries and the fixed costs entered here. GM, MD and Accounts only.

import Link from 'next/link';
import { Fragment, useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { AlertTriangle, ArrowDownLeft, ArrowUpRight, Landmark, Plus, Trash2 } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { money, moneyShort, rpcError, when } from '@/lib/sales';

interface Cat { direction: 'in' | 'out'; sure: boolean; category: string; amount: number }
interface Week { week: number; from: string; to: string; in: number; likely: number; out: number; net: number; closing: number; closing_likely: number; low: boolean; by_category: Cat[] }
interface Line { on: string; direction: 'in' | 'out'; sure: boolean; category: string; label: string; amount: number; link: string | null }
interface Plan { id: string; direction: 'in' | 'out'; label: string; category: string; amount: number; every: string; start_on: string; day_of_month: number | null; until: string | null; note: string | null }
interface Forecast {
  from: string; to: string; opening: number; min_balance: number; opening_accounts: { account: string; as_on: string; amount: number }[];
  weeks: Week[]; first_low: { week: number; from: string; closing: number } | null; lines: Line[]; plan: Plan[]; can_edit: boolean;
  settings: { salary_day: number; balance_days_before: number; include_likely: boolean; delivered_balance_days: number; include_imported: boolean; imported_orders: number };
}
const EVERY: Record<string, string> = { once: 'Once', weekly: 'Every week', monthly: 'Every month', quarterly: 'Every 3 months' };
const blankPlan = { id: '', direction: 'out', label: '', category: 'Fixed costs', amount: '', every: 'monthly', start_on: '', day_of_month: '', until: '', note: '' };

export default function CashForecast() {
  const [f, setF] = useState<Forecast | null>(null);
  const [err, setErr] = useState('');
  const [open, setOpen] = useState<number | null>(null);
  const [likely, setLikely] = useState(true);
  const [bal, setBal] = useState({ account: '', amount: '', note: '' });
  const [plan, setPlan] = useState<Record<string, string> | null>(null);
  const [set, setSet] = useState<Record<string, string> | null>(null);
  const [msg, setMsg] = useState('');
  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('os_cash_forecast', { p_weeks: 13 });
    if (error) return setErr(rpcError(error));
    setF(data as Forecast); setErr('');
  }, []);
  useEffect(() => { load(); }, [load]);
  const top = useMemo(() => f ? Math.max(1, ...f.weeks.map((w) => Math.abs(likely ? w.closing_likely : w.closing)), Math.abs(f.opening), f.min_balance) : 1, [f, likely]);
  if (err && !f) return <Notice tone="bad">{err}</Notice>;
  if (!f) return <p className="text-sm text-ms-muted">Loading…</p>;

  const act = async (p: PromiseLike<{ error: { message: string } | null }>, ok: string, after?: () => void) => {
    setErr(''); setMsg('');
    const { error } = await p;
    if (error) return setErr(rpcError(error));
    setMsg(ok); after?.(); load();
  };
  const lowest = f.weeks.reduce((a, w) => ((likely ? w.closing_likely : w.closing) < (likely ? a.closing_likely : a.closing) ? w : a), f.weeks[0]);
  const sumIn = f.weeks.reduce((a, w) => a + w.in + (likely ? w.likely : 0), 0);
  const sumOut = f.weeks.reduce((a, w) => a + w.out, 0);
  const close = (w: Week) => (likely ? w.closing_likely : w.closing);

  return (
    <>
      <PageHeader title="Cash forecast" subtitle={`Money in and out, week by week, ${when(f.from, false)} to ${when(f.to, false)}. Start from today's bank balances.`} />
      {f.opening_accounts.length === 0 && <div className="mb-4"><Notice tone="warn">Enter today&apos;s bank and cash balances below, so the forecast starts from the real figure.</Notice></div>}
      {f.first_low && <div className="mb-4"><Notice tone="bad"><AlertTriangle className="mr-1 inline h-4 w-4" />Week {f.first_low.week} (from {when(f.first_low.from, false)}) is expected to end at {money(f.first_low.closing)}, below the minimum of {money(f.min_balance)}. Open that week to see why.</Notice></div>}
      {msg && <div className="mb-3"><Notice tone="ok">{msg}</Notice></div>}
      {err && <div className="mb-3"><Notice tone="bad">{err}</Notice></div>}

      <div className="mb-4 grid grid-cols-2 gap-3 lg:grid-cols-4">
        <Stat icon={<Landmark />} label="Bank and cash today" value={moneyShort(f.opening)} note={f.opening_accounts.length ? `${f.opening_accounts.length} account(s)` : 'Not entered yet'} />
        <Stat icon={<ArrowDownLeft />} tone="ok" label="Coming in, 13 weeks" value={moneyShort(sumIn)} note={likely ? 'with likely enquiries' : 'sure only'} />
        <Stat icon={<ArrowUpRight />} tone="warn" label="Going out, 13 weeks" value={moneyShort(sumOut)} />
        <Stat icon={<AlertTriangle />} tone={close(lowest) < f.min_balance ? 'bad' : 'ok'} label="Lowest week-end balance" value={moneyShort(close(lowest))} note={`Week ${lowest.week}, from ${when(lowest.from, false)}`} />
      </div>

      <Card title="Balance at the end of each week" className="mb-5"
        actions={<label className="flex items-center gap-2 text-xs"><input type="checkbox" checked={likely} onChange={(e) => setLikely(e.target.checked)} /> Include likely money from enquiries</label>}>
        <div className="flex h-44 items-end gap-1.5">
          {f.weeks.map((w) => {
            const v = close(w); const h = Math.max(2, Math.round((Math.abs(v) / top) * 160));
            return (
              <button key={w.week} title={`${money(v)}`} onClick={() => setOpen(open === w.week ? null : w.week)} className="flex flex-1 flex-col items-center justify-end">
                <div className={`w-full rounded-t ${v < 0 ? 'bg-ms-bad' : v < f.min_balance ? 'bg-ms-warn' : 'bg-ms-accent'} ${open === w.week ? 'ring-2 ring-ms-ink' : ''}`} style={{ height: h }} />
                <span className="mt-1 text-[10px] text-ms-muted">{when(w.from, false).replace(/ \d{4}$/, '')}</span>
              </button>
            );
          })}
        </div>
        <p className="mt-2 text-xs text-ms-muted">Orange: below the minimum balance of {money(f.min_balance)}. Red: overdrawn. Tap a week to see what is in it.</p>
      </Card>

      <div className="mb-5 overflow-x-auto rounded-ms border border-ms-line">
        <table className="w-full text-sm">
          <thead className="bg-ms-surface-2 text-left text-xs text-ms-muted"><tr>
            <th className="p-2">Week</th><th className="p-2 text-right">In (sure)</th>{likely && <th className="p-2 text-right">In (likely)</th>}<th className="p-2 text-right">Out</th><th className="p-2 text-right">Net</th><th className="p-2 text-right">Balance at week end</th></tr></thead>
          <tbody>
            {f.weeks.map((w) => (
              <Fragment key={w.week}>
                <tr className={`cursor-pointer border-t border-ms-line/70 ${close(w) < f.min_balance ? 'bg-ms-warn/10' : ''}`} onClick={() => setOpen(open === w.week ? null : w.week)}>
                  <td className="p-2 text-xs"><b>{w.week}</b> · {when(w.from, false)}</td>
                  <td className="p-2 text-right text-xs">{w.in ? money(w.in) : '—'}</td>
                  {likely && <td className="p-2 text-right text-xs text-ms-muted">{w.likely ? money(w.likely) : '—'}</td>}
                  <td className="p-2 text-right text-xs">{w.out ? money(w.out) : '—'}</td>
                  <td className={`p-2 text-right text-xs ${(w.in + (likely ? w.likely : 0) - w.out) < 0 ? 'text-ms-bad' : 'text-ms-ok'}`}>{money(w.in + (likely ? w.likely : 0) - w.out)}</td>
                  <td className="p-2 text-right text-xs font-semibold">{money(close(w))}</td>
                </tr>
                {open === w.week && (
                  <tr className="bg-ms-surface-2/40"><td colSpan={likely ? 6 : 5} className="p-3">
                    <ul className="space-y-1 text-xs">
                      {f.lines.filter((l) => l.on >= w.from && l.on <= w.to && (likely || l.sure)).map((l, i) => (
                        <li key={i} className="flex justify-between gap-3">
                          <span><Badge tone={l.direction === 'in' ? (l.sure ? 'ok' : 'neutral') : 'warn'}>{l.category}</Badge>{' '}
                            {l.link ? <Link className="hover:underline" href={l.link}>{l.label}</Link> : l.label} <span className="text-ms-muted">· {when(l.on, false)}</span></span>
                          <span className={l.direction === 'in' ? 'text-ms-ok' : ''}>{l.direction === 'in' ? '+' : '−'}{money(l.amount)}</span>
                        </li>
                      ))}
                      {!f.lines.some((l) => l.on >= w.from && l.on <= w.to) && <li className="text-ms-muted">Nothing expected this week.</li>}
                    </ul>
                  </td></tr>
                )}
              </Fragment>
            ))}
          </tbody>
        </table>
      </div>

      <div className="grid gap-5 lg:grid-cols-2">
        <Card icon={<Landmark />} title="Bank and cash today" subtitle="The latest balance of each account is the starting point">
          {f.opening_accounts.map((a) => <div key={a.account} className="flex justify-between border-b border-ms-line/60 py-1.5 text-sm"><span>{a.account} <span className="text-xs text-ms-muted">· {when(a.as_on, false)}</span></span><b>{money(a.amount)}</b></div>)}
          {f.can_edit && (
            <div className="mt-3 flex flex-wrap items-end gap-2">
              <Field label="Account"><Input value={bal.account} onChange={(e) => setBal({ ...bal, account: e.target.value })} placeholder="PNB current / Cash in hand" list="cash-accounts" /></Field>
              <datalist id="cash-accounts">{f.opening_accounts.map((a) => <option key={a.account} value={a.account} />)}</datalist>
              <Field label="Balance today (₹)"><Input inputMode="numeric" className="w-36" value={bal.amount} onChange={(e) => setBal({ ...bal, amount: e.target.value })} /></Field>
              <Button size="sm" onClick={() => act(supabase.rpc('os_cash_position_save', { p_account: bal.account, p_amount: Number(bal.amount.replace(/,/g, '')), p_as_on: null, p_note: bal.note }), 'Balance saved.', () => setBal({ account: '', amount: '', note: '' }))}>Save</Button>
            </div>
          )}
        </Card>

        <Card title="Fixed costs and one-off items" subtitle="Rent, loan EMIs, GST, TDS, PF, electricity, an expected payment from an old order"
          actions={f.can_edit && !plan ? <Button size="sm" variant="ghost" onClick={() => setPlan({ ...blankPlan })}><Plus className="h-3.5 w-3.5" /> Add</Button> : undefined}>
          {plan && (
            <div className="mb-3 space-y-2 rounded-ms border border-ms-line p-3">
              <div className="grid gap-2 sm:grid-cols-3">
                <Field label="In or out"><Select value={plan.direction} onChange={(e) => setPlan({ ...plan, direction: e.target.value })}><option value="out">Money out</option><option value="in">Money in</option></Select></Field>
                <Field label="What"><Input value={plan.label} onChange={(e) => setPlan({ ...plan, label: e.target.value })} placeholder="Factory rent" /></Field>
                <Field label="Group"><Input value={plan.category} onChange={(e) => setPlan({ ...plan, category: e.target.value })} placeholder="Fixed costs / Taxes / Loans / Old order balances" /></Field>
                <Field label="Amount (₹)"><Input inputMode="numeric" value={plan.amount} onChange={(e) => setPlan({ ...plan, amount: e.target.value })} /></Field>
                <Field label="How often"><Select value={plan.every} onChange={(e) => setPlan({ ...plan, every: e.target.value })}>{Object.entries(EVERY).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</Select></Field>
                {plan.every === 'monthly' || plan.every === 'quarterly'
                  ? <Field label="Day of the month"><Input inputMode="numeric" value={plan.day_of_month} onChange={(e) => setPlan({ ...plan, day_of_month: e.target.value })} placeholder="e.g. 20" /></Field>
                  : <Field label={plan.every === 'once' ? 'On' : 'Starting'}><Input type="date" value={plan.start_on} onChange={(e) => setPlan({ ...plan, start_on: e.target.value })} /></Field>}
                {plan.every !== 'once' && <Field label="Until (optional)"><Input type="date" value={plan.until} onChange={(e) => setPlan({ ...plan, until: e.target.value })} /></Field>}
              </div>
              <div className="flex gap-2"><Button size="sm" onClick={() => act(supabase.rpc('os_cash_plan_save', { p: { ...plan, amount: plan.amount.replace(/,/g, '') } }), 'Saved.', () => setPlan(null))}>Save</Button>
                <Button size="sm" variant="ghost" onClick={() => setPlan(null)}>Cancel</Button></div>
            </div>
          )}
          {f.plan.length === 0 ? <p className="text-sm text-ms-muted">Nothing added yet. Salaries come from SalaryBox by themselves.</p> : (
            <ul className="divide-y divide-ms-line/60 text-sm">
              {f.plan.map((p) => (
                <li key={p.id} className="flex items-center justify-between gap-2 py-1.5">
                  <span>{p.label} <span className="text-xs text-ms-muted">· {p.category} · {EVERY[p.every]}{p.day_of_month ? `, on the ${p.day_of_month}` : p.every === 'once' ? `, ${when(p.start_on, false)}` : ''}</span></span>
                  <span className="flex items-center gap-2"><b className={p.direction === 'in' ? 'text-ms-ok' : ''}>{p.direction === 'in' ? '+' : '−'}{money(p.amount)}</b>
                    {f.can_edit && <><button className="text-xs text-ms-accent hover:underline" onClick={() => setPlan({ id: p.id, direction: p.direction, label: p.label, category: p.category, amount: String(p.amount), every: p.every,
                      start_on: p.start_on || '', day_of_month: p.day_of_month ? String(p.day_of_month) : '', until: p.until || '', note: p.note || '' })}>Edit</button>
                      <button title="Remove" onClick={() => act(supabase.rpc('os_cash_plan_save', { p: { id: p.id, remove: 'true' } }), 'Removed.')}><Trash2 className="h-3.5 w-3.5 text-ms-muted" /></button></>}</span>
                </li>
              ))}
            </ul>
          )}
        </Card>
      </div>

      <Card title="How it is worked out" className="mt-5"
        actions={f.can_edit && !set ? <Button size="sm" variant="ghost" onClick={() => setSet({ salary_day: String(f.settings.salary_day), balance_days_before: String(f.settings.balance_days_before),
          delivered_balance_days: String(f.settings.delivered_balance_days), min_balance: String(f.min_balance), include_likely: String(f.settings.include_likely), include_imported: String(f.settings.include_imported) })}>Change</Button> : undefined}>
        {!set ? (
          <ul className="list-disc space-y-1 pl-5 text-sm">
            <li>Advances still due on booked orders come in now; payments waiting to be checked in 2 days.</li>
            <li>Order balances come in {f.settings.balance_days_before} days before the order&apos;s expected ready date (balance before dispatch). Delivered orders still owing: in {f.settings.delivered_balance_days} days.</li>
            <li>Likely money: open enquiries with confidence of 30% or more × confidence × the segment&apos;s advance %, about a month out.</li>
            <li>Vendor bills go out on their due date after TDS; purchase orders not billed yet on delivery + the vendor&apos;s payment days.</li>
            <li>Salaries on the {f.settings.salary_day}th, the monthly total from SalaryBox.</li>
            <li>{f.settings.include_imported ? 'Orders imported from Odoo are counted.' : `${f.settings.imported_orders} orders imported from Odoo are left out (their payments are not in the system). Add what they still owe as one-off "money in" items.`}</li>
            <li>Warning below {money(f.min_balance)}. The GM, MD and Accounts are told on Monday mornings.</li>
          </ul>
        ) : (
          <div className="space-y-3">
            <div className="grid gap-3 sm:grid-cols-4">
              <Field label="Salary day"><Input inputMode="numeric" value={set.salary_day} onChange={(e) => setSet({ ...set, salary_day: e.target.value })} /></Field>
              <Field label="Balance comes in, days before ready"><Input inputMode="numeric" value={set.balance_days_before} onChange={(e) => setSet({ ...set, balance_days_before: e.target.value })} /></Field>
              <Field label="Delivered but unpaid: in days"><Input inputMode="numeric" value={set.delivered_balance_days} onChange={(e) => setSet({ ...set, delivered_balance_days: e.target.value })} /></Field>
              <Field label="Minimum balance (₹)"><Input inputMode="numeric" value={set.min_balance} onChange={(e) => setSet({ ...set, min_balance: e.target.value })} /></Field>
            </div>
            <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={set.include_likely === 'true'} onChange={(e) => setSet({ ...set, include_likely: String(e.target.checked) })} /> Count likely money from enquiries</label>
            <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={set.include_imported === 'true'} onChange={(e) => setSet({ ...set, include_imported: String(e.target.checked) })} /> Count orders imported from Odoo</label>
            <div className="flex gap-2"><Button size="sm" onClick={() => act(supabase.rpc('os_cash_settings_save', { p: set }), 'Saved.', () => setSet(null))}>Save</Button><Button size="sm" variant="ghost" onClick={() => setSet(null)}>Cancel</Button></div>
          </div>
        )}
      </Card>
    </>
  );
}
