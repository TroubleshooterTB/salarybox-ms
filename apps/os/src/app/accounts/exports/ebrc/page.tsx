'use client';

// e-BRC tracker: for each export invoice, the money the bank has realised, what is still to come and by when, and the
// e-BRC number from the DGFT portal. Export money must normally arrive within 9 months of shipping.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, EmptyState, Field, Input, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { errorText } from '@/lib/os';
import { shortDate } from '@/lib/purchase';

interface Entry { id: string; received_on: string; foreign_amount: number; fx_rate: number | null; inr_amount: number | null; bank_ref: string | null; ebrc_no: string | null; ebrc_date: string | null; payment_id: string | null; note: string | null }
interface Pay { id: string; amount: number; received_on: string; reference: string | null; voucher: string | null }
interface Row {
  invoice_id: string; invoice_number: string; invoice_date: string; order_id: string; order_number: string | null; buyer_name: string; buyer_country: string;
  currency: string; foreign_total: number; inr_total: number; shipping_bill_no: string | null; shipping_bill_date: string | null; due_on: string;
  received: number; outstanding: number; received_inr: number; entries: number; ebrc_missing: number; status: string; entries_list: Entry[]; payments_free: Pay[];
}
const STATUS: Record<string, { label: string; tone: 'ok' | 'warn' | 'bad' | 'neutral' }> = {
  waiting: { label: 'Waiting for money', tone: 'neutral' }, part: { label: 'Part received', tone: 'warn' }, overdue: { label: 'Past the due date', tone: 'bad' },
  ebrc_pending: { label: 'e-BRC to add', tone: 'warn' }, done: { label: 'Done', tone: 'ok' },
};
const fmt = (n: number, c?: string) => `${c ? c + ' ' : ''}${Number(n || 0).toLocaleString('en-IN', { maximumFractionDigits: 2 })}`;
const daysTo = (d: string) => Math.round((new Date(d).getTime() - Date.now()) / 86400000);
const blank = { id: '', received_on: new Date().toISOString().slice(0, 10), foreign_amount: '', fx_rate: '', inr_amount: '', bank_ref: '', ebrc_no: '', ebrc_date: '', payment_id: '', note: '' };

export default function EbrcPage() {
  const [rows, setRows] = useState<Row[] | null>(null);
  const [tab, setTab] = useState('open');
  const [open, setOpen] = useState<string | null>(null);
  const [f, setF] = useState(blank);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [canEdit, setCanEdit] = useState(false);
  const load = useCallback(async () => {
    const [a, b] = await Promise.all([supabase.from('export_ebrc_list').select('*').order('due_on'), supabase.rpc('os_accounts_staff')]);
    if (a.error) setMsg({ tone: 'bad', text: errorText(a.error) });
    setRows((a.data as Row[]) || []); setCanEdit(!!b.data);
  }, []);
  useEffect(() => { load(); }, [load]);
  if (!rows) return <p className="text-sm text-ms-muted">Loading…</p>;
  const shown = rows.filter((r) => tab === 'all' || (tab === 'open' ? r.status !== 'done' : r.status === tab));
  const save = async (r: Row) => {
    const { error } = await supabase.rpc('os_export_realisation_save', { p: { ...f, invoice_id: r.invoice_id, id: f.id || null } });
    if (error) setMsg({ tone: 'bad', text: errorText(error) }); else { setMsg({ tone: 'ok', text: 'Saved.' }); setF(blank); load(); }
  };
  const remove = async (id: string) => {
    if (!confirm('Remove this entry?')) return;
    const { error } = await supabase.rpc('os_export_realisation_delete', { p_id: id });
    if (error) setMsg({ tone: 'bad', text: errorText(error) }); else load();
  };

  return (
    <>
      <PageHeader title="Export money and e-BRC" subtitle="Money the bank has received for each export invoice, what is still to come and by when, and the e-BRC number from the DGFT portal. Export money must arrive within 9 months of shipping."
        actions={<Link href="/accounts/exports" className="text-sm font-semibold text-ms-accent underline">All exports</Link>} />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-4 grid grid-cols-2 gap-3 md:grid-cols-4">
        <Stat label="Waiting for money" value={rows.filter((r) => ['waiting', 'part'].includes(r.status)).length} />
        <Stat label="Due in 30 days" value={rows.filter((r) => ['waiting', 'part'].includes(r.status) && daysTo(r.due_on) <= 30).length} tone="warn" />
        <Stat label="Past the due date" value={rows.filter((r) => r.status === 'overdue').length} tone={rows.some((r) => r.status === 'overdue') ? 'bad' : 'ok'} />
        <Stat label="e-BRC to add" value={rows.reduce((a, r) => a + Number(r.ebrc_missing || 0), 0)} />
      </div>
      <div className="mb-3 flex flex-wrap gap-2">
        {[['open', 'Open'], ['overdue', 'Past due'], ['ebrc_pending', 'e-BRC to add'], ['done', 'Done'], ['all', 'All']].map(([k, l]) => (
          <Button key={k} size="sm" variant={tab === k ? 'primary' : 'ghost'} onClick={() => setTab(k)}>{l}</Button>
        ))}
      </div>
      {shown.length === 0 ? <EmptyState title="Nothing here">Issued export invoices show here.</EmptyState> : (
        <div className="space-y-3">{shown.map((r) => {
          const d = daysTo(r.due_on); const isOpen = open === r.invoice_id;
          return (
            <Card key={r.invoice_id}>
              <button className="flex w-full flex-wrap items-center gap-3 text-left" onClick={() => { setOpen(isOpen ? null : r.invoice_id); setF(blank); }}>
                <div className="min-w-0 flex-1">
                  <p className="font-semibold">{r.invoice_number} · {r.buyer_name} <span className="font-normal text-ms-muted">({r.buyer_country})</span></p>
                  <p className="text-xs text-ms-muted">Order {r.order_number || '—'} · invoiced {shortDate(r.invoice_date)} · {r.shipping_bill_no ? `shipping bill ${r.shipping_bill_no} of ${shortDate(r.shipping_bill_date)}` : 'no shipping bill yet'}</p>
                </div>
                <div className="text-right text-sm">
                  <p><b>{fmt(r.received, r.currency)}</b> of {fmt(r.foreign_total, r.currency)}</p>
                  <p className={`text-xs ${r.status === 'overdue' ? 'text-ms-bad' : d <= 30 && r.outstanding > 0 ? 'text-ms-warn' : 'text-ms-muted'}`}>
                    {r.outstanding > 0 ? `${fmt(r.outstanding, r.currency)} due by ${shortDate(r.due_on)}${d < 0 ? ` (${-d} days late)` : ` (${d} days)`}` : `₹${fmt(r.received_inr)} realised`}
                  </p>
                </div>
                <Badge tone={STATUS[r.status]?.tone || 'neutral'}>{STATUS[r.status]?.label || r.status}</Badge>
              </button>
              {isOpen && (
                <div className="mt-3 border-t border-ms-line pt-3">
                  {r.entries_list.length > 0 && (
                    <table className="mb-3 w-full text-sm">
                      <thead className="text-left text-xs text-ms-muted"><tr><th className="py-1">Received</th><th>{r.currency}</th><th>Rate</th><th>₹</th><th>Bank reference</th><th>e-BRC</th><th /></tr></thead>
                      <tbody>{r.entries_list.map((e) => (
                        <tr key={e.id} className="border-t border-ms-line/60">
                          <td className="py-1.5">{shortDate(e.received_on)}</td><td>{fmt(e.foreign_amount)}</td><td>{e.fx_rate ?? '—'}</td><td>{e.inr_amount ? fmt(e.inr_amount) : '—'}</td>
                          <td>{e.bank_ref || '—'}</td>
                          <td>{e.ebrc_no ? `${e.ebrc_no} · ${shortDate(e.ebrc_date)}` : <Badge tone="warn">to add</Badge>}</td>
                          <td className="text-right">{canEdit && <>
                            <button className="mr-2 text-xs underline" onClick={() => setF({ id: e.id, received_on: e.received_on, foreign_amount: String(e.foreign_amount), fx_rate: e.fx_rate ? String(e.fx_rate) : '', inr_amount: e.inr_amount ? String(e.inr_amount) : '', bank_ref: e.bank_ref || '', ebrc_no: e.ebrc_no || '', ebrc_date: e.ebrc_date || '', payment_id: e.payment_id || '', note: e.note || '' })}>Edit</button>
                            <button className="text-xs text-ms-muted underline" onClick={() => remove(e.id)}>Remove</button></>}</td>
                        </tr>
                      ))}</tbody>
                    </table>
                  )}
                  {canEdit && (
                    <div className="rounded-[12px] bg-ms-surface-2 p-3">
                      <p className="mb-2 text-sm font-semibold">{f.id ? 'Change this entry' : 'Money received from the bank'}</p>
                      <div className="grid gap-2 sm:grid-cols-4">
                        <Field label="Credited on"><Input type="date" value={f.received_on} onChange={(e) => setF({ ...f, received_on: e.target.value })} /></Field>
                        <Field label={`Amount in ${r.currency}`}><Input inputMode="decimal" value={f.foreign_amount} onChange={(e) => setF({ ...f, foreign_amount: e.target.value })} placeholder={String(r.outstanding)} /></Field>
                        <Field label="Rupees credited"><Input inputMode="decimal" value={f.inr_amount} onChange={(e) => setF({ ...f, inr_amount: e.target.value })} /></Field>
                        <Field label="Bank reference (FIRC)"><Input value={f.bank_ref} onChange={(e) => setF({ ...f, bank_ref: e.target.value })} /></Field>
                        {r.payments_free.length > 0 && (
                          <Field label="Same as the payment on the order">
                            <Select value={f.payment_id} onChange={(e) => { const p = r.payments_free.find((x) => x.id === e.target.value); setF({ ...f, payment_id: e.target.value, inr_amount: p ? String(p.amount) : f.inr_amount, received_on: p ? p.received_on : f.received_on, bank_ref: p?.reference || f.bank_ref }); }}>
                              <option value="">Not linked</option>
                              {r.payments_free.map((p) => <option key={p.id} value={p.id}>₹{fmt(p.amount)} on {shortDate(p.received_on)}{p.voucher ? ` · ${p.voucher}` : ''}</option>)}
                            </Select>
                          </Field>
                        )}
                        <Field label="e-BRC number"><Input value={f.ebrc_no} onChange={(e) => setF({ ...f, ebrc_no: e.target.value })} placeholder="Add later if not yet issued" /></Field>
                        <Field label="e-BRC date"><Input type="date" value={f.ebrc_date} onChange={(e) => setF({ ...f, ebrc_date: e.target.value })} /></Field>
                      </div>
                      <div className="mt-2 flex gap-2">
                        <Button size="sm" onClick={() => save(r)}>Save</Button>
                        {f.id && <Button size="sm" variant="ghost" onClick={() => setF(blank)}>Cancel</Button>}
                      </div>
                      <p className="mt-2 text-xs text-ms-muted">Record the payment on the order as usual so the balance is right; link it here to save typing.</p>
                    </div>
                  )}
                </div>
              )}
            </Card>
          );
        })}</div>
      )}
    </>
  );
}
