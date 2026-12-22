'use client';

// On an approved vendor bill: advances paid to this vendor that are not used up yet, to set against this bill.
import { useCallback, useEffect, useState } from 'react';
import { Button, Card, Input, Notice } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError, when } from '@/lib/sales';

interface Adv { id: string; number: string | null; paid_on: string; amount: number; left_over: number; po_number: string | null; challan_number: string | null; suggested_bill_id: string | null }

export default function BillAdvances({ billId, vendorId, leftToPay, onDone }: { billId: string; vendorId: string; leftToPay: number; onDone: () => void }) {
  const [rows, setRows] = useState<Adv[]>([]);
  const [amt, setAmt] = useState<Record<string, string>>({});
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const { data } = await supabase.from('vendor_advance_list').select('id, number, paid_on, amount, left_over, po_number, challan_number, suggested_bill_id')
      .eq('vendor_id', vendorId).eq('status', 'done').gt('left_over', 0).order('paid_on');
    const r = (data as Adv[]) || [];
    setRows(r.sort((a, b) => Number(b.suggested_bill_id === billId) - Number(a.suggested_bill_id === billId)));
  }, [vendorId, billId]);
  useEffect(() => { load(); }, [load]);
  if (rows.length === 0 || leftToPay <= 0) return null;
  return (
    <Card title="Advances to set against this bill">
      <ul className="divide-y divide-ms-line text-sm">
        {rows.map((r) => {
          const def = String(Math.min(Number(r.left_over), leftToPay));
          return (
            <li key={r.id} className="flex flex-wrap items-center gap-2 py-2">
              <div className="min-w-0 flex-1">
                <b>{r.number}</b> · {when(r.paid_on, false)} · {money(r.left_over)} left of {money(r.amount)}
                <div className="text-xs text-ms-muted">For {r.po_number ? 'purchase order ' + r.po_number : 'job work order ' + (r.challan_number || '')}
                  {r.suggested_bill_id === billId ? ' · this bill is for that order' : ''}</div>
              </div>
              <Input className="w-28" type="number" value={amt[r.id] ?? def} onChange={(e) => setAmt({ ...amt, [r.id]: e.target.value })} />
              <Button size="sm" onClick={async () => {
                setMsg(null);
                const { error } = await supabase.rpc('os_vendor_advance_apply', { p_payment: r.id, p_bill: billId, p_amount: Number(amt[r.id] ?? def) });
                if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: 'Advance set against the bill.' }); load(); onDone(); }
              }}>Use</Button>
            </li>
          );
        })}
      </ul>
      {msg && <div className="mt-2"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
    </Card>
  );
}
