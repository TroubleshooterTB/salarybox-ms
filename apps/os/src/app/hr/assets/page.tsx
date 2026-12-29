'use client';

// Company items: phones, laptops, tablets, SIMs, tools. Who holds what, issue and take back; the person confirms
// receipt in the app. Leaving staff cannot be settled while an item is still with them.
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { ASSET_KIND, ASSET_STATUS, inr, usePeople } from '@/lib/hr';

interface Asset { id: string; tag: string; kind: string; name: string; serial: string | null; value: number | null; status: string; holder_id: string | null; holder_name: string | null; holder_department: string | null; condition: string | null; note: string | null; last_issue: { id: string; at: string; acked_at: string | null } | null }

export default function AssetsPage() {
  const people = usePeople();
  const [rows, setRows] = useState<Asset[]>([]);
  const [q, setQ] = useState('');
  const [kind, setKind] = useState('');
  const [f, setF] = useState<Record<string, string>>({});
  const [show, setShow] = useState(false);
  const [x, setX] = useState<Record<string, string>>({});
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => { const { data } = await allPages(() => supabase.from('company_asset_list').select('*').order('tag').order('id')); setRows((data as Asset[]) || []); }, []);
  useEffect(() => { load(); }, [load]);
  const run = async (fn: () => PromiseLike<{ error: { message?: string } | null }>, ok: string) => {
    setMsg(null); const { error } = await fn();
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok }); load(); }
  };
  const list = useMemo(() => rows.filter((a) => (!kind || a.kind === kind) && (!q.trim() || `${a.tag} ${a.name} ${a.serial || ''} ${a.holder_name || ''}`.toLowerCase().includes(q.trim().toLowerCase()))), [rows, q, kind]);

  return (
    <>
      <PageHeader title="Company items" subtitle="Phones, laptops, tablets, SIMs and tools: who has what. The person confirms receipt in the app, and a leaving can't be settled while an item is still with them." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-4 grid gap-3 sm:grid-cols-4">
        <Stat label="Items" value={String(rows.filter((a) => a.status !== 'retired').length)} />
        <Stat label="With people" value={String(rows.filter((a) => a.status === 'issued').length)} />
        <Stat label="Not yet confirmed" value={String(rows.filter((a) => a.status === 'issued' && !a.last_issue?.acked_at).length)} />
        <Stat label="Value" value={inr(rows.filter((a) => a.status !== 'retired').reduce((n, a) => n + Number(a.value || 0), 0))} />
      </div>
      <Card title="Items" actions={
        <div className="flex gap-2">
          <Input value={q} placeholder="Search" onChange={(e) => setQ(e.target.value)} />
          <Select value={kind} onChange={(e) => setKind(e.target.value)}><option value="">All kinds</option>{Object.entries(ASSET_KIND).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</Select>
          <Button size="sm" variant="ghost" onClick={() => setShow(!show)}>{show ? 'Close' : 'Add item'}</Button>
        </div>
      }>
        {show && (
          <div className="mb-3 grid items-end gap-2 sm:grid-cols-6">
            <Field label="Kind"><Select value={f.kind || 'phone'} onChange={(e) => setF({ ...f, kind: e.target.value })}>{Object.entries(ASSET_KIND).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</Select></Field>
            <Field label="Name"><Input value={f.name || ''} placeholder="Samsung Galaxy A15" onChange={(e) => setF({ ...f, name: e.target.value })} /></Field>
            <Field label="Serial / IMEI"><Input value={f.serial || ''} onChange={(e) => setF({ ...f, serial: e.target.value })} /></Field>
            <Field label="Value (₹)"><Input type="number" value={f.value || ''} onChange={(e) => setF({ ...f, value: e.target.value })} /></Field>
            <Field label="Tag" hint="Leave empty for the next number"><Input value={f.tag || ''} onChange={(e) => setF({ ...f, tag: e.target.value })} /></Field>
            <Button onClick={() => run(() => supabase.rpc('os_company_asset_save', { p: f }), 'Added.').then(() => { setF({}); setShow(false); })}>Add</Button>
          </div>
        )}
        {list.length === 0 && <p className="text-sm text-ms-muted">No items.</p>}
        {list.map((a) => {
          const st = ASSET_STATUS[a.status];
          return (
            <div key={a.id} className="flex flex-wrap items-center gap-2 border-b border-ms-line py-2 last:border-0">
              <div className="min-w-56 flex-1">
                <p className="font-medium">{a.tag} · {a.name}</p>
                <p className="text-xs text-ms-muted">{[ASSET_KIND[a.kind], a.serial, a.condition, a.value ? inr(a.value) : null].filter(Boolean).join(' · ')}</p>
              </div>
              <Badge tone={st.tone}>{st.label}</Badge>
              {a.status === 'issued' && <span className="text-sm">{a.holder_name} {a.last_issue?.acked_at ? <span className="text-xs text-ms-ok">confirmed</span> : <span className="text-xs text-ms-warn">not confirmed yet</span>} <span className="text-xs text-ms-muted">since {shortDate(a.last_issue?.at)}</span></span>}
              {a.status === 'store' && <>
                <Select value={x[a.id] || ''} onChange={(e) => setX({ ...x, [a.id]: e.target.value })}><option value="">Give to…</option>{people.map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}</Select>
                <Button size="sm" onClick={() => run(() => supabase.rpc('os_company_asset_move', { p_asset: a.id, p_action: 'issue', p_person: x[a.id] || null, p_note: null, p_condition: null }), 'Given. They are asked to confirm.')}>Give</Button>
                <Button size="sm" variant="ghost" onClick={() => run(() => supabase.rpc('os_company_asset_move', { p_asset: a.id, p_action: 'retire', p_person: null, p_note: null, p_condition: null }), 'Retired.')}>Retire</Button>
              </>}
              {['issued', 'repair'].includes(a.status) && <>
                <Button size="sm" variant="ghost" onClick={() => { const c = prompt('Condition on return', 'Good'); if (c !== null) run(() => supabase.rpc('os_company_asset_move', { p_asset: a.id, p_action: 'return', p_person: null, p_note: null, p_condition: c }), 'Taken back.'); }}>Take back</Button>
                {a.status === 'issued' && <Button size="sm" variant="ghost" onClick={() => run(() => supabase.rpc('os_company_asset_move', { p_asset: a.id, p_action: 'repair', p_person: null, p_note: null, p_condition: null }), 'Marked in repair.')}>Repair</Button>}
                <Button size="sm" variant="ghost" onClick={() => { const n = prompt('What happened?'); if (n) run(() => supabase.rpc('os_company_asset_move', { p_asset: a.id, p_action: 'lost', p_person: null, p_note: n, p_condition: null }), 'Marked lost.'); }}>Lost</Button>
                <Button size="sm" variant="ghost" onClick={() => { const n = prompt('Recover the cost instead of the item (GM only). Note:'); if (n) run(() => supabase.rpc('os_company_asset_move', { p_asset: a.id, p_action: 'recovered_cost', p_person: null, p_note: n, p_condition: null }), 'Cost to recover recorded.'); }}>Recover cost</Button>
              </>}
            </div>
          );
        })}
      </Card>
    </>
  );
}
