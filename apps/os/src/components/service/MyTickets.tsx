'use client';

// A reminder on Sales → My day: the person's own open service tickets, and how many are late.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Notice } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { count } from '@/lib/dispatch';
import useStore from '@/store';

export default function MyTickets() {
  const { session } = useStore();
  const me = session?.user?.id;
  const [n, setN] = useState({ open: 0, late: 0, care: 0 });
  useEffect(() => {
    if (!me) return;
    Promise.all([
      supabase.from('service_ticket_list').select('late').eq('owner_id', me).not('status', 'in', '(resolved,cancelled)'),
      supabase.from('service_care_list').select('order_id', { count: 'exact', head: true }).eq('salesperson_id', me).is('called_at', null),
    ]).then(([a, b]) => {
      const rows = (a.data as { late: boolean }[]) || [];
      setN({ open: rows.length, late: rows.filter((r) => r.late).length, care: b.count || 0 });
    });
  }, [me]);
  if (n.open === 0 && n.care === 0) return null;
  return (
    <Notice tone={n.late ? 'bad' : 'neutral'}>
      {n.open > 0 && <><Link href="/service" className="font-semibold hover:underline">{count(n.open, 'service ticket', 'service tickets')} of your customers</Link>
        {n.late ? `, ${n.late} late` : ''}. </>}
      {n.care > 0 && <Link href="/service/care" className="font-semibold hover:underline">{count(n.care, 'yearly care call', 'yearly care calls')} to make.</Link>}
    </Notice>
  );
}
