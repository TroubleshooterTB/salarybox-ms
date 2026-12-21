'use client';

// Invoices: ready orders still to invoice, drafts, and issued GST tax invoices.
import Link from 'next/link';
import { useRouter, useSearchParams } from 'next/navigation';
import { Suspense, useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Notice, PageHeader, Stat, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import type { DispatchOrder, Invoice } from '@/lib/dispatch';

export default function InvoicesPage() {
  return <Suspense fallback={<p className="text-sm text-ms-muted">Loading…</p>}><Invoices /></Suspense>;
}

function Invoices() {
  const router = useRouter();
  const highlight = useSearchParams().get('order');
  const [toRaise, setToRaise] = useState<DispatchOrder[]>([]);
  const [rows, setRows] = useState<Invoice[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [msg, setMsg] = useState('');
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const [a, b] = await Promise.all([
      supabase.from('dispatch_order_list').select('*').in('status', ['ready', 'dispatched', 'delivered']).is('invoice_number', null).order('ready_at'),
      supabase.from('invoice_list').select('*').order('created_at', { ascending: false }).limit(200),
    ]);
    setToRaise(((a.data as DispatchOrder[]) || []).filter((o) => o.invoice_status !== 'draft'));
    setRows((b.data as Invoice[]) || []); setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const draft = async (orderId: string) => {
    setBusy(true); setMsg('');
    const { data, error } = await supabase.rpc('os_invoice_draft', { p_order: orderId });
    setBusy(false);
    if (error) { setMsg(rpcError(error)); return; }
    router.push(`/accounts/invoices/${data}`);
  };

  const drafts = rows.filter((r) => r.status === 'draft');
  const issued = rows.filter((r) => r.status !== 'draft');
  const monthStart = new Date(); monthStart.setDate(1);
  const thisMonth = issued.filter((r) => r.status === 'issued' && r.invoice_date && new Date(r.invoice_date) >= monthStart);
  const canEdit = toRaise.some((o) => o.can_invoice) || rows.some((r) => r.can_edit);

  return (
    <>
      <PageHeader title="Invoices" subtitle="GST tax invoices for orders that are made. Raise one before the order leaves the factory." />
      {msg && <div className="mb-4"><Notice tone="bad">{msg}</Notice></div>}
      <div className="mb-6 grid grid-cols-2 gap-4 md:grid-cols-4">
        <Stat label="To raise" value={String(toRaise.length)} />
        <Stat label="Drafts" value={String(drafts.length)} />
        <Stat label="Issued this month" value={String(thisMonth.length)} />
        <Stat label="Value this month" value={money(thisMonth.reduce((a, r) => a + Number(r.total), 0))} />
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : (
        <div className="grid gap-6">
          <Card title={`Ready, no invoice yet (${toRaise.length})`}>
            {toRaise.length === 0 ? <p className="text-sm text-ms-muted">Every ready order has an invoice.</p> : (
              <Table head={['Order', 'Customer', 'Ready', 'Order value', '']}>
                {toRaise.map((o) => (
                  <tr key={o.order_id} className={`border-t border-ms-line ${highlight === o.order_id ? 'bg-ms-surface' : ''}`}>
                    <td className="py-2 pr-3"><Link className="font-medium hover:underline" href={`/orders/${o.order_id}`}>{o.number}</Link>
                      <div className="text-xs text-ms-muted">{o.salesperson_name}</div></td>
                    <td className="py-2 pr-3">{o.contact_name}<div className="text-xs text-ms-muted">{o.site_city}</div></td>
                    <td className="py-2 pr-3 whitespace-nowrap">{o.ready_at ? when(o.ready_at, false) : '—'}</td>
                    <td className="py-2 pr-3">{money(o.due?.order_total)}{o.due && o.due.storage.total > 0 && <div className="text-xs text-ms-warn">+ storage {money(o.due.storage.total)}</div>}</td>
                    <td className="py-2 text-right">{o.can_invoice && <Button size="sm" disabled={busy} onClick={() => draft(o.order_id)}>Draft invoice</Button>}</td>
                  </tr>
                ))}
              </Table>
            )}
          </Card>
          {drafts.length > 0 && (
            <Card title={`Drafts (${drafts.length})`}>
              <InvoiceTable rows={drafts} />
            </Card>
          )}
          <Card title="Issued">
            {issued.length === 0 ? <p className="text-sm text-ms-muted">No invoices issued yet.</p> : <InvoiceTable rows={issued} />}
          </Card>
          {!canEdit && <p className="text-xs text-ms-muted">Only Accounts can raise invoices; you see the invoices of your orders.</p>}
        </div>
      )}
    </>
  );
}

function InvoiceTable({ rows }: { rows: Invoice[] }) {
  return (
    <Table head={['Invoice', 'Date', 'Bill to', 'Order', 'Total', 'Balance', '']}>
      {rows.map((r) => (
        <tr key={r.id} className="border-t border-ms-line">
          <td className="py-2 pr-3"><Link className="font-medium hover:underline" href={`/accounts/invoices/${r.id}`}>{r.number || 'Draft'}</Link></td>
          <td className="py-2 pr-3 whitespace-nowrap">{r.invoice_date ? shortDate(r.invoice_date) : '—'}</td>
          <td className="py-2 pr-3">{r.bill_to_name}{r.bill_to_gstin && <div className="font-mono text-xs text-ms-muted">{r.bill_to_gstin}</div>}</td>
          <td className="py-2 pr-3">{r.order_number}</td>
          <td className="py-2 pr-3">{money(r.total)}</td>
          <td className="py-2 pr-3">{money(r.balance_payable)}</td>
          <td className="py-2 text-right">{r.status === 'cancelled' ? <Badge tone="bad">Cancelled</Badge> : r.status === 'draft' ? <Badge tone="warn">Draft</Badge>
            : <Badge tone="ok">{r.inter_state ? 'IGST' : 'CGST + SGST'}</Badge>}</td>
        </tr>
      ))}
    </Table>
  );
}
