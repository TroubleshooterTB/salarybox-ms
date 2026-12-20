'use client';

import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useStudioAccess } from '@/components/studio/StudioShell';
import { errorText } from '@/lib/os';

interface Flag { key: string; name: string; description: string | null; enabled: boolean; enabled_user_ids: string[]; enabled_departments: string[] }

export default function FeaturesPage() {
  const access = useStudioAccess();
  const canEdit = access.can('studio.settings', 'edit');
  const [flags, setFlags] = useState<Flag[]>([]);
  const [people, setPeople] = useState<{ id: string; full_name: string }[]>([]);
  const [depts, setDepts] = useState<{ code: string; name: string }[]>([]);
  const [error, setError] = useState('');

  const load = useCallback(async () => {
    const [f, p, d] = await Promise.all([
      supabase.from('os_feature_flags').select('*').order('name'),
      supabase.from('profiles').select('id, full_name').order('full_name'),
      supabase.from('departments').select('code, name').order('sort'),
    ]);
    setError(errorText(f.error));
    setFlags(f.data || []); setPeople(p.data || []); setDepts(d.data || []);
  }, []);
  useEffect(() => { load(); }, [load]);

  const update = async (key: string, patch: Partial<Flag>) => {
    setError('');
    const { error: e } = await supabase.from('os_feature_flags').update(patch).eq('key', key);
    if (e) setError(errorText(e)); else load();
  };
  const name = (id: string) => people.find((p) => p.id === id)?.full_name || 'Unknown';
  const dname = (c: string) => depts.find((d) => d.code === c)?.name || c;

  return (
    <>
      <PageHeader title="Feature switches" subtitle="Every module starts switched off. Switch it on for testers first, then a department, then everyone. You (Super Admin) always see everything." />
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      <div className="space-y-3">
        {flags.map((f) => (
          <Card key={f.key}
            title={<span className="flex items-center gap-2">{f.name}{f.enabled ? <Badge tone="ok">On for everyone</Badge> : (f.enabled_user_ids.length || f.enabled_departments.length) ? <Badge tone="warn">Testing</Badge> : <Badge>Off</Badge>}</span>}
            actions={<label className="flex items-center gap-2 text-xs text-ms-muted">Everyone <Toggle checked={f.enabled} disabled={!canEdit} onChange={(v) => update(f.key, { enabled: v })} label="On for everyone" /></label>}
          >
            {f.description && <p className="mb-3 text-sm text-ms-muted">{f.description}</p>}
            <div className="grid gap-4 md:grid-cols-2">
              <Picker label="Testers" items={f.enabled_user_ids.map((id) => ({ id, name: name(id) }))}
                options={people.filter((p) => !f.enabled_user_ids.includes(p.id)).map((p) => ({ id: p.id, name: p.full_name }))}
                canEdit={canEdit}
                onAdd={(id) => update(f.key, { enabled_user_ids: [...f.enabled_user_ids, id] })}
                onRemove={(id) => update(f.key, { enabled_user_ids: f.enabled_user_ids.filter((x) => x !== id) })} />
              <Picker label="Departments" items={f.enabled_departments.map((c) => ({ id: c, name: dname(c) }))}
                options={depts.filter((d) => !f.enabled_departments.includes(d.code)).map((d) => ({ id: d.code, name: d.name }))}
                canEdit={canEdit}
                onAdd={(c) => update(f.key, { enabled_departments: [...f.enabled_departments, c] })}
                onRemove={(c) => update(f.key, { enabled_departments: f.enabled_departments.filter((x) => x !== c) })} />
            </div>
          </Card>
        ))}
      </div>
    </>
  );
}

function Picker({ label, items, options, canEdit, onAdd, onRemove }: {
  label: string; items: { id: string; name: string }[]; options: { id: string; name: string }[];
  canEdit: boolean; onAdd: (id: string) => void; onRemove: (id: string) => void;
}) {
  const [pick, setPick] = useState('');
  return (
    <div>
      <div className="mb-1 text-xs font-semibold text-ms-muted">{label}</div>
      <div className="mb-2 flex flex-wrap gap-2">
        {items.length === 0 && <span className="text-xs text-ms-muted">None</span>}
        {items.map((i) => (
          <span key={i.id} className="inline-flex items-center gap-1 rounded-ms bg-ms-surface-2 px-2 py-1 text-xs font-semibold">
            {i.name}
            {canEdit && <button onClick={() => onRemove(i.id)} className="text-ms-muted hover:text-ms-bad" aria-label={`Remove ${i.name}`}>✕</button>}
          </span>
        ))}
      </div>
      {canEdit && (
        <div className="flex gap-2">
          <Select value={pick} onChange={(e) => setPick(e.target.value)}>
            <option value="">Add…</option>
            {options.map((o) => <option key={o.id} value={o.id}>{o.name}</option>)}
          </Select>
          <Button size="sm" variant="ghost" disabled={!pick} onClick={() => { onAdd(pick); setPick(''); }}>Add</Button>
        </div>
      )}
    </div>
  );
}
