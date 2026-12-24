'use client';

// A list of quote requests (Quote requests page and the Sales day card).
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Card } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { Mic } from 'lucide-react';
import { when } from '@/lib/sales';
import { BRIEF_STATUS, type Brief } from '@/lib/quoteBrief';

export interface BriefRow { id: string; ref_no: number; customer_name: string | null; city: string | null; status: Brief['status']; urgent: boolean; due_at: string | null;
  created_at: string; asked_by_name: string | null; assigned_to_name: string | null; items_count: number; quote_id: string | null; quote_number: string | null; has_voice: boolean; late: boolean }

export function BriefList({ rows, who }: { rows: BriefRow[]; who: 'asker' | 'maker' }) {
  return (
    <ul className="divide-y divide-ms-line">
      {rows.map((r) => {
        const st = BRIEF_STATUS[r.status];
        return (
          <li key={r.id}>
            <Link href={`/sales/quote-requests/${r.id}`} className="flex items-center gap-3 py-3 hover:bg-ms-surface-2">
              <span className="min-w-0 flex-1">
                <span className="flex flex-wrap items-center gap-2 text-sm font-bold">{r.customer_name || 'Customer'}{r.city ? <span className="font-normal text-ms-muted">· {r.city}</span> : null}
                  {r.urgent && <Badge tone="bad">Urgent</Badge>}{r.has_voice && <Mic className="h-3.5 w-3.5 text-ms-accent" />}</span>
                <span className="block text-xs text-ms-muted">{r.items_count} item{r.items_count === 1 ? '' : 's'} · {who === 'maker' ? `from ${r.asked_by_name}` : `for ${r.assigned_to_name}`}
                  {r.quote_number ? ` · ${r.quote_number}` : ''}</span>
                <span className={`block text-xs ${r.late ? 'font-semibold text-ms-bad' : 'text-ms-muted'}`}>Needed by {when(r.due_at)}{r.late ? ' · late' : ''}</span>
              </span>
              <Badge tone={st.tone}>{st.label}</Badge>
            </Link>
          </li>
        );
      })}
    </ul>
  );
}


/** Sales day: quote requests waiting for me, and questions on the ones I asked. */
export function QuoteRequestsCard() {
  const [mine, setMine] = useState<BriefRow[]>([]);
  const [asked, setAsked] = useState<BriefRow[]>([]);
  useEffect(() => {
    Promise.all([supabase.rpc('os_quote_brief_list', { p_scope: 'mine', p_open_only: true }), supabase.rpc('os_quote_brief_list', { p_scope: 'asked', p_open_only: true })])
      .then(([m, a]) => {
        setMine(((m.data as BriefRow[]) || []).filter((r) => r.status !== 'quote_made'));
        setAsked(((a.data as BriefRow[]) || []).filter((r) => r.status === 'question'));
      });
  }, []);
  if (!mine.length && !asked.length) return null;
  return (
    <Card title="Quote requests" subtitle={mine.length ? 'Your manager asked for these. Listen, confirm you understood, then make the quote.' : 'Your team asked a question'}
      actions={<Link href="/sales/quote-requests" className="text-sm text-ms-accent hover:underline">All</Link>}>
      <BriefList rows={[...mine, ...asked]} who={mine.length ? 'maker' : 'asker'} />
    </Card>
  );
}
