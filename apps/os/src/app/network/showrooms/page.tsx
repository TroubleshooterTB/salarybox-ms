'use client';

// Our own showrooms: brands shown, address, manager, monthly target, opening hours and Google review link.
// Each showroom gets its own stock place for display pieces when it is added.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { moneyShort, rpcError, useSalesSettings } from '@/lib/sales';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';

interface Showroom {
  id: string; name: string; brand_ids: string[]; address: string | null; city: string | null; pincode: string | null;
  branch_name: string | null; manager_id: string | null; manager_name: string | null; location_id: string | null; location_name: string | null;
  monthly_target: number | null; opening_hours: string | null; google_review_url: string | null; active: boolean; display_items: number;
}
interface Person { id: string; full_name: string }
const EMPTY = { id: '', name: '', brand_ids: [] as string[], address: '', city: '', pincode: '', branch_name: '', manager_id: '', monthly_target: '', opening_hours: '', google_review_url: '', active: true };

export default function ShowroomsPage() {
  const access = useWorkspaceAccess();
  const canEdit = access.can('partners', 'edit') || access.can('partners', 'create');
  const { brands } = useSalesSettings();
  const [rows, setRows] = useState<Showroom[]>([]);
  const [people, setPeople] = useState<Person[]>([]);
  const [f, setF] = useState<typeof EMPTY | null>(null);
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const { data } = await supabase.from('showroom_list').select('*').order('name');
    setRows((data as Showroom[]) || []);
  }, []);
  useEffect(() => { load(); supabase.rpc('os_sales_people').then(({ data }) => setPeople((data as Person[]) || [])); }, [load]);
  const save = async () => {
    if (!f) return; setErr('');
    const { error } = await supabase.rpc('os_showroom_save', { p: f });
    if (error) setErr(rpcError(error)); else { setF(null); load(); }
  };
  const edit = (s: Showroom) => setF({ id: s.id, name: s.name, brand_ids: s.brand_ids, address: s.address || '', city: s.city || '', pincode: s.pincode || '',
    branch_name: s.branch_name || '', manager_id: s.manager_id || '', monthly_target: s.monthly_target ? String(s.monthly_target) : '',
    opening_hours: s.opening_hours || '', google_review_url: s.google_review_url || '', active: s.active });
  const set = (k: keyof typeof EMPTY) => (e: { target: { value: string } }) => f && setF({ ...f, [k]: e.target.value });
  return (
    <>
      <PageHeader title="Our showrooms" subtitle="Own showrooms: brands on display, manager, target and opening hours. Each one has its own stock place for display pieces."
        actions={canEdit && <Button onClick={() => setF(f ? null : { ...EMPTY })}>{f ? 'Close' : 'Add a showroom'}</Button>} />
      {f && (
        <Card title={f.id ? `Edit ${f.name}` : 'New showroom'} className="mb-5">
          <div className="grid gap-3 sm:grid-cols-3">
            <Field label="Name"><Input value={f.name} onChange={set('name')} placeholder="Baner" /></Field>
            <Field label="City"><Input value={f.city} onChange={set('city')} /></Field>
            <Field label="Pincode"><Input value={f.pincode} onChange={set('pincode')} /></Field>
            <Field label="Address"><Input value={f.address} onChange={set('address')} /></Field>
            <Field label="Manager">
              <Select value={f.manager_id} onChange={set('manager_id')}>
                <option value="">Not set</option>
                {people.map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}
              </Select>
            </Field>
            <Field label="SalaryBox branch" hint="For attendance of the showroom team"><Input value={f.branch_name} onChange={set('branch_name')} /></Field>
            <Field label="Monthly target (₹)"><Input value={f.monthly_target} onChange={set('monthly_target')} /></Field>
            <Field label="Opening hours"><Input value={f.opening_hours} onChange={set('opening_hours')} placeholder="10:30 am – 8 pm, Tuesday closed" /></Field>
            <Field label="Google review link"><Input value={f.google_review_url} onChange={set('google_review_url')} /></Field>
          </div>
          <div className="mt-3 flex flex-wrap gap-3 text-sm">
            {brands.map((b) => (
              <label key={b.id} className="flex items-center gap-2">
                <input type="checkbox" checked={f.brand_ids.includes(b.id)}
                  onChange={(e) => setF({ ...f, brand_ids: e.target.checked ? [...f.brand_ids, b.id] : f.brand_ids.filter((x) => x !== b.id) })} />
                {b.name}
              </label>
            ))}
          </div>
          {err && <div className="mt-3"><Notice tone="bad">{err}</Notice></div>}
          <div className="mt-3 flex gap-2">
            <Button onClick={save} disabled={!f.name.trim()}>Save</Button>
            {f.id && <Button variant="ghost" onClick={() => setF({ ...f, active: !f.active })}>{f.active ? 'Mark closed' : 'Reopen'}</Button>}
          </div>
        </Card>
      )}
      {rows.length === 0 ? <Card><p className="text-sm text-ms-muted">No showrooms yet.</p></Card> : (
        <Table head={['Showroom', 'Brands', 'Manager', 'Target', 'Display pieces', 'Hours', '']}>
          {rows.map((s) => (
            <tr key={s.id} className="border-t border-ms-line align-top">
              <td className="py-2 pr-3 font-medium">{s.name}{!s.active && <Badge tone="neutral">closed</Badge>}
                <div className="text-xs font-normal text-ms-muted">{[s.address, s.city].filter(Boolean).join(', ')}</div></td>
              <td className="py-2 pr-3 text-xs">{s.brand_ids.map((b) => brands.find((x) => x.id === b)?.name).filter(Boolean).join(', ') || '—'}</td>
              <td className="py-2 pr-3">{s.manager_name || '—'}</td>
              <td className="py-2 pr-3">{s.monthly_target ? moneyShort(s.monthly_target) : '—'}</td>
              <td className="py-2 pr-3">{s.display_items}</td>
              <td className="py-2 pr-3 text-xs">{s.opening_hours || '—'}</td>
              <td className="py-2 pr-3">{canEdit && <Button size="sm" variant="ghost" onClick={() => edit(s)}>Edit</Button>}</td>
            </tr>
          ))}
        </Table>
      )}
    </>
  );
}
