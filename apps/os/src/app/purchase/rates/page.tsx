'use client';

// Job work rate card: what each vendor charges per product for a kind of work (wood work, polish, …).
// New job work orders take the product's rate; a higher rate on an order needs the Purchase Manager.
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { money, rpcError } from '@/lib/sales';

interface Rate { id: string; vendor_id: string; vendor_name: string; work_centre_id: string; work_centre_name: string; product_id: string; product_name: string; product_code: string | null; rate: number; note: string | null; can_edit: boolean }
interface VP { vendor_id: string; vendor_name: string; work_centre_id: string; work_centre_name: string }
interface Prod { id: string; name: string; code: string | null }

export default function RateCardPage() {
  const [rows, setRows] = useState<Rate[]>([]);
  const [vps, setVps] = useState<VP[]>([]);
  const [q, setQ] = useState('');
  const [form, setForm] = useState({ pair: '', product: '', productLabel: '', rate: '', note: '' });
  const [prodQ, setProdQ] = useState('');
  const [prods, setProds] = useState<Prod[]>([]);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const [r, v] = await Promise.all([
      allPages(() => supabase.from('vendor_product_rate_list').select('*').order('vendor_name').order('product_name').order('id')),
      allPages(() => supabase.from('vendor_process_list').select('vendor_id, vendor_name, work_centre_id, work_centre_name').order('vendor_name').order('id')),
    ]);
    setRows((r.data as Rate[]) || []);
    setVps((v.data as VP[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  useEffect(() => {
    const t = prodQ.trim();
    if (t.length < 2) { setProds([]); return; }
    const h = setTimeout(() => {
      supabase.from('products').select('id, name, code').eq('archived', false).or(`name.ilike.%${t}%,code.ilike.%${t}%`).limit(10)
        .then(({ data }) => setProds((data as Prod[]) || []));
    }, 250);
    return () => clearTimeout(h);
  }, [prodQ]);

  const s = q.trim().toLowerCase();
  const shown = useMemo(() => rows.filter((r) => !s || [r.vendor_name, r.product_name, r.product_code, r.work_centre_name].some((x) => x?.toLowerCase().includes(s))), [rows, s]);
  const canEdit = rows[0]?.can_edit ?? vps.length > 0;

  async function save(p: Record<string, unknown>, ok: string) {
    setMsg(null);
    const { error } = await supabase.rpc('os_vendor_product_rate_save', { p });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok }); load(); }
  }

  return (
    <>
      <PageHeader title="Job work rate card"
        subtitle="What each vendor charges per product for wood work, polish and other job work. New job work orders take these rates; a higher rate needs the Purchase Manager." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {canEdit && (
        <Card title="Add or change a rate" className="mb-4">
          <div className="grid gap-3 md:grid-cols-4">
            <Field label="Vendor and work"><Select value={form.pair} onChange={(e) => setForm({ ...form, pair: e.target.value })}>
              <option value="">Pick…</option>
              {vps.map((v) => <option key={v.vendor_id + v.work_centre_id} value={v.vendor_id + '|' + v.work_centre_id}>{v.vendor_name} · {v.work_centre_name}</option>)}
            </Select></Field>
            <Field label="Product">
              <Input value={form.product ? form.productLabel : prodQ} placeholder="Type a name or code"
                onChange={(e) => { setForm({ ...form, product: '', productLabel: '' }); setProdQ(e.target.value); }} />
              {!form.product && prods.length > 0 && (
                <ul className="mt-1 max-h-48 overflow-auto rounded-ms border border-ms-line text-sm">
                  {prods.map((p) => <li key={p.id}><button className="w-full px-2 py-1 text-left hover:bg-ms-surface-2"
                    onClick={() => { setForm({ ...form, product: p.id, productLabel: p.name + (p.code ? ' · ' + p.code : '') }); setProds([]); }}>{p.name} <span className="text-ms-muted">{p.code}</span></button></li>)}
                </ul>
              )}
            </Field>
            <Field label="Rate per piece (₹)"><Input type="number" value={form.rate} onChange={(e) => setForm({ ...form, rate: e.target.value })} /></Field>
            <Field label="Note"><Input value={form.note} placeholder="e.g. vendor's own teak" onChange={(e) => setForm({ ...form, note: e.target.value })} /></Field>
          </div>
          <div className="mt-3"><Button disabled={!form.pair || !form.product || !form.rate} onClick={() => {
            const [vendor_id, work_centre_id] = form.pair.split('|');
            save({ vendor_id, work_centre_id, product_id: form.product, rate: Number(form.rate), note: form.note }, 'Rate saved.')
              .then(() => setForm({ pair: form.pair, product: '', productLabel: '', rate: '', note: '' }));
            setProdQ('');
          }}>Save rate</Button></div>
          <p className="mt-2 text-xs text-ms-muted">Vendors and their kinds of work come from Vendors → Job work they do.</p>
        </Card>
      )}
      <div className="mb-3"><Input className="max-w-xs" placeholder="Search vendor, product or work" value={q} onChange={(e) => setQ(e.target.value)} /></div>
      {shown.length === 0 ? <p className="text-sm text-ms-muted">No rates yet.</p> : (
        <div className="overflow-x-auto rounded-ms border border-ms-line">
          <table className="w-full text-sm">
            <thead className="bg-ms-surface-2 text-left text-xs text-ms-muted"><tr>
              <th className="px-3 py-2">Vendor</th><th className="px-3 py-2">Work</th><th className="px-3 py-2">Product</th><th className="px-3 py-2 text-right">Rate</th><th className="px-3 py-2">Note</th><th /></tr></thead>
            <tbody>
              {shown.map((r) => (
                <tr key={r.id} className="border-t border-ms-line">
                  <td className="px-3 py-2">{r.vendor_name}</td><td className="px-3 py-2">{r.work_centre_name}</td>
                  <td className="px-3 py-2">{r.product_name}<div className="text-xs text-ms-muted">{r.product_code}</div></td>
                  <td className="px-3 py-2 text-right font-semibold">{money(r.rate)}</td><td className="px-3 py-2 text-xs">{r.note}</td>
                  <td className="px-3 py-2 text-right">{r.can_edit && <Button size="sm" variant="ghost" onClick={() => save({ id: r.id, remove: true }, 'Rate removed.')}>Remove</Button>}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  );
}
