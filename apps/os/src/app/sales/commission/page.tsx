'use client';

// Sales incentives: each month, what a salesperson collected against their target and the incentive it earns, by the
// slabs the GM sets (for example 80–100% of target → 1%, above 100% → 2%). Worked out on the 2nd for last month;
// the GM or MD approve it before it goes to payroll. A salesperson sees only their own.
import { Fragment, useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Select, Stat, Table } from '@ms/ui/components';
import { Coins, Percent, Target, Wallet } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { money, moneyShort, rpcError } from '@/lib/sales';
import { COMMISSION_STATUS, lastMonths, monthLabel } from '@/lib/salesTools';

interface Row { id: string; user_id: string; full_name: string; month: string; target: number; collected: number; achievement_pct: number; rate_pct: number; amount: number; status: string;
  detail: { order: string; received_on: string; mode: string; amount: number }[] }
interface Slab { from_pct: string; to_pct: string; rate_pct: string; role_code: string }

export default function CommissionPage() {
  const { session } = useStore();
  const me = session?.user?.id;
  const months = lastMonths(12);
  const [month, setMonth] = useState(months[1]);
  const [rows, setRows] = useState<Row[]>([]);
  const [open, setOpen] = useState<string | null>(null);
  const [slabs, setSlabs] = useState<Slab[]>([]);
  const [editing, setEditing] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const [r, s] = await Promise.all([
      supabase.from('commission_list').select('*').eq('month', month).order('amount', { ascending: false }),
      supabase.from('commission_slab_list').select('*').order('from_pct'),
    ]);
    setRows((r.data as Row[]) || []);
    setSlabs(((s.data as { from_pct: number; to_pct: number | null; rate_pct: number; role_code: string | null }[]) || [])
      .map((x) => ({ from_pct: String(x.from_pct), to_pct: x.to_pct == null ? '' : String(x.to_pct), rate_pct: String(x.rate_pct), role_code: x.role_code || '' })));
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

  return (
    <>
      <PageHeader title="Sales incentives" subtitle="What was collected against target each month and the incentive it earns. Only payments Accounts has checked count." />
      <div className="mb-4 flex flex-wrap items-center gap-2">
        <Select className="w-48" value={month} onChange={(e) => setMonth(e.target.value)}>{months.map((m) => <option key={m} value={m}>{monthLabel(m)}</option>)}</Select>
        <Button size="sm" variant="ghost" onClick={() => act(supabase.rpc('os_commission_run', { p_month: month }), 'Worked out again for everyone with a target.')}>Work it out now</Button>
        {toApprove.length > 0 && <Button size="sm" onClick={() => act(supabase.rpc('os_commission_approve', { p_ids: toApprove.map((r) => r.id) }), 'Approved.')}>Approve {toApprove.length}</Button>}
        <Button size="sm" variant="ghost" onClick={() => setEditing(!editing)}>{editing ? 'Close slabs' : 'Slabs'}</Button>
      </div>
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {mine && (
        <div className="mb-4 grid grid-cols-2 gap-3 sm:grid-cols-4">
          <Stat label="My target" value={moneyShort(mine.target)} icon={<Target />} />
          <Stat icon={<Wallet />} tone={Number(mine.achievement_pct) >= 100 ? 'ok' : 'accent'} label="Collected" value={moneyShort(mine.collected)} note={`${Number(mine.achievement_pct)}% of target`} />
          <Stat icon={<Percent />} label="Rate" value={`${Number(mine.rate_pct)}%`} />
          <Stat icon={<Coins />} tone="ok" label="My incentive" value={money(mine.amount)} note={COMMISSION_STATUS[mine.status]?.label} />
        </div>
      )}
      {editing && (
        <Card title="Incentive slabs" className="mb-4">
          <p className="mb-2 text-sm text-ms-muted">Share of target achieved → incentive on what was collected. Only the GM or MD can change these.</p>
          {slabs.map((s, i) => (
            <div key={i} className="mb-2 grid grid-cols-[1fr_1fr_1fr_auto] gap-2">
              <Input placeholder="From %" value={s.from_pct} onChange={(e) => setSlabs(slabs.map((x, k) => k === i ? { ...x, from_pct: e.target.value } : x))} />
              <Input placeholder="Up to % (blank = no limit)" value={s.to_pct} onChange={(e) => setSlabs(slabs.map((x, k) => k === i ? { ...x, to_pct: e.target.value } : x))} />
              <Input placeholder="Incentive %" value={s.rate_pct} onChange={(e) => setSlabs(slabs.map((x, k) => k === i ? { ...x, rate_pct: e.target.value } : x))} />
              <Button size="sm" variant="ghost" onClick={() => setSlabs(slabs.filter((_, k) => k !== i))}>✕</Button>
            </div>
          ))}
          <div className="flex gap-2">
            <Button size="sm" variant="ghost" onClick={() => setSlabs([...slabs, { from_pct: '', to_pct: '', rate_pct: '', role_code: '' }])}>Add a slab</Button>
            <Button size="sm" onClick={() => act(supabase.rpc('os_commission_slab_save', { p: { slabs } }), 'Slabs saved.')}>Save slabs</Button>
          </div>
        </Card>
      )}
      {team && (
        <Card title={monthLabel(month)}>
          {rows.length === 0 ? <p className="text-sm text-ms-muted">Nothing worked out for this month yet.</p> : (
            <Table head={['Person', 'Target', 'Collected', 'Achieved', 'Rate', 'Incentive', '']}>
              {rows.map((r) => (
                <Fragment key={r.id}>
                  <tr onClick={() => setOpen(open === r.id ? null : r.id)} className="cursor-pointer">
                    <td>{r.full_name}</td><td>{moneyShort(r.target)}</td><td>{moneyShort(r.collected)}</td>
                    <td>{Number(r.achievement_pct)}%</td><td>{Number(r.rate_pct)}%</td><td className="font-semibold">{money(r.amount)}</td>
                    <td><Badge tone={COMMISSION_STATUS[r.status]?.tone || 'neutral'}>{COMMISSION_STATUS[r.status]?.label || r.status}</Badge></td>
                  </tr>
                  {open === r.id && (
                    <tr><td colSpan={7} className="bg-ms-surface-2 text-sm">
                      {r.detail.length === 0 ? 'No payments this month.' : r.detail.map((d, k) => <div key={k}>{d.received_on} · {d.order} · {d.mode} · {money(d.amount)}</div>)}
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
