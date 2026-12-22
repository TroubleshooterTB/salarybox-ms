'use client';

// One vendor's statement: bills we owe, payments and debit notes, with a running balance; and their TDS setting.
import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { download, type AcVendor } from '@/lib/accounts';

interface Entry { vendor_id: string; on_date: string; kind: string; number: string; ref: string | null; debit: number; credit: number; ref_id: string }
const SECTIONS = [
  { code: '194C', label: '194C · contractors and outside work (1% person, 2% company)' },
  { code: '194J', label: '194J · professional or technical fees (10%, 2% technical)' },
  { code: '194I', label: '194I · rent (10% building, 2% machines)' },
  { code: '194Q', label: '194Q · buying goods over ₹50 lakh a year (0.1%)' },
  { code: '194H', label: '194H · commission (2%)' },
];

export default function VendorStatement() {
  const { id } = useParams<{ id: string }>();
  const [v, setV] = useState<AcVendor | null>(null);
  const [rows, setRows] = useState<Entry[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [tds, setTds] = useState({ section: '', rate: '' });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const [a, b] = await Promise.all([
      supabase.from('accounts_vendor_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('vendor_ledger_list').select('*').eq('vendor_id', id).order('on_date'),
    ]);
    const x = a.data as AcVendor | null;
    setV(x); setRows((b.data as Entry[]) || []); setLoaded(true);
    if (x) setTds({ section: x.tds_section || '', rate: x.tds_rate ? String(x.tds_rate) : '' });
  }, [id]);
  useEffect(() => { load(); }, [load]);

  const saveTds = async () => {
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc('os_vendor_tds_save', { p_vendor: id, p_section: tds.section, p_rate: !tds.section || tds.rate === '' ? null : Number(tds.rate) });
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: 'Saved. New bills from this vendor will hold back this tax.' }); load();
  };

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!v) return <Notice tone="bad">Vendor not found.</Notice>;

  let bal = 0;
  const withBal = rows.map((r) => { bal += Number(r.credit) - Number(r.debit); return { ...r, bal }; });
  const billed = rows.reduce((a, r) => a + Number(r.credit), 0);
  const paid = rows.filter((r) => r.kind === 'Payment').reduce((a, r) => a + Number(r.debit), 0);
  const csv = () => download(`${v.name} statement.csv`, ['Date,Type,Number,Reference,We paid / took off,Billed,Balance we owe',
    ...withBal.map((r) => [r.on_date, r.kind, r.number, `"${(r.ref || '').replace(/"/g, '""')}"`, r.debit, r.credit, r.bal].join(','))].join('\n'), 'text/csv');

  return (
    <>
      <PageHeader title={v.name} subtitle="Everything billed by this vendor and everything we paid or took off, with what we still owe."
        actions={<Link href="/accounts/vendors" className="text-sm font-semibold hover:underline">← Vendors</Link>} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-4 flex flex-wrap gap-2 text-sm">
        {v.gstin && <Badge tone="neutral">GSTIN {v.gstin}</Badge>}
        {v.pan && <Badge tone="neutral">PAN {v.pan}</Badge>}
        {v.is_msme && <Badge tone="warn">Small business (MSME): pay within 45 days</Badge>}
      </div>
      <div className="mb-6 grid grid-cols-2 gap-4 md:grid-cols-3">
        <Stat label="Billed" value={money(billed)} />
        <Stat label="Paid" value={money(paid)} />
        <Stat label="We owe now" value={money(bal)} />
      </div>
      <div className="grid gap-4 lg:grid-cols-3">
        <Card title="Statement" className="lg:col-span-2" actions={rows.length > 0 ? <Button size="sm" variant="ghost" onClick={csv}>Download</Button> : undefined}>
          {rows.length === 0 ? <p className="text-sm text-ms-muted">No approved bills or payments yet.</p> : (
            <Table head={['Date', 'What', 'Reference', 'Paid / taken off', 'Billed', 'We owe']}>
              {withBal.map((r) => (
                <tr key={r.kind + r.ref_id} className="border-t border-ms-line">
                  <td className="py-2 pr-3 whitespace-nowrap">{shortDate(r.on_date)}</td>
                  <td className="py-2 pr-3">{r.kind === 'Bill' ? <Link className="hover:underline" href={`/accounts/bills/${r.ref_id}`}>{r.kind} {r.number}</Link> : `${r.kind} ${r.number}`}</td>
                  <td className="py-2 pr-3 text-xs">{r.ref}</td>
                  <td className="py-2 pr-3">{Number(r.debit) ? money(r.debit) : ''}</td>
                  <td className="py-2 pr-3">{Number(r.credit) ? money(r.credit) : ''}</td>
                  <td className="py-2 font-medium">{money(r.bal)}</td>
                </tr>
              ))}
            </Table>
          )}
        </Card>
        <Card title="Tax held back (TDS)">
          <p className="mb-3 text-sm text-ms-muted">Taken off the vendor's bill before GST and paid to the government. Ask the CA if unsure.</p>
          <div className="space-y-3">
            <Field label="Section"><Select value={tds.section} onChange={(e) => setTds({ ...tds, section: e.target.value })}>
              <option value="">No TDS</option>{SECTIONS.map((s) => <option key={s.code} value={s.code}>{s.label}</option>)}</Select></Field>
            <Field label="Rate %"><Input inputMode="decimal" value={tds.rate} disabled={!tds.section} onChange={(e) => setTds({ ...tds, rate: e.target.value })} /></Field>
            <Button disabled={busy} onClick={saveTds}>Save</Button>
          </div>
        </Card>
      </div>
    </>
  );
}
