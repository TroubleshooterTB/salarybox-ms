'use client';

// The monthly pack for the CA: one Excel file with a sheet for each register (sales, GST summary, purchases, TDS…).
import { useEffect, useState } from 'react';
import * as XLSX from 'xlsx';
import { Button, Card, Field, Input, Notice, PageHeader, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';
import { count } from '@/lib/dispatch';

type Row = Record<string, unknown>;
type Pack = Record<string, Row[] | string>;

const SHEETS: { key: string; title: string; about: string }[] = [
  { key: 'sales', title: 'Sales', about: 'Every GST tax invoice raised' },
  { key: 'gst_summary', title: 'GST summary', about: 'Business (B2B) and consumer (B2C) totals, for GSTR-1' },
  { key: 'hsn', title: 'HSN summary', about: 'Totals by HSN code' },
  { key: 'receipts', title: 'Receipts', about: 'Money received from customers' },
  { key: 'credit_notes', title: 'Credit notes', about: 'Corrections to customer invoices, and refunds' },
  { key: 'purchases', title: 'Purchases', about: 'Vendor bills with input GST' },
  { key: 'debit_notes', title: 'Debit notes', about: 'Corrections to vendor bills' },
  { key: 'payments', title: 'Payments', about: 'Money paid to vendors' },
  { key: 'tds', title: 'TDS', about: 'Tax held back from vendors, by section' },
  { key: 'to_receive', title: 'To receive', about: 'Customer balances at month end' },
  { key: 'to_pay', title: 'To pay', about: 'Vendor balances at month end' },
];

const lastMonth = () => { const d = new Date(); d.setDate(1); d.setMonth(d.getMonth() - 1); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`; };
const sumOf = (rows: Row[] | undefined, col: string) => (rows || []).reduce((a, r) => a + (Number(r[col]) || 0), 0);

export default function CaPack() {
  const [month, setMonth] = useState(lastMonth());
  const [pack, setPack] = useState<Pack | null>(null);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState('');

  useEffect(() => {
    setBusy(true); setMsg(''); setPack(null);
    supabase.rpc('os_ca_pack', { p_month: `${month}-01` }).then(({ data, error }) => {
      setBusy(false);
      if (error) { setMsg(rpcError(error)); return; }
      setPack(data as Pack);
    });
  }, [month]);

  const rows = (k: string) => (pack?.[k] as Row[] | undefined) || [];
  const save = () => {
    if (!pack) return;
    const wb = XLSX.utils.book_new();
    for (const s of SHEETS) {
      const r = rows(s.key);
      const ws = r.length ? XLSX.utils.json_to_sheet(r) : XLSX.utils.aoa_to_sheet([['Nothing this month']]);
      XLSX.utils.book_append_sheet(wb, ws, s.title);
    }
    XLSX.writeFile(wb, `CA pack ${month}.xlsx`);
  };

  return (
    <>
      <PageHeader title="Monthly pack for the CA" subtitle="Everything the CA needs for GST returns and the books, for one month, in one Excel file." />
      {msg && <div className="mb-4"><Notice tone="bad">{msg}</Notice></div>}
      <Card>
        <div className="flex flex-wrap items-end gap-3">
          <Field label="Month"><Input type="month" value={month} onChange={(e) => setMonth(e.target.value)} /></Field>
          <Button disabled={busy || !pack} onClick={save}>Download Excel</Button>
          <span className="text-xs text-ms-muted">Accounts is reminded on the 3rd of each month. Emailing it to the CA comes once an email service is set up.</span>
        </div>
      </Card>
      {busy && <p className="mt-4 text-sm text-ms-muted">Loading…</p>}
      {pack && (
        <>
          <div className="my-6 grid grid-cols-2 gap-4 md:grid-cols-4">
            <Stat label="Sales" value={money(sumOf(rows('sales'), 'Total'))} note={count(rows('sales').length, 'invoice', 'invoices')} />
            <Stat label="Received" value={money(sumOf(rows('receipts'), 'Amount'))} />
            <Stat label="Purchases" value={money(sumOf(rows('purchases'), 'Total'))} note={count(rows('purchases').length, 'bill', 'bills')} />
            <Stat label="Paid to vendors" value={money(sumOf(rows('payments'), 'Amount'))} />
          </div>
          <Card title="What is in the file">
            <ul className="divide-y divide-ms-line text-sm">
              {SHEETS.map((s) => (
                <li key={s.key} className="flex justify-between gap-3 py-2">
                  <span><span className="font-medium">{s.title}</span> <span className="text-ms-muted">· {s.about}</span></span>
                  <span className="text-ms-muted">{count(rows(s.key).length, 'row', 'rows')}</span>
                </li>
              ))}
            </ul>
          </Card>
        </>
      )}
    </>
  );
}
