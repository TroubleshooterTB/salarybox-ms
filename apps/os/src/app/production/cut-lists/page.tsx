'use client';

// Cut lists: for a product, every aluminium / steel piece to cut: profile, part, length in mm, how many per product.
// Cutting plans use these. The Production Engineer and Factory Manager edit them.
import { useCallback, useEffect, useState } from 'react';
import { Button, Card, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { Plus, Trash2 } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { ProductPicker, type PickedProduct } from '@/components/sales/Pickers';

interface Line { material_id: string; part: string; length_mm: string; qty_per_piece: string; angle: string; note: string }
interface Profile { id: string; name: string }
const blank: Line = { material_id: '', part: '', length_mm: '', qty_per_piece: '1', angle: '', note: '' };

export default function CutLists() {
  const [product, setProduct] = useState<PickedProduct | null>(null);
  const [lines, setLines] = useState<Line[]>([]);
  const [profiles, setProfiles] = useState<Profile[]>([]);
  const [canEdit, setCanEdit] = useState(false);
  const [err, setErr] = useState('');
  const [msg, setMsg] = useState('');
  useEffect(() => {
    supabase.rpc('os_cut_profiles').then(({ data, error }) => {
      if (error) return setErr(rpcError(error));
      setProfiles((data as { profiles: Profile[] }).profiles); setCanEdit((data as { can_edit: boolean }).can_edit);
    });
  }, []);
  const load = useCallback(async (p: PickedProduct) => {
    setErr(''); setMsg('');
    const { data, error } = await supabase.rpc('os_cut_list_get', { p_product: p.id, p_order_line: null });
    if (error) return setErr(rpcError(error));
    const rows = (data as { material_id: string; part: string; length_mm: number; qty_per_piece: number; angle: string | null; note: string | null }[])
      .map((r) => ({ material_id: r.material_id, part: r.part, length_mm: String(r.length_mm), qty_per_piece: String(r.qty_per_piece), angle: r.angle || '', note: r.note || '' }));
    setLines(rows.length ? rows : [{ ...blank }]);
  }, []);
  useEffect(() => { if (product) load(product); }, [product, load]);
  const set = (i: number, k: keyof Line, v: string) => setLines(lines.map((l, j) => (j === i ? { ...l, [k]: v } : l)));
  const save = async () => {
    if (!product) return;
    setErr(''); setMsg('');
    const { data, error } = await supabase.rpc('os_cut_list_save', { p_product: product.id, p_order_line: null, p_lines: lines.filter((l) => l.material_id && l.length_mm) });
    if (error) return setErr(rpcError(error));
    setMsg(`Saved ${data} cut${data === 1 ? '' : 's'} for ${product.name}.`); load(product);
  };
  const perProduct = lines.reduce((a, l) => a + (Number(l.length_mm) || 0) * (Number(l.qty_per_piece) || 0), 0);

  return (
    <>
      <PageHeader title="Cut lists" subtitle="The aluminium and steel pieces each product is cut from. Cutting plans lay these onto bars." />
      {msg && <div className="mb-3"><Notice tone="ok">{msg}</Notice></div>}
      {err && <div className="mb-3"><Notice tone="bad">{err}</Notice></div>}
      <Card title="Product" className="mb-4">
        <ProductPicker onPick={setProduct} />
        {product && <p className="mt-2 text-sm"><b>{product.name}</b>{product.code && <span className="text-ms-muted"> · {product.code}</span>}</p>}
      </Card>
      {product && (
        <Card title="Pieces to cut for one product" subtitle={perProduct ? `${(perProduct / 1000).toFixed(2)} m of profile per product (before saw cuts)` : undefined}
          actions={canEdit ? <Button size="sm" onClick={save}>Save cut list</Button> : undefined}>
          {!canEdit && <div className="mb-2"><Notice tone="neutral">Only the Production Engineer or Factory Manager can change cut lists.</Notice></div>}
          <div className="overflow-x-auto"><table className="w-full text-sm">
            <thead className="text-left text-xs text-ms-muted"><tr><th className="p-1">Profile</th><th className="p-1">Part</th><th className="p-1">Length (mm)</th><th className="p-1">Per product</th><th className="p-1">Cut angle</th><th className="p-1" /></tr></thead>
            <tbody>{lines.map((l, i) => (
              <tr key={i}>
                <td className="p-1"><Select value={l.material_id} disabled={!canEdit} onChange={(e) => set(i, 'material_id', e.target.value)} className="min-w-56">
                  <option value="">Pick…</option>{profiles.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}</Select></td>
                <td className="p-1"><Input disabled={!canEdit} value={l.part} onChange={(e) => set(i, 'part', e.target.value)} placeholder="Leg, back rail…" /></td>
                <td className="p-1"><Input disabled={!canEdit} className="w-24" inputMode="decimal" value={l.length_mm} onChange={(e) => set(i, 'length_mm', e.target.value)} /></td>
                <td className="p-1"><Input disabled={!canEdit} className="w-16" inputMode="numeric" value={l.qty_per_piece} onChange={(e) => set(i, 'qty_per_piece', e.target.value)} /></td>
                <td className="p-1"><Input disabled={!canEdit} className="w-20" value={l.angle} onChange={(e) => set(i, 'angle', e.target.value)} placeholder="45°" /></td>
                <td className="p-1">{canEdit && <button title="Remove" onClick={() => setLines(lines.filter((_, j) => j !== i))}><Trash2 className="h-3.5 w-3.5 text-ms-muted" /></button>}</td>
              </tr>))}</tbody>
          </table></div>
          {canEdit && <Button size="sm" variant="ghost" className="mt-2" onClick={() => setLines([...lines, { ...blank, material_id: lines[lines.length - 1]?.material_id || '' }])}><Plus className="h-3.5 w-3.5" /> Add a piece</Button>}
        </Card>
      )}
    </>
  );
}
