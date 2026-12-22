'use client';

// Monthly sales targets in ₹. The GM or MD set the company target (overall, or per brand and segment); the Sales Head
// splits it per person. Achieved comes from booked orders, so nobody types it.
import { useCallback, useEffect, useState } from 'react';
import { Button, Card, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';
import { monthName, monthStart } from '@/lib/mis';

type Targets = {
  month: string;
  company: { id: string; brand_id: string | null; brand: string | null; segment_code: string | null; segment: string | null; amount: number; achieved: number }[];
  people: { user_id: string; name: string; role: string; amount: number | null; achieved: number }[];
  can: { company: boolean; people: boolean };
};

function Progress({ amount, achieved }: { amount: number | null; achieved: number }) {
  const p = amount ? Math.min(100, (achieved / amount) * 100) : 0;
  return (
    <div className="min-w-[120px]">
      <div className="h-2 rounded-[4px] bg-ms-surface-2"><div className={`h-2 rounded-[4px] ${p >= 100 ? 'bg-ms-ok' : 'bg-ms-muted'}`} style={{ width: `${p}%` }} /></div>
      <div className="mt-1 text-xs text-ms-muted">{amount ? `${Math.round((achieved / amount) * 100)}%` : 'No target'}</div>
    </div>
  );
}

export default function TargetsPage() {
  const [month, setMonth] = useState(monthStart());
  const [t, setT] = useState<Targets | null>(null);
  const [brands, setBrands] = useState<{ id: string; name: string }[]>([]);
  const [segs, setSegs] = useState<{ code: string; name: string }[]>([]);
  const [draft, setDraft] = useState<Record<string, string>>({});
  const [add, setAdd] = useState({ brand_id: '', segment_code: '', amount: '' });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('os_targets', { p_month: month });
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setT(data as Targets);
    setDraft(Object.fromEntries(((data as Targets).people || []).map((p) => [p.user_id, p.amount ? String(p.amount) : ''])));
  }, [month]);
  useEffect(() => { load(); }, [load]);
  useEffect(() => {
    supabase.from('brands').select('id,name').order('name').then(({ data }) => setBrands(data || []));
    supabase.from('sales_segments').select('code,name').order('sort').then(({ data }) => setSegs(data || []));
  }, []);

  const save = async (p: Record<string, unknown>, ok: string) => {
    setMsg(null);
    const { error } = await supabase.rpc('os_target_save', { p: { month, ...p } });
    setMsg(error ? { tone: 'bad', text: rpcError(error) } : { tone: 'ok', text: ok });
    if (!error) load();
  };
  const shift = (n: number) => { const d = new Date(month + 'T00:00:00'); d.setMonth(d.getMonth() + n); setMonth(monthStart(d)); };
  const companyTotal = t?.company.filter((c) => !c.brand_id && !c.segment_code).reduce((a, c) => a + Number(c.amount), 0) || 0;
  const split = t?.people.reduce((a, p) => a + Number(p.amount || 0), 0) || 0;

  return (
    <>
      <PageHeader title="Sales targets" subtitle="What each month should bring in. The GM sets the company target; the Sales Head shares it out per person." />
      <div className="mb-4 flex items-center gap-2">
        <Button size="sm" variant="ghost" onClick={() => shift(-1)}>← Earlier</Button>
        <b className="min-w-[140px] text-center">{monthName(month)}</b>
        <Button size="sm" variant="ghost" onClick={() => shift(1)}>Later →</Button>
      </div>
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {!t ? <p className="text-sm text-ms-muted">Loading…</p> : (
        <div className="grid gap-4 lg:grid-cols-2">
          <Card title="Company target">
            {t.company.length === 0 ? <p className="mb-3 text-sm text-ms-muted">No target set for this month.</p> : (
              <Table head={['For', 'Target', 'Booked', 'Progress', '']}>
                {t.company.map((c) => (
                  <tr key={c.id} className="border-t border-ms-line">
                    <td className="py-2 pr-3">{[c.brand, c.segment].filter(Boolean).join(' · ') || 'Whole company'}</td>
                    <td className="py-2 pr-3">{money(c.amount)}</td>
                    <td className="py-2 pr-3">{money(c.achieved)}</td>
                    <td className="py-2 pr-3"><Progress amount={c.amount} achieved={c.achieved} /></td>
                    <td className="py-2">{t.can.company && <Button size="sm" variant="ghost"
                      onClick={() => save({ brand_id: c.brand_id, segment_code: c.segment_code, amount: 0 }, 'Target removed.')}>Remove</Button>}</td>
                  </tr>
                ))}
              </Table>
            )}
            {t.can.company && (
              <div className="mt-4 grid gap-2 sm:grid-cols-4 sm:items-end">
                <Field label="Brand"><Select value={add.brand_id} onChange={(e) => setAdd({ ...add, brand_id: e.target.value })}>
                  <option value="">All brands</option>{brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</Select></Field>
                <Field label="Segment"><Select value={add.segment_code} onChange={(e) => setAdd({ ...add, segment_code: e.target.value })}>
                  <option value="">All segments</option>{segs.map((s) => <option key={s.code} value={s.code}>{s.name}</option>)}</Select></Field>
                <Field label="Target (₹)"><Input type="number" min={0} value={add.amount} onChange={(e) => setAdd({ ...add, amount: e.target.value })} /></Field>
                <Button onClick={() => { save({ ...add, amount: Number(add.amount) || 0 }, 'Target saved.'); setAdd({ brand_id: '', segment_code: '', amount: '' }); }}
                  disabled={!add.amount}>Save target</Button>
              </div>
            )}
          </Card>
          <Card title="Per person">
            {t.can.people && companyTotal > 0 && (
              <p className={`mb-3 text-sm ${Math.round(split) === Math.round(companyTotal) ? 'text-ms-ok' : 'text-ms-warn'}`}>
                Shared out {money(split)} of the company target {money(companyTotal)}
                {Math.round(split) !== Math.round(companyTotal) && ` · ${money(companyTotal - split)} still to share`}
              </p>
            )}
            {t.people.length === 0 ? <p className="text-sm text-ms-muted">No salespeople to show.</p> : (
              <Table head={['Person', 'Target (₹)', 'Booked', 'Progress']}>
                {t.people.map((p) => (
                  <tr key={p.user_id} className="border-t border-ms-line">
                    <td className="py-2 pr-3">{p.name}<div className="text-xs text-ms-muted">{p.role}</div></td>
                    <td className="py-2 pr-3">{t.can.people ? (
                      <Input type="number" min={0} className="w-32" value={draft[p.user_id] || ''}
                        onChange={(e) => setDraft({ ...draft, [p.user_id]: e.target.value })}
                        onBlur={() => { if ((draft[p.user_id] || '') !== (p.amount ? String(p.amount) : '')) save({ user_id: p.user_id, amount: Number(draft[p.user_id]) || 0 }, `Target for ${p.name} saved.`); }} />
                    ) : money(p.amount)}</td>
                    <td className="py-2 pr-3">{money(p.achieved)}</td>
                    <td className="py-2"><Progress amount={p.amount} achieved={p.achieved} /></td>
                  </tr>
                ))}
              </Table>
            )}
            {t.can.people && <p className="mt-2 text-xs text-ms-muted">Type a target and click away to save it. Leave it empty to remove it.</p>}
          </Card>
        </div>
      )}
    </>
  );
}
