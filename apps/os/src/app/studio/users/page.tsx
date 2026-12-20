'use client';

import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useStudioAccess } from '@/components/studio/StudioShell';
import { ACTIONS, SCOPES, SCOPE_LABEL, errorText, type Action, type Scope } from '@/lib/os';

interface Person { id: string; full_name: string; employee_id: string | null; department: string | null; branch: string | null; role: string | null; is_active: boolean | null }
interface AccessRow {
  user_id: string; user_type: string; role_template_id: string | null; department_code: string | null;
  brand_ids: string[]; plant_ids: string[]; branch_names: string[]; reports_to: string | null; is_active: boolean; notes: string | null;
}
interface Override { id: string; user_id: string; module_code: string; action: Action; effect: 'grant' | 'deny'; scope: Scope; reason: string; expires_at: string | null }
type Ref = { id: string; code?: string; name: string };

const blankAccess = (user_id: string): AccessRow => ({
  user_id, user_type: 'staff', role_template_id: null, department_code: null, brand_ids: [], plant_ids: [],
  branch_names: [], reports_to: null, is_active: true, notes: null,
});

export default function UsersPage() {
  const access = useStudioAccess();
  const canEdit = access.isSuperAdmin;
  const [people, setPeople] = useState<Person[]>([]);
  const [rows, setRows] = useState<Map<string, AccessRow>>(new Map());
  const [roles, setRoles] = useState<(Ref & { department_code: string | null; user_type: string })[]>([]);
  const [depts, setDepts] = useState<{ code: string; name: string }[]>([]);
  const [brands, setBrands] = useState<Ref[]>([]);
  const [plants, setPlants] = useState<Ref[]>([]);
  const [branches, setBranches] = useState<string[]>([]);
  const [modules, setModules] = useState<{ code: string; name: string }[]>([]);
  const [search, setSearch] = useState('');
  const [onlyUnassigned, setOnlyUnassigned] = useState(false);
  const [editing, setEditing] = useState<string | null>(null);
  const [error, setError] = useState('');

  const load = useCallback(async () => {
    const [p, a, r, d, b, pl, br, m] = await Promise.all([
      supabase.from('profiles').select('id, full_name, employee_id, department, branch, role, is_active').order('full_name'),
      supabase.from('user_access').select('*'),
      supabase.from('role_templates').select('id, code, name, department_code, user_type').eq('is_active', true).order('name'),
      supabase.from('departments').select('code, name').eq('is_active', true).order('sort'),
      supabase.from('brands').select('id, code, name').eq('is_active', true).order('sort'),
      supabase.from('plants').select('id, code, name').eq('is_active', true).order('code'),
      supabase.from('branches').select('name').eq('is_active', true).order('name'),
      supabase.from('os_modules').select('code, name').order('sort'),
    ]);
    setError(errorText(p.error || a.error));
    setPeople((p.data as Person[]) || []);
    setRows(new Map(((a.data as AccessRow[]) || []).map((x) => [x.user_id, x])));
    setRoles(r.data || []);
    setDepts(d.data || []);
    setBrands(b.data || []);
    setPlants(pl.data || []);
    setBranches((br.data || []).map((x: { name: string }) => x.name));
    setModules(m.data || []);
  }, []);
  useEffect(() => { load(); }, [load]);

  const roleName = useMemo(() => new Map(roles.map((r) => [r.id, r.name])), [roles]);
  const list = people.filter((p) => {
    const q = search.trim().toLowerCase();
    if (q && !`${p.full_name} ${p.employee_id ?? ''} ${p.department ?? ''} ${p.branch ?? ''}`.toLowerCase().includes(q)) return false;
    if (onlyUnassigned && rows.get(p.id)?.role_template_id) return false;
    return true;
  });
  const assigned = people.filter((p) => rows.get(p.id)?.role_template_id).length;

  return (
    <>
      <PageHeader
        title="Users & access"
        subtitle={`${assigned} of ${people.length} people have a Minimal Stroke OS role. Logins and SalaryBox details stay in SalaryBox.`}
      />
      {!canEdit && <div className="mb-4"><Notice>Only the Super Admin can change access. You can view it.</Notice></div>}
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      <div className="mb-3 flex flex-wrap items-center gap-3">
        <Input placeholder="Search name, employee ID, department, branch" value={search} onChange={(e) => setSearch(e.target.value)} className="max-w-sm" />
        <label className="flex items-center gap-2 text-sm text-ms-muted">
          <Toggle checked={onlyUnassigned} onChange={setOnlyUnassigned} label="Only people without a role" /> Only people without a role
        </label>
      </div>
      <Card>
        <Table head={['Name', 'SalaryBox role', 'OS role template', 'Department', 'Status', '']}>
          {list.map((p) => {
            const a = rows.get(p.id);
            return (
              <tr key={p.id}>
                <td>
                  <div className="font-semibold">{p.full_name}</div>
                  <div className="text-xs text-ms-muted">{[p.employee_id, p.branch].filter(Boolean).join(' · ')}</div>
                </td>
                <td className="text-ms-muted">{p.role || 'Employee'}</td>
                <td>{a?.role_template_id ? roleName.get(a.role_template_id) : <Badge tone="warn">Not set</Badge>}</td>
                <td className="text-ms-muted">{depts.find((d) => d.code === a?.department_code)?.name || '–'}</td>
                <td>
                  {p.is_active === false ? <Badge>Left</Badge>
                    : a && !a.is_active ? <Badge tone="bad">OS access off</Badge>
                    : <Badge tone="ok">Active</Badge>}
                </td>
                <td className="text-right">
                  <Button size="sm" variant="ghost" onClick={() => setEditing(p.id)}>{canEdit ? 'Edit' : 'View'}</Button>
                </td>
              </tr>
            );
          })}
        </Table>
        {list.length === 0 && <p className="py-6 text-center text-sm text-ms-muted">Nobody matches.</p>}
      </Card>
      {editing && (
        <AccessEditor
          person={people.find((p) => p.id === editing)!}
          initial={rows.get(editing) || blankAccess(editing)}
          isNew={!rows.has(editing)}
          canEdit={canEdit}
          roles={roles} depts={depts} brands={brands} plants={plants} branches={branches} modules={modules} people={people}
          onClose={() => setEditing(null)}
          onSaved={() => { setEditing(null); load(); }}
        />
      )}
    </>
  );
}

function AccessEditor(props: {
  person: Person; initial: AccessRow; isNew: boolean; canEdit: boolean;
  roles: (Ref & { department_code: string | null; user_type: string })[]; depts: { code: string; name: string }[];
  brands: Ref[]; plants: Ref[]; branches: string[]; modules: { code: string; name: string }[]; people: Person[];
  onClose: () => void; onSaved: () => void;
}) {
  const { person, canEdit } = props;
  const [a, setA] = useState<AccessRow>(props.initial);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState('');
  const [overrides, setOverrides] = useState<Override[]>([]);
  const [draft, setDraft] = useState({ module_code: '', action: 'view' as Action, effect: 'grant' as 'grant' | 'deny', scope: 'own' as Scope, reason: '', expires_at: '' });

  const loadOverrides = useCallback(async () => {
    const { data } = await supabase.from('user_permission_overrides').select('*').eq('user_id', person.id).order('module_code');
    setOverrides((data as Override[]) || []);
  }, [person.id]);
  useEffect(() => { loadOverrides(); }, [loadOverrides]);

  const set = <K extends keyof AccessRow>(k: K, v: AccessRow[K]) => setA((x) => ({ ...x, [k]: v }));
  const toggleIn = (k: 'brand_ids' | 'plant_ids' | 'branch_names', v: string) =>
    set(k, a[k].includes(v) ? a[k].filter((x) => x !== v) : [...a[k], v]);

  const pickRole = (id: string) => {
    const r = props.roles.find((x) => x.id === id);
    setA((x) => ({ ...x, role_template_id: id || null, department_code: x.department_code || r?.department_code || null, user_type: r?.user_type || x.user_type }));
  };

  const save = async () => {
    setSaving(true); setError('');
    const { error: e } = await supabase.from('user_access').upsert({
      user_id: a.user_id, user_type: a.user_type, role_template_id: a.role_template_id, department_code: a.department_code,
      brand_ids: a.brand_ids, plant_ids: a.plant_ids, branch_names: a.branch_names, reports_to: a.reports_to,
      is_active: a.is_active, notes: a.notes,
    });
    setSaving(false);
    if (e) setError(errorText(e)); else props.onSaved();
  };

  const addOverride = async () => {
    setError('');
    if (!draft.module_code || !draft.reason.trim()) { setError('Pick a module and write a reason.'); return; }
    const { error: e } = await supabase.from('user_permission_overrides').upsert({
      user_id: person.id, module_code: draft.module_code, action: draft.action, effect: draft.effect, scope: draft.scope,
      reason: draft.reason.trim(), expires_at: draft.expires_at ? new Date(draft.expires_at).toISOString() : null,
    }, { onConflict: 'user_id,module_code,action' });
    if (e) setError(errorText(e));
    else { setDraft((d) => ({ ...d, reason: '', expires_at: '' })); loadOverrides(); }
  };
  const removeOverride = async (id: string) => {
    const { error: e } = await supabase.from('user_permission_overrides').delete().eq('id', id);
    if (e) setError(errorText(e)); else loadOverrides();
  };

  const moduleName = (c: string) => props.modules.find((m) => m.code === c)?.name || c;

  return (
    <div className="fixed inset-0 z-50 flex justify-end bg-black/40" onClick={props.onClose}>
      <div className="h-full w-full max-w-xl overflow-y-auto bg-ms-bg p-6 shadow-xl" onClick={(e) => e.stopPropagation()}>
        <div className="mb-5 flex items-start justify-between gap-3">
          <div>
            <h2 className="text-lg font-extrabold">{person.full_name}</h2>
            <p className="text-sm text-ms-muted">{[person.employee_id, person.department, person.branch].filter(Boolean).join(' · ')}</p>
          </div>
          <Button variant="ghost" size="sm" onClick={props.onClose}>Close</Button>
        </div>
        {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
        <fieldset disabled={!canEdit} className="space-y-4">
          <Field label="Role template" hint="Sets the starting permissions. Change single permissions below with overrides.">
            <Select value={a.role_template_id || ''} onChange={(e) => pickRole(e.target.value)}>
              <option value="">Not set</option>
              {props.roles.map((r) => <option key={r.id} value={r.id}>{r.name}</option>)}
            </Select>
          </Field>
          <div className="grid grid-cols-2 gap-3">
            <Field label="Department">
              <Select value={a.department_code || ''} onChange={(e) => set('department_code', e.target.value || null)}>
                <option value="">Not set</option>
                {props.depts.map((d) => <option key={d.code} value={d.code}>{d.name}</option>)}
              </Select>
            </Field>
            <Field label="Reports to">
              <Select value={a.reports_to || ''} onChange={(e) => set('reports_to', e.target.value || null)}>
                <option value="">Not set</option>
                {props.people.filter((p) => p.id !== person.id).map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}
              </Select>
            </Field>
          </div>
          <Chips label="Brands" hint="None ticked = all brands" items={props.brands.map((b) => ({ id: b.id, name: b.name }))} selected={a.brand_ids} onToggle={(v) => toggleIn('brand_ids', v)} />
          <Chips label="Plants" hint="None ticked = all plants" items={props.plants.map((p) => ({ id: p.id, name: p.name }))} selected={a.plant_ids} onToggle={(v) => toggleIn('plant_ids', v)} />
          <Chips label="Branches (SalaryBox)" hint="None ticked = all branches" items={props.branches.map((b) => ({ id: b, name: b }))} selected={a.branch_names} onToggle={(v) => toggleIn('branch_names', v)} />
          <div className="flex items-center justify-between rounded-ms border border-ms-line p-3">
            <div>
              <div className="text-sm font-semibold">Minimal Stroke OS access</div>
              <div className="text-xs text-ms-muted">Switching off removes ERP access at once. SalaryBox login is unchanged.</div>
            </div>
            <Toggle checked={a.is_active} onChange={(v) => set('is_active', v)} disabled={!canEdit} label="OS access" />
          </div>
          <Field label="Notes">
            <Input value={a.notes || ''} onChange={(e) => set('notes', e.target.value || null)} />
          </Field>
        </fieldset>
        {canEdit && (
          <div className="mt-4 flex gap-2">
            <Button onClick={save} disabled={saving}>{saving ? 'Saving…' : props.isNew ? 'Give access' : 'Save'}</Button>
            <Button variant="ghost" onClick={props.onClose}>Cancel</Button>
          </div>
        )}

        <div className="mt-8">
          <h3 className="mb-2 text-sm font-bold">Overrides for this person</h3>
          <p className="mb-3 text-xs text-ms-muted">Add or remove a single permission on top of the role template. A “deny” always wins.</p>
          {overrides.length === 0 && <p className="text-sm text-ms-muted">None.</p>}
          <div className="space-y-2">
            {overrides.map((o) => (
              <div key={o.id} className="flex items-center justify-between gap-2 rounded-ms border border-ms-line px-3 py-2 text-sm">
                <div>
                  <Badge tone={o.effect === 'deny' ? 'bad' : 'ok'}>{o.effect === 'deny' ? 'Deny' : 'Grant'}</Badge>{' '}
                  <span className="font-semibold">{moduleName(o.module_code)}</span> · {o.action}
                  {o.effect === 'grant' && <> · {SCOPE_LABEL[o.scope]}</>}
                  <div className="text-xs text-ms-muted">{o.reason}{o.expires_at && ` · until ${new Date(o.expires_at).toLocaleDateString()}`}</div>
                </div>
                {canEdit && <Button size="sm" variant="ghost" onClick={() => removeOverride(o.id)}>Remove</Button>}
              </div>
            ))}
          </div>
          {canEdit && (
            <div className="mt-3 grid grid-cols-2 gap-2 rounded-ms border border-dashed border-ms-line p-3">
              <Select value={draft.module_code} onChange={(e) => setDraft({ ...draft, module_code: e.target.value })}>
                <option value="">Module…</option>
                {props.modules.map((m) => <option key={m.code} value={m.code}>{m.name}</option>)}
              </Select>
              <Select value={draft.action} onChange={(e) => setDraft({ ...draft, action: e.target.value as Action })}>
                {ACTIONS.map((x) => <option key={x} value={x}>{x}</option>)}
              </Select>
              <Select value={draft.effect} onChange={(e) => setDraft({ ...draft, effect: e.target.value as 'grant' | 'deny' })}>
                <option value="grant">Grant</option>
                <option value="deny">Deny</option>
              </Select>
              <Select value={draft.scope} disabled={draft.effect === 'deny'} onChange={(e) => setDraft({ ...draft, scope: e.target.value as Scope })}>
                {SCOPES.map((s) => <option key={s} value={s}>{SCOPE_LABEL[s]}</option>)}
              </Select>
              <Input className="col-span-2" placeholder="Reason (required, kept in the audit trail)" value={draft.reason} onChange={(e) => setDraft({ ...draft, reason: e.target.value })} />
              <Field label="Ends on (optional)"><Input type="date" value={draft.expires_at} onChange={(e) => setDraft({ ...draft, expires_at: e.target.value })} /></Field>
              <div className="flex items-end"><Button variant="accent" onClick={addOverride}>Add override</Button></div>
            </div>
          )}
        </div>
      </div>
    </div>
  );
}

function Chips({ label, hint, items, selected, onToggle }:
  { label: string; hint: string; items: { id: string; name: string }[]; selected: string[]; onToggle: (id: string) => void }) {
  return (
    <div>
      <div className="mb-1 text-xs font-semibold text-ms-muted">{label}</div>
      <div className="flex flex-wrap gap-2">
        {items.map((i) => {
          const on = selected.includes(i.id);
          return (
            <button key={i.id} type="button" onClick={() => onToggle(i.id)}
              className={`rounded-ms border px-2.5 py-1 text-xs font-semibold transition ${on ? 'border-ms-ink bg-ms-primary text-ms-on-primary' : 'border-ms-line text-ms-ink hover:bg-ms-surface-2'}`}>
              {i.name}
            </button>
          );
        })}
        {items.length === 0 && <span className="text-xs text-ms-muted">None set up yet</span>}
      </div>
      <div className="mt-1 text-[11px] text-ms-muted">{hint}</div>
    </div>
  );
}
