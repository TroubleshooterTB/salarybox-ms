'use client';

// Staff purchases and monthly incentives. Both are worked out here and approved; HR then enters the deduction or the
// incentive in SalaryBox and ticks it off, so nothing is paid twice.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Notice, PageHeader, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { monthLabel } from '@/lib/salesTools';
import { inr } from '@/lib/hr';

interface Sp { id: string; person: string; department: string | null; description: string; qty: number; mrp: number; staff_price: number; pay_by: string; instalments: number; status: string; decision_note: string | null; created_at: string }
interface Inc { id: string; person: string; department: string | null; employee_id: string | null; month: string; score: number; amount: number; status: string }
const SP: Record<string, { label: string; tone: 'ok' | 'warn' | 'bad' | 'neutral' | 'accent' }> = {
  to_approve: { label: 'Waiting for GM', tone: 'warn' }, approved: { label: 'Approved – enter in SalaryBox', tone: 'accent' }, declined: { label: 'Declined', tone: 'bad' }, entered: { label: 'Entered in SalaryBox', tone: 'ok' }, cancelled: { label: 'Cancelled', tone: 'neutral' },
};

export default function PurchasesPage() {
  const [sp, setSp] = useState<Sp[]>([]);
  const [inc, setInc] = useState<Inc[]>([]);
  const [top, setTop] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const [a, b, t] = await Promise.all([
      supabase.from('staff_purchase_list').select('*').order('created_at', { ascending: false }).limit(200),
      supabase.from('hr_incentive_list').select('*').order('month', { ascending: false }).order('amount', { ascending: false }).limit(300),
      supabase.rpc('os_is_top_exec', {}),
    ]);
    setSp((a.data as Sp[]) || []); setInc((b.data as Inc[]) || []); setTop(!!t.data);
  }, []);
  useEffect(() => { load(); }, [load]);
  const run = async (fn: () => PromiseLike<{ error: { message?: string } | null; data?: unknown }>, ok: (d: unknown) => string) => {
    setMsg(null); const r = await fn();
    if (r.error) setMsg({ tone: 'bad', text: rpcError(r.error) }); else { setMsg({ tone: 'ok', text: ok(r.data) }); load(); }
  };
  const toEnter = inc.filter((i) => i.status === 'to_enter');

  return (
    <>
      <PageHeader title="Staff purchases and incentives" subtitle="Staff buy at the staff price within a yearly limit, with GM approval. Incentives come from approved monthly scorecards. HR enters both in SalaryBox and ticks them off here." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-4 grid gap-3 sm:grid-cols-3">
        <Stat label="Purchases to approve" value={String(sp.filter((s) => s.status === 'to_approve').length)} />
        <Stat label="Deductions to enter" value={String(sp.filter((s) => s.status === 'approved' && s.pay_by === 'salary').length)} />
        <Stat label="Incentives to enter" value={inr(toEnter.reduce((n, i) => n + Number(i.amount), 0))} note={`${toEnter.length} people`} />
      </div>
      <Card title="Staff purchases" className="mb-4">
        {sp.length === 0 && <p className="text-sm text-ms-muted">None yet. Staff ask from My page.</p>}
        {sp.map((s) => (
          <div key={s.id} className="flex flex-wrap items-center gap-2 border-b border-ms-line py-2 last:border-0">
            <div className="min-w-56 flex-1">
              <p className="font-medium">{s.person} · {s.description}{s.qty > 1 ? ` × ${s.qty}` : ''}</p>
              <p className="text-xs text-ms-muted">MRP {inr(s.mrp)} → staff price {inr(s.staff_price)} · {s.pay_by === 'salary' ? `from salary in ${s.instalments} month${s.instalments === 1 ? '' : 's'} (${inr(Math.ceil(s.staff_price / s.instalments))} a month)` : 'pays by link'} · {shortDate(s.created_at)}</p>
            </div>
            <Badge tone={SP[s.status].tone}>{SP[s.status].label}</Badge>
            {s.status === 'to_approve' && top && <>
              <Button size="sm" onClick={() => run(() => supabase.rpc('os_staff_purchase_decide', { p_id: s.id, p_step: 'approved', p_note: null }), () => 'Approved.')}>Approve</Button>
              <Button size="sm" variant="ghost" onClick={() => { const n = prompt('Why not?'); if (n) run(() => supabase.rpc('os_staff_purchase_decide', { p_id: s.id, p_step: 'declined', p_note: n }), () => 'Declined.'); }}>Decline</Button>
            </>}
            {s.status === 'approved' && <Button size="sm" onClick={() => run(() => supabase.rpc('os_staff_purchase_decide', { p_id: s.id, p_step: 'entered', p_note: null }), () => 'Ticked off.')}>{s.pay_by === 'salary' ? 'Deduction entered in SalaryBox' : 'Paid and ordered'}</Button>}
          </div>
        ))}
      </Card>
      <Card title="Monthly incentives" actions={<Button size="sm" variant="ghost" onClick={() => run(() => supabase.rpc('os_incentive_run', { p_month: null }), (d) => `${d} new incentive${d === 1 ? '' : 's'} worked out for last month.`)}>Work out last month</Button>}>
        {toEnter.length > 0 && <div className="mb-2"><Button size="sm" onClick={() => run(() => supabase.rpc('os_incentive_entered', { p_ids: toEnter.map((i) => i.id) }), (d) => `${d} ticked off.`)}>All entered in SalaryBox</Button></div>}
        {inc.length === 0 && <p className="text-sm text-ms-muted">Nothing yet. Incentives are worked out on the 3rd from approved scorecards.</p>}
        {inc.map((i) => (
          <div key={i.id} className="flex flex-wrap items-center gap-2 border-b border-ms-line py-2 last:border-0">
            <div className="min-w-56 flex-1"><p className="font-medium">{i.person} {i.employee_id && <span className="text-xs text-ms-muted">#{i.employee_id}</span>}</p><p className="text-xs text-ms-muted">{monthLabel(i.month)} · scorecard {i.score}</p></div>
            <b>{inr(i.amount)}</b>
            <Badge tone={i.status === 'entered' ? 'ok' : 'warn'}>{i.status === 'entered' ? 'Entered' : 'To enter'}</Badge>
          </div>
        ))}
      </Card>
    </>
  );
}
