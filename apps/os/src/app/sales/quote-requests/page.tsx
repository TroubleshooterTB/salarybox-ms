'use client';

// Quote requests: for me to make, and the ones I asked for (GM, MD, Sales Head).
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Button, Card, EmptyState, PageHeader } from '@ms/ui/components';
import { Mic, Inbox } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { BriefList, type BriefRow } from '@/components/sales/BriefList';

export default function QuoteRequests() {
  const [mine, setMine] = useState<BriefRow[] | null>(null);
  const [asked, setAsked] = useState<BriefRow[]>([]);
  const [canAsk, setCanAsk] = useState(false);
  const [closed, setClosed] = useState(false);
  useEffect(() => {
    (async () => {
      const [m, a, c] = await Promise.all([
        supabase.rpc('os_quote_brief_list', { p_scope: 'mine', p_open_only: !closed }),
        supabase.rpc('os_quote_brief_list', { p_scope: 'asked', p_open_only: !closed }),
        supabase.rpc('os_brief_can_ask'),
      ]);
      setMine((m.data as BriefRow[]) || []); setAsked((a.data as BriefRow[]) || []); setCanAsk(!!c.data);
    })();
  }, [closed]);
  return (
    <>
      <PageHeader title="Quote requests" subtitle="Quotes your manager asked you to make, with every detail in one place. Confirm you understood, then make the quote in one tap."
        actions={<Link href="/sales/quote-requests/new"><Button variant="accent"><Mic className="h-4 w-4" /> {canAsk ? 'Ask for a quote' : 'Note a request from the MD'}</Button></Link>} />
      <label className="mb-3 flex items-center gap-2 text-sm text-ms-muted"><input type="checkbox" checked={closed} onChange={(e) => setClosed(e.target.checked)} /> Show finished ones too</label>
      <div className="grid gap-5 lg:grid-cols-2">
        <Card title="For me to make">
          {!mine ? <p className="text-sm text-ms-muted">Loading…</p> : mine.length === 0
            ? <EmptyState icon={<Inbox />} title="Nothing asked of you">New requests from your manager show here and on your Sales day.</EmptyState>
            : <BriefList rows={mine} who="maker" />}
        </Card>
        {(canAsk || asked.length > 0) && (
          <Card title="I asked for">
            {asked.length === 0 ? <p className="text-sm text-ms-muted">None open. Use “Ask for a quote” to send one with a voice note.</p> : <BriefList rows={asked} who="asker" />}
          </Card>
        )}
      </div>
    </>
  );
}
