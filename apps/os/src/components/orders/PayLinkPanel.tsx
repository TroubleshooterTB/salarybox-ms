'use client';

// On an order: send the customer a Razorpay link for the advance or the balance. When they pay (UPI, card, net banking,
// EMI where the account allows it) the payment is recorded and verified by itself, with a receipt number.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, waHref, when } from '@/lib/sales';
import { copyText } from '@/lib/salesTools';
import { LINK_STATUS, serverCall } from '@/lib/connect';

interface PayLink { id: string; kind: string; amount: number; status: string; short_url: string | null; expires_at: string | null; paid_at: string | null; error: string | null; created_at: string; created_by_name: string | null }

export default function PayLinkPanel({ orderId, phone, customer, number }: { orderId: string; phone: string | null; customer: string | null; number: string | null }) {
  const [rows, setRows] = useState<PayLink[]>([]);
  const [kind, setKind] = useState('balance');
  const [amount, setAmount] = useState('');
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const { data } = await supabase.from('payment_link_list').select('*').eq('order_id', orderId).order('created_at', { ascending: false }).limit(6);
    setRows((data as PayLink[]) || []);
  }, [orderId]);
  useEffect(() => { void load(); }, [load]);
  const text = (l: PayLink) => `Hello${customer ? ' ' + customer.split(' ')[0] : ''}, here is the secure payment link for ${money(l.amount)} for your order ${number || ''}: ${l.short_url}`;
  const make = async () => {
    setBusy(true); setMsg(null);
    const r = await serverCall<{ url: string }>('/api/os/pay/link', { order_id: orderId, kind, amount: amount ? Number(amount) : null });
    setBusy(false);
    if (r.error) setMsg({ tone: 'bad', text: r.error }); else { setMsg({ tone: 'ok', text: 'Link made. Razorpay also texts it to the customer.' }); setAmount(''); }
    void load();
  };
  const open = rows.find((l) => l.status === 'created');
  return (
    <Card title="Online payment link">
      <p className="mb-2 text-sm text-ms-muted">The customer pays by UPI, card or net banking. The payment is recorded and verified by itself.</p>
      {open?.short_url && (
        <div className="mb-3 rounded-ms bg-ms-surface-2 p-2 text-sm">
          <div className="flex items-center justify-between"><span className="font-semibold">{money(open.amount)} · {open.kind}</span><Badge tone="warn">Waiting</Badge></div>
          <p className="break-all text-xs">{open.short_url}</p>
          {open.expires_at && <p className="text-xs text-ms-muted">Open until {when(open.expires_at)}</p>}
          <div className="mt-1 flex flex-wrap gap-2">
            {phone && <a href={waHref(phone, text(open))} target="_blank" rel="noreferrer"><Button size="sm">WhatsApp</Button></a>}
            <Button size="sm" variant="ghost" onClick={() => copyText(text(open))}>Copy</Button>
            <Button size="sm" variant="ghost" disabled={busy} onClick={async () => { setBusy(true); const r = await serverCall('/api/os/pay/cancel', { id: open.id }); setBusy(false); if (r.error) setMsg({ tone: 'bad', text: r.error }); void load(); }}>Cancel link</Button>
          </div>
        </div>
      )}
      <div className="flex flex-wrap items-end gap-2">
        <div className="w-32"><Select value={kind} onChange={(e) => setKind(e.target.value)}><option value="advance">Advance</option><option value="balance">Balance</option><option value="other">Other</option></Select></div>
        <div className="w-32"><Input inputMode="decimal" placeholder="₹ (all due)" value={amount} onChange={(e) => setAmount(e.target.value)} /></div>
        <Button size="sm" disabled={busy} onClick={make}>{open ? 'New link' : 'Make link'}</Button>
      </div>
      {msg && <div className="mt-2"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {rows.filter((l) => l.id !== open?.id).length > 0 && (
        <ul className="mt-3 grid gap-1 border-t border-ms-line pt-2 text-xs">
          {rows.filter((l) => l.id !== open?.id).map((l) => (
            <li key={l.id} className="flex items-center justify-between gap-2">
              <span>{money(l.amount)} · {l.kind} · {when(l.paid_at || l.created_at)}{l.error ? ` · ${l.error}` : ''}</span>
              <Badge tone={LINK_STATUS[l.status]?.tone || 'neutral'}>{LINK_STATUS[l.status]?.label || l.status}</Badge>
            </li>
          ))}
        </ul>
      )}
    </Card>
  );
}
