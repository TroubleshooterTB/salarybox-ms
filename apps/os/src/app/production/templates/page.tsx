'use client';

// Route templates: the standard steps for a kind of product. A new BOM picks the best match (product type,
// category, brand, then a keyword in the sheet type or line), adds the processes its cost sheet implies, and
// orders the steps by work centre.

import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { MODE, MODE_TONE, type Mode, type RouteTemplate, type WorkCentre } from '@/lib/production';

interface Opt { id: string; code?: string; name: string }
type StepDraft = { work_centre_id: string; mode: Mode | ''; std_days: number; note: string };
type Draft = {
  id?: string; name: string; keywords: string; product_type: string; category_id: string; brand_id: string;
  priority: string; is_default: boolean; is_active: boolean; notes: string; steps: StepDraft[];
};

const blank: Draft = { name: '', keywords: '', product_type: '', category_id: '', brand_id: '', priority: '100', is_default: false, is_active: true, notes: '', steps: [] };

export default function RouteTemplatesPage() {
  const [rows, setRows] = useState<RouteTemplate[]>([]);
  const [centres, setCentres] = useState<WorkCentre[]>([]);
  const [brands, setBrands] = useState<Opt[]>([]);
  const [cats, setCats] = useState<Opt[]>([]);
  const [canEdit, setCanEdit] = useState(false);
  const [draft, setDraft] = useState<Draft | null>(null);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const [t, w, b, c, e] = await Promise.all([
      supabase.from('route_template_list').select('*').order('priority'),
      supabase.from('work_centre_list').select('*').order('sort'),
      supabase.from('brands').select('id,code,name').order('code'),
      supabase.from('product_categories').select('id,name').order('name'),
      supabase.rpc('os_bom_editor'),
    ]);
    setRows((t.data as RouteTemplate[]) || []);
    setCentres((w.data as WorkCentre[]) || []);
    setBrands((b.data as Opt[]) || []);
    setCats((c.data as Opt[]) || []);
    setCanEdit(e.data === true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const edit = (t: RouteTemplate) => setDraft({
    id: t.id, name: t.name, keywords: t.keywords.join(', '), product_type: t.product_type || '', category_id: t.category_id || '',
    brand_id: t.brand_id || '', priority: String(t.priority), is_default: t.is_default, is_active: t.is_active, notes: t.notes || '',
    steps: t.steps.map((s) => ({ work_centre_id: s.work_centre_id, mode: s.mode, std_days: s.std_days, note: s.note || '' })),
  });

  const save = async () => {
    if (!draft) return;
    setBusy(true);
    setMsg(null);
    const { error } = await supabase.rpc('os_route_template_save', {
      p: { ...draft, keywords: draft.keywords.split(',').map((x) => x.trim()).filter(Boolean) },
    });
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: 'Saved. New materials lists use it; rebuild a draft to apply it to an order.' });
    setDraft(null);
    load();
  };

  const toggleStep = (c: WorkCentre) => {
    if (!draft) return;
    const has = draft.steps.some((s) => s.work_centre_id === c.id);
    setDraft({ ...draft, steps: has ? draft.steps.filter((s) => s.work_centre_id !== c.id) : [...draft.steps, { work_centre_id: c.id, mode: '', std_days: 1, note: '' }] });
  };
  const patchStep = (id: string, p: Partial<StepDraft>) => draft && setDraft({ ...draft, steps: draft.steps.map((s) => (s.work_centre_id === id ? { ...s, ...p } : s)) });

  return (
    <>
      <PageHeader title="Making-step templates" subtitle="The lowest priority number wins among templates that match a line. The default template catches everything else."
        actions={canEdit && !draft ? <Button onClick={() => setDraft(blank)}>Add a template</Button> : undefined} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {draft && (
        <div className="mb-5">
          <Card title={draft.id ? 'Edit template' : 'New template'}>
            <div className="grid gap-3 sm:grid-cols-3">
              <Field label="Name"><Input value={draft.name} onChange={(e) => setDraft({ ...draft, name: e.target.value })} /></Field>
              <div className="sm:col-span-2"><Field label="Keywords" hint="Comma separated; matched in the sheet type, sheet name or line text"><Input value={draft.keywords} onChange={(e) => setDraft({ ...draft, keywords: e.target.value })} /></Field></div>
              <Field label="Product type">
                <Select value={draft.product_type} onChange={(e) => setDraft({ ...draft, product_type: e.target.value })}>
                  <option value="">Any</option><option value="made">Made</option><option value="traded">Traded</option>
                  <option value="spare">Spare</option><option value="service">Service</option>
                </Select>
              </Field>
              <Field label="Category">
                <Select value={draft.category_id} onChange={(e) => setDraft({ ...draft, category_id: e.target.value })}>
                  <option value="">Any</option>{cats.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
                </Select>
              </Field>
              <Field label="Brand">
                <Select value={draft.brand_id} onChange={(e) => setDraft({ ...draft, brand_id: e.target.value })}>
                  <option value="">Any</option>{brands.map((b) => <option key={b.id} value={b.id}>{b.code} · {b.name}</option>)}
                </Select>
              </Field>
              <Field label="Priority"><Input type="number" value={draft.priority} onChange={(e) => setDraft({ ...draft, priority: e.target.value })} /></Field>
              <div className="sm:col-span-2"><Field label="Notes"><Input value={draft.notes} onChange={(e) => setDraft({ ...draft, notes: e.target.value })} /></Field></div>
              <div className="flex flex-wrap gap-4 sm:col-span-3">
                <label className="flex items-center gap-2 text-sm"><Toggle checked={draft.is_default} onChange={(v) => setDraft({ ...draft, is_default: v })} label="Default when nothing else matches" /> Default when nothing else matches</label>
                <label className="flex items-center gap-2 text-sm"><Toggle checked={draft.is_active} onChange={(v) => setDraft({ ...draft, is_active: v })} label="In use" /> In use</label>
              </div>
            </div>
            <div className="mt-4 text-[11px] font-semibold uppercase tracking-wider text-ms-muted">Steps</div>
            <ul className="mt-2 divide-y divide-ms-line">
              {centres.filter((c) => c.is_active).map((c) => {
                const s = draft.steps.find((x) => x.work_centre_id === c.id);
                return (
                  <li key={c.id} className="grid grid-cols-[1fr] items-center gap-2 py-2 sm:grid-cols-[1.4fr_1fr_80px_1.4fr]">
                    <label className="flex items-center gap-2 text-sm font-semibold">
                      <input type="checkbox" checked={!!s} onChange={() => toggleStep(c)} /> {c.name}
                    </label>
                    {s ? <>
                      <Select value={s.mode} onChange={(e) => patchStep(c.id, { mode: e.target.value as Mode | '' })}>
                        <option value="">{MODE[c.default_mode]} (work centre default)</option>
                        {(Object.keys(MODE) as Mode[]).map((m) => <option key={m} value={m}>{MODE[m]}</option>)}
                      </Select>
                      <Input type="number" min={0} step={0.5} value={s.std_days} title="Standard days" onChange={(e) => patchStep(c.id, { std_days: Number(e.target.value) })} />
                      <Input value={s.note} placeholder="Note" onChange={(e) => patchStep(c.id, { note: e.target.value })} />
                    </> : <span className="hidden sm:col-span-3 sm:block" />}
                  </li>
                );
              })}
            </ul>
            <div className="mt-4 flex gap-2">
              <Button onClick={save} disabled={busy}>Save</Button>
              <Button variant="ghost" onClick={() => setDraft(null)}>Cancel</Button>
            </div>
          </Card>
        </div>
      )}
      <div className="grid gap-4 md:grid-cols-2">
        {rows.map((t) => (
          <Card key={t.id} title={t.name} actions={canEdit ? <Button size="sm" variant="ghost" onClick={() => edit(t)}>Edit</Button> : undefined}>
            <div className="mb-2 flex flex-wrap gap-1 text-xs">
              <Badge>priority {t.priority}</Badge>
              {t.is_default && <Badge tone="accent">Default</Badge>}
              {!t.is_active && <Badge tone="bad">Not in use</Badge>}
              {t.product_type && <Badge>{t.product_type}</Badge>}
              {t.brand_code && <Badge>{t.brand_code}</Badge>}
              {t.category_name && <Badge>{t.category_name}</Badge>}
            </div>
            {t.keywords.length > 0 && <div className="mb-2 text-xs text-ms-muted">Matches: {t.keywords.join(', ')}</div>}
            <ol className="flex flex-wrap gap-1.5 text-xs">
              {t.steps.map((s, i) => (
                <li key={s.work_centre_id} className="flex items-center gap-1">
                  {i > 0 && <span className="text-ms-muted">→</span>}
                  <span className="font-semibold">{s.work_centre_name}</span>
                  <Badge tone={MODE_TONE[s.mode]}>{MODE[s.mode]}</Badge>
                </li>
              ))}
              {t.steps.length === 0 && <li className="text-ms-muted">No steps</li>}
            </ol>
            {t.notes && <p className="mt-2 text-xs text-ms-muted">{t.notes}</p>}
          </Card>
        ))}
      </div>
    </>
  );
}
