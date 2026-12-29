'use client';

// Credit notes to customers (price correction, return, discount after the sale) with refunds,
// and debit notes to vendors (rejected goods, rate difference, short supply).
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { money, rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { CN_REASON, DN_REASON, GST_RATES, PAY_MODE, ymdLocal, type AcVendor, type CreditNote, type DebitNote } from '@/lib/accounts';

interface Inv { id: string; number: string; bill_to_name: string; total: number; invoice_date: string; status: string }
const CN_STATUS: Record<string, { label: string; tone: 'neutral' | 'warn' | 'ok' }> = {
  draft: { label: 'Draft', tone: 'neutral' }, to_approve: { label: 'Waiting for GM', tone: 'warn' }, issued: { label: 'Issued', tone: 'ok' }, cancelled: { label: 'Cancelled', tone: 'neutral' },
};

export default function NotesPage() {
  const [cns, setCns] = useState<CreditNote[]>([]);
  const [dns, setDns] = useState<DebitNote[]>([]);
  const [invs, setInvs] = useState<Inv[]>([]);
  const [vendors, setVendors] = useState<AcVendor[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const [cn, setCn] = useState({ invoice: '', reason: 'price_correction', total: '', note: '' });
  const [dn, setDn] = useState({ vendor: '', reason: 'rate_difference', taxable: '', gst_rate: '18', note: '' });
  const [act, setAct] = useState<{ id: string; kind: 'refund' | 'decline' | 'cancel' | 'dncancel' } | null>(null);
  const [rf, setRf] = useState({ amount: '', mode: 'bank', reference: '', on: ymdLocal(new Date()), text: '' });

  const load = useCallback(async () => {
    const [a, b, c, d] = await Promise.all([
      supabase.from('credit_note_list').select('*').order('created_at', { ascending: false }).limit(200),
      supabase.from('debit_note_list').select('*').order('created_at', { ascending: false }).limit(200),
      supabase.from('invoice_list').select('id, number, bill_to_name, total, invoice_date, status').eq('status', 'issued').order('invoice_date', { ascending: false }).limit(300),
      allPages(() => supabase.from('accounts_vendor_list').select('*').order('name').order('id')),
    ]);
    setCns((a.data as CreditNote[]) || []); setDns((b.data as DebitNote[]) || []); setInvs((c.data as Inv[]) || []);
    setVendors((d.data as AcVendor[]) || []); setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const run = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setMsg(null);
    const { data, error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return null; }
    setMsg({ tone: 'ok', text: typeof ok === 'string' ? ok : '' }); setAct(null); await load();
    return data ?? true;
  };

  const makeCn = async () => {
    const id = await run('os_credit_note_create', { p_invoice: cn.invoice, p: { reason: cn.reason, total: Number(cn.total), note: cn.note } }, 'Credit note made.');
    if (!id) return;
    const { data, error } = await supabase.rpc('os_credit_note_submit', { p_note: id });
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: data === 'issued' ? 'Credit note issued. The order balance is reduced.' : 'Above your limit: sent to the GM to approve.' });
    setCn({ invoice: '', reason: 'price_correction', total: '', note: '' }); load();
  };

  const refundsDue = cns.filter((c) => c.status === 'issued' && c.refund_amount === 0 && c.order_refund_due > 0);
  const inv = invs.find((i) => i.id === cn.invoice);

  return (
    <>
      <PageHeader title="Credit and debit notes" subtitle="Corrections after a bill: a credit note lowers what a customer owes us, a debit note lowers what we owe a vendor." />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-6 grid grid-cols-2 gap-4 md:grid-cols-4">
        <Stat label="Credit notes this month" value={String(cns.filter((c) => c.status === 'issued' && c.note_date && c.note_date >= ymdLocal(new Date()).slice(0, 8) + '01').length)} />
        <Stat label="Waiting for GM" value={String(cns.filter((c) => c.status === 'to_approve').length)} />
        <Stat label="Refunds to pay" value={money(refundsDue.reduce((a, c) => a + Math.min(c.order_refund_due, c.total), 0))} note={refundsDue.length === 1 ? '1 customer' : `${refundsDue.length} customers`} />
        <Stat label="Debit notes to issue" value={String(dns.filter((d) => d.status === 'draft').length)} />
      </div>

      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : (
        <div className="space-y-6">
          <Card title="Credit notes to customers">
            <div className="mb-5 grid gap-3 border-b border-ms-line pb-5 sm:grid-cols-4">
              <Field label="Invoice"><Select value={cn.invoice} onChange={(e) => setCn({ ...cn, invoice: e.target.value })}>
                <option value="">Pick an issued invoice…</option>
                {invs.map((i) => <option key={i.id} value={i.id}>{i.number} · {i.bill_to_name} · {money(i.total)}</option>)}</Select></Field>
              <Field label="Why"><Select value={cn.reason} onChange={(e) => setCn({ ...cn, reason: e.target.value })}>
                {Object.entries(CN_REASON).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</Select></Field>
              <Field label="Amount including GST" hint={inv ? `Invoice total ${money(inv.total)}` : undefined}>
                <Input inputMode="decimal" value={cn.total} onChange={(e) => setCn({ ...cn, total: e.target.value })} /></Field>
              <Field label="What for"><Input value={cn.note} placeholder="e.g. armrest colour mismatch, agreed ₹4,000 off" onChange={(e) => setCn({ ...cn, note: e.target.value })} /></Field>
              <div className="sm:col-span-4"><Button disabled={busy || !cn.invoice} onClick={makeCn}>Make credit note</Button>
                <span className="ml-3 text-xs text-ms-muted">Up to ₹5,000 Accounts issues it; more goes to the GM.</span></div>
            </div>
            {cns.length === 0 ? <p className="text-sm text-ms-muted">No credit notes yet.</p> : (
              <Table head={['Number', 'Customer', 'Why', 'Amount', 'Refund', 'Status', '']}>
                {cns.map((c) => (
                  <tr key={c.id} className="border-t border-ms-line align-top">
                    <td className="py-2 pr-3 whitespace-nowrap">{c.number || '—'}<div className="text-xs text-ms-muted">{shortDate(c.note_date || c.created_at.slice(0, 10))}</div></td>
                    <td className="py-2 pr-3">{c.customer_name}<div className="text-xs"><Link className="text-ms-muted hover:underline" href={`/orders/${c.order_id}`}>{c.order_number}</Link> · {c.invoice_number}</div></td>
                    <td className="py-2 pr-3">{CN_REASON[c.reason]}<div className="text-xs text-ms-muted">{c.note}</div></td>
                    <td className="py-2 pr-3 font-medium">{money(c.total)}</td>
                    <td className="py-2 pr-3">{c.refund_amount > 0 ? <>{money(c.refund_amount)}<div className="text-xs text-ms-muted">{PAY_MODE[c.refund_mode || ''] || ''} · {shortDate(c.refund_on)}</div></>
                      : c.status === 'issued' && c.order_refund_due > 0 ? <span className="text-ms-warn">{money(Math.min(c.order_refund_due, c.total))} to pay back</span> : '—'}</td>
                    <td className="py-2 pr-3"><Badge tone={CN_STATUS[c.status].tone}>{CN_STATUS[c.status].label}</Badge>
                      {c.cancel_reason && <div className="text-xs text-ms-muted">{c.cancel_reason}</div>}</td>
                    <td className="py-2 text-right">
                      {act?.id === c.id ? (
                        <div className="ml-auto grid max-w-sm gap-2 text-left">
                          {act.kind === 'refund' && <>
                            <div className="grid grid-cols-2 gap-2">
                              <Input inputMode="decimal" placeholder="Amount" value={rf.amount} onChange={(e) => setRf({ ...rf, amount: e.target.value })} />
                              <Select value={rf.mode} onChange={(e) => setRf({ ...rf, mode: e.target.value })}>
                                {['bank', 'upi', 'cheque', 'cash', 'razorpay'].map((m) => <option key={m} value={m}>{PAY_MODE[m]}</option>)}</Select>
                              <Input placeholder="Reference" value={rf.reference} onChange={(e) => setRf({ ...rf, reference: e.target.value })} />
                              <Input type="date" value={rf.on} onChange={(e) => setRf({ ...rf, on: e.target.value })} />
                            </div>
                            <Button size="sm" disabled={busy} onClick={() => run('os_credit_note_refund', { p_note: c.id, p: { amount: Number(rf.amount), mode: rf.mode, reference: rf.reference, on: rf.on } }, 'Refund recorded.')}>Record refund</Button>
                          </>}
                          {act.kind !== 'refund' && <>
                            <Input placeholder={act.kind === 'decline' ? 'Why it is declined' : 'Why it is cancelled'} value={rf.text} onChange={(e) => setRf({ ...rf, text: e.target.value })} />
                            <Button size="sm" disabled={busy} onClick={() => act.kind === 'decline'
                              ? run('os_credit_note_decide', { p_note: c.id, p_approve: false, p_note_text: rf.text }, 'Declined.')
                              : run('os_credit_note_cancel', { p_note: c.id, p_reason: rf.text }, 'Credit note cancelled.')}>{act.kind === 'decline' ? 'Decline' : 'Cancel it'}</Button>
                          </>}
                          <button className="text-xs text-ms-muted" onClick={() => setAct(null)}>Close</button>
                        </div>
                      ) : (
                        <div className="flex flex-wrap justify-end gap-2">
                          {c.status === 'to_approve' && c.can_decide && <>
                            <Button size="sm" disabled={busy} onClick={() => run('os_credit_note_decide', { p_note: c.id, p_approve: true, p_note_text: '' }, 'Approved and issued.')}>Approve</Button>
                            <Button size="sm" variant="ghost" onClick={() => { setRf({ ...rf, text: '' }); setAct({ id: c.id, kind: 'decline' }); }}>Decline</Button></>}
                          {c.status === 'issued' && c.refund_amount === 0 && c.order_refund_due > 0 &&
                            <Button size="sm" onClick={() => { setRf({ ...rf, amount: String(Math.min(c.order_refund_due, c.total)), reference: '' }); setAct({ id: c.id, kind: 'refund' }); }}>Pay back</Button>}
                          {c.status !== 'cancelled' && c.refund_amount === 0 &&
                            <button className="text-xs text-ms-muted hover:text-ms-bad" onClick={() => { setRf({ ...rf, text: '' }); setAct({ id: c.id, kind: 'cancel' }); }}>Cancel</button>}
                        </div>
                      )}
                    </td>
                  </tr>
                ))}
              </Table>
            )}
          </Card>

          <Card title="Debit notes to vendors">
            <div className="mb-5 grid gap-3 border-b border-ms-line pb-5 sm:grid-cols-5">
              <Field label="Vendor"><Select value={dn.vendor} onChange={(e) => setDn({ ...dn, vendor: e.target.value })}>
                <option value="">Pick…</option>{vendors.map((v) => <option key={v.id} value={v.id}>{v.name}</option>)}</Select></Field>
              <Field label="Why"><Select value={dn.reason} onChange={(e) => setDn({ ...dn, reason: e.target.value })}>
                {Object.entries(DN_REASON).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</Select></Field>
              <Field label="Amount before GST"><Input inputMode="decimal" value={dn.taxable} onChange={(e) => setDn({ ...dn, taxable: e.target.value })} /></Field>
              <Field label="GST"><Select value={dn.gst_rate} onChange={(e) => setDn({ ...dn, gst_rate: e.target.value })}>
                {GST_RATES.map((r) => <option key={r} value={r}>{r}%</option>)}</Select></Field>
              <Field label="What for"><Input value={dn.note} onChange={(e) => setDn({ ...dn, note: e.target.value })} /></Field>
              <div className="sm:col-span-5"><Button variant="ghost" disabled={busy || !dn.vendor} onClick={async () => {
                const ok = await run('os_debit_note_create', { p_vendor: dn.vendor, p: { reason: dn.reason, taxable: Number(dn.taxable), gst_rate: Number(dn.gst_rate), note: dn.note } }, 'Debit note made as a draft.');
                if (ok) setDn({ vendor: '', reason: 'rate_difference', taxable: '', gst_rate: '18', note: '' });
              }}>Make draft</Button>
                <span className="ml-3 text-xs text-ms-muted">To take it off one bill, make it from that bill's page.</span></div>
            </div>
            {dns.length === 0 ? <p className="text-sm text-ms-muted">No debit notes yet.</p> : (
              <Table head={['Number', 'Vendor', 'Bill', 'Why', 'Amount', 'Status', '']}>
                {dns.map((d) => (
                  <tr key={d.id} className="border-t border-ms-line">
                    <td className="py-2 pr-3 whitespace-nowrap">{d.number || '—'}<div className="text-xs text-ms-muted">{shortDate(d.note_date)}</div></td>
                    <td className="py-2 pr-3">{d.vendor_name}</td>
                    <td className="py-2 pr-3">{d.bill_id ? <Link className="hover:underline" href={`/accounts/bills/${d.bill_id}`}>{d.vendor_bill_no || d.bill_number}</Link> : '—'}</td>
                    <td className="py-2 pr-3">{DN_REASON[d.reason]}<div className="text-xs text-ms-muted">{d.note}</div></td>
                    <td className="py-2 pr-3 font-medium">{money(d.total)}</td>
                    <td className="py-2 pr-3"><Badge tone={d.status === 'issued' ? 'ok' : 'neutral'}>{d.status === 'draft' ? 'Draft' : d.status === 'issued' ? 'Issued' : 'Cancelled'}</Badge></td>
                    <td className="py-2 text-right">
                      {act?.id === d.id ? (
                        <div className="flex items-center justify-end gap-2">
                          <Input className="w-40" placeholder="Why" value={rf.text} onChange={(e) => setRf({ ...rf, text: e.target.value })} />
                          <Button size="sm" disabled={busy} onClick={() => run('os_debit_note_cancel', { p_note: d.id, p_reason: rf.text }, 'Debit note cancelled.')}>Cancel it</Button>
                        </div>
                      ) : (
                        <div className="flex justify-end gap-2">
                          {d.status === 'draft' && <Button size="sm" disabled={busy} onClick={() => run('os_debit_note_issue', { p_note: d.id }, 'Debit note issued.')}>Issue</Button>}
                          {d.status !== 'cancelled' && <button className="text-xs text-ms-muted hover:text-ms-bad" onClick={() => { setRf({ ...rf, text: '' }); setAct({ id: d.id, kind: 'dncancel' }); }}>Cancel</button>}
                        </div>
                      )}
                    </td>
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
