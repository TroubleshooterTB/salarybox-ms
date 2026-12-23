'use client';

// My salary, leave and claims: my own payslips (locked months only), leave left by type, my leave requests and
// expense claims with their status, and quick links to ask for leave, claim an expense or ask HR for a letter.
// Everything here is read from SalaryBox; asking and claiming open the usual SalaryBox screens.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Button, Card } from '@ms/ui/components';
import { FileText, Wallet } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import PayslipView from '@/components/admin/PayslipView';
import { money } from '@/lib/sales';

interface Slip { month_year: string; payroll: Record<string, number> }
interface Claim { id: string; what: string; amount: number; status: string; created_at: string; note: string | null }
interface LeaveReq { id: string; leave_type: string; start_date: string; end_date: string; status: string; is_half_day: boolean }
const tone = (s: string) => (/approv|paid/i.test(s) ? 'ok' : /reject|declin/i.test(s) ? 'bad' : 'warn') as 'ok' | 'bad' | 'warn';
const monthLabel = (m: string) => new Date(m + '-01').toLocaleDateString('en-IN', { month: 'long', year: 'numeric' });

export default function MySalaryCard() {
  const { session } = useStore();
  const me = session?.user?.id;
  const [slips, setSlips] = useState<Slip[]>([]);
  const [staff, setStaff] = useState<Record<string, unknown> | null>(null);
  const [bal, setBal] = useState<Record<string, number> | null>(null);
  const [leaves, setLeaves] = useState<LeaveReq[]>([]);
  const [claims, setClaims] = useState<Claim[]>([]);
  const [show, setShow] = useState<Slip | null>(null);
  useEffect(() => {
    if (!me) return;
    supabase.rpc('os_my_payslips').then(({ data }) => setSlips((data as Slip[]) || []));
    supabase.from('profiles').select('*').eq('id', me).maybeSingle().then(({ data }) => setStaff(data));
    supabase.from('leave_balances').select('*').eq('user_id', me).eq('year', new Date().getFullYear()).maybeSingle().then(({ data }) => setBal(data as Record<string, number> | null));
    supabase.from('leave_requests').select('id, leave_type, start_date, end_date, status, is_half_day').eq('user_id', me).order('created_at', { ascending: false }).limit(5)
      .then(({ data }) => setLeaves((data as LeaveReq[]) || []));
    Promise.all([
      supabase.from('reimbursements').select('id, title, category, amount, status, created_at, admin_note').eq('user_id', me).order('created_at', { ascending: false }).limit(6),
      supabase.from('field_expenses').select('id, category, amount, status, created_at, admin_note').eq('user_id', me).order('created_at', { ascending: false }).limit(6),
    ]).then(([r, f]) => setClaims([
      ...((r.data as any[]) || []).map((x) => ({ id: x.id, what: x.title || x.category || 'Claim', amount: x.amount, status: x.status, created_at: x.created_at, note: x.admin_note })),
      ...((f.data as any[]) || []).map((x) => ({ id: x.id, what: `Field visit · ${x.category || 'expense'}`, amount: x.amount, status: x.status, created_at: x.created_at, note: x.admin_note })),
    ].sort((a, b) => b.created_at.localeCompare(a.created_at)).slice(0, 6)));
  }, [me]);
  const left = (k: string) => (bal ? Number(bal[`${k}_leave_total`] || 0) - Number(bal[`${k}_leave_used`] || 0) : null);
  return (
    <div id="salary" className="mb-5 grid gap-4 lg:grid-cols-2">
      <Card title="Payslips and leave" icon={<Wallet />} actions={<Link href="/dashboard?open=leaves"><Button size="sm" variant="ghost">Ask for leave</Button></Link>}>
        <div className="mb-3 grid grid-cols-3 gap-2 text-center">
          {[['privileged', 'Earned leave'], ['casual', 'Casual'], ['sick', 'Sick']].map(([k, l]) => (
            <div key={k} className="rounded-ms bg-ms-surface-2 py-2"><div className="text-xl font-extrabold">{left(k) ?? '—'}</div><div className="text-[11px] text-ms-muted">{l} left</div></div>
          ))}
        </div>
        {leaves.length > 0 && (
          <ul className="mb-3 space-y-1 text-xs">
            {leaves.map((l) => <li key={l.id} className="flex justify-between gap-2"><span>{l.leave_type} · {l.start_date}{l.end_date !== l.start_date ? ` to ${l.end_date}` : ''}{l.is_half_day ? ' (half)' : ''}</span><Badge tone={tone(l.status)}>{l.status}</Badge></li>)}
          </ul>
        )}
        <div className="text-xs font-semibold text-ms-muted">Payslips</div>
        {slips.length === 0 ? <p className="text-sm text-ms-muted">No payslips yet. They appear here once the month&apos;s salary is closed.</p> : (
          <div className="mt-1 flex flex-wrap gap-2">
            {slips.slice(0, 6).map((s) => (
              <button key={s.month_year} onClick={() => setShow(s)} className="inline-flex items-center gap-1.5 rounded-full border border-ms-line px-3 py-1.5 text-xs font-semibold hover:border-ms-ink">
                <FileText className="h-3.5 w-3.5" /> {monthLabel(s.month_year)} · {money(s.payroll?.netPay)}</button>
            ))}
          </div>
        )}
        <p className="mt-3 text-[11px] text-ms-muted">Need a salary certificate or an address proof letter? Ask HR under Letters below.</p>
      </Card>
      <Card title="My expense claims" icon={<FileText />} actions={<Link href="/dashboard?open=reimbursements"><Button size="sm" variant="ghost">Claim an expense</Button></Link>}>
        {claims.length === 0 ? <p className="text-sm text-ms-muted">No claims yet. Snap the bill when you claim: the amount, date and shop fill in for you.</p> : (
          <ul className="divide-y divide-ms-line/70">
            {claims.map((c) => (
              <li key={c.id} className="flex items-center justify-between gap-3 py-2 text-sm">
                <span className="min-w-0"><span className="block truncate font-semibold">{c.what}</span><span className="block text-xs text-ms-muted">{new Date(c.created_at).toLocaleDateString('en-IN')}{c.note ? ` · ${c.note}` : ''}</span></span>
                <span className="flex items-center gap-2"><b className="tabular-nums">{money(c.amount)}</b><Badge tone={tone(c.status)}>{c.status}</Badge></span>
              </li>
            ))}
          </ul>
        )}
      </Card>
      {show && staff && <PayslipView staff={staff} payroll={show.payroll} monthYear={show.month_year} onClose={() => setShow(null)} />}
    </div>
  );
}
