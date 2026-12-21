'use client';

// Stock places: where stock can be kept. The plants' own places are set up by the system; the Purchase Manager adds
// showrooms (linked to their branch for staff) and partners' showrooms that hold our display pieces.

import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { PLACE_KIND, type Location } from '@/lib/purchase';

const EDITABLE = ['store', 'fg', 'showroom', 'partner'];
interface Opt { id: string; name: string }

export default function StockPlaces() {
  const access = useWorkspaceAccess();
  const canEdit = access.can('inventory', 'approve');
  const [rows, setRows] = useState<Location[]>([]);
  const [branches, setBranches] = useState<Opt[]>([]);
  const [partners, setPartners] = useState<Opt[]>([]);
  const [plants, setPlants] = useState<Opt[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [edit, setEdit] = useState<Location | 'new' | null>(null);

  const load = useCallback(async () => {
    const [l, b, c] = await Promise.all([
      supabase.from('stock_location_list').select('*').order('sort'),
      supabase.from('branches').select('id, name').eq('is_active', true).order('name'),
      supabase.from('partner_pick_list').select('id, name').order('name').limit(500),
    ]);
    const list = (l.data as Location[]) || [];
    setRows(list);
    setBranches((b.data as Opt[]) || []);
    setPartners((c.data as Opt[]) || []);
    const ps = new Map<string, string>();
    for (const x of list) if (x.plant_id && x.plant_code) ps.set(x.plant_id, 'Plant ' + x.plant_code);
    setPlants([...ps.entries()].map(([id, name]) => ({ id, name })));
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const groups: { title: string; kinds: string[] }[] = [
    { title: 'Showrooms', kinds: ['showroom'] }, { title: 'Partners holding our stock', kinds: ['partner'] },
    { title: 'Plants', kinds: ['store', 'qc', 'wip', 'fg'] }, { title: 'At vendors', kinds: ['job_work'] },
    { title: 'Kept by the system', kinds: ['transit', 'vendor', 'return', 'scrap', 'adjust'] },
  ];
  return (
    <>
      <PageHeader title="Stock places" subtitle="Where stock is kept. Add a showroom or a partner's showroom here; stores can then send stock to it on a transfer."
        actions={canEdit ? <Button onClick={() => setEdit('new')}>Add a place</Button> : undefined} />
      {edit && <PlaceForm place={edit === 'new' ? null : edit} branches={branches} partners={partners} plants={plants} onClose={() => setEdit(null)} onDone={() => { setEdit(null); load(); }} />}
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : groups.map((g) => {
        const list = rows.filter((r) => g.kinds.includes(r.kind));
        if (list.length === 0 && !['showroom', 'partner'].includes(g.kinds[0])) return null;
        return (
          <Card key={g.title} title={g.title} className="mb-4">
            {list.length === 0 ? <p className="text-sm text-ms-muted">None yet.</p> : (
              <ul className="divide-y divide-ms-line text-sm">
                {list.map((r) => (
                  <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 py-2">
                    <div className="min-w-0">
                      <div className="font-semibold">{r.name} {!r.is_active && <Badge>Closed</Badge>}</div>
                      <div className="text-xs text-ms-muted">{[r.code, PLACE_KIND[r.kind] || r.kind, r.plant_code ? 'Plant ' + r.plant_code : null, r.branch_name ? 'branch ' + r.branch_name : null,
                        r.contact_name, r.address].filter(Boolean).join(' · ')}</div>
                    </div>
                    {canEdit && EDITABLE.includes(r.kind) && <Button size="sm" variant="ghost" onClick={() => setEdit(r)}>Change</Button>}
                  </li>
                ))}
              </ul>
            )}
          </Card>
        );
      })}
    </>
  );
}

function PlaceForm({ place, branches, partners, plants, onClose, onDone }: { place: Location | null; branches: Opt[]; partners: Opt[]; plants: Opt[]; onClose: () => void; onDone: () => void }) {
  const [f, setF] = useState({ kind: place?.kind || 'showroom', name: place?.name || '', code: place?.code || '', address: place?.address || '',
    branch_id: place?.branch_id || '', contact_id: place?.contact_id || '', plant_id: place?.plant_id || '', is_active: place?.is_active ?? true });
  const [error, setError] = useState('');
  const save = async () => {
    setError('');
    const p: Record<string, unknown> = { ...f };
    if (place) { p.id = place.id; delete p.kind; delete p.code; delete p.plant_id; }
    const { error: e } = await supabase.rpc('os_location_save', { p });
    if (e) setError(rpcError(e)); else onDone();
  };
  return (
    <Card title={place ? `Change ${place.name}` : 'Add a place'} className="mb-4">
      <div className="grid gap-3 sm:grid-cols-2">
        {!place && (
          <Field label="Kind"><Select value={f.kind} onChange={(e) => setF({ ...f, kind: e.target.value })}>
            <option value="showroom">Our showroom</option><option value="partner">A partner's showroom (display stock)</option>
            <option value="store">Another store in a plant</option><option value="fg">Finished goods area in a plant</option></Select></Field>
        )}
        <Field label="Name"><Input value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} placeholder="e.g. Baner showroom" /></Field>
        {!place && <Field label="Short code" hint="Empty: made from the name"><Input value={f.code} onChange={(e) => setF({ ...f, code: e.target.value })} placeholder="e.g. SR-BANER" /></Field>}
        {!place && ['store', 'fg'].includes(f.kind) && (
          <Field label="Plant"><Select value={f.plant_id} onChange={(e) => setF({ ...f, plant_id: e.target.value })}><option value="">Pick</option>{plants.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}</Select></Field>
        )}
        {f.kind === 'showroom' && (
          <Field label="Branch" hint="The SalaryBox branch whose staff work there"><Select value={f.branch_id} onChange={(e) => setF({ ...f, branch_id: e.target.value })}>
            <option value="">None</option>{branches.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</Select></Field>
        )}
        {f.kind === 'partner' && (
          <Field label="Partner">{partners.length > 0 ? <Select value={f.contact_id} onChange={(e) => setF({ ...f, contact_id: e.target.value })}>
            <option value="">Pick</option>{partners.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</Select>
            : <p className="py-2 text-sm text-ms-muted">No partners saved yet.</p>}</Field>
        )}
        <div className="sm:col-span-2"><Field label="Address" hint="Printed on the delivery challan"><Input value={f.address} onChange={(e) => setF({ ...f, address: e.target.value })} /></Field></div>
        {place && <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={f.is_active} onChange={(e) => setF({ ...f, is_active: e.target.checked })} /> Open (untick to close; the place must be empty)</label>}
      </div>
      {error && <div className="mt-3"><Notice tone="bad">{error}</Notice></div>}
      <div className="mt-3 flex gap-2"><Button onClick={save} disabled={!f.name.trim()}>Save</Button><Button variant="ghost" onClick={onClose}>Close</Button></div>
    </Card>
  );
}
