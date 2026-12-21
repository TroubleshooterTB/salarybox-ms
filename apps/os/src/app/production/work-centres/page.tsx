'use client';

// Work centres: where each process happens, and whether it is done in-house, by a job worker or bought in.
// Moving a process in-house later is a change here, not code.

import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { MODE, MODE_TONE, type Mode, type WorkCentre } from '@/lib/production';

interface Plant { id: string; code: string; name: string }
type Draft = { id?: string; name: string; code: string; plant_id: string; process: string; default_mode: Mode; sort: string; notes: string; is_active: boolean };

const blank: Draft = { name: '', code: '', plant_id: '', process: '', default_mode: 'in_house', sort: '100', notes: '', is_active: true };

export default function WorkCentresPage() {
  const [rows, setRows] = useState<WorkCentre[]>([]);
  const [plants, setPlants] = useState<Plant[]>([]);
  const [canEdit, setCanEdit] = useState(false);
  const [draft, setDraft] = useState<Draft | null>(null);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const [w, p, e] = await Promise.all([
      supabase.from('work_centre_list').select('*').order('sort'),
      supabase.from('plants').select('id,code,name').order('code'),
      supabase.rpc('os_bom_editor'),
    ]);
    setRows((w.data as WorkCentre[]) || []);
    setPlants((p.data as Plant[]) || []);
    setCanEdit(e.data === true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const save = async () => {
    if (!draft) return;
    setBusy(true);
    setMsg(null);
    const { error } = await supabase.rpc('os_work_centre_save', { p: { ...draft, sort: draft.sort } });
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: 'Saved. New materials lists use it; lists already drafted keep their steps.' });
    setDraft(null);
    load();
  };

  const edit = (w: WorkCentre) => setDraft({
    id: w.id, name: w.name, code: w.code, plant_id: w.plant_id || '', process: w.process || '', default_mode: w.default_mode,
    sort: String(w.sort), notes: w.notes || '', is_active: w.is_active,
  });

  return (
    <>
      <PageHeader title="Work centres" subtitle="Processes in the order they happen. The mode is the default for new making steps; each order's steps can still differ."
        actions={canEdit && !draft ? <Button onClick={() => setDraft(blank)}>Add a work centre</Button> : undefined} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {draft && (
        <div className="mb-5">
          <Card title={draft.id ? 'Edit work centre' : 'New work centre'}>
            <div className="grid gap-3 sm:grid-cols-3">
              <Field label="Name"><Input value={draft.name} onChange={(e) => setDraft({ ...draft, name: e.target.value })} /></Field>
              {!draft.id && <Field label="Code" hint="Letters and _ only; made from the name if empty"><Input value={draft.code} onChange={(e) => setDraft({ ...draft, code: e.target.value })} /></Field>}
              <Field label="Done by">
                <Select value={draft.default_mode} onChange={(e) => setDraft({ ...draft, default_mode: e.target.value as Mode })}>
                  {(Object.keys(MODE) as Mode[]).map((m) => <option key={m} value={m}>{MODE[m]}</option>)}
                </Select>
              </Field>
              <Field label="Plant">
                <Select value={draft.plant_id} onChange={(e) => setDraft({ ...draft, plant_id: e.target.value })}>
                  <option value="">—</option>
                  {plants.map((p) => <option key={p.id} value={p.id}>{p.code} · {p.name}</option>)}
                </Select>
              </Field>
              <Field label="Process"><Input value={draft.process} onChange={(e) => setDraft({ ...draft, process: e.target.value })} /></Field>
              <Field label="Position in the making steps" hint="Lower comes first"><Input type="number" value={draft.sort} onChange={(e) => setDraft({ ...draft, sort: e.target.value })} /></Field>
              <div className="sm:col-span-2"><Field label="Notes"><Input value={draft.notes} onChange={(e) => setDraft({ ...draft, notes: e.target.value })} /></Field></div>
              {draft.id && <div className="pt-6"><label className="flex items-center gap-2 text-sm"><Toggle checked={draft.is_active} onChange={(v) => setDraft({ ...draft, is_active: v })} label="In use" /> In use</label></div>}
            </div>
            <div className="mt-4 flex gap-2">
              <Button onClick={save} disabled={busy}>Save</Button>
              <Button variant="ghost" onClick={() => setDraft(null)}>Cancel</Button>
            </div>
          </Card>
        </div>
      )}
      <Card>
        <ul className="divide-y divide-ms-line">
          {rows.map((w) => (
            <li key={w.id} className="flex flex-wrap items-center justify-between gap-3 py-3">
              <div className="min-w-0">
                <div className="flex items-center gap-2 font-semibold">
                  <span className="w-8 text-xs text-ms-muted">{w.sort}</span>{w.name}
                  {!w.is_active && <Badge>Not in use</Badge>}
                </div>
                <div className="pl-10 text-xs text-ms-muted">{[w.plant_code, w.process, w.notes, `${w.template_count} template${w.template_count === 1 ? '' : 's'}`].filter(Boolean).join(' · ')}</div>
              </div>
              <div className="flex items-center gap-2">
                <Badge tone={MODE_TONE[w.default_mode]}>{MODE[w.default_mode]}</Badge>
                {canEdit && <Button size="sm" variant="ghost" onClick={() => edit(w)}>Edit</Button>}
              </div>
            </li>
          ))}
        </ul>
      </Card>
    </>
  );
}
