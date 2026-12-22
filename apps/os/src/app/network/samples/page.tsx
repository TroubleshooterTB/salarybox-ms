'use client';

// Sample sets: each brand's box of swatches and catalogues. It is added by itself, at its full price, to a new
// partner's first order (one per brand on that order).
import { useCallback, useEffect, useState } from 'react';
import { Button, Card, Field, Input, Notice, PageHeader, Select, Table, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';

interface Set { id: string; brand_id: string; brand_name: string; name: string; price: number; contents: string | null; active: boolean }
interface Brand { id: string; name: string }

export default function SampleSets() {
  const [rows, setRows] = useState<Set[]>([]);
  const [brands, setBrands] = useState<Brand[]>([]);
  const [f, setF] = useState({ id: '', brand_id: '', name: '', price: '', contents: '', active: true });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const [a, b] = await Promise.all([
      supabase.from('sample_set_list').select('*').order('brand_name'),
      supabase.from('brands').select('id, name').order('name'),
    ]);
    setRows((a.data as Set[]) || []); setBrands((b.data as Brand[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  const save = async (p: Record<string, unknown>) => {
    setMsg(null);
    const { error } = await supabase.rpc('os_sample_set_save', { p });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) });
    else { setMsg({ tone: 'ok', text: 'Saved.' }); setF({ id: '', brand_id: '', name: '', price: '', contents: '', active: true }); load(); }
  };
  return (
    <>
      <PageHeader title="Sample sets" subtitle="Each brand's box of swatches and catalogues. It is added by itself, at full price, to a new partner's first order." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <Card title={f.id ? 'Change sample set' : 'Add a sample set'} className="mb-4">
        <div className="grid gap-3 sm:grid-cols-4">
          <Field label="Brand"><Select value={f.brand_id} disabled={!!f.id} onChange={(e) => setF({ ...f, brand_id: e.target.value })}>
            <option value="">Pick…</option>{brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</Select></Field>
          <Field label="Name"><Input value={f.name} placeholder="e.g. Swatch box 2027" onChange={(e) => setF({ ...f, name: e.target.value })} /></Field>
          <Field label="Price incl. GST (₹)"><Input type="number" value={f.price} onChange={(e) => setF({ ...f, price: e.target.value })} /></Field>
          <Field label="What's inside"><Input value={f.contents} placeholder="Fabric, rope and coat swatches, catalogues" onChange={(e) => setF({ ...f, contents: e.target.value })} /></Field>
        </div>
        <div className="mt-3 flex items-center gap-3">
          <Toggle checked={f.active} onChange={(v) => setF({ ...f, active: v })} label="Add to first orders" />
          <Button disabled={!f.brand_id || !f.name.trim() || !f.price} onClick={() => save({ ...f, id: f.id || null, price: Number(f.price) })}>Save</Button>
          {f.id && <Button variant="ghost" onClick={() => setF({ id: '', brand_id: '', name: '', price: '', contents: '', active: true })}>Cancel</Button>}
        </div>
      </Card>
      {rows.length === 0 ? <Card><p className="text-sm text-ms-muted">No sample sets yet.</p></Card> : (
        <Table head={['Brand', 'Sample set', 'Price', 'Added to first orders', '']}>
          {rows.map((r) => (
            <tr key={r.id} className="border-t border-ms-line">
              <td className="py-2 pr-3">{r.brand_name}</td>
              <td className="py-2 pr-3 font-medium">{r.name}<div className="text-xs font-normal text-ms-muted">{r.contents}</div></td>
              <td className="py-2 pr-3">{money(r.price)}</td>
              <td className="py-2 pr-3">{r.active ? 'Yes' : 'No'}</td>
              <td className="py-2 text-right"><Button size="sm" variant="ghost" onClick={() => setF({ id: r.id, brand_id: r.brand_id, name: r.name, price: String(r.price), contents: r.contents || '', active: r.active })}>Change</Button></td>
            </tr>
          ))}
        </Table>
      )}
    </>
  );
}
