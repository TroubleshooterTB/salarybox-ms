'use client';

// On a lead: send a catalogue, a product or my visiting card (I am told when they open it), and book a visit.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Button, Card, Input, Notice, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { ago, rpcError, waHref } from '@/lib/sales';
import { VISIT_KIND, copyText, makeShareLink, type ShareKind } from '@/lib/salesTools';
import { ProductPicker } from '@/components/sales/Pickers';

interface Sent { id: string; kind: ShareKind; what: string; views: number; last_seen_at: string | null }

export default function LeadKitPanel({ leadId, phone, name }: { leadId: string; phone: string | null; name: string | null }) {
  const { session } = useStore();
  const me = session?.user?.id;
  const [books, setBooks] = useState<{ id: string; title: string }[]>([]);
  const [sent, setSent] = useState<Sent[]>([]);
  const [book, setBook] = useState('');
  const [link, setLink] = useState<{ url: string; text: string } | null>(null);
  const [visit, setVisit] = useState({ kind: 'site_visit', date: new Date(Date.now() + 86400000).toISOString().slice(0, 10), time: '11:00', address: '' });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = () => supabase.from('share_link_list').select('id, kind, what, views, last_seen_at').eq('lead_id', leadId).order('created_at', { ascending: false }).limit(5)
    .then(({ data }) => setSent((data as Sent[]) || []));
  useEffect(() => {
    supabase.from('catalogue_book_list').select('id, title').eq('active', true).order('sort').then(({ data }) => setBooks(data || []));
    load();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [leadId]);
  const share = async (kind: ShareKind, ref: string, what: string) => {
    setMsg(null);
    const r = await makeShareLink(kind, ref, leadId);
    if (r.error || !r.url) { setMsg({ tone: 'bad', text: r.error || 'Could not make the link' }); return; }
    const hello = name ? `Hello ${name.split(' ')[0]}, ` : '';
    setLink({ url: r.url, text: kind === 'card' ? `${hello}here is my visiting card: ${r.url}` : `${hello}here is the ${what} we spoke about: ${r.url}` });
    load();
  };
  const bookVisit = async () => {
    setMsg(null);
    const { error } = await supabase.rpc('os_visit_book', { p: { lead_id: leadId, kind: visit.kind, starts_at: new Date(`${visit.date}T${visit.time}:00`).toISOString(), address: visit.address } });
    setMsg(error ? { tone: 'bad', text: rpcError(error) } : { tone: 'ok', text: 'Visit booked. It is on your Visits page.' });
  };
  return (
    <Card title="Send and book">
      <div className="space-y-2">
        <div className="flex gap-2">
          <Select value={book} onChange={(e) => setBook(e.target.value)}>
            <option value="">Send a catalogue…</option>{books.map((b) => <option key={b.id} value={b.id}>{b.title}</option>)}
          </Select>
          <Button size="sm" disabled={!book} onClick={() => share('book', book, 'catalogue')}>Make link</Button>
        </div>
        <ProductPicker onPick={(p) => share('product', p.id, p.name)} placeholder="Or send one product" />
        <Button size="sm" variant="ghost" onClick={() => me && share('card', me, 'card')}>Send my visiting card</Button>
        {link && (
          <div className="rounded-ms bg-ms-surface-2 p-2 text-sm">
            <p className="break-all text-xs">{link.url}</p>
            <div className="mt-1 flex gap-2">
              {phone && <a href={waHref(phone, link.text)} target="_blank" rel="noreferrer"><Button size="sm">WhatsApp</Button></a>}
              <Button size="sm" variant="ghost" onClick={() => copyText(link.text)}>Copy</Button>
            </div>
          </div>
        )}
        {sent.length > 0 && (
          <ul className="text-xs text-ms-muted">
            {sent.map((s) => <li key={s.id}>{s.what}: {s.views ? `opened ${s.views}× (${ago(s.last_seen_at)})` : 'not opened yet'}</li>)}
          </ul>
        )}
      </div>
      <div className="mt-3 space-y-2 border-t border-ms-line pt-3">
        <p className="text-sm font-semibold">Book a visit</p>
        <Select value={visit.kind} onChange={(e) => setVisit({ ...visit, kind: e.target.value })}>
          {Object.entries(VISIT_KIND).map(([k, l]) => <option key={k} value={k}>{l}</option>)}
        </Select>
        <div className="grid grid-cols-2 gap-2">
          <Input type="date" value={visit.date} onChange={(e) => setVisit({ ...visit, date: e.target.value })} />
          <Input type="time" value={visit.time} onChange={(e) => setVisit({ ...visit, time: e.target.value })} />
        </div>
        <Input value={visit.address} onChange={(e) => setVisit({ ...visit, address: e.target.value })} placeholder="Address" />
        <div className="flex items-center justify-between"><Button size="sm" onClick={bookVisit}>Book</Button><Link className="text-xs underline" href="/sales/visits">All visits</Link></div>
      </div>
      {msg && <div className="mt-2"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
    </Card>
  );
}
