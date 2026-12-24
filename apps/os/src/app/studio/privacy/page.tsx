'use client';

// Forget a customer: requests from sales to wipe a customer's personal details, approved or declined by the GM.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, EmptyState, Input, Notice, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { errorText } from '@/lib/os';
import { when } from '@/lib/sales';

interface Req { id: string; contact_id: string; label: string; reason: string; status: string; requested_at: string; decided_at: string | null; decline_note: string | null; summary: Record<string, number> | null; requested_by_name: string | null; decided_by_name: string | null }

export default function PrivacyPage() {
  const [rows, setRows] = useState<Req[]>([]);
  const [note, setNote] = useState<Record<string, string>>({});
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const { data, error } = await supabase.from('privacy_request_list').select('*').order('requested_at', { ascending: false }).limit(200);
    if (error) setMsg({ tone: 'bad', text: errorText(error) }); setRows((data as Req[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  const decide = async (r: Req, approve: boolean) => {
    if (approve && !confirm(`Wipe ${r.label}'s name, phone, email, address and notes everywhere? This cannot be undone.`)) return;
    const { error } = await supabase.rpc('os_forget_decide', { p_id: r.id, p_approve: approve, p_note: note[r.id] || null });
    if (error) setMsg({ tone: 'bad', text: errorText(error) }); else { setMsg({ tone: 'ok', text: approve ? 'Done. The customer is forgotten.' : 'Declined.' }); load(); }
  };
  const pending = rows.filter((r) => r.status === 'pending');
  const done = rows.filter((r) => r.status !== 'pending');
  return (
    <>
      <PageHeader title="Forget a customer" subtitle="When a customer asks us to delete their details. Approving wipes their name, phone, email, address and notes; GST invoices are kept for 8 years as the law requires." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <Card title={`Waiting for you (${pending.length})`}>
        {pending.length === 0 ? <EmptyState title="Nothing waiting" /> : (
          <ul className="space-y-3">{pending.map((r) => (
            <li key={r.id} className="rounded-[12px] bg-ms-surface-2 p-3 text-sm">
              <p className="font-semibold">{r.label}</p>
              <p className="text-ms-muted">{r.reason}</p>
              <p className="text-xs text-ms-muted">Asked by {r.requested_by_name || '—'} · {when(r.requested_at)}</p>
              <div className="mt-2 flex flex-wrap items-center gap-2">
                <Button size="sm" variant="danger" onClick={() => decide(r, true)}>Approve and forget</Button>
                <Input className="max-w-xs" placeholder="Reason, if you decline" value={note[r.id] || ''} onChange={(e) => setNote({ ...note, [r.id]: e.target.value })} />
                <Button size="sm" variant="ghost" onClick={() => decide(r, false)}>Decline</Button>
              </div>
            </li>
          ))}</ul>
        )}
      </Card>
      {done.length > 0 && (
        <Card title="Decided" className="mt-4">
          <ul className="divide-y divide-ms-line text-sm">{done.map((r) => (
            <li key={r.id} className="py-2">
              <div className="flex items-center gap-2"><b>{r.label}</b><Badge tone={r.status === 'done' ? 'ok' : 'neutral'}>{r.status === 'done' ? 'Forgotten' : 'Declined'}</Badge></div>
              <p className="text-xs text-ms-muted">{r.decided_by_name || '—'} · {r.decided_at ? when(r.decided_at) : ''}{r.decline_note ? ` · ${r.decline_note}` : ''}
                {r.summary ? ` · wiped from ${r.summary.orders || 0} order(s), ${r.summary.leads || 0} enquiry(ies), ${r.summary.enquiries || 0} inbox message(s); ${r.summary.invoices_kept || 0} invoice(s) kept` : ''}</p>
            </li>
          ))}</ul>
        </Card>
      )}
    </>
  );
}
