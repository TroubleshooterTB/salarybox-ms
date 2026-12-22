'use client';

// Printed proforma invoice in the buyer's currency (A4; use the browser's "Save as PDF").
import { useParams } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { loadCompany, type CompanyProfile } from '@/lib/dispatch';
import type { ExportView } from '@/lib/exports';
import { ExportFrame, ProformaBody } from '@/components/exports/ExportSheet';

export default function ProformaPrint() {
  const { id } = useParams<{ id: string }>();
  const [v, setV] = useState<ExportView | null>(null);
  const [co, setCo] = useState<CompanyProfile | null>(null);
  const [err, setErr] = useState<string | null>(null);
  useEffect(() => {
    Promise.all([supabase.rpc('os_export_view', { p_order: id }), loadCompany()]).then(([a, c]) => {
      if (a.error) setErr(rpcError(a.error)); else setV(a.data as ExportView);
      setCo(c);
    });
  }, [id]);
  if (err) return <p className="text-sm text-ms-muted">{err}</p>;
  if (!v) return <p className="text-sm text-ms-muted">Loading…</p>;
  const d = v.details;
  if (!d || !v.can.money) return <p className="text-sm text-ms-muted">No proforma for this order.</p>;
  return (
    <ExportFrame d={d} co={co} prof={v.profile} orderNumber={v.order.number}
      head={{ title: 'PROFORMA INVOICE', subtitle: d.proforma_revision > 0 ? `Revision ${d.proforma_revision}` : undefined,
        number: d.proforma_number, date: d.proforma_date, draft: !d.proforma_number }}
      toolbar={<div className="no-print mb-4 flex items-center justify-between gap-3">
        <p className="text-sm text-ms-muted">{d.proforma_number ? 'Use “Save as PDF” in the print window, then send it to the buyer.' : 'Draft preview: issue the proforma on the export page to give it a number.'}</p>
        <Button variant="accent" onClick={() => window.print()}>Print / Save PDF</Button>
      </div>}>
      <ProformaBody d={d} lines={v.lines} co={co} prof={v.profile} />
    </ExportFrame>
  );
}
