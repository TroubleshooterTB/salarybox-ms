'use client';

// Vendor bills: what was received and still needs a bill, then every bill with its status.
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Notice, PageHeader, Select, Stat, Table } from '@ms/ui/components';
import { FileCheck2, PencilLine, ReceiptText, Wallet } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { money, rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { BILL_KIND, BILL_STATUS, type AcVendor, type Bill, type BillKind, type BillStatus, type ToEnter } from '@/lib/accounts';

type Group = { key: string; vendor_id: string; vendor_name: string; kind: BillKind; lines: ToEnter[] };

export default function BillsPage() {
  const router = useRouter();
  const [toEnter, setToEnter] = useState<ToEnter[]>([]);
  const [bills, setBills] = useState<Bill[]>([]);
  const [vendors, setVendors] = useState<AcVendor[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [status, setStatus] = useState<'open' | BillStatus | 'all'>('open');
  const [pick, setPick] = useState<Record<string, string[]>>({});
  const [other, setOther] = useState('');
  const [msg, setMsg] = useState('');
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const [a, b, c] = await Promise.all([
      supabase.from('bill_to_enter').select('*').order('done_at'),
      supabase.from('vendor_bill_list').select('*').order('created_at', { ascending: false }).limit(300),
      allPages(() => supabase.from('accounts_vendor_list').select('*').order('name').order('id')),
    ]);
    setToEnter((a.data as ToEnter[]) || []); setBills((b.data as Bill[]) || []); setVendors((c.data as AcVendor[]) || []); setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const groups = useMemo(() => {
    const m = new Map<string, Group>();
    for (const r of toEnter) {
      const key = `${r.vendor_id}:${r.kind}`;
      if (!m.has(key)) m.set(key, { key, vendor_id: r.vendor_id, vendor_name: r.vendor_name, kind: r.kind, lines: [] });
      m.get(key)!.lines.push(r);
    }
    return [...m.values()];
  }, [toEnter]);

  const start = async (vendor: string, kind: BillKind, refs: string[]) => {
    setBusy(true); setMsg('');
    const { data, error } = await supabase.rpc('os_bill_create', { p_vendor: vendor, p: { kind, ref_line_ids: refs } });
    setBusy(false);
    if (error) { setMsg(rpcError(error)); return; }
    router.push(`/accounts/bills/${data}`);
  };

  const shown = bills.filter((b) => status === 'all' ? true : status === 'open' ? ['draft', 'to_approve', 'approved', 'part_paid'].includes(b.status) : b.status === status);
  const owed = bills.filter((b) => ['approved', 'part_paid'].includes(b.status));
  const canEdit = bills[0]?.can_edit ?? true;

  return (
    <>
      <PageHeader title="Vendor bills" subtitle="Enter each vendor's bill against what we actually received, so we only pay for what came in good." />
      {msg && <div className="mb-4"><Notice tone="bad">{msg}</Notice></div>}
      <div className="mb-6 grid grid-cols-2 gap-4 md:grid-cols-4">
        <Stat label="Received, no bill yet" value={String(groups.length)} note="vendors" icon={<ReceiptText />} tone={groups.length ? 'accent' : 'neutral'} />
        <Stat label="Being entered" value={String(bills.filter((b) => b.status === 'draft').length)} icon={<PencilLine />} />
        <Stat label="Waiting for approval" value={String(bills.filter((b) => b.status === 'to_approve').length)} icon={<FileCheck2 />} tone="warn" />
        <Stat label="To pay" value={money(owed.reduce((a, b) => a + Number(b.left_to_pay), 0))} note={`${owed.filter((b) => b.overdue).length} overdue`} icon={<Wallet />} tone={owed.some((b) => b.overdue) ? 'bad' : 'neutral'} />
      </div>

      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : (
        <div className="space-y-6">
          <Card title="Received, waiting for the vendor's bill">
            {groups.length === 0 ? <p className="text-sm text-ms-muted">Everything received has a bill.</p> : (
              <div className="space-y-5">
                {groups.map((g) => {
                  const sel = pick[g.key] || g.lines.map((l) => l.ref_line_id);
                  return (
                    <div key={g.key} className="border-t border-ms-line pt-4 first:border-0 first:pt-0">
                      <div className="mb-2 flex flex-wrap items-center justify-between gap-2">
                        <div><span className="font-semibold">{g.vendor_name}</span> <Badge tone="neutral">{BILL_KIND[g.kind]}</Badge></div>
                        {canEdit && <Button size="sm" disabled={busy || sel.length === 0} onClick={() => start(g.vendor_id, g.kind, sel)}>Enter bill for {sel.length} {sel.length === 1 ? 'line' : 'lines'}</Button>}
                      </div>
                      <Table head={['', 'From', 'What', 'To bill', 'Agreed rate', 'Value', 'Received']}>
                        {g.lines.map((l) => (
                          <tr key={l.ref_line_id} className="border-t border-ms-line">
                            <td className="py-1.5 pr-2"><input type="checkbox" checked={sel.includes(l.ref_line_id)} aria-label="Include"
                              onChange={(e) => setPick({ ...pick, [g.key]: e.target.checked ? [...sel, l.ref_line_id] : sel.filter((x) => x !== l.ref_line_id) })} /></td>
                            <td className="py-1.5 pr-3 whitespace-nowrap">{l.doc_number}</td>
                            <td className="py-1.5 pr-3">{l.description}</td>
                            <td className="py-1.5 pr-3 whitespace-nowrap">{l.qty} {l.unit}</td>
                            <td className="py-1.5 pr-3">{l.rate != null ? money(l.rate) : <span className="text-ms-warn">none</span>}</td>
                            <td className="py-1.5 pr-3">{l.rate != null ? money(l.qty * l.rate) : '—'}</td>
                            <td className="py-1.5 whitespace-nowrap">{shortDate(l.done_at?.slice(0, 10))}</td>
                          </tr>
                        ))}
                      </Table>
                    </div>
                  );
                })}
              </div>
            )}
            {canEdit && (
              <div className="mt-5 flex flex-wrap items-end gap-3 border-t border-ms-line pt-4">
                <Field label="Another bill (freight, services, repairs)">
                  <Select value={other} onChange={(e) => setOther(e.target.value)}>
                    <option value="">Pick the vendor…</option>
                    {vendors.map((v) => <option key={v.id} value={v.id}>{v.name}{v.city ? ` · ${v.city}` : ''}</option>)}
                  </Select>
                </Field>
                <Button variant="ghost" disabled={busy || !other} onClick={() => start(other, 'other', [])}>Start bill</Button>
              </div>
            )}
          </Card>

          <Card title="Bills" actions={
            <Select value={status} onChange={(e) => setStatus(e.target.value as typeof status)} aria-label="Show">
              <option value="open">Not paid yet</option>
              {Object.entries(BILL_STATUS).map(([k, v]) => <option key={k} value={k}>{v.label}</option>)}
              <option value="all">All</option>
            </Select>}>
            {shown.length === 0 ? <p className="text-sm text-ms-muted">No bills here.</p> : (
              <Table head={['Vendor', 'Vendor bill', 'Kind', 'Total', 'Left to pay', 'Pay by', 'Status']}>
                {shown.map((b) => (
                  <tr key={b.id} className="border-t border-ms-line">
                    <td className="py-2 pr-3"><Link className="font-medium hover:underline" href={`/accounts/bills/${b.id}`}>{b.vendor_name}</Link>
                      <div className="text-xs text-ms-muted">{b.number || 'not numbered yet'}</div></td>
                    <td className="py-2 pr-3 whitespace-nowrap">{b.vendor_bill_no || '—'}<div className="text-xs text-ms-muted">{shortDate(b.bill_date)}</div></td>
                    <td className="py-2 pr-3">{BILL_KIND[b.kind]}</td>
                    <td className="py-2 pr-3">{money(b.total)}</td>
                    <td className="py-2 pr-3 font-medium">{['approved', 'part_paid'].includes(b.status) ? money(b.left_to_pay) : '—'}</td>
                    <td className={`py-2 pr-3 whitespace-nowrap ${b.overdue ? 'text-ms-bad font-semibold' : ''}`}>{shortDate(b.due_date)}{b.is_msme && <div className="text-xs text-ms-warn">MSME</div>}</td>
                    <td className="py-2"><Badge tone={BILL_STATUS[b.status].tone}>{BILL_STATUS[b.status].label}</Badge>
                      {b.flags.length > 0 && b.status !== 'cancelled' && b.status !== 'paid' && <div className="mt-1 text-xs text-ms-warn">{b.flags.length} to check</div>}</td>
                  </tr>
                ))}
              </Table>
            )}
          </Card>
        </div>
      )}
    </>
  );
}
