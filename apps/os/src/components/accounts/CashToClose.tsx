'use client';

// A reminder on My day for people who look after a cash point that is not closed for yesterday.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Notice } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { ymdLocal, type CashPoint } from '@/lib/accounts';

export default function CashToClose({ href }: { href: string }) {
  const [open, setOpen] = useState<CashPoint[]>([]);
  useEffect(() => {
    const y = ymdLocal(new Date(Date.now() - 864e5));
    supabase.from('cash_point_list').select('*').eq('is_mine', true).eq('is_active', true)
      .then(({ data }) => setOpen(((data as CashPoint[]) || []).filter((p) => !p.last_closed || p.last_closed < y)));
  }, []);
  if (open.length === 0) return null;
  return (
    <Notice tone="warn">
      <Link href={href} className="font-semibold hover:underline">Close the cash for {open.map((p) => p.name).join(', ')}</Link>:
      count the cash in hand and enter what went to the bank.
    </Notice>
  );
}
