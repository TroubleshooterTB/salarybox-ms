'use client';

// "Dispatch and balance" on the order page: where the order is (being made → ready → on the way → delivered),
// what is still to pay (with a UPI QR and a WhatsApp message for the customer), storage charges and waivers,
// and links to the dispatch page and the invoice.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError, waHref, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { Qr } from '@/components/os/Qr';
import { STAGE, count, loadCompany, upiHref, type CompanyProfile, type DispatchOrder } from '@/lib/dispatch';

export default function OrderDispatchPanel({ orderId, customerPhone }: { orderId: string; customerPhone?: string | null }) {
  const [o, setO] = useState<DispatchOrder | null>(null);
  const [co, setCo] = useState<CompanyProfile | null>(null);
  const [showQr, setShowQr] = useState(false);
  const [waive, setWaive] = useState({ pct: '', note: '' });
  const [ready, setReady] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const { data } = await supabase.from('dispatch_order_list').select('*').eq('order_id', orderId).maybeSingle();
    setO((data as DispatchOrder) || null);
  }, [orderId]);
  useEffect(() => { load(); loadCompany().then(setCo); }, [load]);

  const run = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return false; }
    setMsg({ tone: 'ok', text: ok }); await load(); return true;
  };

  if (!o) return null;
  const st = STAGE[o.status] || { label: o.status, tone: 'neutral' as const };
  const due = o.due;
  const upi = co?.upi && due && due.balance > 0 ? upiHref(co.upi, co.legal_name, due.balance, o.number || 'Order') : null;
  const waText = due && due.balance > 0 ? [
    `Your order ${o.number} is ready.`,
    `Balance to pay: ${money(due.balance)}${due.storage.total > 0 ? ` (includes storage ${money(due.storage.total)})` : ''}.`,
    co?.bank?.account ? `Bank: ${co.bank.name}, A/c ${co.bank.account}, IFSC ${co.bank.ifsc}, ${co.legal_name}.` : '',
    co?.upi ? `UPI: ${co.upi}` : '',
    'Please share the payment reference once paid. Thank you!',
  ].filter(Boolean).join('\n') : '';
  const hasInvoice = !!o.invoice_number;

  return (
    <Card title="Dispatch and balance" actions={<Badge tone={st.tone}>{st.label}</Badge>}>
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="grid gap-1 text-sm">
        {o.status === 'in_production' && <div className="text-ms-muted">{count(o.open_cards, 'job card', 'job cards')} still open{o.boxes > 0 && ` · ${count(o.boxes, 'box', 'boxes')} packed`}</div>}
        {o.ready_at && <Line k="Ready" v={when(o.ready_at, false)} />}
        {o.boxes > 0 && <Line k="Boxes" v={`${o.boxes}${o.boxes_out ? ` · ${o.boxes_out} out` : ''}`} />}
        <Line k="Tax invoice" v={o.invoice_number || (o.invoice_status === 'draft' ? 'Draft' : 'Not yet')} />
        {o.dispatched_at && <Line k="Left the factory" v={when(o.dispatched_at)} />}
        {o.delivered_at && <Line k="Delivered" v={when(o.delivered_at)} />}
      </div>

      {due && (
        <div className="mt-3 grid gap-1 border-t border-ms-line pt-3 text-sm">
          <Line k={due.invoice_total != null ? 'Invoice total' : 'Order value'} v={money(due.invoice_total ?? due.order_total)} />
          {due.invoice_total == null && due.storage.total > 0 && <Line k={`Storage, ${count(due.storage.days, 'day', 'days')}`} v={money(due.storage.total)} warn />}
          <Line k="Paid (checked)" v={money(due.paid)} />
          {due.pending > 0 && <Line k="Paid, to be checked" v={money(due.pending)} />}
          <Line k="Balance" v={money(due.balance)} bold />
          {o.status === 'ready' && due.storage.days === 0 && due.storage.starts_on && <div className="text-xs text-ms-muted">Storage charges start {shortDate(due.storage.starts_on)} if not collected.</div>}
          {o.storage_waiver_pct > 0 && <div className="text-xs text-ms-muted">{o.storage_waiver_pct}% of storage waived: {o.storage_waiver_note}</div>}
          {due.balance > 0 && o.status !== 'in_production' && (
            <div className="mt-2 flex flex-wrap gap-2">
              {customerPhone && waHref(customerPhone, waText) && <a href={waHref(customerPhone, waText)} target="_blank" rel="noreferrer"><Button size="sm" variant="primary">Ask for the balance on WhatsApp</Button></a>}
              <Button size="sm" variant="ghost" onClick={() => navigator.clipboard?.writeText(waText)}>Copy message</Button>
              {upi && <Button size="sm" variant="ghost" onClick={() => setShowQr(!showQr)}>{showQr ? 'Hide' : 'Show'} UPI QR</Button>}
            </div>
          )}
          {showQr && upi && <div className="mt-2 flex flex-col items-center"><Qr value={upi} size={150} /><div className="text-xs text-ms-muted">Customer scans to pay {money(due.balance)}</div></div>}
        </div>
      )}

      {o.can_waive && due && due.storage.total > 0 && !hasInvoice && (
        <div className="mt-3 grid gap-2 border-t border-ms-line pt-3">
          <div className="text-sm font-medium">Waive storage charges</div>
          <div className="grid grid-cols-[80px_1fr] gap-2">
            <Input inputMode="decimal" placeholder="%" value={waive.pct} onChange={(e) => setWaive({ ...waive, pct: e.target.value })} />
            <Input placeholder="Why" value={waive.note} onChange={(e) => setWaive({ ...waive, note: e.target.value })} />
          </div>
          <div><Button size="sm" variant="ghost" disabled={busy || !waive.pct || !waive.note.trim()}
            onClick={() => run('os_storage_waive', { p_order: o.order_id, p_pct: Number(waive.pct), p_note: waive.note }, 'Waiver saved.')}>Save waiver</Button></div>
          <p className="text-xs text-ms-muted">Sales Head up to 50%; more needs the GM.</p>
        </div>
      )}

      {o.can_release && o.status === 'in_production' && (
        <div className="mt-3 grid gap-2 border-t border-ms-line pt-3">
          <Field label="Mark ready by hand" hint="For orders made outside the job cards or bought in."><Input value={ready} placeholder="Why" onChange={(e) => setReady(e.target.value)} /></Field>
          <div><Button size="sm" variant="ghost" disabled={busy || (o.open_cards > 0 && !ready.trim())}
            onClick={() => run('os_order_mark_ready', { p_order: o.order_id, p_note: ready }, 'Marked ready.')}>Mark ready</Button></div>
        </div>
      )}

      <div className="mt-3 flex flex-wrap gap-3 border-t border-ms-line pt-3 text-sm">
        <Link className="underline-offset-2 hover:underline" href={`/dispatch/${o.order_id}`}>Dispatch page</Link>
        {o.invoice_id && <Link className="underline-offset-2 hover:underline" href={`/accounts/invoices/${o.invoice_id}`}>{hasInvoice ? 'Invoice' : 'Draft invoice'}</Link>}
      </div>
    </Card>
  );
}

function Line({ k, v, bold, warn }: { k: string; v: string; bold?: boolean; warn?: boolean }) {
  return <div className={`flex justify-between gap-3 ${bold ? 'font-semibold' : ''} ${warn ? 'text-ms-warn' : ''}`}><span className={bold || warn ? '' : 'text-ms-muted'}>{k}</span><span>{v}</span></div>;
}
