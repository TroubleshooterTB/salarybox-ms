'use client';

// Sales day card: the architects, IDs and builders this person should meet this week.

import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Card } from '@ms/ui/components';
import { Handshake } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { type CollaboratorRow, COLLAB_LABEL, collabName, meetText } from '@/lib/collab';

export default function CollaboratorsDue({ me }: { me: string }) {
  const [rows, setRows] = useState<CollaboratorRow[] | null>(null);
  useEffect(() => {
    const in7 = new Date(); in7.setDate(in7.getDate() + 7);
    supabase.from('collaborator_list').select('*').eq('owner_id', me).lte('next_meet_on', in7.toISOString().slice(0, 10))
      .order('next_meet_on').limit(6).then(({ data }) => setRows((data as CollaboratorRow[]) || []));
  }, [me]);
  if (!rows || rows.length === 0) return null;
  return (
    <Card title="Collaborators to meet" subtitle="Architects, IDs and builders due this week" icon={<Handshake />}
      actions={<Link href="/sales/collaborators" className="text-xs font-bold text-ms-accent hover:underline">All</Link>}>
      <ul className="divide-y divide-ms-line/70">
        {rows.map((c) => { const m = meetText(c); return (
          <li key={c.id} className="py-2"><Link href={`/sales/collaborators/${c.id}`} className="flex items-center justify-between gap-3">
            <span className="min-w-0"><span className="block truncate text-sm font-bold">{collabName(c)}</span>
              <span className="text-xs text-ms-muted">{COLLAB_LABEL[c.kind]}{c.open_enquiries ? ` · ${c.open_enquiries} open ${c.open_enquiries === 1 ? 'enquiry' : 'enquiries'}` : ''}</span></span>
            <span className={`shrink-0 text-xs ${m.tone}`}>{m.text}</span>
          </Link></li>); })}
      </ul>
    </Card>
  );
}
