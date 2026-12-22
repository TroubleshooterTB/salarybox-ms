'use client';

// Advance to the vendor on a purchase order or job work order (usually 40%), paid by Accounts and set against the
// vendor's bill when it comes.
import { useCallback, useEffect, useState } from 'react';
import { Button, Card, Field, Input, Notice, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError, when } from '@/lib/sales';

interface Info { order_value: number; with_gst: number; paid: number; pct: number; suggested: number; can_pay: boolean; open: boolean }
interface Adv { id: string; number: string | null; paid_on: string; mode: string; reference: string | null; amount: number; used: number; left_over: number }

export default function AdvanceCard({ poId, challanId }: { poId?: string; challanId?: string }) {
  const [info, setInfo] = useState<Info | null>(null);
  const [rows, setRows] = useState<Adv[]>([]);
  const [open, setOpen] = useState(false);
  const [f, setF] = useState({ amount: '', paid_on: new Date().toISOString().slice(0, 10), mode: 'bank', reference: '', note: '' });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const { data } = await supabase.rpc('os_advance_info', { p_po: poId || null, p_challan: challanId || null });
    setInfo(data as Info | null);
    const q = supabase.from('vendor_advance_list').select('id, number, paid_on, mode, reference, amount, used, left_over').order('paid_on');
    const { data: a } = poId ? await q.eq('po_id', poId) : await q.eq('jw_challan_id', challanId as string);
    setRows((a as Adv[]) || []);
  }, [poId, challanId]);
  useEffect(() => { load(); }, [load]);

  if (!info) return null;
  async function pay() {
    setMsg(null);
    const { error } = await supabase.rpc('os_vendor_advance', { p: { ...f, amount: Number(f.amount), po_id: poId || null, challan_id: challanId || null } });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) });
    else { setMsg({ tone: 'ok', text: 'Advance recorded. Set it against the bill when the bill comes.' }); setOpen(false); load(); }
  }

  return (
    <Card title="Advance to the vendor">
      <div className="space-y-1 text-sm">
        <div className="flex justify-between"><span className="text-ms-muted">Order value{challanId ? ' with GST' : ''}</span><span>{money(info.with_gst)}</span></div>
        <div className="flex justify-between"><span className="text-ms-muted">Advance paid</span><span className="font-semibold">{money(info.paid)}</span></div>
        {info.suggested > 0 && <div className="flex justify-between"><span className="text-ms-muted">Usual {info.pct}% still to pay</span><span>{money(info.suggested)}</span></div>}
      </div>
      {rows.length > 0 && (
        <ul className="mt-3 divide-y divide-ms-line border-t border-ms-line text-xs">
          {rows.map((r) => (
            <li key={r.id} className="py-1.5">{r.number} · {when(r.paid_on, false)} · {r.mode.toUpperCase()}{r.reference ? ' ' + r.reference : ''} · <b>{money(r.amount)}</b>
              {Number(r.used) > 0 && <span className="text-ms-muted"> · {money(r.used)} set against bills</span>}</li>
          ))}
        </ul>
      )}
      {msg && <div className="mt-2"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {!info.open && <p className="mt-2 text-xs text-ms-muted">An advance can be paid once the order is approved.</p>}
      {info.can_pay && !open && <div className="mt-3"><Button variant="ghost" onClick={() => { setF({ ...f, amount: String(info.suggested || '') }); setOpen(true); }}>Record an advance</Button></div>}
      {open && (
        <div className="mt-3 space-y-2">
          <Field label="Amount (₹)"><Input type="number" value={f.amount} onChange={(e) => setF({ ...f, amount: e.target.value })} /></Field>
          <div className="grid grid-cols-2 gap-2">
            <Field label="Paid on"><Input type="date" value={f.paid_on} onChange={(e) => setF({ ...f, paid_on: e.target.value })} /></Field>
            <Field label="How"><Select value={f.mode} onChange={(e) => setF({ ...f, mode: e.target.value })}>
              <option value="bank">Bank transfer</option><option value="upi">UPI</option><option value="cheque">Cheque</option><option value="cash">Cash</option>
            </Select></Field>
          </div>
          <Field label="UTR, UPI or cheque number"><Input value={f.reference} onChange={(e) => setF({ ...f, reference: e.target.value })} /></Field>
          <Field label="Note"><Input value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} /></Field>
          <div className="flex gap-2"><Button onClick={pay}>Save advance</Button><Button variant="ghost" onClick={() => setOpen(false)}>Cancel</Button></div>
        </div>
      )}
    </Card>
  );
}
