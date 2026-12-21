'use client';

// Printed GST tax invoice (A4; use the browser's "Save as PDF"). Company details come from Studio → Sales settings.
import { useParams } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import InvoiceSheet from '@/components/dispatch/InvoiceSheet';
import { loadCompany, type CompanyProfile, type Invoice, type InvoiceLine } from '@/lib/dispatch';

export default function InvoicePrint() {
  const { id } = useParams<{ id: string }>();
  const [inv, setInv] = useState<Invoice | null>(null);
  const [lines, setLines] = useState<InvoiceLine[]>([]);
  const [co, setCo] = useState<CompanyProfile | null>(null);
  const [loaded, setLoaded] = useState(false);
  useEffect(() => {
    Promise.all([
      supabase.from('invoice_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('invoice_line_list').select('*').eq('invoice_id', id).order('sort'),
      loadCompany(),
    ]).then(([a, b, c]) => { setInv(a.data as Invoice | null); setLines((b.data as InvoiceLine[]) || []); setCo(c); setLoaded(true); });
  }, [id]);

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!inv) return <p className="text-sm text-ms-muted">Invoice not found.</p>;
  const draft = inv.status === 'draft';
  return (
    <InvoiceSheet inv={inv} lines={lines} co={co} toolbar={
      <div className="no-print mb-4 flex items-center justify-between gap-3">
        <p className="text-sm text-ms-muted">{draft ? 'Draft preview: issue the invoice to give it a number.' : 'Use “Save as PDF” in the print window.'}</p>
        <Button variant="accent" onClick={() => window.print()}>Print / Save PDF</Button>
      </div>
    } />
  );
}
