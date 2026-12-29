'use client';

// One order line's bill of materials and route. Material lines are grouped by material set (each set has its own
// shades and quantity); the route lists the steps in order, each in-house, job work or bought in.
// Drafts are edited here and checked by the Production Engineer; locked BOMs are read-only until reopened.

import Link from 'next/link';
import { useParams, useRouter } from 'next/navigation';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { useSignedUrls } from '@/lib/files';
import { rpcError, when } from '@/lib/sales';
import { dimsText } from '@/lib/design';
import {
  BOM_STATUS, BOM_TONE, LINE_KIND, MODE, MODE_TONE, type BomLine, type BomRow, type BomVersion, type Mode,
  type RouteStep, type WorkCentre, qty,
} from '@/lib/production';

interface MaterialOption { id: string; code: string; name: string; kind: string; unit: string | null }
type LineDraft = Omit<BomLine, 'id' | 'bom_id' | 'sort'> & { key: string };
type StepDraft = { key: string; work_centre_id: string; mode: Mode; plant_id: string | null; planned_days: number; note: string | null };

let seq = 0;
const k = () => `n${++seq}`;
const num = (v: string) => (v.trim() === '' ? null : Number(v));

export default function BomPage() {
  const { id } = useParams<{ id: string }>();
  const router = useRouter();
  const [bom, setBom] = useState<BomRow | null>(null);
  const [versions, setVersions] = useState<BomVersion[]>([]);
  const [viewing, setViewing] = useState<string>(id);
  const [lines, setLines] = useState<BomLine[]>([]);
  const [steps, setSteps] = useState<RouteStep[]>([]);
  const [centres, setCentres] = useState<WorkCentre[]>([]);
  const [materials, setMaterials] = useState<MaterialOption[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [editing, setEditing] = useState(false);
  const [dl, setDl] = useState<LineDraft[]>([]);
  const [ds, setDs] = useState<StepDraft[]>([]);
  const [note, setNote] = useState('');
  const [checkNote, setCheckNote] = useState('');
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const { data: b } = await supabase.from('production_bom_list').select('*').eq('id', id).maybeSingle();
    const row = (b as BomRow) || null;
    setBom(row);
    if (row) {
      const [v, c, m] = await Promise.all([
        supabase.from('order_bom_versions').select('*').eq('order_line_id', row.order_line_id).order('version', { ascending: false }),
        supabase.from('work_centre_list').select('*').order('sort'),
        allPages(() => supabase.from('bom_material_options').select('id,code,name,kind,unit').order('name').order('id')),
      ]);
      setVersions((v.data as BomVersion[]) || []);
      setCentres((c.data as WorkCentre[]) || []);
      setMaterials((m.data as MaterialOption[]) || []);
      setNote(row.note || '');
    }
    setLoaded(true);
  }, [id]);

  const loadContent = useCallback(async (bomId: string) => {
    const [l, s] = await Promise.all([
      supabase.from('order_bom_line_list').select('*').eq('bom_id', bomId).order('sort'),
      supabase.from('order_route_step_list').select('*').eq('bom_id', bomId).order('seq'),
    ]);
    setLines((l.data as BomLine[]) || []);
    setSteps((s.data as RouteStep[]) || []);
  }, []);

  useEffect(() => { load(); }, [load]);
  useEffect(() => { loadContent(viewing); }, [viewing, loadContent]);

  const swatches = useSignedUrls('os-catalogue', lines.map((l) => l.shade_image));
  const current = viewing === id;
  const canEdit = !!bom?.can_edit && current && bom.status !== 'locked';

  const startEdit = () => {
    setDl(lines.map((l) => ({ ...l, key: l.id })));
    setDs(steps.map((s) => ({ key: s.id, work_centre_id: s.work_centre_id, mode: s.mode, plant_id: s.plant_id, planned_days: s.planned_days, note: s.note })));
    setEditing(true);
    setMsg(null);
  };

  const run = async (fn: () => Promise<{ error: { message?: string } | null }>, ok: string) => {
    setBusy(true);
    setMsg(null);
    const { error } = await fn();
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return false; }
    setMsg({ tone: 'ok', text: ok });
    await load();
    await loadContent(id);
    return true;
  };

  const save = async () => {
    const payload = {
      note,
      lines: dl.map((l) => ({
        kind: l.kind, material_id: l.material_id, head_code: l.head_code, description: l.description,
        finish_option_id: l.finish_option_id, slot_key: l.slot_key, material_set_id: l.material_set_id, set_label: l.set_label,
        set_qty: l.set_qty, qty_per_unit: l.qty_per_unit, wastage_pct: l.kind === 'material' ? l.wastage_pct : null,
        total_qty: l.total_qty, unit: l.unit, note: l.note,
      })),
      steps: ds.map((s) => ({ work_centre_id: s.work_centre_id, mode: s.mode, plant_id: s.plant_id, planned_days: s.planned_days, note: s.note })),
    };
    if (await run(async () => supabase.rpc('os_bom_save', { p_bom: id, p: payload }), 'Saved. Check it again when it is right.')) setEditing(false);
  };

  const redraft = () => {
    if (!confirm('Throw away this draft and rebuild it from the cost sheet and finish choices?')) return;
    run(async () => supabase.rpc('os_bom_redraft', { p_bom: id }), 'Rebuilt from the cost sheet.');
  };
  const check = () => run(async () => supabase.rpc('os_bom_check', { p_bom: id, p_note: checkNote || null }), 'Checked.');
  const reopen = async () => {
    const reason = prompt('Why does this locked materials list need to change?');
    if (!reason) return;
    setBusy(true);
    const { data, error } = await supabase.rpc('os_bom_reopen', { p_bom: id, p_reason: reason });
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    router.push(`/production/boms/${data}`);
  };

  // Group lines by material set, in their order
  const shown: (BomLine | LineDraft)[] = editing ? dl : lines;
  const groups = useMemo(() => {
    const g: { label: string | null; qty: number; rows: (BomLine | LineDraft)[] }[] = [];
    for (const l of shown) {
      let x = g.find((y) => y.label === l.set_label);
      if (!x) { x = { label: l.set_label, qty: l.set_qty, rows: [] }; g.push(x); }
      x.rows.push(l);
    }
    if (g.length === 0) g.push({ label: null, qty: bom?.line_qty || 1, rows: [] });
    return g;
  }, [shown, bom?.line_qty]);

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!bom) return <Notice tone="bad">This materials list is not current any more, or you cannot see production planning.</Notice>;

  const patch = (key: string, p: Partial<LineDraft>) => setDl((xs) => xs.map((x) => (x.key === key ? { ...x, ...p } : x)));
  const addLine = (label: string | null, setQty: number, kind: 'material' | 'bought') => {
    const first = dl.find((x) => x.set_label === label);
    setDl((xs) => [...xs, {
      key: k(), kind, material_id: null, material_code: null, material_name: null, material_kind: null, head_code: null, head_name: null,
      description: null, finish_option_id: null, shade_code: null, shade_name: null, shade_family: null, shade_image: null, shade_maker: null,
      slot_key: null, slot_name: null, material_set_id: first?.material_set_id || null, set_label: label, set_qty: setQty,
      qty_per_unit: null, wastage_pct: null, total_qty: null, unit: kind === 'bought' ? 'nos' : null, note: null,
    }]);
  };
  const moveStep = (i: number, d: number) => setDs((xs) => {
    const j = i + d;
    if (j < 0 || j >= xs.length) return xs;
    const ys = [...xs];
    [ys[i], ys[j]] = [ys[j], ys[i]];
    return ys;
  });

  return (
    <>
      <div className="mb-2 text-sm"><Link href={`/production/orders/${bom.order_id}`} className="text-ms-muted hover:text-ms-ink">← {[bom.order_number, bom.order_kind === 'prototype' ? 'Prototype' : bom.contact_name].filter(Boolean).join(' · ')}</Link></div>
      <PageHeader
        title={<>{bom.line_qty} × {bom.product_name || bom.line_description || 'Line'}</>}
        subtitle={[bom.product_code, dimsText(bom.line_dims), bom.sheet_name ? `from cost sheet ${bom.sheet_name}${bom.sheet_type ? ' (' + bom.sheet_type + ')' : ''}` : 'no cost sheet found',
          bom.route_template_name && 'making steps from: ' + bom.route_template_name].filter(Boolean).join(' · ')}
        actions={<div className="flex flex-wrap items-center gap-2">
          <Badge tone={BOM_TONE[bom.status]}>{BOM_STATUS[bom.status]} · v{bom.version}</Badge>
          {canEdit && !editing && <Button variant="ghost" size="sm" onClick={startEdit}>Edit</Button>}
          {canEdit && !editing && <Button variant="ghost" size="sm" onClick={redraft} disabled={busy}>Rebuild draft</Button>}
          {bom.status === 'locked' && bom.can_reopen && current && <Button variant="danger" size="sm" onClick={reopen} disabled={busy}>Reopen</Button>}
        </div>}
      />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {!current && <div className="mb-4"><Notice>You are looking at an older version. <button className="font-semibold underline" onClick={() => setViewing(id)}>Back to the current one</button></Notice></div>}
      {bom.customisation_note && <div className="mb-4"><Notice>Customisation on the order: {bom.customisation_note}</Notice></div>}
      {current && bom.issues.length > 0 && bom.status === 'draft' && (
        <div className="mb-4"><Notice tone="bad"><div className="font-semibold">Look at these before checking</div>
          <ul className="mt-1">{bom.issues.map((x) => <li key={x}>• {x}</li>)}</ul></Notice></div>
      )}
      {bom.reopened_reason && current && !bom.issues.some((x) => x.includes(bom.reopened_reason || '')) && <div className="mb-4"><Notice>Reopened: {bom.reopened_reason}</Notice></div>}

      <div className="grid gap-5 lg:grid-cols-[1fr_340px]">
        <div className="space-y-5">
          {groups.map((g) => (
            <Card key={g.label || 'all'} title={g.label ? (/piece/.test(g.label) ? g.label : `${g.label} — ${g.qty} piece${g.qty === 1 ? '' : 's'}`) : `All ${g.qty} piece${g.qty === 1 ? '' : 's'}`}
              actions={editing ? <div className="flex gap-1">
                <Button size="sm" variant="ghost" onClick={() => addLine(g.label, g.qty, 'material')}>+ Material</Button>
                <Button size="sm" variant="ghost" onClick={() => addLine(g.label, g.qty, 'bought')}>+ Bought item</Button>
              </div> : undefined}>
              {g.rows.length === 0 ? <p className="text-sm text-ms-muted">No lines.</p> : (
                <ul className="divide-y divide-ms-line">
                  {g.rows.map((l) => {
                    const key = 'key' in l ? l.key : l.id;
                    const sw = l.shade_image ? swatches[l.shade_image] : undefined;
                    return (
                      <li key={key} className="flex flex-wrap items-start gap-3 py-2.5">
                        <div className="h-9 w-9 shrink-0 overflow-hidden rounded-full border border-ms-line bg-ms-surface-2">
                          {sw && <img src={sw} alt="" className="h-full w-full object-cover" />}
                        </div>
                        <div className="min-w-0 flex-1">
                          {editing && 'key' in l ? (
                            <LineEditor l={l} materials={materials} onChange={(p) => patch(l.key, p)} onRemove={() => setDl((xs) => xs.filter((x) => x.key !== l.key))} />
                          ) : (
                            <>
                              <div className="flex flex-wrap items-baseline gap-x-2 text-sm">
                                <span className="font-semibold">{l.kind === 'shade' ? (l.slot_name || 'Shade') : (l.material_name || l.head_name || l.description)}</span>
                                {l.kind !== 'material' && <span className="text-xs text-ms-muted">{LINE_KIND[l.kind]}</span>}
                                {(l.shade_code || l.shade_name) && <span className="text-xs">{[l.shade_code, l.shade_name].filter(Boolean).join(' · ')}{l.shade_maker ? ` (${l.shade_maker})` : ''}</span>}
                              </div>
                              {l.description && ![l.material_name, l.head_name, l.slot_name].includes(l.description) && <div className="text-xs text-ms-muted">{l.description}</div>}
                              {l.note && <div className="text-xs text-ms-muted">{l.note}</div>}
                            </>
                          )}
                        </div>
                        {!editing && l.kind !== 'shade' && (
                          <div className="text-right text-sm">
                            <div className="font-semibold">{qty(l.total_qty, l.unit)}</div>
                            {l.qty_per_unit != null && <div className="text-xs text-ms-muted">{qty(l.qty_per_unit)} each{l.wastage_pct ? ` + ${l.wastage_pct}% waste` : ''} × {l.set_qty}</div>}
                          </div>
                        )}
                      </li>
                    );
                  })}
                </ul>
              )}
            </Card>
          ))}

          <Card title="Making steps">
            {editing ? (
              <div className="space-y-2">
                {ds.map((s, i) => (
                  <div key={s.key} className="grid grid-cols-[24px_1fr] gap-2 sm:grid-cols-[24px_1.4fr_1fr_80px_1.4fr_auto]">
                    <div className="pt-2 text-xs font-bold text-ms-muted">{i + 1}</div>
                    <Select value={s.work_centre_id} onChange={(e) => {
                      const c = centres.find((x) => x.id === e.target.value);
                      setDs((xs) => xs.map((x) => (x.key === s.key ? { ...x, work_centre_id: e.target.value, mode: c?.default_mode || x.mode, plant_id: c?.plant_id || null } : x)));
                    }}>
                      {centres.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
                    </Select>
                    <Select value={s.mode} onChange={(e) => setDs((xs) => xs.map((x) => (x.key === s.key ? { ...x, mode: e.target.value as Mode } : x)))}>
                      {(Object.keys(MODE) as Mode[]).map((m) => <option key={m} value={m}>{MODE[m]}</option>)}
                    </Select>
                    <Input type="number" min={0} step={0.5} value={s.planned_days} title="Days"
                      onChange={(e) => setDs((xs) => xs.map((x) => (x.key === s.key ? { ...x, planned_days: Number(e.target.value) } : x)))} />
                    <Input value={s.note || ''} placeholder="Note (colour, pattern…)"
                      onChange={(e) => setDs((xs) => xs.map((x) => (x.key === s.key ? { ...x, note: e.target.value } : x)))} />
                    <div className="flex gap-1">
                      <Button size="sm" variant="ghost" onClick={() => moveStep(i, -1)} aria-label="Up">↑</Button>
                      <Button size="sm" variant="ghost" onClick={() => moveStep(i, 1)} aria-label="Down">↓</Button>
                      <Button size="sm" variant="ghost" onClick={() => setDs((xs) => xs.filter((x) => x.key !== s.key))} aria-label="Remove">✕</Button>
                    </div>
                  </div>
                ))}
                <Select value="" onChange={(e) => {
                  const c = centres.find((x) => x.id === e.target.value);
                  if (c) setDs((xs) => [...xs, { key: k(), work_centre_id: c.id, mode: c.default_mode, plant_id: c.plant_id, planned_days: 1, note: null }]);
                }} className="w-full sm:w-64">
                  <option value="">+ Add a step…</option>
                  {centres.filter((c) => c.is_active).map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
                </Select>
              </div>
            ) : steps.length === 0 ? <p className="text-sm text-ms-muted">No making steps yet.</p> : (
              <ol className="space-y-2">
                {steps.map((s) => (
                  <li key={s.id} className="flex flex-wrap items-center gap-2 text-sm">
                    <span className="w-5 text-xs font-bold text-ms-muted">{s.seq}</span>
                    <span className="font-semibold">{s.work_centre_name}</span>
                    <Badge tone={MODE_TONE[s.mode]}>{MODE[s.mode]}</Badge>
                    <span className="text-xs text-ms-muted">{s.planned_days} day{s.planned_days === 1 ? '' : 's'}{s.plant_code ? ' · ' + s.plant_code : ''}</span>
                    {s.note && <span className="text-xs">· {s.note}</span>}
                  </li>
                ))}
              </ol>
            )}
          </Card>

          {editing && (
            <Card title="Save">
              <Field label="Note for the floor and purchase"><Input value={note} onChange={(e) => setNote(e.target.value)} /></Field>
              <div className="mt-3 flex gap-2">
                <Button onClick={save} disabled={busy}>Save draft</Button>
                <Button variant="ghost" onClick={() => setEditing(false)} disabled={busy}>Cancel</Button>
              </div>
            </Card>
          )}
        </div>

        <div className="space-y-5">
          {current && bom.status === 'draft' && bom.can_edit && !editing && (
            <Card title="Check">
              <p className="mb-3 text-sm text-ms-muted">Quantities, shades and making steps are right for the floor and for purchase.</p>
              <Field label="Note (optional)"><Input value={checkNote} onChange={(e) => setCheckNote(e.target.value)} /></Field>
              <Button className="mt-3" onClick={check} disabled={busy}>Mark checked</Button>
            </Card>
          )}
          <Card title="Status">
            <dl className="space-y-1 text-sm">
              <div>Drafted {when(bom.drafted_at)}</div>
              {bom.checked_at && <div>Checked {when(bom.checked_at)} by {bom.checked_by_name}</div>}
              {bom.locked_at && <div>Locked {when(bom.locked_at)}{bom.locked_by_name ? ' by ' + bom.locked_by_name : ''}</div>}
              {bom.note && !editing && <div className="text-ms-muted">Note: {bom.note}</div>}
              {bom.status === 'checked' && <div className="text-ms-muted">{bom.design_status === 'not_needed' ? 'Lock it from the order once every line is checked.' : 'It locks when the Design Lead freezes the design.'}</div>}
            </dl>
          </Card>
          {versions.length > 1 && (
            <Card title="Versions">
              <ul className="space-y-1 text-sm">
                {versions.map((v) => (
                  <li key={v.id}>
                    <button onClick={() => { setEditing(false); setViewing(v.is_current ? id : v.id); }}
                      className={`w-full rounded-ms px-2 py-1 text-left hover:bg-ms-surface-2 ${(v.is_current ? id : v.id) === viewing ? 'bg-ms-surface-2 font-semibold' : ''}`}>
                      v{v.version} · {BOM_STATUS[v.status]} <span className="text-xs text-ms-muted">{when(v.drafted_at, false)}</span>
                      {v.reopened_reason && <div className="text-xs text-ms-muted">{v.reopened_reason}</div>}
                    </button>
                  </li>
                ))}
              </ul>
            </Card>
          )}
        </div>
      </div>
    </>
  );
}

function LineEditor({ l, materials, onChange, onRemove }:
  { l: LineDraft; materials: MaterialOption[]; onChange: (p: Partial<LineDraft>) => void; onRemove: () => void }) {
  if (l.kind === 'shade') {
    return (
      <div className="flex items-center justify-between gap-2 text-sm">
        <span><span className="font-semibold">{l.slot_name || 'Shade'}</span> {l.shade_code} · {l.shade_name}</span>
        <Button size="sm" variant="ghost" onClick={onRemove} aria-label="Remove">✕</Button>
      </div>
    );
  }
  return (
    <div className="grid grid-cols-2 gap-2 sm:grid-cols-[1.6fr_80px_70px_70px_1fr_auto]">
      {l.kind === 'material' ? (
        <Select value={l.material_id || ''} className="col-span-2 sm:col-span-1" onChange={(e) => {
          const m = materials.find((x) => x.id === e.target.value);
          onChange({ material_id: e.target.value || null, material_name: m?.name || null, unit: m?.unit || l.unit });
        }}>
          <option value="">Pick material…</option>
          {l.material_id && !materials.some((m) => m.id === l.material_id) && <option value={l.material_id}>{l.material_name}</option>}
          {materials.map((m) => <option key={m.id} value={m.id}>{m.name}</option>)}
        </Select>
      ) : (
        <Input value={l.description || ''} placeholder="Item" className="col-span-2 sm:col-span-1" onChange={(e) => onChange({ description: e.target.value })} />
      )}
      <Input type="number" min={0} step="any" value={l.qty_per_unit ?? ''} placeholder="Each" title="Quantity per unit"
        onChange={(e) => onChange({ qty_per_unit: num(e.target.value) })} />
      {l.kind === 'material'
        ? <Input type="number" min={0} max={100} step="any" value={l.wastage_pct ?? ''} placeholder="Waste %" title="Wastage %" onChange={(e) => onChange({ wastage_pct: num(e.target.value) })} />
        : <span />}
      <Input value={l.unit || ''} placeholder="Unit" onChange={(e) => onChange({ unit: e.target.value })} />
      <Input value={l.note || ''} placeholder="Note" onChange={(e) => onChange({ note: e.target.value })} />
      <Button size="sm" variant="ghost" onClick={onRemove} aria-label="Remove">✕</Button>
    </div>
  );
}
