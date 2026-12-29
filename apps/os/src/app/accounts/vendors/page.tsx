'use client';

// Vendors as Accounts sees them: payment days, small business (MSME) status and the tax we hold back (TDS).
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Card, Input, PageHeader, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import type { AcVendor } from '@/lib/accounts';

export default function AccountsVendors() {
  const [rows, setRows] = useState<AcVendor[]>([]);
  const [q, setQ] = useState('');
  const [loaded, setLoaded] = useState(false);
  useEffect(() => {
    allPages(() => supabase.from('accounts_vendor_list').select('*').order('name').order('id')).then(({ data }) => { setRows((data as AcVendor[]) || []); setLoaded(true); });
  }, []);
  const shown = rows.filter((r) => !q || r.name.toLowerCase().includes(q.toLowerCase()) || (r.city || '').toLowerCase().includes(q.toLowerCase()));
  return (
    <>
      <PageHeader title="Vendors" subtitle="Each vendor's statement, payment days and the tax we hold back from their bills (TDS)." />
      <Card actions={<Input placeholder="Search" value={q} onChange={(e) => setQ(e.target.value)} />}>
        {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? <p className="text-sm text-ms-muted">No vendors.</p> : (
          <Table head={['Vendor', 'GSTIN', 'Pays in', 'Tax held back (TDS)', '']}>
            {shown.map((v) => (
              <tr key={v.id} className="border-t border-ms-line">
                <td className="py-2 pr-3"><Link className="font-medium hover:underline" href={`/accounts/vendors/${v.id}`}>{v.name}</Link>
                  <div className="text-xs text-ms-muted">{v.city}{v.is_contractor ? ' · installation contractor' : ''}</div></td>
                <td className="py-2 pr-3">{v.gstin || <span className="text-ms-muted">not registered</span>}</td>
                <td className="py-2 pr-3">{v.is_msme ? Math.min(v.payment_days, 45) : v.payment_days} days</td>
                <td className="py-2 pr-3">{v.tds_rate ? `${v.tds_section} · ${v.tds_rate}%` : <span className="text-ms-muted">none</span>}</td>
                <td className="py-2 text-right">{v.is_msme && <Badge tone="warn">MSME</Badge>}</td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
    </>
  );
}
