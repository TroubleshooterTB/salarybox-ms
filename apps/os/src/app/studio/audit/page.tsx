'use client';

import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { errorText } from '@/lib/os';

interface Entry { id: number; at: string; actor: string | null; table_name: string; record_id: string | null; action: string; changed_fields: string[] | null; old_values: Record<string, unknown> | null; new_values: Record<string, unknown> | null; reason: string | null }

const TABLE_LABEL: Record<string, string> = {
  user_access: 'Users & access', user_permission_overrides: 'Overrides', role_templates: 'Role templates',
  role_template_permissions: 'Role permissions', brands: 'Brands', brand_series: 'Series', plants: 'Plants',
  departments: 'Departments', number_series: 'Numbering', os_feature_flags: 'Feature switches', os_modules: 'Modules',
};
const PAGE = 50;

export default function AuditPage() {
  const [entries, setEntries] = useState<Entry[]>([]);
  const [people, setPeople] = useState<Map<string, string>>(new Map());
  const [table, setTable] = useState('');
  const [open, setOpen] = useState<number | null>(null);
  const [more, setMore] = useState(false);
  const [error, setError] = useState('');

  const load = useCallback(async (before?: number) => {
    let q = supabase.from('os_audit_log').select('*').order('id', { ascending: false }).limit(PAGE);
    if (table) q = q.eq('table_name', table);
    if (before) q = q.lt('id', before);
    const { data, error: e } = await q;
    setError(errorText(e));
    const rows = (data as Entry[]) || [];
    setEntries((x) => (before ? [...x, ...rows] : rows));
    setMore(rows.length === PAGE);
  }, [table]);
  useEffect(() => { load(); }, [load]);
  useEffect(() => {
    supabase.from('profiles').select('id, full_name').then(({ data }) =>
      setPeople(new Map((data || []).map((p: { id: string; full_name: string }) => [p.id, p.full_name]))));
  }, []);

  return (
    <>
      <PageHeader title="Audit trail" subtitle="Every change to settings and access, with before and after values. Entries cannot be edited or deleted and are kept for 8 years."
        actions={
          <Select className="w-52" value={table} onChange={(e) => setTable(e.target.value)}>
            <option value="">All areas</option>
            {Object.entries(TABLE_LABEL).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
          </Select>
        } />
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      <Card>
        {entries.length === 0 && <p className="py-6 text-center text-sm text-ms-muted">No changes recorded yet.</p>}
        <div className="divide-y divide-ms-line">
          {entries.map((e) => (
            <div key={e.id} className="py-2.5">
              <button className="flex w-full flex-wrap items-center gap-2 text-left text-sm" onClick={() => setOpen(open === e.id ? null : e.id)}>
                <span className="w-36 shrink-0 text-xs text-ms-muted">{new Date(e.at).toLocaleString()}</span>
                <Badge tone={e.action === 'DELETE' ? 'bad' : e.action === 'INSERT' ? 'ok' : 'neutral'}>{e.action === 'INSERT' ? 'Added' : e.action === 'DELETE' ? 'Removed' : 'Changed'}</Badge>
                <span className="font-semibold">{TABLE_LABEL[e.table_name] || e.table_name}</span>
                {e.changed_fields && <span className="text-ms-muted">{e.changed_fields.join(', ')}</span>}
                <span className="ml-auto text-xs text-ms-muted">{e.actor ? people.get(e.actor) || 'Unknown user' : 'System'}</span>
              </button>
              {e.reason && <div className="mt-1 pl-0 text-xs text-ms-muted md:pl-[9.5rem]">Reason: {e.reason}</div>}
              {open === e.id && <Diff e={e} />}
            </div>
          ))}
        </div>
        {more && <div className="mt-3 text-center"><Button variant="ghost" size="sm" onClick={() => load(entries[entries.length - 1]?.id)}>Load older</Button></div>}
      </Card>
    </>
  );
}

function Diff({ e }: { e: Entry }) {
  const keys = e.changed_fields || Object.keys(e.new_values || e.old_values || {});
  const show = (v: unknown) => (v === null || v === undefined ? '–' : typeof v === 'object' ? JSON.stringify(v) : String(v));
  return (
    <div className="mt-2 overflow-x-auto rounded-ms bg-ms-surface-2 p-3">
      <table className="w-full text-xs">
        <thead><tr className="text-left text-ms-muted"><th className="pr-3">Field</th><th className="pr-3">Before</th><th>After</th></tr></thead>
        <tbody>
          {keys.map((k) => (
            <tr key={k}>
              <td className="pr-3 font-semibold">{k}</td>
              <td className="pr-3 font-mono">{show(e.old_values?.[k])}</td>
              <td className="font-mono">{show(e.new_values?.[k])}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
