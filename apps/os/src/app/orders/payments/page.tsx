'use client';

// Accounts: payments recorded by Sales that need checking against the bank, the cash box or the cheque.
// Verifying gives the GST receipt voucher number. Declining needs a reason and tells the salesperson.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { type Attachment, openAttachment } from '@/lib/files';
import { type PaymentRow, PAY_KIND, PAY_MODE } from '@/lib/orders';
import { money, rpcError, when } from '@/lib/sales';

export default function PaymentsToVerify() {
  const [view, setView] = useState<'pending' | 'done'>('pending');
  const [rows, setRows] = useState<PaymentRow[] | null>(null);
  const [files, setFiles] = useState<Record<string, Attachment>>({});
  const [notes, setNotes] = useState<Record<string, string>>({});
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState('');
  const [info, setInfo] = useState('');

  const load = useCallback(async () => {
    let q = supabase.from('sales_order_payment_list').select('*');
    q = view === 'pending' ? q.eq('status', 'pending').order('created_at') : q.neq('status', 'pending').order('verified_at', { ascending: false }).limit(100);
    const { data, error: e } = await q;
    if (e) setError(e.message);
    const list = (data as PaymentRow[]) || [];
    setRows(list);
    const ids = list.map((p) => p.attachment_id).filter(Boolean) as string[];
    if (ids.length) {
      const { data: a } = await supabase.from('attachments').select('*').in('id', ids);
      setFiles(Object.fromEntries(((a as Attachment[]) || []).map((x) => [x.id, x])));
    }
  }, [view]);
  useEffect(() => { load(); }, [load]);

  const decide = async (p: PaymentRow, approve: boolean) => {
    setBusy(p.id); setError(''); setInfo('');
    const { error: e } = await supabase.rpc('os_order_payment_verify', { p_payment: p.id, p_approve: approve, p_note: notes[p.id] || null });
    setBusy(null);
    if (e) { setError(rpcError(e)); return; }
    setInfo(approve ? `Verified ${money(p.amount)} on ${p.order_ref}.` : `Declined ${money(p.amount)} on ${p.order_ref}. The salesperson was told.`);
    load();
  };

  return (
    <>
      <PageHeader title="Payments to verify" subtitle="Check each against the bank statement, cash box or cheque before verifying."
        actions={<Select value={view} onChange={(e) => setView(e.target.value as 'pending' | 'done')} className="w-auto">
          <option value="pending">Waiting</option><option value="done">Recently checked</option>
        </Select>} />
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {info && <div className="mb-3"><Notice tone="ok">{info}</Notice></div>}
      {!rows ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? (
        <p className="py-8 text-center text-sm text-ms-muted">{view === 'pending' ? 'Nothing waiting. All payments are checked.' : 'Nothing checked yet.'}</p>
      ) : (
        <Table head={['Order', 'Amount', 'Mode', 'Reference / proof', 'Received', 'Recorded by', view === 'pending' ? 'Decision' : 'Result']}>
          {rows.map((p) => (
            <tr key={p.id}>
              <td>
                <Link href={`/orders/${p.order_id}`} className="font-semibold hover:underline">{p.order_ref}</Link>
                <div className="max-w-[200px] truncate text-xs text-ms-muted">{p.contact_name}</div>
              </td>
              <td className="whitespace-nowrap">
                <div className="font-semibold">{money(p.amount)}</div>
                <div className="text-xs text-ms-muted">{PAY_KIND[p.kind]} · order {money(p.order_total)}</div>
              </td>
              <td>{PAY_MODE[p.mode] || p.mode}</td>
              <td className="text-xs">
                {p.reference && <div className="font-mono">{p.reference}</div>}
                {p.attachment_id && files[p.attachment_id] && (
                  <button className="font-semibold text-ms-accent hover:underline" onClick={() => openAttachment(files[p.attachment_id!])}>Open proof</button>
                )}
                {p.note && <div className="text-ms-muted">“{p.note}”</div>}
              </td>
              <td className="whitespace-nowrap">{when(p.received_on, false)}</td>
              <td className="text-xs">{p.recorded_by_name || '—'}<div className="text-ms-muted">{when(p.created_at)}</div></td>
              <td>
                {p.status === 'pending' ? (
                  <div className="flex min-w-[220px] flex-col gap-1.5">
                    <Input placeholder="Note (needed to decline)" value={notes[p.id] || ''} className="h-8"
                      onChange={(e) => setNotes({ ...notes, [p.id]: e.target.value })} />
                    <div className="flex gap-1.5">
                      <Button size="sm" disabled={busy === p.id} onClick={() => decide(p, true)}>Verify</Button>
                      <Button size="sm" variant="ghost" disabled={busy === p.id || !(notes[p.id] || '').trim()} onClick={() => decide(p, false)}>Decline</Button>
                    </div>
                  </div>
                ) : (
                  <div className="text-xs">
                    <Badge tone={p.status === 'verified' ? 'ok' : 'bad'}>{p.status === 'verified' ? 'Verified' : 'Declined'}</Badge>
                    {p.voucher_number && <div className="mt-0.5 font-mono">{p.voucher_number}</div>}
                    <div className="text-ms-muted">{p.verified_by_name} · {when(p.verified_at)}</div>
                    {p.decision_note && <div className="text-ms-muted">“{p.decision_note}”</div>}
                  </div>
                )}
              </td>
            </tr>
          ))}
        </Table>
      )}
    </>
  );
}
