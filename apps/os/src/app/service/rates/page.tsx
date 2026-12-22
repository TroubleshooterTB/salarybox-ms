'use client';

// What we charge for repair work not covered by warranty. Prices include GST. Operations and the GM change them.
import { useCallback, useEffect, useState } from 'react';
import { Button, Card, Input, Notice, PageHeader, Select, Table, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';
import type { ServiceRate } from '@/lib/service';

interface Form { id: string | null; name: string; unit: string; rate: string; gst_rate: string; hsn: string; active: boolean }
const blank: Form = { id: null, name: '', unit: 'job', rate: '', gst_rate: '18', hsn: '9987', active: true };

export default function Rates() {
  const [rows, setRows] = useState<ServiceRate[]>([]);
  const [canEdit, setCanEdit] = useState(false);
  const [f, setF] = useState<Form | null>(null);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const { data } = await supabase.from('service_rate_list').select('*').order('sort');
    setRows((data as ServiceRate[]) || []);
    const m = await supabase.rpc('os_service_manager');
    setCanEdit(m.data === true);
  }, []);
  useEffect(() => { load(); }, [load]);
  const set = (k: keyof Form, v: string | boolean) => setF((x) => x && { ...x, [k]: v });

  return (
    <>
      <PageHeader title="Repair rates" subtitle="What we charge for work that warranty does not cover. Prices include GST."
        actions={canEdit && !f ? <Button onClick={() => setF({ ...blank })}>Add a rate</Button> : undefined} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {f && (
        <Card title={f.id ? 'Change rate' : 'New rate'} className="mb-4">
          <div className="grid gap-2 sm:grid-cols-6">
            <Input className="sm:col-span-3" value={f.name} onChange={(e) => set('name', e.target.value)} placeholder="Name, e.g. Swing chain replacement" />
            <Input value={f.unit} onChange={(e) => set('unit', e.target.value)} placeholder="Per (job, seat, hour)" aria-label="Unit" />
            <Input inputMode="decimal" value={f.rate} onChange={(e) => set('rate', e.target.value)} placeholder="₹ incl. GST" aria-label="Rate" />
            <Select value={f.gst_rate} onChange={(e) => set('gst_rate', e.target.value)} aria-label="GST">
              {['0', '5', '12', '18', '28'].map((g) => <option key={g} value={g}>GST {g}%</option>)}
            </Select>
            <Input value={f.hsn} onChange={(e) => set('hsn', e.target.value)} placeholder="HSN/SAC" aria-label="HSN or SAC code" />
            <div className="sm:col-span-2"><Toggle checked={f.active} onChange={(v) => set('active', v)} label="In use" /></div>
          </div>
          <div className="mt-3 flex gap-2">
            <Button disabled={!f.name.trim() || !f.rate} onClick={async () => {
              setMsg(null);
              const { error } = await supabase.rpc('os_service_rate_save', { p_id: f.id, p: { name: f.name, unit: f.unit, rate: f.rate, gst_rate: f.gst_rate, hsn: f.hsn, active: f.active } });
              if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
              setF(null); setMsg({ tone: 'ok', text: 'Saved.' }); load();
            }}>Save</Button>
            <Button variant="ghost" onClick={() => setF(null)}>Cancel</Button>
          </div>
        </Card>
      )}
      <Table head={['Work', 'Per', 'Rate', 'GST', '']}>
        {rows.map((r) => (
          <tr key={r.id} className={`border-t border-ms-line ${r.active ? '' : 'text-ms-muted'}`}>
            <td className="py-2 pr-3">{r.name}{!r.active && ' (not in use)'}</td>
            <td className="py-2 pr-3">{r.unit}</td>
            <td className="py-2 pr-3">{money(r.rate)}</td>
            <td className="py-2 pr-3">{Number(r.gst_rate)}%</td>
            <td className="py-2 text-right">{canEdit && <Button size="sm" variant="ghost" onClick={() => setF({ id: r.id, name: r.name, unit: r.unit, rate: String(Number(r.rate)), gst_rate: String(Number(r.gst_rate)), hsn: r.hsn || '', active: r.active })}>Change</Button>}</td>
          </tr>
        ))}
      </Table>
    </>
  );
}
