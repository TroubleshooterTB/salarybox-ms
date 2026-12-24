'use client';

// Printed GST tax invoice for a repair charge (A4; use "Save as PDF"). Same layout and number series as product invoices.
import { useParams } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import InvoiceSheet from '@/components/dispatch/InvoiceSheet';
import { loadCompany, type CompanyProfile, type Invoice, type InvoiceLine } from '@/lib/dispatch';

interface ServiceInvoice {
  id: string; number: string; ticket_id: string; ticket_number: string | null; order_id: string | null; order_number: string | null;
  status: 'issued' | 'cancelled'; invoice_date: string; bill_to_name: string; bill_to_address: string | null; bill_to_gstin: string | null;
  ship_to_address: string | null; pos_state_code: string; inter_state: boolean; taxable: number; cgst: number; sgst: number; igst: number;
  round_off: number; total: number; paid: number; cancel_reason: string | null; issued_at: string;
  lines: Omit<InvoiceLine, 'id' | 'invoice_id' | 'sort'>[];
}

function asInvoice(s: ServiceInvoice): { inv: Invoice; lines: InvoiceLine[] } {
  const inv: Invoice = {
    id: s.id, number: s.number, kind: 'tax_invoice', status: s.status, order_id: s.order_id || '', order_number: s.order_number,
    salesperson_id: null, salesperson_name: null, invoice_date: s.invoice_date, bill_to_name: s.bill_to_name, bill_to_address: s.bill_to_address,
    bill_to_gstin: s.bill_to_gstin, ship_to_address: s.ship_to_address, pos_state_code: s.pos_state_code, inter_state: s.inter_state,
    taxable: s.taxable, cgst: s.cgst, sgst: s.sgst, igst: s.igst, round_off: s.round_off, total: s.total,
    advance_adjusted: s.paid, balance_payable: Math.max(0, Number(s.total) - Number(s.paid)), storage_days: 0, eway_bill: null, irn: null,
    note: `Repair and service work${s.ticket_number ? ` under ticket ${s.ticket_number}` : ''}.`, issued_at: s.issued_at, issued_by_name: null,
    cancelled_at: null, cancel_reason: s.cancel_reason, created_at: s.issued_at, payments: [], brand_code: null, can_edit: false,
  };
  return { inv, lines: s.lines.map((l, i) => ({ ...l, id: `${s.id}-${i}`, invoice_id: s.id, sort: i + 1 })) };
}

export default function ServiceInvoicePrint() {
  const { id } = useParams<{ id: string }>();
  const [s, setS] = useState<ServiceInvoice | null>(null);
  const [co, setCo] = useState<CompanyProfile | null>(null);
  const [loaded, setLoaded] = useState(false);
  useEffect(() => {
    Promise.all([
      supabase.from('service_invoice_list').select('*').eq('ticket_id', id).order('issued_at', { ascending: false }).limit(1).maybeSingle(),
      loadCompany(),
    ]).then(([a, c]) => { setS((a.data as ServiceInvoice) || null); setCo(c); setLoaded(true); });
  }, [id]);
  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!s) return <p className="text-sm text-ms-muted">No invoice for this ticket yet.</p>;
  const { inv, lines } = asInvoice(s);
  return (
    <InvoiceSheet inv={inv} lines={lines} co={co} toolbar={
      <div className="no-print mb-4 flex items-center justify-between gap-3">
        <p className="text-sm text-ms-muted">{s.status === 'cancelled' ? `Cancelled: ${s.cancel_reason}` : 'Use “Save as PDF” in the print window.'}</p>
        <Button variant="accent" onClick={() => window.print()}>Print / Save PDF</Button>
      </div>
    } />
  );
}
