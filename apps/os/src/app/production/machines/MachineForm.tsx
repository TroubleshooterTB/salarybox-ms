'use client';

// Add or change a machine (Factory Manager).
import { useEffect, useState } from 'react';
import { Button, Card, Field, Input, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';

type Centre = { id: string; name: string; mode: string };
type Plant = { id: string; code: string; name: string };
export type MachineDraft = { id?: string; code: string; name: string; work_centre_id: string; plant_id: string; make: string; model: string; serial_no: string; bought_on: string; hours_run: string; note: string; retired?: boolean };
export const blankMachine = (): MachineDraft => ({ code: '', name: '', work_centre_id: '', plant_id: '', make: '', model: '', serial_no: '', bought_on: '', hours_run: '', note: '' });

export function MachineForm({ draft, setDraft, onSaved, onError }: { draft: MachineDraft; setDraft: (d: MachineDraft | null) => void; onSaved: (id: string) => void; onError: (t: string) => void }) {
  const [centres, setCentres] = useState<Centre[]>([]);
  const [plants, setPlants] = useState<Plant[]>([]);
  useEffect(() => {
    supabase.from('work_centre_list').select('id, name, mode:default_mode').order('sort').then(({ data }) => setCentres(((data as Centre[]) || []).filter((c) => c.mode === 'in_house')));
    supabase.from('plants').select('id, code, name').order('code').then(({ data }) => setPlants((data as Plant[]) || []));
  }, []);
  const save = async () => {
    const { data, error } = await supabase.rpc('os_machine_save', { p: { ...draft, hours_run: draft.hours_run || null } });
    if (error) onError(rpcError(error)); else onSaved(data as string);
  };
  const f = (k: keyof MachineDraft) => (e: React.ChangeEvent<HTMLInputElement | HTMLSelectElement>) => setDraft({ ...draft, [k]: e.target.value });
  return (
    <Card title={draft.id ? 'Change machine' : 'New machine'} className="mb-4">
      <div className="grid gap-3 sm:grid-cols-3">
        <Field label="Code" hint="Printed on its sticker, e.g. WLD-02"><Input value={draft.code} onChange={f('code')} /></Field>
        <Field label="Name"><Input value={draft.name} onChange={f('name')} placeholder="e.g. MIG welder 2" /></Field>
        <Field label="Work centre"><Select value={draft.work_centre_id} onChange={f('work_centre_id')}><option value="">—</option>{centres.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</Select></Field>
        <Field label="Plant"><Select value={draft.plant_id} onChange={f('plant_id')}><option value="">—</option>{plants.map((p) => <option key={p.id} value={p.id}>{p.code} · {p.name}</option>)}</Select></Field>
        <Field label="Make"><Input value={draft.make} onChange={f('make')} /></Field>
        <Field label="Model"><Input value={draft.model} onChange={f('model')} /></Field>
        <Field label="Serial number"><Input value={draft.serial_no} onChange={f('serial_no')} /></Field>
        <Field label="Bought on"><Input type="date" value={draft.bought_on} onChange={f('bought_on')} /></Field>
        {!draft.id && <Field label="Running hours now" hint="If it has a meter"><Input type="number" value={draft.hours_run} onChange={f('hours_run')} /></Field>}
        <Field label="Note"><Input value={draft.note} onChange={f('note')} /></Field>
      </div>
      {draft.id && <label className="mt-3 flex items-center gap-2 text-sm"><input type="checkbox" checked={!!draft.retired} onChange={(e) => setDraft({ ...draft, retired: e.target.checked })} /> No longer used</label>}
      <div className="mt-3 flex gap-2"><Button size="sm" disabled={!draft.code || !draft.name} onClick={save}>Save</Button><Button size="sm" variant="ghost" onClick={() => setDraft(null)}>Cancel</Button></div>
    </Card>
  );
}
