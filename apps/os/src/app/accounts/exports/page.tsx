'use client';

// Export orders: what each still needs (proforma, export invoice, shipping bill, bill of lading, payment), and the
// company's export details printed on the documents (IEC, LUT, AD code, SWIFT).
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Stat, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { NEXT_TONE, fx, type ExportProfile, type ExportRow } from '@/lib/exports';

const TABS = [['open', 'Open'], ['ship', 'Shipping papers due'], ['pay', 'Waiting for payment'], ['done', 'Done']] as const;

export default function ExportsPage() {
  const [rows, setRows] = useState<ExportRow[] | null>(null);
  const [tab, setTab] = useState<(typeof TABS)[number][0]>('open');
  const [prof, setProf] = useState<ExportProfile>({});
  const [canEdit, setCanEdit] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const [a, b, c] = await Promise.all([
      supabase.from('export_list').select('*').order('updated_at', { ascending: false }),
      supabase.from('os_settings').select('value').eq('key', 'export.profile').maybeSingle(),
      supabase.rpc('os_accounts_staff'),
    ]);
    setRows(a.error ? [] : (a.data as ExportRow[]) || []);
    setProf((b.data?.value as ExportProfile) || {});
    setCanEdit(!!c.data);
  }, []);
  useEffect(() => { load(); }, [load]);

  if (rows === null) return <p className="text-sm text-ms-muted">Loading…</p>;
  const shipDue = (r: ExportRow) => ['Record the shipping bill', 'Record the bill of lading'].includes(r.next_step);
  const shown = rows.filter((r) => tab === 'open' ? !['Done', 'Cancelled'].includes(r.next_step)
    : tab === 'ship' ? shipDue(r) : tab === 'pay' ? r.next_step === 'Waiting for payment' : r.next_step === 'Done');
  const save = async () => {
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc('os_export_profile_save', { p: prof });
    setBusy(false);
    setMsg(error ? { tone: 'bad', text: rpcError(error) } : { tone: 'ok', text: 'Export settings saved.' });
    if (!error) load();
  };
  const missing = !prof.iec || !prof.lut_arn;

  return (
    <>
      <PageHeader title="Exports" subtitle="Orders going abroad and the papers each one still needs. Open an order to fill in its export details." />
      {missing && <div className="mb-4"><Notice tone="bad">Add the Import Export Code (IEC) and the LUT reference below. Export invoices cannot be issued without them.</Notice></div>}
      <div className="mb-6 grid gap-4 sm:grid-cols-4">
        <Stat label="Open" value={rows.filter((r) => !['Done', 'Cancelled'].includes(r.next_step)).length} />
        <Stat label="Proforma to send" value={rows.filter((r) => r.next_step === 'Send the proforma').length} />
        <Stat label="Shipping papers due" value={rows.filter(shipDue).length}
          note={rows.some((r) => r.sb_late) ? <span className="text-ms-bad">{rows.filter((r) => r.sb_late).length} past 60 days</span> : undefined} />
        <Stat label="Waiting for payment" value={rows.filter((r) => r.next_step === 'Waiting for payment').length} />
      </div>
      <div className="mb-4 flex flex-wrap gap-2">
        {TABS.map(([k, l]) => <Button key={k} size="sm" variant={tab === k ? 'primary' : 'ghost'} onClick={() => setTab(k)}>{l}</Button>)}
      </div>
      <Card>
        {shown.length === 0 ? <p className="text-sm text-ms-muted">{rows.length === 0 ? 'No export orders yet. Open an order and choose “Export order” to start.' : 'Nothing here.'}</p> : (
          <Table head={['Order', 'Buyer', 'Terms', 'Proforma', 'Export invoice', 'Shipping', 'Next step']}>
            {shown.map((r) => (
              <tr key={r.order_id} className="border-t border-ms-line align-top">
                <td className="py-2 pr-3"><Link className="font-medium underline" href={`/orders/${r.order_id}/export`}>{r.order_number}</Link>
                  <div className="text-xs text-ms-muted">{r.salesperson_name}</div></td>
                <td className="py-2 pr-3">{r.buyer_name}<div className="text-xs text-ms-muted">{r.buyer_country}{r.port_of_discharge && ` · ${r.port_of_discharge}`}</div></td>
                <td className="py-2 pr-3 whitespace-nowrap">{r.currency} · {r.incoterm}<div className="text-xs text-ms-muted">{r.lut ? 'Under LUT' : 'IGST paid'}</div></td>
                <td className="py-2 pr-3 whitespace-nowrap">{r.proforma_number ? <>{r.proforma_number}<div className="text-xs text-ms-muted">{r.proforma_total != null && fx(r.proforma_total, r.currency)}</div></> : '—'}</td>
                <td className="py-2 pr-3 whitespace-nowrap">{r.invoice_id ? <><Link className="underline" href={`/accounts/invoices/${r.invoice_id}`}>{r.invoice_number || 'Draft'}</Link>
                  <div className="text-xs text-ms-muted">{r.invoice_total != null && money(r.invoice_total)}{r.invoice_date && ` · ${shortDate(r.invoice_date)}`}</div></> : '—'}</td>
                <td className="py-2 pr-3 text-xs">{r.shipping_bill_no ? <>Shipping bill {r.shipping_bill_no}</> : <span className="text-ms-muted">No shipping bill</span>}
                  {r.bl_no && <div>Bill of lading {r.bl_no}</div>}{r.container_no && <div className="text-ms-muted">{r.container_no}</div>}</td>
                <td className="py-2"><Badge tone={NEXT_TONE[r.next_step] || 'neutral'}>{r.next_step}</Badge>
                  {r.next_step === 'Waiting for payment' && r.balance != null && <div className="mt-1 text-xs text-ms-muted">{money(r.balance)} to receive</div>}
                  {r.sb_late && <div className="mt-1 text-xs text-ms-bad">Over 60 days since the invoice</div>}</td>
              </tr>
            ))}
          </Table>
        )}
      </Card>

      <div className="mt-6 max-w-3xl">
        <Card title="Export settings" actions={canEdit && <Button size="sm" disabled={busy} onClick={save}>Save</Button>}>
          {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
          <p className="mb-3 text-sm text-ms-muted">Printed on every proforma, export invoice and packing list.</p>
          <div className="grid gap-3 sm:grid-cols-2">
            <Field label="Import Export Code (IEC)" hint="10 letters and digits, from the DGFT certificate.">
              <Input disabled={!canEdit} className="font-mono" maxLength={10} value={prof.iec || ''} onChange={(e) => setProf({ ...prof, iec: e.target.value.toUpperCase() })} /></Field>
            <Field label="LUT reference (ARN)" hint="From the GST portal; renewed every financial year.">
              <Input disabled={!canEdit} className="font-mono" value={prof.lut_arn || ''} onChange={(e) => setProf({ ...prof, lut_arn: e.target.value.toUpperCase() })} /></Field>
            <Field label="LUT valid till"><Input disabled={!canEdit} placeholder="e.g. 31 Mar 2027" value={prof.lut_valid_till || ''} onChange={(e) => setProf({ ...prof, lut_valid_till: e.target.value })} /></Field>
            <Field label="AD code" hint="Bank’s authorised dealer code, for the shipping bill."><Input disabled={!canEdit} value={prof.ad_code || ''} onChange={(e) => setProf({ ...prof, ad_code: e.target.value })} /></Field>
            <Field label="Bank SWIFT code" hint="For payments from abroad."><Input disabled={!canEdit} className="font-mono" value={prof.swift || ''} onChange={(e) => setProf({ ...prof, swift: e.target.value.toUpperCase() })} /></Field>
            <Field label="Usual port of loading"><Input disabled={!canEdit} value={prof.port_of_loading || ''} onChange={(e) => setProf({ ...prof, port_of_loading: e.target.value })} /></Field>
          </div>
        </Card>
      </div>
    </>
  );
}
