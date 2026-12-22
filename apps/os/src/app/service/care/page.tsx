'use client';

// Yearly care calls: on each anniversary of a delivery the salesperson calls the customer about cleaning, covers and
// re-cushioning. Repeat sales often start here.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';

interface Care {
  order_id: string; year_no: number; sent_at: string; called_at: string | null; note: string | null; order_number: string | null;
  contact_name: string | null; site_city: string | null; salesperson_name: string | null; delivered_at: string | null; called_by_name: string | null;
}

export default function CareCalls() {
  const [rows, setRows] = useState<Care[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [show, setShow] = useState<'due' | 'done'>('due');
  const [open, setOpen] = useState<string | null>(null);
  const [note, setNote] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    let q = supabase.from('service_care_list').select('*').order('sent_at', { ascending: false }).limit(300);
    q = show === 'due' ? q.is('called_at', null) : q.not('called_at', 'is', null);
    const { data } = await q;
    setRows((data as Care[]) || []); setLoaded(true);
  }, [show]);
  useEffect(() => { load(); }, [load]);

  return (
    <>
      <PageHeader title="Yearly care calls" subtitle="On each delivery anniversary, call the customer about care, covers and re-cushioning. Note what they said." />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-4 max-w-xs">
        <Select value={show} onChange={(e) => setShow(e.target.value as 'due' | 'done')}><option value="due">To call</option><option value="done">Called</option></Select>
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? (
        <Card><p className="text-sm text-ms-muted">{show === 'due' ? 'No care calls due.' : 'No calls noted yet.'}</p></Card>
      ) : (
        <div className="space-y-3">
          {rows.map((r) => {
            const k = `${r.order_id}:${r.year_no}`;
            return (
              <Card key={k}>
                <div className="flex flex-wrap items-start justify-between gap-2">
                  <div>
                    <div className="font-medium">{r.contact_name || 'Customer'} <span className="font-normal text-ms-muted">· <Link className="underline" href={`/orders/${r.order_id}`}>{r.order_number}</Link>{r.site_city ? ` · ${r.site_city}` : ''}</span></div>
                    <div className="text-sm text-ms-muted">Delivered {shortDate(r.delivered_at)} · {r.year_no} year{r.year_no > 1 ? 's' : ''} · {r.salesperson_name}</div>
                    {r.called_at && <p className="mt-1 text-sm">Called by {r.called_by_name} {when(r.called_at)}: {r.note}</p>}
                  </div>
                  {!r.called_at ? <Button size="sm" variant="ghost" onClick={() => { setOpen(open === k ? null : k); setNote(''); }}>{open === k ? 'Close' : 'Called'}</Button> : <Badge tone="ok">Called</Badge>}
                </div>
                {open === k && (
                  <div className="mt-3 flex flex-wrap gap-2">
                    <Input className="min-w-[260px] flex-1" value={note} onChange={(e) => setNote(e.target.value)} placeholder="What the customer said (e.g. wants re-cushioning in March)" />
                    <Button disabled={!note.trim()} onClick={async () => {
                      setMsg(null);
                      const { error } = await supabase.rpc('os_care_called', { p_order: r.order_id, p_year: r.year_no, p_note: note });
                      if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
                      setOpen(null); setMsg({ tone: 'ok', text: 'Call noted.' }); load();
                    }}>Save</Button>
                    <Link href={`/service?order=${r.order_id}`}><Button variant="ghost">Open a ticket</Button></Link>
                  </div>
                )}
              </Card>
            );
          })}
        </div>
      )}
    </>
  );
}
