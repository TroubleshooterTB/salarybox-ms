'use client';

// Bills that did not match what was received and wait for this person's approval.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Card, PageHeader, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { BILL_KIND, type Bill, type BillKind } from '@/lib/accounts';

export default function BillsToApprove({ kinds, base, subtitle }: { kinds: BillKind[]; base: string; subtitle: string }) {
  const [rows, setRows] = useState<Bill[]>([]);
  const [loaded, setLoaded] = useState(false);
  useEffect(() => {
    supabase.from('vendor_bill_list').select('*').eq('status', 'to_approve').in('kind', kinds).order('submitted_at')
      .then(({ data }) => { setRows(((data as Bill[]) || []).filter((b) => b.can_approve)); setLoaded(true); });
  }, [kinds]);
  return (
    <>
      <PageHeader title="Bills to approve" subtitle={subtitle} />
      <Card>
        {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? <p className="text-sm text-ms-muted">Nothing waiting for you.</p> : (
          <Table head={['Vendor', 'Bill', 'What', 'Total', 'Why it needs you']}>
            {rows.map((b) => (
              <tr key={b.id} className="border-t border-ms-line align-top">
                <td className="py-2 pr-3"><Link className="font-medium hover:underline" href={`${base}/${b.id}`}>{b.vendor_name}</Link>
                  {b.is_msme && <div className="mt-1"><Badge tone="warn">MSME</Badge></div>}</td>
                <td className="py-2 pr-3 whitespace-nowrap">{b.vendor_bill_no}<div className="text-xs text-ms-muted">{shortDate(b.bill_date)} · {b.number}</div></td>
                <td className="py-2 pr-3">{BILL_KIND[b.kind]}</td>
                <td className="py-2 pr-3 font-medium">{money(b.total)}</td>
                <td className="py-2 text-sm">{b.flags.map((f) => <div key={f}>{f}</div>)}</td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
    </>
  );
}
