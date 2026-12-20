'use client';

import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Select, Table, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useStudioAccess } from '@/components/studio/StudioShell';
import { errorText } from '@/lib/os';

interface Series { code: string; name: string; format: string; padding: number; per_brand: boolean; reset_every: 'fy' | 'never'; is_active: boolean }

export default function NumberingPage() {
  const access = useStudioAccess();
  const canEdit = access.can('studio.settings', 'edit');
  const [rows, setRows] = useState<Series[]>([]);
  const [previews, setPreviews] = useState<Record<string, string>>({});
  const [brands, setBrands] = useState<{ code: string; name: string }[]>([]);
  const [brand, setBrand] = useState('MS');
  const [error, setError] = useState('');
  const [saved, setSaved] = useState('');

  const load = useCallback(async () => {
    const [s, b] = await Promise.all([
      supabase.from('number_series').select('*').order('name'),
      supabase.from('brands').select('code, name').eq('is_active', true).order('sort'),
    ]);
    setError(errorText(s.error));
    setRows(s.data || []);
    setBrands(b.data || []);
  }, []);
  useEffect(() => { load(); }, [load]);

  useEffect(() => {
    (async () => {
      const out: Record<string, string> = {};
      await Promise.all(rows.map(async (r) => {
        const { data } = await supabase.rpc('preview_document_number', { p_series: r.code, p_brand_code: brand });
        out[r.code] = (data as string) || '';
      }));
      setPreviews(out);
    })();
  }, [rows, brand]);

  const save = async (code: string, patch: Partial<Series>) => {
    setError(''); setSaved('');
    const { error: e } = await supabase.from('number_series').update(patch).eq('code', code);
    if (e) setError(/check/i.test(e.message) ? 'The format must contain {SEQ}, and {BRAND} for brand-wise series.' : errorText(e));
    else { setSaved('Saved.'); load(); }
  };

  return (
    <>
      <PageHeader
        title="Document numbering"
        subtitle="Numbers are issued by the server inside the same save, so there are never gaps or duplicates. Series restart every 1 April."
        actions={
          <label className="flex items-center gap-2 text-xs text-ms-muted">Preview for
            <Select className="w-40" value={brand} onChange={(e) => setBrand(e.target.value)}>
              {brands.map((b) => <option key={b.code} value={b.code}>{b.name}</option>)}
            </Select>
          </label>
        }
      />
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      {saved && <div className="mb-4"><Notice tone="ok">{saved}</Notice></div>}
      <Card>
        <p className="mb-3 text-xs text-ms-muted">
          Format codes: <b>{'{BRAND}'}</b> brand code · <b>{'{FY}'}</b> financial year (26-27) · <b>{'{YYYY}'}</b> year · <b>{'{SEQ}'}</b> running number.
          Formats can change any time; numbers already issued stay as they are.
        </p>
        <Table head={['Document', 'Format', 'Digits', 'Restarts', 'Next number', 'Active', '']}>
          {rows.map((r) => <Row key={r.code} r={r} preview={previews[r.code]} canEdit={canEdit} onSave={(p) => save(r.code, p)} />)}
        </Table>
      </Card>
    </>
  );
}

function Row({ r, preview, canEdit, onSave }: { r: Series; preview?: string; canEdit: boolean; onSave: (p: Partial<Series>) => void }) {
  const [format, setFormat] = useState(r.format);
  const [padding, setPadding] = useState(r.padding);
  useEffect(() => { setFormat(r.format); setPadding(r.padding); }, [r]);
  const dirty = format !== r.format || padding !== r.padding;
  return (
    <tr>
      <td>
        <div className="font-semibold">{r.name}</div>
        {r.per_brand && <Badge>Per brand</Badge>}
      </td>
      <td><Input className="w-56 font-mono text-xs" disabled={!canEdit} value={format} onChange={(e) => setFormat(e.target.value)} /></td>
      <td><Input className="w-16" type="number" min={1} max={8} disabled={!canEdit} value={padding} onChange={(e) => setPadding(Number(e.target.value))} /></td>
      <td className="text-ms-muted">{r.reset_every === 'fy' ? '1 April' : 'Never'}</td>
      <td className="font-mono text-xs">{preview || '–'}</td>
      <td><Toggle checked={r.is_active} disabled={!canEdit} onChange={(v) => onSave({ is_active: v })} label="Active" /></td>
      <td>{canEdit && dirty && <Button size="sm" onClick={() => onSave({ format, padding })}>Save</Button>}</td>
    </tr>
  );
}
