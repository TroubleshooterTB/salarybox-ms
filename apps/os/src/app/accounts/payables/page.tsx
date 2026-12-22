'use client';

// Payments to make: what we owe each vendor, small businesses (MSME) and overdue first, and recording a payment.
import Link from 'next/link';
import { useSearchParams } from 'next/navigation';
import { Suspense, useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { PAY_MODE, ymdLocal, type Bill, type Payable, type VendorPayment } from '@/lib/accounts';

export default function PayablesPage() {
  return <Suspense fallback={<p className="text-sm text-ms-muted">Loading…</p>}><Payables /></Suspense>;
}

function Payables() {
  const pre = useSearchParams().get('vendor');
  const [rows, setRows] = useState<Payable[]>([]);
  const [recent, setRecent] = useState<VendorPayment[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [vendor, setVendor] = useState<string | null>(pre);
  const [open, setOpen] = useState<Bill[]>([]);
  const [alloc, setAlloc] = useState<Record<string, string>>({});
  const [f, setF] = useState({ paid_on: ymdLocal(new Date()), mode: 'bank', reference: '', note: '' });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const [cancelId, setCancelId] = useState<string | null>(null);
  const [cancelWhy, setCancelWhy] = useState('');

  const load = useCallback(async () => {
    const [a, b] = await Promise.all([
      supabase.from('payables_list').select('*'),
      supabase.from('vendor_payment_list').select('*').order('created_at', { ascending: false }).limit(30),
    ]);
    const r = ((a.data as Payable[]) || []).sort((x, y) => (Number(y.is_msme) - Number(x.is_msme)) || ((y.overdue || 0) - (x.overdue || 0))
      || String(x.next_due).localeCompare(String(y.next_due)));
    setRows(r); setRecent((b.data as VendorPayment[]) || []); setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  useEffect(() => {
    if (!vendor) { setOpen([]); return; }
    supabase.from('vendor_bill_list').select('*').eq('vendor_id', vendor).in('status', ['approved', 'part_paid']).order('due_date')
      .then(({ data }) => {
        const bs = (data as Bill[]) || [];
        setOpen(bs); setAlloc(Object.fromEntries(bs.map((b) => [b.id, String(b.left_to_pay)])));
      });
  }, [vendor, rows]);

  const pay = async () => {
    if (!vendor) return;
    setBusy(true); setMsg(null);
    const allocations = Object.entries(alloc).filter(([, v]) => Number(v) > 0).map(([bill_id, v]) => ({ bill_id, amount: Number(v) }));
    const { error } = await supabase.rpc('os_vendor_pay', { p_vendor: vendor, p: { ...f, allocations } });
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: 'Payment recorded. The bills are updated.' });
    setF({ ...f, reference: '', note: '' }); setVendor(null); load();
  };
  const cancelPay = async () => {
    if (!cancelId) return;
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc('os_vendor_payment_cancel', { p_payment: cancelId, p_reason: cancelWhy });
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: 'Payment cancelled. The bills are open again.' }); setCancelId(null); setCancelWhy(''); load();
  };

  const total = rows.reduce((a, r) => a + Number(r.left_to_pay), 0);
  const overdue = rows.reduce((a, r) => a + Number(r.overdue || 0), 0);
  const week = rows.reduce((a, r) => a + Number(r.due_7 || 0), 0);
  const msme = rows.filter((r) => r.is_msme).reduce((a, r) => a + Number(r.left_to_pay), 0);
  const sum = Object.values(alloc).reduce((a, v) => a + (Number(v) || 0), 0);
  const v = rows.find((r) => r.vendor_id === vendor);
  const today = ymdLocal(new Date());

  return (
    <>
      <PageHeader title="Payments to make" subtitle="What we owe vendors on approved bills. Small businesses (MSME) must be paid within 45 days, so they come first." />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-6 grid grid-cols-2 gap-4 md:grid-cols-4">
        <Stat label="We owe" value={money(total)} note={`${rows.length} vendors`} />
        <Stat label="Overdue" value={money(overdue)} />
        <Stat label="Due in 7 days" value={money(week)} />
        <Stat label="Owed to MSME vendors" value={money(msme)} />
      </div>

      <div className="grid gap-4 lg:grid-cols-5">
        <Card title="By vendor" className="lg:col-span-3">
          {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? <p className="text-sm text-ms-muted">Nothing to pay.</p> : (
            <Table head={['Vendor', 'Bills', 'Owed', 'Overdue', 'Next due', '']}>
              {rows.map((r) => (
                <tr key={r.vendor_id} className={`border-t border-ms-line ${vendor === r.vendor_id ? 'bg-ms-surface' : ''}`}>
                  <td className="py-2 pr-3"><Link className="font-medium hover:underline" href={`/accounts/vendors/${r.vendor_id}`}>{r.vendor_name}</Link>
                    {r.is_msme && <div className="mt-0.5"><Badge tone="warn">MSME</Badge></div>}</td>
                  <td className="py-2 pr-3">{r.bills}</td>
                  <td className="py-2 pr-3 font-medium">{money(r.left_to_pay)}</td>
                  <td className="py-2 pr-3">{r.overdue ? <span className="font-semibold text-ms-bad">{money(r.overdue)}</span> : '—'}</td>
                  <td className={`py-2 pr-3 whitespace-nowrap ${r.next_due && r.next_due < today ? 'text-ms-bad' : ''}`}>{shortDate(r.next_due)}</td>
                  <td className="py-2 text-right"><Button size="sm" variant={vendor === r.vendor_id ? 'primary' : 'ghost'} onClick={() => setVendor(r.vendor_id)}>Pay</Button></td>
                </tr>
              ))}
            </Table>
          )}
        </Card>

        <Card title={v ? `Pay ${v.vendor_name}` : 'Record a payment'} className="lg:col-span-2">
          {!vendor ? <p className="text-sm text-ms-muted">Pick a vendor on the left.</p> : (
            <div className="space-y-3">
              <div className="space-y-2">
                {open.map((b) => (
                  <div key={b.id} className="flex items-center justify-between gap-3 text-sm">
                    <div><Link className="font-medium hover:underline" href={`/accounts/bills/${b.id}`}>{b.vendor_bill_no}</Link>
                      <div className={`text-xs ${b.overdue ? 'text-ms-bad' : 'text-ms-muted'}`}>pay by {shortDate(b.due_date)} · {money(b.left_to_pay)} left</div></div>
                    <Input className="w-32" inputMode="decimal" value={alloc[b.id] ?? ''} onChange={(e) => setAlloc({ ...alloc, [b.id]: e.target.value })} aria-label="Amount" />
                  </div>
                ))}
              </div>
              <div className="flex justify-between border-t border-ms-line pt-2 text-sm font-semibold"><span>Paying now</span><span>{money(sum)}</span></div>
              <div className="grid grid-cols-2 gap-3">
                <Field label="Paid on"><Input type="date" max={today} value={f.paid_on} onChange={(e) => setF({ ...f, paid_on: e.target.value })} /></Field>
                <Field label="How"><Select value={f.mode} onChange={(e) => setF({ ...f, mode: e.target.value })}>
                  {['bank', 'upi', 'cheque', 'cash'].map((m) => <option key={m} value={m}>{PAY_MODE[m]}</option>)}</Select></Field>
              </div>
              <Field label={f.mode === 'cheque' ? 'Cheque number' : f.mode === 'cash' ? 'Reference (optional)' : 'UTR or UPI reference'}>
                <Input value={f.reference} onChange={(e) => setF({ ...f, reference: e.target.value })} /></Field>
              <Field label="Note"><Input value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} /></Field>
              <div className="flex gap-2"><Button disabled={busy || sum <= 0} onClick={pay}>Record payment</Button>
                <Button variant="ghost" onClick={() => setVendor(null)}>Close</Button></div>
            </div>
          )}
        </Card>
      </div>

      <Card title="Recent payments" className="mt-6">
        {recent.length === 0 ? <p className="text-sm text-ms-muted">No payments yet.</p> : (
          <Table head={['Number', 'Vendor', 'Paid on', 'How', 'Bills', 'Amount', '']}>
            {recent.map((p) => (
              <tr key={p.id} className="border-t border-ms-line">
                <td className="py-2 pr-3 whitespace-nowrap">{p.number}</td>
                <td className="py-2 pr-3">{p.vendor_name}</td>
                <td className="py-2 pr-3">{shortDate(p.paid_on)}</td>
                <td className="py-2 pr-3">{PAY_MODE[p.mode] || p.mode}<div className="text-xs text-ms-muted">{p.reference}</div></td>
                <td className="py-2 pr-3 text-xs">{p.bills.map((b) => b.vendor_bill_no || b.number).join(', ')}</td>
                <td className="py-2 pr-3 font-medium">{money(p.amount)}</td>
                <td className="py-2 text-right">
                  {p.status === 'cancelled' ? <Badge tone="neutral">Cancelled</Badge> : cancelId === p.id ? (
                    <div className="flex items-center justify-end gap-2">
                      <Input className="w-40" placeholder="Why" value={cancelWhy} onChange={(e) => setCancelWhy(e.target.value)} />
                      <Button size="sm" disabled={busy} onClick={cancelPay}>Cancel it</Button>
                    </div>
                  ) : <button className="text-xs text-ms-muted hover:text-ms-bad" onClick={() => setCancelId(p.id)}>Cancel</button>}
                </td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
    </>
  );
}
