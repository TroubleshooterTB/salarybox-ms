'use client';

// On an order: the architect or designer who referred it and their fee (a % of the order before GST, or a fixed
// amount). The fee falls due once the customer has paid in full.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';

interface A { architect_id: string | null; architect: string | null; fee_pct: number | null; fee_amount: number | null; fee: number; fee_due: boolean; choices: { id: string; name: string; city: string | null }[] }

export default function OrderArchitectPanel({ orderId }: { orderId: string }) {
  const [a, setA] = useState<A | null>(null);
  const [edit, setEdit] = useState(false);
  const [f, setF] = useState({ id: '', pct: '', amount: '' });
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('os_order_architect', { p_order: orderId });
    if (!error) { const v = data as A; setA(v); setF({ id: v.architect_id || '', pct: v.fee_pct != null ? String(v.fee_pct) : '', amount: v.fee_amount != null ? String(v.fee_amount) : '' }); }
  }, [orderId]);
  useEffect(() => { load(); }, [load]);
  if (!a || (!a.architect_id && a.choices.length === 0)) return null;
  const save = async () => {
    setErr('');
    const { error } = await supabase.rpc('os_order_architect_fee', { p_order: orderId, p_architect: f.id || null,
      p_pct: f.pct === '' ? null : Number(f.pct), p_amount: f.amount === '' ? null : Number(f.amount) });
    if (error) setErr(rpcError(error)); else { setEdit(false); load(); }
  };
  return (
    <Card title="Collaborator (architect, ID, PMC…)">
      {a.architect_id ? (
        <div className="text-sm">
          <div className="font-semibold">{a.architect}</div>
          <div>Collaboration {money(a.fee)}{a.fee_amount == null && a.fee_pct != null && ` (${a.fee_pct}% before GST)`} {a.fee_due ? <Badge tone="ok">due</Badge> : <Badge tone="neutral">after full payment</Badge>}</div>
        </div>
      ) : <p className="text-sm text-ms-muted">No architect on this order.</p>}
      {edit ? (
        <div className="mt-3 space-y-2">
          <Field label="Collaborator">
            <Select value={f.id} onChange={(e) => setF({ ...f, id: e.target.value })}>
              <option value="">None</option>
              {a.choices.map((c) => <option key={c.id} value={c.id}>{c.name}{c.city ? `, ${c.city}` : ''}</option>)}
            </Select>
          </Field>
          <Field label="Collaboration %"><Input value={f.pct} onChange={(e) => setF({ ...f, pct: e.target.value })} /></Field>
          <Field label="Or a fixed amount (₹)" hint="Used instead of the % when filled"><Input value={f.amount} onChange={(e) => setF({ ...f, amount: e.target.value })} /></Field>
          {err && <Notice tone="bad">{err}</Notice>}
          <div className="flex gap-2"><Button size="sm" onClick={save}>Save</Button><Button size="sm" variant="ghost" onClick={() => setEdit(false)}>Cancel</Button></div>
        </div>
      ) : !a.fee_due && <div className="mt-3"><Button size="sm" variant="ghost" onClick={() => setEdit(true)}>{a.architect_id ? 'Change' : 'Add collaborator'}</Button></div>}
    </Card>
  );
}
