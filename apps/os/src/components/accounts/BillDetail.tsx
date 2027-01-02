'use client';

// One vendor bill: header, lines (editable while being entered), the checks against what was received,
// approval, payments and debit notes. Used by Accounts and by the people who approve flagged bills.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Steps, Table } from '@ms/ui/components';
import { ArrowRight, MoreHorizontal } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { money, rpcError, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import Attachments from '@/components/os/Attachments';
import SignoffPanel from '@/components/os/SignoffPanel';
import BillAdvances from '@/components/factory/BillAdvances';
import {
  BILL_KIND, BILL_STATUS, DN_REASON, GST_RATES, PAY_MODE, ymdLocal,
  type Bill, type BillLine, type DebitNote, type VendorPayment,
} from '@/lib/accounts';

type EditLine = { id?: string; description: string; hsn: string; qty: string; unit: string; rate: string; gst_rate: string;
  ref_rate: number | null; linked: boolean; order_number: string | null };

const toEdit = (l: BillLine): EditLine => ({
  id: l.id, description: l.description, hsn: l.hsn || '', qty: String(l.qty), unit: l.unit, rate: String(l.rate),
  gst_rate: String(l.gst_rate), ref_rate: l.ref_rate, linked: !!(l.po_line_id || l.jw_line_id || l.installation_id), order_number: l.order_number,
});

export default function BillDetail({ id, backHref, backLabel }: { id: string; backHref: string; backLabel: string }) {
  const [bill, setBill] = useState<Bill | null>(null);
  const [lines, setLines] = useState<BillLine[]>([]);
  const [edit, setEdit] = useState<EditLine[]>([]);
  const [head, setHead] = useState({ vendor_bill_no: '', bill_date: '', note: '' });
  const [pays, setPays] = useState<VendorPayment[]>([]);
  const [dns, setDns] = useState<DebitNote[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const [decideNote, setDecideNote] = useState('');
  const [signoffPending, setSignoffPending] = useState(false);
  const [cancel, setCancel] = useState('');
  const [dn, setDn] = useState<{ open: boolean; reason: string; taxable: string; gst_rate: string; note: string }>(
    { open: false, reason: 'rejected', taxable: '', gst_rate: '18', note: '' });

  const load = useCallback(async () => {
    const [a, b] = await Promise.all([
      supabase.from('vendor_bill_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('vendor_bill_line_list').select('*').eq('bill_id', id).order('sort'),
    ]);
    const v = a.data as Bill | null;
    const ls = (b.data as BillLine[]) || [];
    setBill(v); setLines(ls); setEdit(ls.map(toEdit)); setLoaded(true);
    if (v) {
      setHead({ vendor_bill_no: v.vendor_bill_no || '', bill_date: v.bill_date || '', note: v.note || '' });
      if (v.can_edit) {
        const [p, d] = await Promise.all([
          supabase.from('vendor_payment_list').select('*').eq('vendor_id', v.vendor_id).order('paid_on', { ascending: false }),
          supabase.from('debit_note_list').select('*').eq('bill_id', id).order('created_at'),
        ]);
        setPays(((p.data as VendorPayment[]) || []).filter((x) => x.bills.some((y) => y.bill_id === id)));
        setDns((d.data as DebitNote[]) || []);
      }
    }
  }, [id]);
  useEffect(() => { load(); }, [load]);

  const run = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setMsg(null);
    const { data, error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return null; }
    setMsg({ tone: 'ok', text: ok }); await load();
    return data ?? true;
  };

  const payload = () => ({
    ...head,
    lines: edit.map((l) => ({ id: l.id, description: l.description, hsn: l.hsn, qty: Number(l.qty), unit: l.unit,
      rate: l.rate === '' ? null : Number(l.rate), gst_rate: Number(l.gst_rate) })),
  });
  const save = () => run('os_bill_save', { p_bill: id, p: payload() }, 'Saved. The checks below are updated.');
  const submit = async () => {
    setBusy(true); setMsg(null);
    const s = await supabase.rpc('os_bill_save', { p_bill: id, p: payload() });
    if (s.error) { setBusy(false); setMsg({ tone: 'bad', text: rpcError(s.error) }); return; }
    const { data, error } = await supabase.rpc('os_bill_submit', { p_bill: id });
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); await load(); return; }
    setMsg({ tone: 'ok', text: data === 'approved' ? 'All checks passed. The bill is ready to pay.' : 'Sent for approval because of the points below.' });
    await load();
  };

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!bill) return <Notice tone="bad">This bill was not found, or you cannot see it.</Notice>;

  const st = BILL_STATUS[bill.status];
  const draft = bill.status === 'draft' && bill.can_edit;
  const setLine = (i: number, k: keyof EditLine, v: string) => setEdit((e) => e.map((l, j) => (j === i ? { ...l, [k]: v } : l)));
  const liveTaxable = edit.reduce((a, l) => a + (Number(l.qty) || 0) * (Number(l.rate) || 0), 0);

  return (
    <>
      <PageHeader
        title={<span>{bill.vendor_name} <span className="text-ms-muted">· {bill.number || 'new bill'}</span></span>}
        subtitle="A bill from a vendor, checked against what we actually received before it is paid."
        actions={<Link href={backHref} className="text-sm font-semibold hover:underline">← {backLabel}</Link>}
      />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}

      <div className="mb-4 flex flex-wrap items-center gap-2 text-sm">
        <Badge tone={st.tone}>{st.label}</Badge>
        <Badge tone="neutral">{BILL_KIND[bill.kind]}</Badge>
        {bill.is_msme && <Badge tone="warn">Small business (MSME): pay within 45 days</Badge>}
        {bill.overdue && <Badge tone="bad">Overdue</Badge>}
        {bill.in_tally && <Badge tone="ok">Sent to Tally</Badge>}
        {bill.vendor_gstin && <span className="text-ms-muted">GSTIN {bill.vendor_gstin}</span>}
      </div>

      {bill.flags.length > 0 && bill.status !== 'cancelled' && (
        <div className="mb-4">
          <Notice tone={bill.status === 'draft' ? 'neutral' : 'bad'}>
            <div className="font-semibold">{bill.status === 'draft' ? 'This bill will need approval:' : 'Points to check before approving:'}</div>
            <ul className="mt-1 list-disc pl-5">{bill.flags.map((f) => <li key={f}>{f}</li>)}</ul>
          </Notice>
        </div>
      )}
      {bill.approval_note && <div className="mb-4"><Notice tone="neutral">Note from the approver: {bill.approval_note}</Notice></div>}
      <SignoffPanel docType="vendor_bill" docId={id} status={bill.status} onChange={load} onPending={setSignoffPending} />

      {bill.status !== 'cancelled' && (() => {
        const st = bill.status;
        const at = st === 'draft' ? 0 : st === 'to_approve' ? 1 : st === 'paid' ? 3 : 2;
        const who = bill.kind === 'contractor' ? 'the Logistics Manager' : 'the Purchase Manager';
        const next = st === 'draft' ? 'Check the lines against the vendor\'s bill, attach its photo, then send it for approval.'
          : st === 'to_approve' ? (signoffPending ? 'Checked. Waiting for the GM or MD to sign it off.' : bill.can_approve ? 'Approve it, or send it back, on the right.' : `Waiting for ${who} or the GM to approve.`)
          : st === 'paid' ? 'Paid in full. Nothing more to do.'
          : `Pay ${money(bill.left_to_pay)} by ${shortDate(bill.due_date)}${bill.overdue ? ' (overdue)' : ''}. Use any advance already paid first, then record the payment.`;
        return (
          <div className="mb-5 rounded-ms border border-ms-line/70 bg-ms-surface px-5 pb-4 pt-5 shadow-ms">
            <Steps steps={['Entered', 'Approved', st === 'part_paid' ? 'Part paid' : 'To pay', 'Paid']} current={at} />
            <div className={`mt-4 flex items-center gap-3 rounded-[12px] px-4 py-3 ${bill.overdue && at === 2 ? 'bg-ms-bad-soft' : 'bg-ms-accent-soft'}`}>
              <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-ms-accent text-white"><ArrowRight className="h-4 w-4" /></span>
              <div className="text-sm"><span className="font-bold text-ms-accent">Next step: </span><span className="font-semibold text-ms-ink">{next}</span></div>
            </div>
          </div>
        );
      })()}
      <div className="grid gap-4 lg:grid-cols-3">
        <div className="space-y-4 lg:col-span-2">
          <Card title="Bill details">
            {draft ? (
              <div className="grid gap-3 sm:grid-cols-3">
                <Field label="Vendor's bill number"><Input value={head.vendor_bill_no} onChange={(e) => setHead({ ...head, vendor_bill_no: e.target.value })} /></Field>
                <Field label="Bill date"><Input type="date" value={head.bill_date} max={ymdLocal(new Date())} onChange={(e) => setHead({ ...head, bill_date: e.target.value })} /></Field>
                <Field label="Note"><Input value={head.note} onChange={(e) => setHead({ ...head, note: e.target.value })} /></Field>
              </div>
            ) : (
              <dl className="grid grid-cols-2 gap-3 text-sm sm:grid-cols-4">
                <div><dt className="text-ms-muted">Vendor's bill no.</dt><dd className="font-medium">{bill.vendor_bill_no || '—'}</dd></div>
                <div><dt className="text-ms-muted">Bill date</dt><dd className="font-medium">{shortDate(bill.bill_date)}</dd></div>
                <div><dt className="text-ms-muted">Pay by</dt><dd className={`font-medium ${bill.overdue ? 'text-ms-bad' : ''}`}>{shortDate(bill.due_date)}</dd></div>
                <div><dt className="text-ms-muted">Entered by</dt><dd className="font-medium">{bill.submitted_by_name || '—'}</dd></div>
                {bill.note && <div className="col-span-2 sm:col-span-4"><dt className="text-ms-muted">Note</dt><dd>{bill.note}</dd></div>}
              </dl>
            )}
          </Card>

          <Card title="What is billed" actions={draft ? <Button size="sm" variant="ghost" onClick={() => setEdit((e) => [...e,
            { description: '', hsn: '', qty: '1', unit: 'Nos', rate: '', gst_rate: '18', ref_rate: null, linked: false, order_number: null }])}>+ Add a line</Button> : undefined}>
            {draft ? (
              <div className="space-y-3">
                {edit.length === 0 && <p className="text-sm text-ms-muted">No lines yet. Add what the vendor charged for.</p>}
                {edit.map((l, i) => (
                  <div key={l.id || `n${i}`} className="grid grid-cols-6 gap-2 border-t border-ms-line pt-3 first:border-0 first:pt-0 sm:grid-cols-12">
                    <div className="col-span-6 sm:col-span-12">
                      <Input value={l.description} placeholder="What it is" onChange={(e) => setLine(i, 'description', e.target.value)} />
                      <div className="mt-1 text-xs text-ms-muted">{l.linked ? `Matched to what was received${l.order_number ? ' · ' + l.order_number : ''}` : 'Not linked to a delivery'}</div>
                    </div>
                    <div className="col-span-12 hidden grid-cols-12 gap-2 text-xs font-semibold text-ms-muted sm:grid">
                      <span className="col-span-2">HSN code</span><span className="col-span-2">Quantity</span><span className="col-span-2">Unit</span>
                      <span className="col-span-3">Rate ₹ before GST</span><span className="col-span-2">GST</span>
                    </div>
                    <Input className="col-span-2 sm:col-span-2" value={l.hsn} placeholder="HSN" onChange={(e) => setLine(i, 'hsn', e.target.value)} />
                    <Input className="col-span-2 sm:col-span-2" value={l.qty} inputMode="decimal" onChange={(e) => setLine(i, 'qty', e.target.value)} aria-label="Quantity" />
                    <Input className="col-span-2 sm:col-span-2" value={l.unit} onChange={(e) => setLine(i, 'unit', e.target.value)} aria-label="Unit" />
                    <div className="col-span-3 sm:col-span-3">
                      <Input value={l.rate} inputMode="decimal" placeholder="Rate ₹" onChange={(e) => setLine(i, 'rate', e.target.value)} />
                      {l.ref_rate != null && <div className={`mt-1 text-xs ${Number(l.rate) > l.ref_rate ? 'text-ms-bad' : 'text-ms-muted'}`}>Agreed ₹{l.ref_rate}</div>}
                    </div>
                    <Select className="col-span-2 sm:col-span-2" value={l.gst_rate} onChange={(e) => setLine(i, 'gst_rate', e.target.value)} aria-label="GST">
                      {GST_RATES.map((r) => <option key={r} value={r}>{r}%</option>)}
                    </Select>
                    <button className="col-span-1 text-sm text-ms-muted hover:text-ms-bad" onClick={() => setEdit((e) => e.filter((_, j) => j !== i))} aria-label="Remove line">✕</button>
                  </div>
                ))}
                <div className="flex flex-wrap items-center justify-between gap-2 border-t border-ms-line pt-3">
                  <span className="text-sm text-ms-muted">Before GST about {money(liveTaxable)}</span>
                  <div className="flex gap-2">
                    <Button variant="ghost" disabled={busy} onClick={save}>Save</Button>
                    <Button disabled={busy} onClick={submit}>Done, check and send</Button>
                  </div>
                </div>
              </div>
            ) : (
              <Table head={['What', 'HSN', 'Qty', 'Rate', 'Before GST', 'GST', 'Total']}>
                {lines.map((l) => (
                  <tr key={l.id} className="border-t border-ms-line">
                    <td className="py-2 pr-3">{l.description}{l.order_number && <div className="text-xs text-ms-muted">{l.order_number}</div>}</td>
                    <td className="py-2 pr-3">{l.hsn || '—'}</td>
                    <td className="py-2 pr-3 whitespace-nowrap">{l.qty} {l.unit}</td>
                    <td className="py-2 pr-3">{money(l.rate)}{l.ref_rate != null && <div className={`text-xs ${l.rate > l.ref_rate ? 'text-ms-bad' : 'text-ms-muted'}`}>agreed {money(l.ref_rate)}</div>}</td>
                    <td className="py-2 pr-3">{money(l.taxable)}</td>
                    <td className="py-2 pr-3">{l.gst_rate}%</td>
                    <td className="py-2 font-medium">{money(l.total)}</td>
                  </tr>
                ))}
              </Table>
            )}
          </Card>

          {bill.can_edit && ['approved', 'part_paid'].includes(bill.status) && (
            <BillAdvances billId={id} vendorId={bill.vendor_id} leftToPay={Number(bill.left_to_pay)} onDone={load} />
          )}
          {bill.can_edit && bill.status !== 'draft' && (
            <Card title="Payments and debit notes">
              {pays.length === 0 && dns.length === 0 ? <p className="text-sm text-ms-muted">Nothing paid or taken off yet.</p> : (
                <Table head={['', 'Number', 'Date', 'How', 'Amount', '']}>
                  {pays.map((p) => (
                    <tr key={p.id} className="border-t border-ms-line">
                      <td className="py-2 pr-3">Payment</td><td className="py-2 pr-3">{p.number}</td><td className="py-2 pr-3">{shortDate(p.paid_on)}</td>
                      <td className="py-2 pr-3">{PAY_MODE[p.mode] || p.mode}{p.reference && <div className="text-xs text-ms-muted">{p.reference}</div>}</td>
                      <td className="py-2 pr-3">{money(p.bills.find((x) => x.bill_id === id)?.amount)}</td>
                      <td className="py-2 text-right">{p.status === 'cancelled' && <Badge tone="neutral">Cancelled</Badge>}</td>
                    </tr>
                  ))}
                  {dns.map((d) => (
                    <tr key={d.id} className="border-t border-ms-line">
                      <td className="py-2 pr-3">Debit note</td><td className="py-2 pr-3">{d.number || 'draft'}</td><td className="py-2 pr-3">{shortDate(d.note_date)}</td>
                      <td className="py-2 pr-3">{DN_REASON[d.reason] || d.reason}<div className="text-xs text-ms-muted">{d.note}</div></td>
                      <td className="py-2 pr-3">{money(d.total)}</td>
                      <td className="py-2 text-right">
                        {d.status === 'draft' ? <Button size="sm" disabled={busy} onClick={() => run('os_debit_note_issue', { p_note: d.id }, 'Debit note issued.')}>Issue</Button>
                          : <Badge tone={d.status === 'issued' ? 'ok' : 'neutral'}>{d.status === 'issued' ? 'Issued' : 'Cancelled'}</Badge>}
                      </td>
                    </tr>
                  ))}
                </Table>
              )}
              {['approved', 'part_paid', 'paid'].includes(bill.status) && (
                <div className="mt-4 border-t border-ms-line pt-3">
                  {!dn.open ? (
                    <div className="flex flex-wrap gap-2">
                      {bill.left_to_pay > 0 && <Link href={`/accounts/payables?vendor=${bill.vendor_id}`}><Button size="sm">Record a payment</Button></Link>}
                      <Button size="sm" variant="ghost" onClick={() => setDn({ ...dn, open: true })}>Make a debit note</Button>
                    </div>
                  ) : (
                    <div className="grid gap-3 sm:grid-cols-4">
                      <Field label="Why"><Select value={dn.reason} onChange={(e) => setDn({ ...dn, reason: e.target.value })}>
                        {Object.entries(DN_REASON).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</Select></Field>
                      <Field label="Amount before GST"><Input inputMode="decimal" value={dn.taxable} onChange={(e) => setDn({ ...dn, taxable: e.target.value })} /></Field>
                      <Field label="GST"><Select value={dn.gst_rate} onChange={(e) => setDn({ ...dn, gst_rate: e.target.value })}>
                        {GST_RATES.map((r) => <option key={r} value={r}>{r}%</option>)}</Select></Field>
                      <Field label="What for"><Input value={dn.note} placeholder="e.g. 4 m fabric rejected" onChange={(e) => setDn({ ...dn, note: e.target.value })} /></Field>
                      <div className="flex gap-2 sm:col-span-4">
                        <Button size="sm" disabled={busy} onClick={async () => {
                          const r = await run('os_debit_note_create', { p_vendor: bill.vendor_id, p: { bill_id: id, reason: dn.reason, taxable: Number(dn.taxable), gst_rate: Number(dn.gst_rate), note: dn.note } },
                            'Debit note made as a draft. Issue it to take it off the bill.');
                          if (r) setDn({ open: false, reason: 'rejected', taxable: '', gst_rate: '18', note: '' });
                        }}>Make draft</Button>
                        <Button size="sm" variant="ghost" onClick={() => setDn({ ...dn, open: false })}>Close</Button>
                      </div>
                    </div>
                  )}
                </div>
              )}
            </Card>
          )}

          <Attachments entityType="vendor_bill" entityId={id} canAdd={bill.can_edit && bill.status !== 'cancelled'} canRemove={draft}
            title="The vendor's bill (photo or PDF)" emptyText="No copy of the bill attached yet." />
        </div>

        <div className="space-y-4">
          <Card title="Money">
            <dl className="space-y-1.5 text-sm">
              <Row k="Before GST" v={money(bill.taxable)} />
              {bill.inter_state ? <Row k="IGST" v={money(bill.igst)} /> : <><Row k="CGST" v={money(bill.cgst)} /><Row k="SGST" v={money(bill.sgst)} /></>}
              {bill.round_off !== 0 && <Row k="Round off" v={money(bill.round_off)} />}
              <Row k="Bill total" v={money(bill.total)} strong />
              {bill.tds_amount > 0 && <Row k={`Tax held back (TDS ${bill.tds_section} @ ${bill.tds_rate}%)`} v={'− ' + money(bill.tds_amount)} />}
              <Row k="We pay the vendor" v={money(bill.payable)} strong />
              {bill.debited > 0 && <Row k="Debit notes" v={'− ' + money(bill.debited)} />}
              {bill.paid > 0 && <Row k="Paid" v={'− ' + money(bill.paid)} />}
              {bill.status !== 'draft' && bill.status !== 'cancelled' && <Row k="Left to pay" v={money(bill.left_to_pay)} strong />}
            </dl>
            {bill.tds_amount > 0 && <p className="mt-3 text-xs text-ms-muted">The tax held back is paid to the government by Accounts, not to the vendor.</p>}
          </Card>

          {bill.status === 'to_approve' && bill.can_approve && !signoffPending && (
            <Card title="Your decision">
              <p className="mb-2 text-sm text-ms-muted">Check the points above against the delivery or job. Approve to let Accounts pay it.</p>
              <Field label="Note (needed to send back)"><Input value={decideNote} onChange={(e) => setDecideNote(e.target.value)} /></Field>
              <div className="mt-3 flex gap-2">
                <Button disabled={busy} onClick={() => run('os_bill_decide', { p_bill: id, p_approve: true, p_note: decideNote }, 'Approved. Accounts can pay it now.')}>Approve</Button>
                <Button variant="ghost" disabled={busy} onClick={() => run('os_bill_decide', { p_bill: id, p_approve: false, p_note: decideNote }, 'Sent back to Accounts.')}>Send back</Button>
              </div>
            </Card>
          )}
          {bill.status === 'to_approve' && !bill.can_approve && !signoffPending && (
            <Notice tone="neutral">Waiting for {bill.kind === 'contractor' ? 'the Logistics Manager' : 'the Purchase Manager'} or the GM to approve.</Notice>
          )}
          {bill.approved_by_name && bill.status !== 'draft' && (
            <p className="text-xs text-ms-muted">Approved by {bill.approved_by_name} · {when(bill.approved_at)}</p>
          )}

          {bill.can_edit && !['cancelled', 'paid'].includes(bill.status) && bill.paid === 0 && bill.debited === 0 && !bill.in_tally && (
            <details className="rounded-ms border border-ms-line/70 bg-ms-surface px-5 py-4 shadow-ms">
              <summary className="flex cursor-pointer items-center gap-2 font-bold"><MoreHorizontal className="h-4 w-4 text-ms-muted" />Cancel this bill</summary>
              <div className="mt-3"><Field label="Reason"><Input value={cancel} onChange={(e) => setCancel(e.target.value)} placeholder="e.g. entered twice" /></Field>
              <div className="mt-3"><Button variant="ghost" disabled={busy} onClick={() => run('os_bill_cancel', { p_bill: id, p_reason: cancel }, 'Bill cancelled.')}>Cancel bill</Button></div></div>
            </details>
          )}
          {bill.status === 'cancelled' && <Notice tone="neutral">Cancelled: {bill.cancel_reason}</Notice>}
        </div>
      </div>
    </>
  );
}

function Row({ k, v, strong }: { k: string; v: string; strong?: boolean }) {
  return <div className={`flex justify-between gap-3 ${strong ? 'border-t border-ms-line pt-1.5 font-semibold' : ''}`}><dt className="text-ms-muted">{k}</dt><dd>{v}</dd></div>;
}
