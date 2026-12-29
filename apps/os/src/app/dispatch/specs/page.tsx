'use client';

// How each product is packed: the boxes one piece goes in (size, weight). Used when an order's boxes are made.
import { useCallback, useEffect, useState } from 'react';
import { Button, Card, Field, Input, Notice, PageHeader, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { rpcError } from '@/lib/sales';
import { count } from '@/lib/dispatch';

interface Spec { product_id: string; product_name: string; boxes: SpecBox[]; note: string | null; updated_by_name: string | null }
interface SpecBox { label: string; l: string; w: string; h: string; kg: string }
const blank = (): SpecBox => ({ label: '', l: '', w: '', h: '', kg: '' });

export default function PackingSpecs() {
  const [rows, setRows] = useState<Spec[]>([]);
  const [q, setQ] = useState('');
  const [found, setFound] = useState<{ id: string; name: string }[]>([]);
  const [edit, setEdit] = useState<{ id: string; name: string; boxes: SpecBox[]; note: string } | null>(null);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const { data } = await allPages(() => supabase.from('packing_spec_list').select('*').order('product_name').order('product_id'));
    setRows((data as Spec[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  useEffect(() => {
    if (q.trim().length < 2) { setFound([]); return; }
    const t = setTimeout(async () => {
      const { data } = await supabase.from('products').select('id, name').ilike('name', `%${q.trim()}%`).eq('archived', false).limit(8);
      setFound((data as { id: string; name: string }[]) || []);
    }, 250);
    return () => clearTimeout(t);
  }, [q]);

  const open = (id: string, name: string) => {
    const s = rows.find((r) => r.product_id === id);
    setEdit({ id, name, note: s?.note || '', boxes: s?.boxes?.length ? s.boxes.map((b) => ({ label: String(b.label ?? ''), l: String(b.l ?? ''), w: String(b.w ?? ''), h: String(b.h ?? ''), kg: String(b.kg ?? '') })) : [blank()] });
    setQ(''); setFound([]);
  };
  const save = async () => {
    if (!edit) return;
    const boxes = edit.boxes.filter((b) => b.label.trim()).map((b) => ({ label: b.label.trim(), l: Number(b.l) || null, w: Number(b.w) || null, h: Number(b.h) || null, kg: Number(b.kg) || null }));
    const { error } = await supabase.rpc('os_packing_spec_save', { p_product: edit.id, p_boxes: boxes, p_note: edit.note || null });
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: `Saved: ${edit.name} packs in ${count(boxes.length, 'box', 'boxes')}.` }); setEdit(null); load();
  };
  const setBox = (i: number, k: keyof SpecBox, v: string) => setEdit((e) => e && { ...e, boxes: e.boxes.map((b, j) => (j === i ? { ...b, [k]: v } : b)) });

  return (
    <>
      <PageHeader title="How products are packed" subtitle="The boxes one piece of a product goes in. Without this, each piece is one box sized from the product plus a margin." />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="grid gap-6 lg:grid-cols-[1fr_420px]">
        <Card title={`Products with a packing list (${rows.length})`}>
          {rows.length === 0 ? <p className="text-sm text-ms-muted">None yet. Find a product on the right to add one.</p> : (
            <Table head={['Product', 'Boxes per piece', '']}>
              {rows.map((r) => (
                <tr key={r.product_id} className="border-t border-ms-line">
                  <td className="py-2 pr-3">{r.product_name}</td>
                  <td className="py-2 pr-3 text-ms-muted">{r.boxes.map((b) => b.label).join(', ')}</td>
                  <td className="py-2 text-right"><button className="text-sm hover:underline" onClick={() => open(r.product_id, r.product_name)}>Change</button></td>
                </tr>
              ))}
            </Table>
          )}
        </Card>
        <Card title={edit ? edit.name : 'Add or change'}>
          {!edit ? (
            <>
              <Field label="Find a product"><Input value={q} placeholder="e.g. Madrid" onChange={(e) => setQ(e.target.value)} /></Field>
              <div className="mt-2 grid gap-1">{found.map((p) => <button key={p.id} className="rounded-ms px-2 py-1 text-left text-sm hover:bg-ms-surface" onClick={() => open(p.id, p.name)}>{p.name}</button>)}</div>
            </>
          ) : (
            <div className="grid gap-3">
              {edit.boxes.map((b, i) => (
                <div key={i} className="grid grid-cols-[2fr_repeat(4,1fr)] gap-2">
                  <Input value={b.label} placeholder={`Box ${i + 1}, e.g. Frame`} onChange={(e) => setBox(i, 'label', e.target.value)} />
                  <Input value={b.l} placeholder="L cm" inputMode="decimal" onChange={(e) => setBox(i, 'l', e.target.value)} />
                  <Input value={b.w} placeholder="W cm" inputMode="decimal" onChange={(e) => setBox(i, 'w', e.target.value)} />
                  <Input value={b.h} placeholder="H cm" inputMode="decimal" onChange={(e) => setBox(i, 'h', e.target.value)} />
                  <Input value={b.kg} placeholder="kg" inputMode="decimal" onChange={(e) => setBox(i, 'kg', e.target.value)} />
                </div>
              ))}
              <div><Button size="sm" variant="ghost" onClick={() => setEdit({ ...edit, boxes: [...edit.boxes, blank()] })}>+ Another box</Button></div>
              <Field label="Packing note (optional)"><Input value={edit.note} placeholder="e.g. Rain cover over the cushions" onChange={(e) => setEdit({ ...edit, note: e.target.value })} /></Field>
              <div className="flex gap-2"><Button onClick={save}>Save</Button><Button variant="ghost" onClick={() => setEdit(null)}>Close</Button></div>
              <p className="text-xs text-ms-muted">Leave every box name empty and save to remove the packing list.</p>
            </div>
          )}
        </Card>
      </div>
    </>
  );
}
