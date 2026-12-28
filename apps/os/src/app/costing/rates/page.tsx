'use client';

// Rate master: one rate per material, with history. The Purchase Manager or Cost Accountant proposes a new
// rate, the GM / MD sees which sheets it moves and approves it. On its date every sheet using it is recalculated;
// product MRPs change only when someone approves an MRP change.

import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { COST_GROUPS, MATERIAL_KIND, type MaterialRow, type RateRow, UNITS, pct, rupees } from '@/lib/costing';
import { rpcError, when } from '@/lib/sales';

interface Impact { sheet_id: string; sheet_name: string; type_label: string | null; product_name: string | null; status: string; unit_cost: number; new_unit_cost: number; delta: number; current_mrp: number | null; margin_now: number | null; margin_new: number | null }
const today = () => new Date().toISOString().slice(0, 10);

export default function Rates() {
  const access = useWorkspaceAccess();
  const [mats, setMats] = useState<MaterialRow[]>([]);
  const [rates, setRates] = useState<RateRow[]>([]);
  const [top, setTop] = useState(false);
  const [kind, setKind] = useState('');
  const [view, setView] = useState<'grades' | 'one_off' | 'all'>('grades');
  const [newGrade, setNewGrade] = useState<{ group: string; name: string; rate: string } | null>(null);
  const [q, setQ] = useState('');
  const [propose, setPropose] = useState<{ id: string; rate: string; date: string; note: string } | null>(null);
  const [editMat, setEditMat] = useState<{ id: string | null; name: string; code: string; kind: string; unit: string; wastage_pct: string; notes: string } | null>(null);
  const [impact, setImpact] = useState<{ rate: string; rows: Impact[] } | null>(null);
  const [notes, setNotes] = useState<Record<string, string>>({});
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [info, setInfo] = useState('');

  const load = useCallback(async () => {
    const [m, r, t] = await Promise.all([
      supabase.from('cost_material_list').select('*').order('kind').order('name'),
      supabase.from('cost_rate_list').select('*').order('proposed_at', { ascending: false }).limit(200),
      supabase.rpc('os_is_top_exec'),
    ]);
    setMats((m.data as MaterialRow[]) || []);
    setRates((r.data as RateRow[]) || []);
    setTop(t.data === true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const run = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setError(''); setInfo('');
    const { data, error: e } = await supabase.rpc(fn, args);
    setBusy(false);
    if (e) { setError(rpcError(e)); return null; }
    setInfo(ok);
    await load();
    return data ?? true;
  };
  const showImpact = async (rateId: string) => {
    const { data, error: e } = await supabase.rpc('os_rate_impact', { p_rate: rateId });
    if (e) return setError(rpcError(e));
    setImpact({ rate: rateId, rows: (data as Impact[]) || [] });
  };

  const canPropose = access.can('costing', 'edit') || access.can('costing', 'create') || top;
  const pending = rates.filter((r) => r.status === 'proposed');
  const history = rates.filter((r) => r.status !== 'proposed').slice(0, 40);
  const s = q.trim().toLowerCase();
  const gOrder = (m: MaterialRow) => COST_GROUPS.findIndex((g) => g.code === m.cost_group);
  const shown = useMemo(() => mats
    .filter((m) => (view === 'all' ? true : view === 'grades' ? !!m.cost_group && !m.is_one_off : !!m.is_one_off))
    .filter((m) => (!kind || m.kind === kind) && (!s || m.name.toLowerCase().includes(s) || m.code.toLowerCase().includes(s)))
    .sort((x, y) => (view === 'all' ? 0 : gOrder(x) - gOrder(y) || (y.sheet_count || 0) - (x.sheet_count || 0))), [mats, kind, s, view]); // eslint-disable-line react-hooks/exhaustive-deps

  return (
    <>
      <PageHeader title="Rates" subtitle="Material grades used in costing, in the order of the costing sheet. Rename a grade with Edit (e.g. Agora, Rehau). A new rate takes effect only after GM / MD approval, and every costing using the grade moves with it."
        actions={canPropose && <div className="flex gap-2">
          <Button variant="ghost" onClick={() => setNewGrade({ group: 'fabric', name: '', rate: '' })}>New grade</Button>
          <Button variant="ghost" onClick={() => setEditMat({ id: null, name: '', code: '', kind: 'metal', unit: 'kg', wastage_pct: '', notes: '' })}>New other material</Button>
        </div>} />
      {newGrade && (
        <Card title="New grade" className="mb-5">
          <div className="grid gap-3 sm:grid-cols-3">
            <Field label="Material"><Select value={newGrade.group} onChange={(e) => setNewGrade({ ...newGrade, group: e.target.value })}>
              {COST_GROUPS.map((g) => <option key={g.code} value={g.code}>{g.label}</option>)}</Select></Field>
            <Field label="Grade name"><Input value={newGrade.name} placeholder="Agora / Rehau / Jindal 6063" onChange={(e) => setNewGrade({ ...newGrade, name: e.target.value })} /></Field>
            <Field label={`Rate (₹ per ${COST_GROUPS.find((g) => g.code === newGrade.group)?.unit})`}><Input value={newGrade.rate} inputMode="decimal" onChange={(e) => setNewGrade({ ...newGrade, rate: e.target.value.replace(/[^\d.]/g, '') })} /></Field>
          </div>
          <div className="mt-3 flex gap-2">
            <Button disabled={busy || !newGrade.name.trim() || !Number(newGrade.rate)} onClick={async () => {
              if (await run('os_cost_grade_add', { p_group: newGrade.group, p_name: newGrade.name, p_rate: Number(newGrade.rate) }, 'Grade added. Its rate goes to the GM / MD for approval.')) setNewGrade(null);
            }}>Add grade</Button>
            <Button variant="ghost" onClick={() => setNewGrade(null)}>Close</Button>
          </div>
        </Card>
      )}
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {info && <div className="mb-3"><Notice tone="ok">{info}</Notice></div>}

      {pending.length > 0 && (
        <Card title={`Rate changes to approve (${pending.length})`} className="mb-5">
          <div className="space-y-3">
            {pending.map((r) => (
              <div key={r.id} className="rounded-ms border border-ms-line p-3 text-sm">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <div><b>{r.material_name}</b>: {rupees(r.current_rate)} → <b>{rupees(r.rate)}</b>/{r.unit}
                    {r.current_rate != null && Number(r.current_rate) > 0 && <span className={Number(r.rate) > Number(r.current_rate) ? 'text-ms-bad' : 'text-ms-ok'}> ({pct((Number(r.rate) / Number(r.current_rate) - 1) * 100)})</span>}
                    <div className="text-xs text-ms-muted">From {when(r.effective_from, false)} · proposed by {r.proposed_by_name} {r.note ? `· “${r.note}”` : ''}</div></div>
                  <Button size="sm" variant="ghost" onClick={() => (impact?.rate === r.id ? setImpact(null) : showImpact(r.id))}>{impact?.rate === r.id ? 'Hide impact' : 'Impact on sheets'}</Button>
                </div>
                {impact?.rate === r.id && (
                  <div className="mt-3">
                    {impact.rows.length === 0 ? <p className="text-xs text-ms-muted">No sheet uses this material.</p> : (
                      <Table head={['Sheet', 'Product', 'Unit cost', 'New', 'Margin at MRP']}>
                        {impact.rows.slice(0, 30).map((x) => (
                          <tr key={x.sheet_id}>
                            <td>{x.sheet_name} <span className="text-xs text-ms-muted">{x.type_label}</span></td>
                            <td className="text-xs">{x.product_name || '—'}</td>
                            <td className="tabular-nums">{rupees(x.unit_cost)}</td>
                            <td className={`tabular-nums ${Number(x.delta) > 0 ? 'text-ms-bad' : 'text-ms-ok'}`}>{rupees(x.new_unit_cost)} ({Number(x.delta) > 0 ? '+' : ''}{rupees(x.delta)})</td>
                            <td className="tabular-nums">{pct(x.margin_now)} → <b>{pct(x.margin_new)}</b></td>
                          </tr>
                        ))}
                      </Table>
                    )}
                    {impact.rows.length > 30 && <p className="mt-1 text-xs text-ms-muted">and {impact.rows.length - 30} more sheets.</p>}
                  </div>
                )}
                {top && (
                  <div className="mt-3 flex flex-wrap items-center gap-2">
                    <Input placeholder="Note (needed to reject)" value={notes[r.id] || ''} onChange={(e) => setNotes({ ...notes, [r.id]: e.target.value })} className="w-64" />
                    <Button size="sm" variant="accent" disabled={busy} onClick={() => run('os_rate_decide', { p_rate: r.id, p_approve: true, p_note: notes[r.id] || null }, 'Rate approved. Sheets using it are recalculated on its date.')}>Approve</Button>
                    <Button size="sm" variant="ghost" disabled={busy} onClick={() => run('os_rate_decide', { p_rate: r.id, p_approve: false, p_note: notes[r.id] || null }, 'Rate rejected.')}>Reject</Button>
                  </div>
                )}
              </div>
            ))}
          </div>
        </Card>
      )}

      {editMat && (
        <Card title={editMat.id ? 'Edit material' : 'New material'} className="mb-5">
          <div className="grid gap-3 sm:grid-cols-3">
            <Field label="Name"><Input value={editMat.name} onChange={(e) => setEditMat({ ...editMat, name: e.target.value })} placeholder="Aluminium 6063" /></Field>
            <Field label="Code (optional)"><Input value={editMat.code} onChange={(e) => setEditMat({ ...editMat, code: e.target.value })} /></Field>
            <Field label="Kind"><Select value={editMat.kind} onChange={(e) => setEditMat({ ...editMat, kind: e.target.value })}>
              {Object.entries(MATERIAL_KIND).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</Select></Field>
            <Field label="Unit"><Select value={editMat.unit} onChange={(e) => setEditMat({ ...editMat, unit: e.target.value })}>
              {UNITS.map((u) => <option key={u} value={u}>{u}</option>)}</Select></Field>
            <Field label="Wastage %" hint="Empty = the default for its kind"><Input value={editMat.wastage_pct} inputMode="decimal" onChange={(e) => setEditMat({ ...editMat, wastage_pct: e.target.value.replace(/[^\d.]/g, '') })} /></Field>
            <Field label="Notes"><Input value={editMat.notes} onChange={(e) => setEditMat({ ...editMat, notes: e.target.value })} /></Field>
          </div>
          <div className="mt-3 flex gap-2">
            <Button disabled={busy || !editMat.name.trim()} onClick={async () => {
              const { id, ...p } = editMat;
              if (await run('os_material_save', { p_id: id, p }, id ? 'Material saved.' : 'Material added. Propose its rate next.')) setEditMat(null);
            }}>Save</Button>
            <Button variant="ghost" onClick={() => setEditMat(null)}>Close</Button>
          </div>
        </Card>
      )}

      <div className="mb-3 flex flex-wrap items-center gap-2">
        {([['grades', 'Costing grades'], ['one_off', 'One-off rates'], ['all', 'All materials incl. store items']] as const).map(([k, l]) => (
          <button key={k} onClick={() => setView(k)} className={`rounded-full border px-3 py-1 text-xs font-semibold ${view === k ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted'}`}>{l}</button>
        ))}
        <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search materials" className="w-full sm:w-64" />
        <Select value={kind} onChange={(e) => setKind(e.target.value)} className="w-44">
          <option value="">All kinds</option>{Object.entries(MATERIAL_KIND).map(([k, l]) => <option key={k} value={k}>{l}</option>)}
        </Select>
      </div>
      <Table head={['Material', 'Kind', 'Rate', 'Since', 'Wastage', 'Sheets', '']}>
        {shown.map((m) => (
          <tr key={m.id}>
            <td><div className="font-semibold">{m.name}</div><div className="text-xs text-ms-muted">{m.code}</div></td>
            <td className="text-xs">{m.cost_group ? COST_GROUPS.find((g) => g.code === m.cost_group)?.label : MATERIAL_KIND[m.kind]} · {m.unit}</td>
            <td className="tabular-nums">{m.rate == null ? <Badge tone="bad">No rate</Badge> : <>{rupees(m.rate)}/{m.unit}</>}
              {m.proposed > 0 && <div className="text-xs text-ms-warn">{m.proposed} change waiting</div>}</td>
            <td className="text-xs text-ms-muted">{m.rate_from ? when(m.rate_from, false) : '—'}</td>
            <td className="text-xs">{Number(m.wastage_used)}%{m.wastage_pct == null ? ' (default)' : ''}</td>
            <td className="tabular-nums">{m.sheet_count}</td>
            <td className="whitespace-nowrap text-right">
              {propose?.id === m.id ? (
                <div className="flex flex-wrap items-center justify-end gap-1">
                  <Input value={propose.rate} placeholder="₹ rate" inputMode="decimal" className="w-24" onChange={(e) => setPropose({ ...propose, rate: e.target.value.replace(/[^\d.]/g, '') })} />
                  <Input type="date" value={propose.date} className="w-36" onChange={(e) => setPropose({ ...propose, date: e.target.value })} />
                  <Input value={propose.note} placeholder="Why (vendor quote…)" className="w-40" onChange={(e) => setPropose({ ...propose, note: e.target.value })} />
                  <Button size="sm" disabled={busy || !Number(propose.rate)} onClick={async () => {
                    if (await run('os_rate_propose', { p_material: m.id, p_rate: Number(propose.rate), p_effective: propose.date, p_note: propose.note || null }, 'Proposed. The GM / MD approves it.')) setPropose(null);
                  }}>Propose</Button>
                  <Button size="sm" variant="ghost" onClick={() => setPropose(null)}>✕</Button>
                </div>
              ) : canPropose && (
                <div className="flex justify-end gap-1">
                  <Button size="sm" variant="ghost" onClick={() => setPropose({ id: m.id, rate: m.rate != null ? String(m.rate) : '', date: today(), note: '' })}>New rate</Button>
                  <Button size="sm" variant="ghost" onClick={() => setEditMat({ id: m.id, name: m.name, code: m.code, kind: m.kind, unit: m.unit, wastage_pct: m.wastage_pct != null ? String(m.wastage_pct) : '', notes: m.notes || '' })}>Edit</Button>
                </div>
              )}
            </td>
          </tr>
        ))}
      </Table>

      {history.length > 0 && (
        <Card title="Rate history" className="mt-5">
          <ul className="space-y-1 text-sm">
            {history.map((r) => (
              <li key={r.id} className="flex flex-wrap justify-between gap-2">
                <span>{r.material_name}: <b>{rupees(r.rate)}</b>/{r.unit} from {when(r.effective_from, false)}</span>
                <span className="text-xs text-ms-muted">{r.status === 'approved' ? 'Approved' : 'Rejected'}{r.decided_by_name ? ` by ${r.decided_by_name}` : ''}{r.decision_note ? ` · “${r.decision_note}”` : ''}</span>
              </li>
            ))}
          </ul>
        </Card>
      )}
    </>
  );
}
