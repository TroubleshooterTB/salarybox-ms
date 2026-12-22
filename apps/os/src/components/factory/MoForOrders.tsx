'use client';

// "For manufacturing order MO/26-27/0012" on purchase orders, job cards and orders: the MO numbers of the given orders.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { supabase } from '@/lib/supabase';

interface Row { order_id: string; mo_numbers: string | null; first_mo_id: string | null }

export default function MoForOrders({ orderIds, label = 'For manufacturing order' }: { orderIds: (string | null | undefined)[]; label?: string }) {
  const ids = [...new Set(orderIds.filter(Boolean) as string[])].sort();
  const key = ids.join(',');
  const [rows, setRows] = useState<Row[]>([]);
  useEffect(() => {
    if (!key) { setRows([]); return; }
    supabase.from('mo_by_order').select('order_id, mo_numbers, first_mo_id').in('order_id', key.split(','))
      .then(({ data }) => setRows((data as Row[]) || []));
  }, [key]);
  const shown = rows.filter((r) => r.mo_numbers);
  if (!shown.length) return null;
  return (
    <p className="text-sm">
      {label}{' '}
      {shown.map((r, i) => (
        <span key={r.order_id}>{i > 0 && ', '}
          {r.first_mo_id ? <Link href={`/production/mo/${r.first_mo_id}`} className="font-semibold hover:underline">{r.mo_numbers}</Link> : <b>{r.mo_numbers}</b>}
        </span>
      ))}
    </p>
  );
}
