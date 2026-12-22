'use client';

// Customer quotes: quote your own customers at MRP, with a discount up to your limit. When the customer says yes,
// turn the quote into an order to us in one tap (catalogue items carry over; anything else we price).
import { useRouter, useSearchParams } from 'next/navigation';
import { Suspense, useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError, waHref } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { QUOTE_STATUS, type CatalogueItem } from '@/lib/partners';
import { usePartner } from '../PartnerShell';

interface QLine { id?: string; product_id: string | null; description: string; qty: number; finish_note: string | null; unit_mrp: number; amount?: number }
interface Quote {
  id: string; number: string; lead_id: string | null; customer_name: string; customer_city: string | null; customer_phone: string | null;
  discount_pct: number; status: string; valid_until: string | null; note: string | null; total_mrp: number | null; total: number | null;
  created_at: string; made_by: string | null; lines: QLine[]; partner_order_id: string | null;
}

export default function Page() { return <Suspense fallback={<p className="text-sm text-ms-muted">Loading…</p>}><Quotes /></Suspense>; }

function Quotes() {
  const params = useSearchParams();
  const [rows, setRows] = useState<Quote[]>([]);
  const [open, setOpen] = useState<Quote | 'new' | null>(params.get('lead') ? 'new' : null);
  const load = useCallback(async () => {
    const { data } = await supabase.from('partner_quote_list').select('*').order('created_at', { ascending: false }).limit(200);
    const list = (data as Quote[]) || []; setRows(list);
    setOpen((o) => (o && o !== 'new' ? list.find((x) => x.id === o.id) || null : o));
  }, []);
  useEffect(() => { load(); }, [load]);
  return (
    <>
      <PageHeader title="Customer quotes" subtitle="Quote your customers at MRP with a discount up to your limit. A won quote becomes an order to us in one tap."
        actions={<Button onClick={() => setOpen(open ? null : 'new')}>{open ? 'Close' : 'New quote'}</Button>} />
      {open && <Editor key={open === 'new' ? 'new' : open.id} q={open === 'new' ? null : open}
        preset={{ lead_id: params.get('lead') || '', customer_name: params.get('name') || '', customer_city: params.get('city') || '' }}
        onSaved={(id) => { load().then(() => setOpen((o) => o)); if (open === 'new') setOpen({ id } as Quote); }} />}
      {rows.length === 0 ? <Card><p className="text-sm text-ms-muted">No quotes yet.</p></Card> : (
        <Table head={['Quote', 'Customer', 'Made by', 'Status', 'Valid until', 'Total']}>
          {rows.map((q) => (
            <tr key={q.id} className="cursor-pointer border-t border-ms-line hover:bg-ms-surface-2" onClick={() => setOpen(q)}>
              <td className="py-2 pr-3 font-medium underline">{q.number}</td>
              <td className="py-2 pr-3">{q.customer_name}<div className="text-xs text-ms-muted">{q.customer_city}</div></td>
              <td className="py-2 pr-3 text-xs">{q.made_by || '—'}</td>
              <td className="py-2 pr-3"><Badge tone={QUOTE_STATUS[q.status]?.tone || 'neutral'}>{QUOTE_STATUS[q.status]?.label || q.status}</Badge></td>
              <td className="py-2 pr-3 text-xs">{shortDate(q.valid_until)}</td>
              <td className="py-2 pr-3">{money(q.total)}{q.discount_pct > 0 && <div className="text-xs text-ms-muted">{q.discount_pct}% off MRP</div>}</td>
            </tr>
          ))}
        </Table>
      )}
    </>
  );
}

function Editor({ q, preset, onSaved }: { q: Quote | null; preset: { lead_id: string; customer_name: string; customer_city: string }; onSaved: (id: string) => void }) {
  const { home } = usePartner();
  const router = useRouter();
  const [f, setF] = useState({
    customer_name: q?.customer_name || preset.customer_name, customer_city: q?.customer_city || preset.customer_city,
    customer_phone: q?.customer_phone || '', discount_pct: String(q?.discount_pct ?? 0), valid_until: q?.valid_until || '', note: q?.note || '',
  });
  const [lines, setLines] = useState<QLine[]>(q?.lines || []);
  const [search, setSearch] = useState('');
  const [found, setFound] = useState<CatalogueItem[]>([]);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  useEffect(() => {
    if (search.trim().length < 2) { setFound([]); return; }
    const t = setTimeout(async () => {
      const { data } = await supabase.rpc('os_partner_catalogue', { p_search: search.trim(), p_brand: null });
      setFound(((data as CatalogueItem[]) || []).slice(0, 8));
    }, 250);
    return () => clearTimeout(t);
  }, [search]);
  const disc = Number(f.discount_pct) || 0;
  const mrp = useMemo(() => lines.reduce((s, l) => s + l.qty * l.unit_mrp, 0), [lines]);
  const save = async (status?: string) => {
    setMsg(null);
    const { data, error } = await supabase.rpc('os_partner_quote_save', { p: { id: q?.id, lead_id: q?.lead_id || preset.lead_id || null, ...f, status, lines } });
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return null; }
    setMsg({ tone: 'ok', text: status === 'sent' ? 'Marked as sent.' : 'Saved.' }); onSaved(data as string); return data as string;
  };
  const toOrder = async () => {
    const id = await save(); if (!id) return;
    const { data, error } = await supabase.rpc('os_partner_order_from_quote', { p_quote: id, p_deliver_to: 'store' });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else router.push(`/p/orders/${data}`);
  };
  const shareText = `${home.partner.name}: quote ${q?.number || ''} for ${f.customer_name}\n` +
    lines.map((l) => `${l.qty} × ${l.description}${l.finish_note ? ` (${l.finish_note})` : ''}: ${money(l.qty * l.unit_mrp * (1 - disc / 100))}`).join('\n') +
    `\nTotal ${money(mrp * (1 - disc / 100))} incl. GST`;
  return (
    <Card title={q ? `Quote ${q.number || ''}` : 'New quote'} className="mb-5">
      <div className="grid gap-3 sm:grid-cols-3">
        <Field label="Customer"><Input value={f.customer_name} onChange={(e) => setF({ ...f, customer_name: e.target.value })} /></Field>
        <Field label="City"><Input value={f.customer_city} onChange={(e) => setF({ ...f, customer_city: e.target.value })} /></Field>
        <Field label="Phone"><Input value={f.customer_phone} onChange={(e) => setF({ ...f, customer_phone: e.target.value })} /></Field>
        <Field label="Discount off MRP (%)" hint="Up to your limit"><Input value={f.discount_pct} onChange={(e) => setF({ ...f, discount_pct: e.target.value })} /></Field>
        <Field label="Valid until" hint="15 days if left blank"><Input type="date" value={f.valid_until} onChange={(e) => setF({ ...f, valid_until: e.target.value })} /></Field>
        <Field label="Note"><Input value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} /></Field>
      </div>
      <div className="mt-4">
        <Table head={['Item', 'Finish / note', 'Qty', 'MRP each', 'Amount', '']}>
          {lines.map((l, i) => (
            <tr key={i} className="border-t border-ms-line">
              <td className="py-2 pr-3">{l.description}</td>
              <td className="py-2 pr-3"><Input value={l.finish_note || ''} onChange={(e) => setLines(lines.map((x, k) => k === i ? { ...x, finish_note: e.target.value } : x))} /></td>
              <td className="py-2 pr-3"><Input className="w-16" value={String(l.qty)} onChange={(e) => setLines(lines.map((x, k) => k === i ? { ...x, qty: Math.max(1, Number(e.target.value) || 1) } : x))} /></td>
              <td className="py-2 pr-3">{l.product_id ? money(l.unit_mrp) : <Input className="w-28" value={String(l.unit_mrp || '')} onChange={(e) => setLines(lines.map((x, k) => k === i ? { ...x, unit_mrp: Number(e.target.value) || 0 } : x))} />}</td>
              <td className="py-2 pr-3">{money(l.qty * l.unit_mrp * (1 - disc / 100))}</td>
              <td className="py-2 pr-3"><Button size="sm" variant="ghost" onClick={() => setLines(lines.filter((_, k) => k !== i))}>Remove</Button></td>
            </tr>
          ))}
        </Table>
        <div className="mt-2 text-sm">MRP {money(mrp)} · after {disc}% off: <span className="font-semibold">{money(mrp * (1 - disc / 100))}</span> incl. GST</div>
        <div className="relative mt-3 max-w-md">
          <Input value={search} onChange={(e) => setSearch(e.target.value)} placeholder="Add from the catalogue: type a name or code" />
          {found.length > 0 && (
            <div className="absolute z-10 mt-1 w-full rounded-ms border border-ms-line bg-ms-surface shadow">
              {found.map((p) => (
                <button key={p.id} className="block w-full px-3 py-2 text-left text-sm hover:bg-ms-surface-2"
                  onClick={() => { setLines([...lines, { product_id: p.id, description: p.name, qty: 1, finish_note: null, unit_mrp: p.mrp }]); setSearch(''); }}>
                  {p.name} <span className="text-ms-muted">· {p.brand} · {money(p.mrp)}</span>
                </button>
              ))}
            </div>
          )}
          <button className="mt-2 text-sm underline" onClick={() => setLines([...lines, { product_id: null, description: 'Custom item', qty: 1, finish_note: null, unit_mrp: 0 }])}>
            Add an item not in the catalogue
          </button>
        </div>
      </div>
      {msg && <div className="mt-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mt-4 flex flex-wrap gap-2">
        <Button onClick={() => save()} disabled={!f.customer_name.trim() || lines.length === 0}>Save</Button>
        {q && <Button variant="ghost" onClick={() => save('sent')}>Mark as sent</Button>}
        {q && f.customer_phone && <a href={waHref(f.customer_phone, shareText)} target="_blank" rel="noreferrer"><Button variant="ghost">Send on WhatsApp</Button></a>}
        {q && !q.partner_order_id && <Button variant="accent" onClick={toOrder}>Customer said yes: order from us</Button>}
        {q?.partner_order_id && <Button variant="ghost" onClick={() => router.push(`/p/orders/${q.partner_order_id}`)}>Open the order</Button>}
        {q && <Select className="w-36" value={q.status} onChange={(e) => save(e.target.value)}>
          {Object.entries(QUOTE_STATUS).map(([k, s]) => <option key={k} value={k}>{s.label}</option>)}
        </Select>}
      </div>
    </Card>
  );
}
