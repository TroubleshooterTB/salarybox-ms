'use client';

import { useEffect, useState } from 'react';
import { Card } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { when } from '@/lib/sales';

interface Note { id: string; kind: string; title: string | null; body: string | null; people: string | null; starts_at: string | null }

/** Notes, emails and follow-ups that were on this quote in Odoo. Shows nothing when there are none. */
export default function OdooNotes({ quoteId }: { quoteId: string }) {
  const [rows, setRows] = useState<Note[]>([]);
  useEffect(() => {
    supabase.from('odoo_archive_list').select('id, kind, title, body, people, starts_at').eq('quote_id', quoteId)
      .order('starts_at', { ascending: false }).limit(100).then(({ data }) => setRows((data as Note[]) || []));
  }, [quoteId]);
  if (rows.length === 0) return null;
  return (
    <Card title={`Notes from Odoo (${rows.length})`}>
      <ol className="max-h-96 space-y-3 overflow-y-auto">
        {rows.map((n) => (
          <li key={n.id} className="text-sm">
            <div className="text-xs text-ms-muted">
              <span className="font-semibold text-ms-ink">{n.title || 'Note'}</span>
              {n.people ? ` · ${n.people}` : ''}{n.starts_at ? ` · ${when(n.starts_at)}` : ''}
            </div>
            {n.body && <p className="mt-0.5 whitespace-pre-wrap">{n.body}</p>}
          </li>
        ))}
      </ol>
    </Card>
  );
}
