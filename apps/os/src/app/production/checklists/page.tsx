'use client';

// Checklists: what the quality check looks at for each work centre (and, if needed, each product type).
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import type { Checklist, ChecklistItem } from '@/lib/floor';

type Centre = { id: string; name: string; default_mode: string };
type Category = { id: string; name: string };
type Draft = { id?: string; name: string; work_centre_id: string; category_id: string; is_active: boolean; note: string; items: ChecklistItem[] };
const KIND: Record<string, string> = { pass: 'OK / not OK', measure: 'Measurement', photo: 'Photo' };
const blank = (centre = ''): Draft => ({ name: '', work_centre_id: centre, category_id: '', is_active: true, note: '', items: [{ label: '', kind: 'pass', min_value: null, max_value: null, unit: null, required: true }] });

export default function ChecklistsPage() {
  const [rows, setRows] = useState<Checklist[]>([]);
  const [centres, setCentres] = useState<Centre[]>([]);
  const [cats, setCats] = useState<Category[]>([]);
  const [canEdit, setCanEdit] = useState(false);
  const [draft, setDraft] = useState<Draft | null>(null);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const { data } = await supabase.from('qc_checklist_list').select('*').order('work_centre_name').order('name');
    const list = (data as Checklist[]) || []; setRows(list);
    const { data: e } = await supabase.rpc('os_qc_editor'); setCanEdit(!!e);
  }, []);
  useEffect(() => {
    load();
    supabase.from('work_centre_list').select('id, name, default_mode').order('sort').then(({ data }) => setCentres(((data as Centre[]) || []).filter((c) => c.default_mode === 'in_house')));
    supabase.from('product_categories').select('id,name').order('name').then(({ data }) => setCats((data as Category[]) || []));
  }, [load]);

  const save = async () => {
    if (!draft) return;
    const { error } = await supabase.rpc('os_checklist_save', { p: draft });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) });
    else { setMsg({ tone: 'ok', text: 'Checklist saved.' }); setDraft(null); load(); }
  };
  const setItem = (n: number, patch: Partial<ChecklistItem>) => draft && setDraft({ ...draft, items: draft.items.map((it, i) => (i === n ? { ...it, ...patch } : it)) });

  const byCentre = centres.map((c) => ({ c, lists: rows.filter((r) => r.work_centre_id === c.id) }));
  return (
    <>
      <PageHeader title="Checklists" subtitle="What the quality check looks at for each work centre. Pieces from a work centre with a checklist go on only after they pass."
        actions={canEdit && !draft ? <Button onClick={() => setDraft(blank())}>New checklist</Button> : undefined} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {draft && (
        <Card title={draft.id ? 'Change checklist' : 'New checklist'} className="mb-4" actions={<Button size="sm" variant="ghost" onClick={() => setDraft(null)}>Cancel</Button>}>
          <div className="space-y-4">
            <div className="grid gap-3 md:grid-cols-3">
              <Field label="Name"><Input value={draft.name} onChange={(e) => setDraft({ ...draft, name: e.target.value })} placeholder="e.g. Frame welding check" /></Field>
              <Field label="Work centre"><Select value={draft.work_centre_id} onChange={(e) => setDraft({ ...draft, work_centre_id: e.target.value })}>
                <option value="">Pick one</option>{centres.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</Select></Field>
              <Field label="Only for product type" hint="Leave empty for every product"><Select value={draft.category_id} onChange={(e) => setDraft({ ...draft, category_id: e.target.value })}>
                <option value="">Every product</option>{cats.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</Select></Field>
            </div>
            <div className="space-y-2">
              <div className="text-sm font-semibold">What to check</div>
              {draft.items.map((it, n) => (
                <div key={n} className="grid items-end gap-2 rounded-ms border border-ms-line p-2 md:grid-cols-[2fr_1fr_auto_auto_auto_auto_auto]">
                  <Field label={`${n + 1}.`}><Input value={it.label} onChange={(e) => setItem(n, { label: e.target.value })} placeholder="e.g. Welds smooth, no gaps" /></Field>
                  <Field label="Type"><Select value={it.kind} onChange={(e) => setItem(n, { kind: e.target.value as ChecklistItem['kind'] })}>
                    {Object.entries(KIND).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</Select></Field>
                  {it.kind === 'measure' ? <>
                    <Field label="From"><Input className="w-20" type="number" step="any" value={it.min_value ?? ''} onChange={(e) => setItem(n, { min_value: e.target.value === '' ? null : Number(e.target.value) })} /></Field>
                    <Field label="To"><Input className="w-20" type="number" step="any" value={it.max_value ?? ''} onChange={(e) => setItem(n, { max_value: e.target.value === '' ? null : Number(e.target.value) })} /></Field>
                    <Field label="Unit"><Input className="w-20" value={it.unit ?? ''} onChange={(e) => setItem(n, { unit: e.target.value })} placeholder="mm" /></Field>
                  </> : <><span /><span /><span /></>}
                  <label className="flex items-center gap-2 pb-2 text-sm"><Toggle checked={it.required} onChange={(v: boolean) => setItem(n, { required: v })} /> Needed</label>
                  <Button size="sm" variant="ghost" onClick={() => setDraft({ ...draft, items: draft.items.filter((_, i) => i !== n) })}>Remove</Button>
                </div>
              ))}
              <Button size="sm" variant="ghost" onClick={() => setDraft({ ...draft, items: [...draft.items, { label: '', kind: 'pass', min_value: null, max_value: null, unit: null, required: true }] })}>Add a line</Button>
            </div>
            <Field label="Note"><Input value={draft.note} onChange={(e) => setDraft({ ...draft, note: e.target.value })} /></Field>
            <label className="flex items-center gap-2 text-sm"><Toggle checked={draft.is_active} onChange={(v: boolean) => setDraft({ ...draft, is_active: v })} /> In use</label>
            <Button onClick={save}>Save checklist</Button>
          </div>
        </Card>
      )}
      <div className="grid gap-4 md:grid-cols-2">
        {byCentre.map(({ c, lists }) => (
          <Card key={c.id} title={c.name} actions={canEdit ? <Button size="sm" variant="ghost" onClick={() => setDraft(blank(c.id))}>Add</Button> : undefined}>
            {lists.length === 0 ? <p className="text-sm text-ms-muted">No checklist: finished pieces go straight to the next step.</p> : (
              <ul className="space-y-3">
                {lists.map((l) => (
                  <li key={l.id}>
                    <div className="flex items-center justify-between gap-2">
                      <div className="font-semibold">{l.name}{l.category_name && <span className="font-normal text-ms-muted"> · {l.category_name} only</span>}</div>
                      <div className="flex items-center gap-2">
                        {!l.is_active && <Badge>Not in use</Badge>}
                        {canEdit && <Button size="sm" variant="ghost" onClick={() => setDraft({ id: l.id, name: l.name, work_centre_id: l.work_centre_id, category_id: l.category_id || '', is_active: l.is_active, note: l.note || '', items: l.items })}>Change</Button>}
                      </div>
                    </div>
                    <ol className="mt-1 list-decimal pl-5 text-sm text-ms-muted">
                      {l.items.map((it, n) => <li key={n}>{it.label}{it.kind === 'measure' ? ` (${[it.min_value, it.max_value].filter((x) => x != null).join('–')} ${it.unit || ''})` : it.kind === 'photo' ? ' (photo)' : ''}</li>)}
                    </ol>
                  </li>
                ))}
              </ul>
            )}
          </Card>
        ))}
      </div>
    </>
  );
}
