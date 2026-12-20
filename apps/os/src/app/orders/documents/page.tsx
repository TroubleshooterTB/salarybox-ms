'use client';

// Admin / Accounts: client POs and signed quotes waiting to be checked (kickoff check 2).

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Button, Input, Notice, PageHeader, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { type Attachment, openAttachment } from '@/lib/files';
import { type OrderRow, orderRef } from '@/lib/orders';
import { money, rpcError, when } from '@/lib/sales';

export default function DocumentsToVerify() {
  const [rows, setRows] = useState<OrderRow[] | null>(null);
  const [files, setFiles] = useState<Record<string, Attachment>>({});
  const [notes, setNotes] = useState<Record<string, string>>({});
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState('');
  const [info, setInfo] = useState('');

  const load = useCallback(async () => {
    const { data, error: e } = await supabase.from('sales_order_list').select('*').eq('po_status', 'submitted').order('po_submitted_at');
    if (e) setError(e.message);
    const list = (data as OrderRow[]) || [];
    setRows(list);
    const ids = list.map((o) => o.po_attachment_id).filter(Boolean) as string[];
    if (ids.length) {
      const { data: a } = await supabase.from('attachments').select('*').in('id', ids);
      setFiles(Object.fromEntries(((a as Attachment[]) || []).map((x) => [x.id, x])));
    }
  }, []);
  useEffect(() => { load(); }, [load]);

  const decide = async (o: OrderRow, approve: boolean) => {
    setBusy(o.id); setError(''); setInfo('');
    const { error: e } = await supabase.rpc('os_order_verify_po', { p_order: o.id, p_approve: approve, p_note: notes[o.id] || null });
    setBusy(null);
    if (e) { setError(rpcError(e)); return; }
    setInfo(approve ? `${orderRef(o)}: client PO verified.` : `${orderRef(o)}: declined. The salesperson was told.`);
    load();
  };

  return (
    <>
      <PageHeader title="Documents to verify" subtitle="Check that the PO or signed quote matches the order: customer, items, value and terms." />
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {info && <div className="mb-3"><Notice tone="ok">{info}</Notice></div>}
      {!rows ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? (
        <p className="py-8 text-center text-sm text-ms-muted">Nothing waiting.</p>
      ) : (
        <Table head={['Order', 'Document', 'Order value', 'Salesperson', 'Uploaded', 'Decision']}>
          {rows.map((o) => (
            <tr key={o.id}>
              <td>
                <Link href={`/orders/${o.id}`} className="font-semibold hover:underline">{orderRef(o)}</Link>
                <div className="max-w-[200px] truncate text-xs text-ms-muted">{o.contact_name} · {o.quote_ref}</div>
              </td>
              <td className="text-xs">
                <div className="font-semibold">{o.po_kind === 'client_po' ? `Client PO ${o.po_ref || ''}` : 'Signed quote'}</div>
                {o.po_attachment_id && files[o.po_attachment_id] && (
                  <button className="font-semibold text-ms-accent hover:underline" onClick={() => openAttachment(files[o.po_attachment_id!])}>Open document</button>
                )}
              </td>
              <td className="whitespace-nowrap">{money(o.amount_total)}</td>
              <td className="text-xs">{o.salesperson_name}</td>
              <td className="whitespace-nowrap text-xs">{when(o.po_submitted_at)}</td>
              <td>
                <div className="flex min-w-[220px] flex-col gap-1.5">
                  <Input placeholder="Note (needed to decline)" value={notes[o.id] || ''} className="h-8"
                    onChange={(e) => setNotes({ ...notes, [o.id]: e.target.value })} />
                  <div className="flex gap-1.5">
                    <Button size="sm" disabled={busy === o.id} onClick={() => decide(o, true)}>Verify</Button>
                    <Button size="sm" variant="ghost" disabled={busy === o.id || !(notes[o.id] || '').trim()} onClick={() => decide(o, false)}>Decline</Button>
                  </div>
                </div>
              </td>
            </tr>
          ))}
        </Table>
      )}
    </>
  );
}
