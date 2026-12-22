'use client';

// Account (owners only): what you owe us and what we owe you: invoices, payments, credit notes, fees, royalty and
// incentives, with the credit left and anything overdue.
import { useEffect, useState } from 'react';
import { Card, Notice, PageHeader, Stat, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, moneyShort, rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { LEDGER_LABEL, type Exposure } from '@/lib/partners';

interface Row { date: string; kind: string; ref: string | null; description: string; amount: number; due_date: string | null }

export default function AccountPage() {
  const [s, setS] = useState<{ opening: number; rows: Row[]; exposure: Exposure } | null>(null);
  const [err, setErr] = useState('');
  useEffect(() => {
    supabase.rpc('os_partner_statement', {}).then(({ data, error }) => { if (error) setErr(rpcError(error)); else setS(data); });
  }, []);
  if (err) return <Notice tone="bad">{err}</Notice>;
  if (!s) return <p className="text-sm text-ms-muted">Loading…</p>;
  const ex = s.exposure;
  let run = s.opening;
  return (
    <>
      <PageHeader title="Account" subtitle="Plus means you owe us, minus means we owe you. Security deposits are listed but kept out of the balance." />
      {ex.overdue > 0 && <div className="mb-4"><Notice tone="bad">{money(ex.overdue)} is past its due date. New orders wait until it is paid.</Notice></div>}
      <div className="mb-5 grid grid-cols-2 gap-3 sm:grid-cols-4">
        <Stat label="Balance" value={moneyShort(ex.balance)} />
        <Stat label="Overdue" value={moneyShort(ex.overdue)} />
        <Stat label="Credit left" value={ex.limit > 0 ? moneyShort(ex.available) : '—'} note={ex.limit > 0 ? `of ${moneyShort(ex.limit)} · ${ex.credit_days} days` : 'pay before dispatch'} />
        <Stat label="Security deposit with us" value={moneyShort(ex.deposit)} />
      </div>
      <Card title="Statement (last 12 months)">
        <Table head={['Date', 'Entry', 'Reference', 'Amount', 'Balance']}>
          <tr className="border-t border-ms-line text-ms-muted"><td className="py-2 pr-3" colSpan={4}>Opening balance</td><td className="py-2 pr-3">{money(s.opening)}</td></tr>
          {s.rows.map((r, i) => {
            const dep = r.kind === 'deposit_in' || r.kind === 'deposit_refund';
            if (!dep) run += Number(r.amount);
            return (
              <tr key={i} className="border-t border-ms-line">
                <td className="py-2 pr-3 text-xs">{shortDate(r.date)}</td>
                <td className="py-2 pr-3">{LEDGER_LABEL[r.kind] || r.kind}<div className="text-xs text-ms-muted">{r.description}</div></td>
                <td className="py-2 pr-3 text-xs">{r.ref || '—'}{r.due_date && <div className="text-ms-muted">due {shortDate(r.due_date)}</div>}</td>
                <td className={`py-2 pr-3 ${Number(r.amount) < 0 ? 'text-ms-ok' : ''}`}>{money(r.amount)}</td>
                <td className="py-2 pr-3">{dep ? '—' : money(run)}</td>
              </tr>
            );
          })}
        </Table>
      </Card>
    </>
  );
}
