'use client';

// On My day: for the MD side, a one-tap way to write something down and how many are being fixed or late;
// for everyone else, the things noticed that are with them. Hidden when there is nothing to show.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Eye } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';

export default function NoticedStrip() {
  const [s, setS] = useState<{ logger: boolean; open: number; late: number; toConfirm: number; mine: number } | null>(null);
  useEffect(() => {
    (async () => {
      const [{ data: l, error }, { data }] = await Promise.all([
        supabase.rpc('os_noticed_logger'),
        allPages(() => supabase.from('noticed_list').select('status, late, mine').neq('status', 'closed').order('id')),
      ]);
      if (error) return;  // not on this database yet
      const rows = (data as { status: string; late: boolean; mine: boolean }[]) || [];
      setS({ logger: !!l, open: rows.filter((r) => r.status === 'open').length, late: rows.filter((r) => r.late).length,
        toConfirm: rows.filter((r) => r.status === 'fixed').length, mine: rows.filter((r) => r.mine && r.status === 'open').length });
    })();
  }, []);
  if (!s || (!s.logger && !s.mine)) return null;
  return (
    <Link href="/noticed" className="mb-6 flex items-center gap-4 rounded-ms border border-ms-line/70 bg-ms-surface px-5 py-4 shadow-ms hover:bg-ms-surface-2">
      <span className="flex h-11 w-11 shrink-0 items-center justify-center rounded-full bg-ms-accent-soft text-ms-accent"><Eye className="h-5 w-5" /></span>
      <span className="min-w-0 flex-1">
        <span className="block font-bold text-ms-ink">{s.logger ? 'Things noticed' : `${s.mine} thing${s.mine === 1 ? '' : 's'} noticed for you to fix`}</span>
        <span className="block text-sm text-ms-muted">
          {s.logger ? `${s.open} being fixed${s.late ? ` · ${s.late} late` : ''}${s.toConfirm ? ` · ${s.toConfirm} done, to confirm` : ''}. Tap to write down or record something new.`
            : 'Fix it, then say what you did and what changes so it does not come back.'}
        </span>
      </span>
      <span className="text-sm font-semibold text-ms-accent">{s.logger ? 'Write down' : 'Open'}</span>
    </Link>
  );
}
