'use client';

// "Ask for help": a salesperson asks the Sales Head, GM or MD about an enquiry, quote or order.
// The request shows on that person's My day; the answer comes back here and to the asker.

import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Select } from '@ms/ui/components';
import { LifeBuoy } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { ago, rpcError } from '@/lib/sales';

export const HELP_TOPICS: [string, string][] = [
  ['discount', 'Price or discount'], ['customer', 'Talk to the customer'], ['design', 'Design or product'],
  ['delivery', 'Delivery date'], ['price', 'Costing'], ['other', 'Something else'],
];
export const HELP_TOPIC: Record<string, string> = Object.fromEntries(HELP_TOPICS);

export interface HelpRow {
  id: string; lead_id: string | null; quote_id: string | null; order_id: string | null; topic: string; message: string;
  status: 'open' | 'answered' | 'closed'; answer: string | null; answered_at: string | null; created_at: string;
  asked_by: string; asked_by_name: string; asked_to: string; asked_to_name: string; answered_by_name: string | null;
  lead_title: string | null; quote_number: string | null; order_number: string | null; for_me: boolean; mine: boolean;
}
interface Person { id: string; full_name: string; role_code: string; role_name: string }

export default function AskHelp({ leadId, quoteId, orderId, compact }: { leadId?: string; quoteId?: string; orderId?: string; compact?: boolean }) {
  const [open, setOpen] = useState(false);
  const [people, setPeople] = useState<Person[]>([]);
  const [rows, setRows] = useState<HelpRow[]>([]);
  const [f, setF] = useState({ asked_to: '', topic: 'discount', message: '' });
  const [err, setErr] = useState('');
  const [sent, setSent] = useState('');

  const load = useCallback(async () => {
    let q = supabase.from('help_request_list').select('*').order('created_at', { ascending: false }).limit(10);
    q = orderId ? q.eq('order_id', orderId) : quoteId ? q.eq('quote_id', quoteId) : q.eq('lead_id', leadId!);
    const { data } = await q;
    setRows((data as HelpRow[]) || []);
  }, [leadId, quoteId, orderId]);
  useEffect(() => { load(); }, [load]);
  useEffect(() => {
    if (!open || people.length) return;
    supabase.from('help_people_list').select('*').then(({ data }) => {
      const ps = ((data as Person[]) || []).sort((a, b) => ['sales_head', 'gm', 'md'].indexOf(a.role_code) - ['sales_head', 'gm', 'md'].indexOf(b.role_code));
      setPeople(ps); if (ps[0]) setF((x) => ({ ...x, asked_to: x.asked_to || ps[0].id }));
    });
  }, [open, people.length]);

  const ask = async () => {
    setErr('');
    const { error } = await supabase.rpc('os_help_ask', { p: { ...f, lead_id: leadId, quote_id: quoteId, order_id: orderId } });
    if (error) return setErr(rpcError(error));
    const who = people.find((p) => p.id === f.asked_to)?.full_name;
    setSent(`Sent to ${who}. You will be told when they answer.`);
    setOpen(false); setF({ ...f, message: '' }); load();
  };
  const close = async (id: string) => { await supabase.rpc('os_help_close', { p_id: id }); load(); };
  const openOnes = rows.filter((r) => r.status !== 'closed');

  return (
    <Card title="Need help?" subtitle="Ask the Sales Head, GM or MD" icon={<LifeBuoy className="h-4 w-4" />}
      actions={!open ? <Button size="sm" variant={compact ? 'ghost' : 'accent'} onClick={() => { setOpen(true); setSent(''); }}>Ask for help</Button> : undefined}>
      {sent && <p className="mb-2 text-xs font-semibold text-ms-ok">{sent}</p>}
      {open && (
        <div className="mb-3 space-y-2">
          <div className="grid grid-cols-2 gap-2">
            <Select value={f.asked_to} onChange={(e) => setF({ ...f, asked_to: e.target.value })}>
              {people.map((p) => <option key={p.id} value={p.id}>{p.full_name} ({p.role_name})</option>)}
            </Select>
            <Select value={f.topic} onChange={(e) => setF({ ...f, topic: e.target.value })}>
              {HELP_TOPICS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}
            </Select>
          </div>
          <textarea rows={3} value={f.message} onChange={(e) => setF({ ...f, message: e.target.value })}
            placeholder="What do you need? e.g. Client is ready to book today if we give 25%. Can you call him?"
            className="w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2 text-sm outline-none focus:border-ms-ink" />
          {err && <p className="text-xs text-ms-bad">{err}</p>}
          <div className="flex gap-2"><Button size="sm" onClick={ask} disabled={!f.message.trim() || !f.asked_to}>Send</Button>
            <Button size="sm" variant="ghost" onClick={() => setOpen(false)}>Cancel</Button></div>
        </div>
      )}
      {openOnes.length > 0 ? (
        <ul className="space-y-2">
          {openOnes.map((r) => (
            <li key={r.id} className="rounded-[12px] bg-ms-surface-2 px-3 py-2 text-sm">
              <div className="flex items-center justify-between gap-2 text-xs text-ms-muted">
                <span>{r.asked_by_name} → <span className="font-semibold text-ms-ink">{r.asked_to_name}</span> · {ago(r.created_at)}</span>
                <Badge tone={r.status === 'open' ? 'warn' : 'ok'}>{r.status === 'open' ? 'Waiting' : 'Answered'}</Badge>
              </div>
              <p className="mt-0.5">{r.message}</p>
              {r.answer && <p className="mt-1 rounded bg-ms-ok-soft px-2 py-1 text-ms-ink"><span className="font-semibold">{r.answered_by_name}:</span> {r.answer}</p>}
              {r.mine && r.status === 'answered' && <button className="mt-1 text-xs text-ms-muted hover:text-ms-ink" onClick={() => close(r.id)}>Done, close it</button>}
            </li>
          ))}
        </ul>
      ) : !open && !sent && <p className="text-sm text-ms-muted">Stuck on price, design or a difficult customer? Ask in one tap.</p>}
    </Card>
  );
}
