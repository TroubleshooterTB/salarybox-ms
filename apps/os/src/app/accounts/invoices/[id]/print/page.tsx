'use client';

// Printed GST tax invoice (A4; use the browser's "Save as PDF"). Company details come from Studio → Sales settings.
import { useParams } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import InvoiceSheet from '@/components/dispatch/InvoiceSheet';
import { loadCompany, type CompanyProfile, type Invoice, type InvoiceLine } from '@/lib/dispatch';
import type { ExportView } from '@/lib/exports';
import { ExportFrame, ExportInvoiceBody } from '@/components/exports/ExportSheet';

export default function InvoicePrint() {
  const { id } = useParams<{ id: string }>();
  const [inv, setInv] = useState<Invoice | null>(null);
  const [lines, setLines] = useState<InvoiceLine[]>([]);
  const [co, setCo] = useState<CompanyProfile | null>(null);
  const [loaded, setLoaded] = useState(false);
  const [exp, setExp] = useState<ExportView | null>(null);
  useEffect(() => {
    Promise.all([
      supabase.from('invoice_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('invoice_line_list').select('*').eq('invoice_id', id).order('sort'),
      loadCompany(),
    ]).then(async ([a, b, c]) => {
      const v = a.data as Invoice | null;
      if (v?.kind === 'export_invoice') {
        const { data } = await supabase.rpc('os_export_view', { p_order: v.order_id });
        setExp((data as ExportView) || null);
      }
      setInv(v); setLines((b.data as InvoiceLine[]) || []); setCo(c); setLoaded(true);
    });
  }, [id]);

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!inv) return <p className="text-sm text-ms-muted">Invoice not found.</p>;
  const draft = inv.status === 'draft';
  const toolbar = (
    <div className="no-print mb-4 flex items-center justify-between gap-3">
      <p className="text-sm text-ms-muted">{draft ? 'Draft preview: issue the invoice to give it a number.' : 'Use “Save as PDF” in the print window.'}</p>
      <Button variant="accent" onClick={() => window.print()}>Print / Save PDF</Button>
    </div>
  );
  if (inv.kind === 'export_invoice' && exp?.details) {
    const d = exp.details;
    return (
      <ExportFrame d={d} co={co} prof={exp.profile} orderNumber={inv.order_number} toolbar={toolbar}
        head={{ title: 'EXPORT INVOICE', subtitle: 'Commercial invoice · original', number: inv.number, date: inv.invoice_date, draft,
          extra: d.proforma_number ? [['Proforma', d.proforma_number]] : undefined }}>
        <ExportInvoiceBody d={d} lines={lines} cur={inv.currency || d.currency} rate={Number(inv.fx_rate || d.fx_rate || 1)}
          foreignTotal={Number(inv.foreign_total || 0)} total={Number(inv.total)} taxable={Number(inv.taxable)} igst={Number(inv.igst)}
          lut={!!inv.lut} co={co} prof={exp.profile} />
      </ExportFrame>
    );
  }
  return (
    <InvoiceSheet inv={inv} lines={lines} co={co} toolbar={
      <div className="no-print mb-4 flex items-center justify-between gap-3">
        <p className="text-sm text-ms-muted">{draft ? 'Draft preview: issue the invoice to give it a number.' : 'Use “Save as PDF” in the print window.'}</p>
        <Button variant="accent" onClick={() => window.print()}>Print / Save PDF</Button>
      </div>
    } />
  );
}
