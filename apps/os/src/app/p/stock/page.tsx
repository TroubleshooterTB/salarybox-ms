'use client';

// My stock: pieces we delivered to your store, minus what you sold. Mark a piece sold when a customer buys it;
// the reorder suggestion is one month of your sales (last 90 days) less what you have.
import { useCallback, useEffect, useState } from 'react';
import { Button, Card, Field, Input, Notice, PageHeader, Select, Stat, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError, when } from '@/lib/sales';
import { readCart, writeCart } from '@/lib/partners';

interface Row { product_id: string; product_name: string; product_code: string | null; mrp: number; on_hand: number; sold_90: number; reorder_hint: number; last_sold: string | null }
interface Move { id: string; product_name: string; qty: number; kind: string; customer_name: string | null; note: string | null; moved_on: string; order_number: string | null }

export default function PortalStock() {
  const [rows, setRows] = useState<Row[]>([]);
  const [moves, setMoves] = useState<Move[]>([]);
  const [sell, setSell] = useState<{ product_id: string; qty: string; kind: string; customer_name: string; note: string } | null>(null);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const [a, b] = await Promise.all([
      supabase.from('partner_stock_list').select('*').order('product_name'),
      supabase.from('partner_stock_move_list').select('*').order('moved_on', { ascending: false }).limit(50),
    ]);
    setRows((a.data as Row[]) || []); setMoves((b.data as Move[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  const save = async () => {
    if (!sell) return;
    setMsg(null);
    const { error } = await supabase.rpc('os_partner_stock_move', { p: { ...sell, qty: Number(sell.qty) } });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: 'Saved.' }); setSell(null); load(); }
  };
  const reorder = () => {
    const cart = readCart();
    for (const r of rows.filter((x) => x.reorder_hint > 0)) {
      const have = cart.find((c) => c.product_id === r.product_id);
      if (have) have.qty = Math.max(have.qty, r.reorder_hint);
      else cart.push({ product_id: r.product_id, description: r.product_name, qty: r.reorder_hint, mrp: r.mrp });
    }
    writeCart(cart);
    setMsg({ tone: 'ok', text: 'Suggested pieces added to your cart.' });
  };
  const toOrder = rows.filter((r) => r.reorder_hint > 0);
  return (
    <>
      <PageHeader title="My stock" subtitle="Pieces we delivered to your store, less what you sold. Mark a piece sold when a customer buys it; we suggest what to reorder from your sales." />
      <div className="mb-4 grid gap-3 sm:grid-cols-3">
        <Stat label="Pieces in stock" value={String(rows.reduce((s, r) => s + Number(r.on_hand), 0))} />
        <Stat label="Sold in the last 90 days" value={String(rows.reduce((s, r) => s + Number(r.sold_90), 0))} />
        <Stat label="Suggested to reorder" value={String(toOrder.reduce((s, r) => s + Number(r.reorder_hint), 0))} />
      </div>
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {toOrder.length > 0 && <div className="mb-3"><Button onClick={reorder}>Add suggested pieces to cart</Button></div>}
      {sell && (
        <Card title={sell.kind === 'sold' ? 'Mark sold' : 'Write off'} className="mb-4">
          <div className="grid gap-3 sm:grid-cols-4">
            <Field label="Pieces"><Input type="number" value={sell.qty} onChange={(e) => setSell({ ...sell, qty: e.target.value })} /></Field>
            <Field label="What happened"><Select value={sell.kind} onChange={(e) => setSell({ ...sell, kind: e.target.value })}>
              <option value="sold">Sold to a customer</option><option value="adjust">Damaged or kept for display</option></Select></Field>
            <Field label="Customer (optional)"><Input value={sell.customer_name} onChange={(e) => setSell({ ...sell, customer_name: e.target.value })} /></Field>
            <Field label="Note"><Input value={sell.note} onChange={(e) => setSell({ ...sell, note: e.target.value })} /></Field>
          </div>
          <div className="mt-3 flex gap-2"><Button onClick={save}>Save</Button><Button variant="ghost" onClick={() => setSell(null)}>Cancel</Button></div>
        </Card>
      )}
      {rows.length === 0 ? <Card><p className="text-sm text-ms-muted">Nothing yet. Pieces appear here once we deliver an order to your store.</p></Card> : (
        <Table head={['Piece', 'MRP', 'In stock', 'Sold (90 days)', 'Reorder', '']}>
          {rows.map((r) => (
            <tr key={r.product_id} className="border-t border-ms-line">
              <td className="py-2 pr-3 font-medium">{r.product_name}<div className="text-xs font-normal text-ms-muted">{r.product_code}{r.last_sold ? ` · last sold ${when(r.last_sold, false)}` : ''}</div></td>
              <td className="py-2 pr-3">{money(r.mrp)}</td>
              <td className="py-2 pr-3 font-semibold">{r.on_hand}</td>
              <td className="py-2 pr-3">{r.sold_90}</td>
              <td className="py-2 pr-3">{r.reorder_hint > 0 ? r.reorder_hint : '—'}</td>
              <td className="py-2 text-right">{r.on_hand > 0 && <Button size="sm" variant="ghost" onClick={() => setSell({ product_id: r.product_id, qty: '1', kind: 'sold', customer_name: '', note: '' })}>Mark sold</Button>}</td>
            </tr>
          ))}
        </Table>
      )}
      {moves.length > 0 && (
        <Card title="Recent entries" className="mt-5">
          <ul className="text-sm">{moves.map((m) => (
            <li key={m.id} className="flex justify-between border-t border-ms-line py-1 first:border-0">
              <span>{when(m.moved_on, false)} · {m.product_name}{m.customer_name ? ` · ${m.customer_name}` : ''}{m.note ? ` · ${m.note}` : ''}</span>
              <span className={m.qty > 0 ? 'text-ms-ok' : ''}>{m.qty > 0 ? `+${m.qty} received${m.order_number ? ` (${m.order_number})` : ''}` : `${m.qty} ${m.kind === 'sold' ? 'sold' : 'written off'}`}</span>
            </li>))}</ul>
        </Card>
      )}
    </>
  );
}
