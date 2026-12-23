'use client';

// "Worth a call now": small nudges worked out from what customers and collaborators do: a customer looking at the
// quote or catalogue again today, a quote that has not been opened, a collaborator who has gone quiet.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Card } from '@ms/ui/components';
import { Eye, Lightbulb, MailQuestion, UserRoundX } from 'lucide-react';
import { supabase } from '@/lib/supabase';

interface N { kind: string; ref_id: string; href: string; title: string; sub: string; at: string | null; rank: number }
const ICON: Record<string, React.ReactNode> = { viewing: <Eye className="h-4 w-4" />, quote_unopened: <MailQuestion className="h-4 w-4" />, quiet_collaborator: <UserRoundX className="h-4 w-4" /> };

export default function NudgesCard() {
  const [rows, setRows] = useState<N[]>([]);
  useEffect(() => { supabase.from('sales_nudge_list').select('*').order('rank').limit(6).then(({ data }) => setRows((data as N[]) || [])); }, []);
  if (!rows.length) return null;
  return (
    <Card title="Worth a call now" subtitle="Worked out from what customers and collaborators do" icon={<Lightbulb />}>
      <ul className="divide-y divide-ms-line/70">
        {rows.map((n) => (
          <li key={n.kind + n.ref_id}>
            <Link href={n.href} className="flex items-center gap-3 py-2.5 hover:opacity-80">
              <span className={`flex h-8 w-8 shrink-0 items-center justify-center rounded-full ${n.kind === 'viewing' ? 'bg-ms-ok-soft text-ms-ok' : 'bg-ms-warn-soft text-ms-warn'}`}>{ICON[n.kind]}</span>
              <span className="min-w-0"><span className="block truncate text-sm font-semibold">{n.title}</span><span className="block truncate text-xs text-ms-muted">{n.sub}</span></span>
            </Link>
          </li>
        ))}
      </ul>
    </Card>
  );
}
