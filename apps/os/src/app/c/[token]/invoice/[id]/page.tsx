'use client';

// The customer's tax invoice, opened from their order link; print or save as PDF.
import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button, Notice } from '@ms/ui/components';
import InvoiceSheet from '@/components/dispatch/InvoiceSheet';
import type { CompanyProfile, Invoice, InvoiceLine } from '@/lib/dispatch';

export default function CustomerInvoice() {
  const { token, id } = useParams<{ token: string; id: string }>();
  const [data, setData] = useState<{ invoice: Invoice; lines: InvoiceLine[]; company: CompanyProfile } | null>(null);
  const [err, setErr] = useState('');
  useEffect(() => {
    fetch(`/api/link/${token}/invoice/${id}`, { cache: 'no-store' }).then(async (r) => {
      const j = await r.json().catch(() => ({}));
      if (!r.ok) setErr(j.error || 'Invoice not found.'); else setData(j);
    });
  }, [token, id]);
  if (err) return <main className="mx-auto max-w-lg p-6"><Notice tone="warn">{err}</Notice></main>;
  if (!data) return <main className="p-6 text-sm text-ms-muted">Loading…</main>;
  return (
    <main className="p-4 sm:p-6">
      <InvoiceSheet inv={data.invoice} lines={data.lines} co={data.company} toolbar={
        <div className="no-print mb-4 flex items-center justify-between gap-3">
          <Link href={`/c/${token}`} className="text-sm underline">Back to your order</Link>
          <Button variant="accent" onClick={() => window.print()}>Print / Save PDF</Button>
        </div>
      } />
    </main>
  );
}
