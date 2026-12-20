'use client';

import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useStudioAccess } from '@/components/studio/StudioShell';
import { errorText } from '@/lib/os';

interface Brand { id: string; code: string; name: string; tagline: string | null; instagram: string | null; website: string | null; accent_color: string | null; is_active: boolean }
interface Series { id: string; brand_id: string; code: string; name: string; display_name: string | null; default_fabric_family: string | null; default_weave_family: string | null; default_frame_material: string | null; is_active: boolean }
interface Plant { id: string; code: string; name: string; address: string | null; is_active: boolean }

export default function OrganisationPage() {
  const access = useStudioAccess();
  const canEdit = access.can('studio.settings', 'edit');
  const [brands, setBrands] = useState<Brand[]>([]);
  const [series, setSeries] = useState<Series[]>([]);
  const [plants, setPlants] = useState<Plant[]>([]);
  const [error, setError] = useState('');
  const [saved, setSaved] = useState('');

  const load = useCallback(async () => {
    const [b, s, p] = await Promise.all([
      supabase.from('brands').select('*').order('sort'),
      supabase.from('brand_series').select('*').order('sort'),
      supabase.from('plants').select('*').order('code'),
    ]);
    setError(errorText(b.error || s.error || p.error));
    setBrands(b.data || []); setSeries(s.data || []); setPlants(p.data || []);
  }, []);
  useEffect(() => { load(); }, [load]);

  const save = async (table: string, id: string, patch: Record<string, unknown>, label: string) => {
    setError(''); setSaved('');
    const { error: e } = await supabase.from(table).update(patch).eq('id', id);
    if (e) setError(errorText(e)); else { setSaved(`${label} saved.`); load(); }
  };
  const add = async (table: string, row: Record<string, unknown>, label: string) => {
    setError(''); setSaved('');
    const { error: e } = await supabase.from(table).insert(row);
    if (e) setError(errorText(e)); else { setSaved(`${label} added.`); load(); }
  };

  return (
    <>
      <PageHeader title="Brands & plants" subtitle="Brand codes appear in product codes and document numbers (MS/QT/26-27/0045), so they never change once used." />
      {!canEdit && <div className="mb-4"><Notice>You can view these settings. Changing them needs the Settings “edit” permission.</Notice></div>}
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      {saved && <div className="mb-4"><Notice tone="ok">{saved}</Notice></div>}

      <div className="space-y-4">
        {brands.map((b) => (
          <BrandCard key={b.id} brand={b} series={series.filter((s) => s.brand_id === b.id)} canEdit={canEdit}
            onSave={(patch) => save('brands', b.id, patch, b.name)}
            onSaveSeries={(s, patch) => save('brand_series', s.id, patch, s.name)}
            onAddSeries={(row) => add('brand_series', { ...row, brand_id: b.id }, 'Series')} />
        ))}

        <Card title="Plants">
          <div className="space-y-3">
            {plants.map((p) => <PlantRow key={p.id} plant={p} canEdit={canEdit} onSave={(patch) => save('plants', p.id, patch, p.name)} />)}
            {canEdit && <NewPlant onAdd={(row) => add('plants', row, 'Plant')} />}
          </div>
        </Card>
      </div>
    </>
  );
}

function BrandCard({ brand, series, canEdit, onSave, onSaveSeries, onAddSeries }: {
  brand: Brand; series: Series[]; canEdit: boolean;
  onSave: (p: Partial<Brand>) => void; onSaveSeries: (s: Series, p: Partial<Series>) => void; onAddSeries: (r: Partial<Series>) => void;
}) {
  const [d, setD] = useState(brand);
  useEffect(() => setD(brand), [brand]);
  const [newSeries, setNewSeries] = useState({ code: '', name: '' });
  return (
    <Card
      title={<span className="flex items-center gap-2"><span className="inline-block h-3 w-3 rounded-full" style={{ background: d.accent_color || 'var(--ms-line)' }} />{brand.name} <Badge>{brand.code}</Badge></span>}
      actions={<label className="flex items-center gap-2 text-xs text-ms-muted">Active <Toggle checked={d.is_active} disabled={!canEdit} onChange={(v) => onSave({ is_active: v })} label="Active" /></label>}
    >
      <fieldset disabled={!canEdit} className="grid gap-3 md:grid-cols-5">
        <Field label="Name"><Input value={d.name} onChange={(e) => setD({ ...d, name: e.target.value })} /></Field>
        <Field label="Tagline"><Input value={d.tagline || ''} onChange={(e) => setD({ ...d, tagline: e.target.value })} /></Field>
        <Field label="Instagram"><Input value={d.instagram || ''} onChange={(e) => setD({ ...d, instagram: e.target.value })} /></Field>
        <Field label="Website"><Input value={d.website || ''} onChange={(e) => setD({ ...d, website: e.target.value })} /></Field>
        <Field label="Accent colour" hint="#rrggbb"><Input value={d.accent_color || ''} onChange={(e) => setD({ ...d, accent_color: e.target.value })} /></Field>
      </fieldset>
      {canEdit && (
        <div className="mt-3">
          <Button size="sm" onClick={() => onSave({ name: d.name, tagline: d.tagline || null, instagram: d.instagram || null, website: d.website || null, accent_color: d.accent_color || null })}>Save brand</Button>
        </div>
      )}

      <h3 className="mb-2 mt-6 text-xs font-bold uppercase tracking-wider text-ms-muted">Series (tiers) and their default materials</h3>
      <div className="space-y-2">
        {series.map((s) => <SeriesRow key={s.id} s={s} canEdit={canEdit} onSave={(p) => onSaveSeries(s, p)} />)}
        {series.length === 0 && <p className="text-sm text-ms-muted">No series yet.</p>}
      </div>
      {canEdit && (
        <div className="mt-3 flex flex-wrap items-end gap-2">
          <Field label="New series code"><Input className="w-28" value={newSeries.code} onChange={(e) => setNewSeries({ ...newSeries, code: e.target.value.toUpperCase() })} /></Field>
          <Field label="Name"><Input value={newSeries.name} onChange={(e) => setNewSeries({ ...newSeries, name: e.target.value })} /></Field>
          <Button size="sm" variant="ghost" onClick={() => { onAddSeries(newSeries); setNewSeries({ code: '', name: '' }); }}>Add series</Button>
        </div>
      )}
    </Card>
  );
}

function SeriesRow({ s, canEdit, onSave }: { s: Series; canEdit: boolean; onSave: (p: Partial<Series>) => void }) {
  const [d, setD] = useState(s);
  useEffect(() => setD(s), [s]);
  return (
    <fieldset disabled={!canEdit} className={`grid items-end gap-2 rounded-ms border border-ms-line p-3 md:grid-cols-[90px_1fr_1fr_1fr_1fr_1fr_auto] ${s.is_active ? '' : 'opacity-60'}`}>
      <div className="text-sm font-bold">{s.code}</div>
      <Field label="Name"><Input value={d.name} onChange={(e) => setD({ ...d, name: e.target.value })} /></Field>
      <Field label="Display name"><Input value={d.display_name || ''} onChange={(e) => setD({ ...d, display_name: e.target.value })} /></Field>
      <Field label="Fabric"><Input value={d.default_fabric_family || ''} onChange={(e) => setD({ ...d, default_fabric_family: e.target.value })} /></Field>
      <Field label="Weave"><Input value={d.default_weave_family || ''} onChange={(e) => setD({ ...d, default_weave_family: e.target.value })} /></Field>
      <Field label="Frame"><Input value={d.default_frame_material || ''} onChange={(e) => setD({ ...d, default_frame_material: e.target.value })} /></Field>
      {canEdit && (
        <div className="flex gap-2">
          <Button size="sm" onClick={() => onSave({ name: d.name, display_name: d.display_name || null, default_fabric_family: d.default_fabric_family || null, default_weave_family: d.default_weave_family || null, default_frame_material: d.default_frame_material || null })}>Save</Button>
          <Button size="sm" variant="ghost" onClick={() => onSave({ is_active: !s.is_active })}>{s.is_active ? 'Retire' : 'Restore'}</Button>
        </div>
      )}
    </fieldset>
  );
}

function PlantRow({ plant, canEdit, onSave }: { plant: Plant; canEdit: boolean; onSave: (p: Partial<Plant>) => void }) {
  const [d, setD] = useState(plant);
  useEffect(() => setD(plant), [plant]);
  return (
    <fieldset disabled={!canEdit} className="grid items-end gap-2 md:grid-cols-[60px_1fr_2fr_auto]">
      <div className="text-sm font-bold">{plant.code}</div>
      <Field label="Name"><Input value={d.name} onChange={(e) => setD({ ...d, name: e.target.value })} /></Field>
      <Field label="Address"><Input value={d.address || ''} onChange={(e) => setD({ ...d, address: e.target.value })} /></Field>
      {canEdit && (
        <div className="flex items-center gap-3">
          <Button size="sm" onClick={() => onSave({ name: d.name, address: d.address || null })}>Save</Button>
          <Toggle checked={plant.is_active} onChange={(v) => onSave({ is_active: v })} label="Active" />
        </div>
      )}
    </fieldset>
  );
}

function NewPlant({ onAdd }: { onAdd: (r: Partial<Plant>) => void }) {
  const [d, setD] = useState({ code: '', name: '' });
  return (
    <div className="flex flex-wrap items-end gap-2 border-t border-ms-line pt-3">
      <Field label="New plant code"><Input className="w-24" value={d.code} onChange={(e) => setD({ ...d, code: e.target.value.toUpperCase() })} /></Field>
      <Field label="Name"><Input value={d.name} onChange={(e) => setD({ ...d, name: e.target.value })} /></Field>
      <Button size="sm" variant="ghost" onClick={() => { onAdd(d); setD({ code: '', name: '' }); }}>Add plant</Button>
    </div>
  );
}
