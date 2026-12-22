'use client';

// Requests: ask us for training, a marketing kit, display pieces, help with your account, or raise a complaint.
// Each request goes to the right person at Minimal Stroke with a reply time; you see the answer here.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { REQUEST_KIND, REQUEST_STATUS, type CatalogueItem, type PartnerRequest } from '@/lib/partners';
import { usePartner } from '../PartnerShell';

export default function PortalRequests() {
  const { home } = usePartner();
  const [rows, setRows] = useState<PartnerRequest[]>([]);
  const [f, setF] = useState({ kind: 'training', subject: '', body: '' });
  const [items, setItems] = useState<{ product_id: string; name: string; qty: number }[]>([]);
  const [q, setQ] = useState('');
  const [found, setFound] = useState<CatalogueItem[]>([]);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const { data } = await supabase.from('partner_request_list').select('*').order('created_at', { ascending: false }).limit(200);
    setRows((data as PartnerRequest[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  useEffect(() => {
    if (f.kind !== 'display' || q.trim().length < 2) { setFound([]); return; }
    const h = setTimeout(() => supabase.rpc('os_partner_catalogue', { p_search: q.trim(), p_brand: null })
      .then(({ data }) => setFound(((data as CatalogueItem[]) || []).slice(0, 8))), 250);
    return () => clearTimeout(h);
  }, [q, f.kind]);
  const kinds = Object.entries(REQUEST_KIND).filter(([k]) => home.owner || !['display', 'account'].includes(k));
  const send = async () => {
    setMsg(null);
    const { error } = await supabase.rpc('os_partner_request_new', { p: { ...f, items: items.map((i) => ({ product_id: i.product_id, qty: i.qty })) } });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) });
    else { setMsg({ tone: 'ok', text: 'Sent. We will reply here.' }); setF({ kind: f.kind, subject: '', body: '' }); setItems([]); load(); }
  };
  return (
    <>
      <PageHeader title="Requests" subtitle="Ask us for training, a marketing kit, display pieces or help with your account. Each request goes to the right person with a reply time." />
      <Card title="New request" className="mb-5">
        <div className="grid gap-3 sm:grid-cols-3">
          <Field label="About"><Select value={f.kind} onChange={(e) => setF({ ...f, kind: e.target.value })}>
            {kinds.map(([k, l]) => <option key={k} value={k}>{l}</option>)}</Select></Field>
          <Field label="Subject"><Input value={f.subject} placeholder={f.kind === 'display' ? 'e.g. Two swings for the new shop' : 'In a few words'} onChange={(e) => setF({ ...f, subject: e.target.value })} /></Field>
          <Field label="Details"><Input value={f.body} onChange={(e) => setF({ ...f, body: e.target.value })} /></Field>
        </div>
        {f.kind === 'display' && (
          <div className="mt-3">
            <Field label="Display pieces"><Input value={q} placeholder="Search the catalogue" onChange={(e) => setQ(e.target.value)} /></Field>
            {found.length > 0 && <ul className="mt-1 rounded-ms border border-ms-line text-sm">{found.map((c) => (
              <li key={c.id}><button className="w-full px-2 py-1 text-left hover:bg-ms-surface-2" onClick={() => { setItems([...items.filter((i) => i.product_id !== c.id), { product_id: c.id, name: c.name, qty: 1 }]); setQ(''); }}>
                {c.name} <span className="text-ms-muted">{c.code}</span></button></li>))}</ul>}
            {items.map((i) => (
              <div key={i.product_id} className="mt-2 flex items-center gap-2 text-sm">
                <span className="flex-1">{i.name}</span>
                <Input className="w-20" type="number" value={i.qty} onChange={(e) => setItems(items.map((x) => x.product_id === i.product_id ? { ...x, qty: Number(e.target.value) || 1 } : x))} />
                <Button size="sm" variant="ghost" onClick={() => setItems(items.filter((x) => x.product_id !== i.product_id))}>Remove</Button>
              </div>
            ))}
            <p className="mt-2 text-xs text-ms-muted">Once our Sales Head approves, the order is drafted for you in Orders, ready to send.</p>
          </div>
        )}
        {msg && <div className="mt-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
        <div className="mt-3"><Button onClick={send} disabled={!f.subject.trim()}>Send request</Button></div>
      </Card>
      {rows.length === 0 ? <Card><p className="text-sm text-ms-muted">No requests yet.</p></Card> : (
        <Table head={['Request', 'About', 'Status', 'Our answer']}>
          {rows.map((r) => (
            <tr key={r.id} className="border-t border-ms-line align-top">
              <td className="py-2 pr-3"><span className="font-medium">{r.subject}</span><div className="text-xs text-ms-muted">{r.number} · {when(r.created_at, false)}</div>
                {r.item_list.length > 0 && <div className="text-xs">{r.item_list.map((i) => `${i.qty} × ${i.name}`).join(', ')}</div>}</td>
              <td className="py-2 pr-3 text-xs">{REQUEST_KIND[r.kind]}</td>
              <td className="py-2 pr-3"><Badge tone={REQUEST_STATUS[r.status]?.tone}>{REQUEST_STATUS[r.status]?.label}</Badge>
                {['open', 'in_progress'].includes(r.status) && <div className="text-xs text-ms-muted">Reply by {when(r.due_at, true)}</div>}</td>
              <td className="py-2 pr-3 text-xs">{r.answer || '—'}{r.partner_order_id && <div><a className="underline" href={`/p/orders/${r.partner_order_id}`}>Open the drafted order</a></div>}</td>
            </tr>
          ))}
        </Table>
      )}
    </>
  );
}
