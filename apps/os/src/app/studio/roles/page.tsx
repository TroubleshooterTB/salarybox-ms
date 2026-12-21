'use client';

import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useStudioAccess } from '@/components/studio/StudioShell';
import { ACTIONS, SCOPES, SCOPE_LABEL, errorText, type Action, type Scope } from '@/lib/os';

interface Role { id: string; code: string; name: string; department_code: string | null; user_type: string; jd_no: number | null; is_active: boolean }
interface Perm { role_template_id: string; module_code: string; action: Action; scope: Scope }

const USER_TYPES = [
  ['staff', 'Staff'], ['partner_owner', 'Partner owner'], ['partner_staff', 'Partner staff'],
  ['architect', 'Architect / interior designer'], ['external', 'External (e.g. CA)'],
];

export default function RolesPage() {
  const access = useStudioAccess();
  const canEdit = access.isSuperAdmin;
  const [roles, setRoles] = useState<Role[]>([]);
  const [perms, setPerms] = useState<Perm[]>([]);
  const [modules, setModules] = useState<{ code: string; name: string; department_code: string | null }[]>([]);
  const [depts, setDepts] = useState<{ code: string; name: string }[]>([]);
  const [selected, setSelected] = useState<string | null>(null);
  const [error, setError] = useState('');
  const [adding, setAdding] = useState(false);
  const [draft, setDraft] = useState({ name: '', code: '', department_code: '', user_type: 'staff' });

  const load = useCallback(async () => {
    const [r, p, m, d] = await Promise.all([
      supabase.from('role_templates').select('*').order('jd_no', { nullsFirst: false }).order('name'),
      supabase.from('role_template_permissions').select('*'),
      supabase.from('os_modules').select('code, name, department_code').order('sort'),
      supabase.from('departments').select('code, name').order('sort'),
    ]);
    setError(errorText(r.error || p.error));
    setRoles(r.data || []);
    setPerms(p.data || []);
    setModules(m.data || []);
    setDepts(d.data || []);
    setSelected((s) => s || r.data?.[0]?.id || null);
  }, []);
  useEffect(() => { load(); }, [load]);

  const role = roles.find((r) => r.id === selected);
  const cell = useMemo(() => {
    const map = new Map<string, Scope>();
    perms.filter((p) => p.role_template_id === selected).forEach((p) => map.set(`${p.module_code}:${p.action}`, p.scope));
    return map;
  }, [perms, selected]);
  const permCount = (id: string) => perms.filter((p) => p.role_template_id === id).length;

  const setCell = async (module_code: string, action: Action, scope: Scope | '') => {
    if (!selected) return;
    setError('');
    const q = scope
      ? supabase.from('role_template_permissions').upsert({ role_template_id: selected, module_code, action, scope })
      : supabase.from('role_template_permissions').delete().match({ role_template_id: selected, module_code, action });
    const { error: e } = await q;
    if (e) { setError(errorText(e)); return; }
    setPerms((ps) => {
      const rest = ps.filter((p) => !(p.role_template_id === selected && p.module_code === module_code && p.action === action));
      return scope ? [...rest, { role_template_id: selected, module_code, action, scope }] : rest;
    });
  };

  const setActive = async (v: boolean) => {
    if (!role) return;
    const { error: e } = await supabase.from('role_templates').update({ is_active: v }).eq('id', role.id);
    if (e) setError(errorText(e)); else load();
  };

  const addRole = async () => {
    setError('');
    const code = (draft.code || draft.name).toLowerCase().replace(/[^a-z]+/g, '_').replace(/^_|_$/g, '');
    if (!draft.name.trim() || !code) { setError('Give the role a name.'); return; }
    const { data, error: e } = await supabase.from('role_templates')
      .insert({ name: draft.name.trim(), code, department_code: draft.department_code || null, user_type: draft.user_type })
      .select('id').single();
    if (e) { setError(errorText(e)); return; }
    setAdding(false); setDraft({ name: '', code: '', department_code: '', user_type: 'staff' });
    await load(); setSelected(data.id);
  };

  return (
    <>
      <PageHeader
        title="Role templates"
        subtitle="What each role can do, module by module. Starting values come from the signed JD pack; adjust them here."
        actions={canEdit && <Button variant="ghost" onClick={() => setAdding((x) => !x)}>{adding ? 'Cancel' : 'New role'}</Button>}
      />
      {!canEdit && <div className="mb-4"><Notice>Only the Super Admin can change role templates.</Notice></div>}
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      {adding && (
        <Card className="mb-4" title="New role template">
          <div className="grid gap-3 md:grid-cols-4">
            <Field label="Name"><Input value={draft.name} onChange={(e) => setDraft({ ...draft, name: e.target.value })} /></Field>
            <Field label="Code" hint="Letters and _ only; made from the name if empty"><Input value={draft.code} onChange={(e) => setDraft({ ...draft, code: e.target.value })} /></Field>
            <Field label="Department">
              <Select value={draft.department_code} onChange={(e) => setDraft({ ...draft, department_code: e.target.value })}>
                <option value="">Not set</option>
                {depts.map((d) => <option key={d.code} value={d.code}>{d.name}</option>)}
              </Select>
            </Field>
            <Field label="Login type">
              <Select value={draft.user_type} onChange={(e) => setDraft({ ...draft, user_type: e.target.value })}>
                {USER_TYPES.map(([v, l]) => <option key={v} value={v}>{l}</option>)}
              </Select>
            </Field>
          </div>
          <div className="mt-3"><Button onClick={addRole}>Create role</Button></div>
        </Card>
      )}
      <div className="grid gap-4 lg:grid-cols-[260px_1fr]">
        <Card className="max-h-[70vh] overflow-y-auto">
          <div className="-m-2 space-y-0.5">
            {roles.map((r) => (
              <button key={r.id} onClick={() => setSelected(r.id)}
                className={`flex w-full items-center justify-between gap-2 rounded-ms px-3 py-2 text-left text-sm transition ${selected === r.id ? 'bg-ms-primary text-ms-on-primary' : 'hover:bg-ms-surface-2'} ${r.is_active ? '' : 'opacity-50'}`}>
                <span className="truncate">{r.jd_no ? `${r.jd_no}. ` : ''}{r.name}</span>
                <span className="text-[11px] opacity-70">{permCount(r.id)}</span>
              </button>
            ))}
          </div>
        </Card>
        {role && (
          <Card
            title={<span>{role.name} <span className="font-normal text-ms-muted">· {USER_TYPES.find((u) => u[0] === role.user_type)?.[1]}</span></span>}
            actions={canEdit && (
              <label className="flex items-center gap-2 text-xs text-ms-muted">Active <Toggle checked={role.is_active} onChange={setActive} label="Active" /></label>
            )}
          >
            <p className="mb-3 text-xs text-ms-muted">
              Scope: <b>Own</b> = only their records · <b>Team</b> = their reports&apos; too · <b>Branch / Plant / Brand</b> = within those assigned · <b>All</b> = everything.
              Changes apply at once to everyone with this role.
            </p>
            <div className="overflow-x-auto">
              <table className="w-full border-collapse text-sm">
                <thead>
                  <tr className="border-b border-ms-line text-left text-[11px] uppercase tracking-wider text-ms-muted">
                    <th className="px-2 py-2 font-semibold">Module</th>
                    {ACTIONS.map((a) => <th key={a} className="px-1 py-2 font-semibold">{a}</th>)}
                  </tr>
                </thead>
                <tbody>
                  {modules.map((m) => (
                    <tr key={m.code} className="border-b border-ms-line last:border-0">
                      <td className="whitespace-nowrap px-2 py-1.5 font-semibold">{m.name}</td>
                      {ACTIONS.map((a) => {
                        const v = cell.get(`${m.code}:${a}`) || '';
                        return (
                          <td key={a} className="px-1 py-1.5">
                            <select
                              disabled={!canEdit}
                              value={v}
                              onChange={(e) => setCell(m.code, a, e.target.value as Scope | '')}
                              className={`h-7 w-[74px] rounded-ms border px-1 text-xs outline-none disabled:opacity-100 ${v ? 'border-ms-ink bg-ms-primary text-ms-on-primary' : 'border-ms-line bg-ms-surface text-ms-muted'}`}
                            >
                              <option value="">–</option>
                              {SCOPES.map((s) => <option key={s} value={s}>{SCOPE_LABEL[s]}</option>)}
                            </select>
                          </td>
                        );
                      })}
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            {role.code === 'gm' && <div className="mt-3"><Badge tone="accent">The Super Admin always has full access, whatever is set here.</Badge></div>}
          </Card>
        )}
      </div>
    </>
  );
}
