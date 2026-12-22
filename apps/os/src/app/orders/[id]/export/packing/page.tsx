'use client';

// Printed packing list for an export order: every box with its size, volume and weights (A4; "Save as PDF").
import { useParams } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { loadCompany, type CompanyProfile } from '@/lib/dispatch';
import type { ExportView, Packing } from '@/lib/exports';
import { ExportFrame, PackingBody } from '@/components/exports/ExportSheet';

export default function PackingPrint() {
  const { id } = useParams<{ id: string }>();
  const [v, setV] = useState<ExportView | null>(null);
  const [pack, setPack] = useState<Packing | null>(null);
  const [co, setCo] = useState<CompanyProfile | null>(null);
  const [err, setErr] = useState<string | null>(null);
  useEffect(() => {
    Promise.all([supabase.rpc('os_export_view', { p_order: id }), supabase.rpc('os_export_packing', { p_order: id }), loadCompany()]).then(([a, b, c]) => {
      if (a.error || b.error) setErr(rpcError((a.error || b.error)!)); else { setV(a.data as ExportView); setPack(b.data as Packing); }
      setCo(c);
    });
  }, [id]);
  if (err) return <p className="text-sm text-ms-muted">{err}</p>;
  if (!v || !pack) return <p className="text-sm text-ms-muted">Loading…</p>;
  const d = v.details;
  if (!d) return <p className="text-sm text-ms-muted">This is not an export order.</p>;
  if (pack.boxes.length === 0) return <p className="text-sm text-ms-muted">Nothing is packed yet.</p>;
  return (
    <ExportFrame d={d} co={co} prof={v.profile} orderNumber={v.order.number}
      head={{ title: 'PACKING LIST', number: v.invoice?.number || d.proforma_number, date: v.invoice?.invoice_date || d.proforma_date }}
      toolbar={<div className="no-print mb-4 flex items-center justify-between gap-3">
        <p className="text-sm text-ms-muted">Use “Save as PDF” in the print window.</p>
        <Button variant="accent" onClick={() => window.print()}>Print / Save PDF</Button>
      </div>}>
      <PackingBody d={d} pack={pack} />
    </ExportFrame>
  );
}
