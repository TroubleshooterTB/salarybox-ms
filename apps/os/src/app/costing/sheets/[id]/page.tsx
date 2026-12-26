'use client';

// One cost sheet: details and product link, lines, the live breakdown, channel margins, versions, submit and
// approve (GM / MD), and changing the product's MRP from an effective date (7 days ahead by default).

import Link from 'next/link';
import { useParams, useRouter } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useSignedUrls } from '@/lib/files';
import SheetEditor, { useSheet } from '@/components/costing/SheetEditor';
import { SHEET_STATUS, SHEET_TONE, rupees } from '@/lib/costing';
import { rpcError, when } from '@/lib/sales';
import AdminDelete from '@/components/os/AdminDelete';

interface ProductLite { id: string; name: string; code: string | null; legacy_code: string | null; mrp: number | null }
const inDays = (n: number) => { const d = new Date(); d.setDate(d.getDate() + n); return d.toISOString().slice(0, 10); };

export default function CostSheetPage() {
  const { id } = useParams<{ id: string }>();
  const router = useRouter();
  const { sheet, error: loadError, reload } = useSheet(id);
  const [form, setForm] = useState({ name: '', type_label: '', size_label: '', price_group: '', notes: '' });
  const [product, setProduct] = useState<ProductLite | null>(null);
  const [pq, setPq] = useState('');
  const [found, setFound] = useState<ProductLite[]>([]);
  const [dirty, setDirty] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [info, setInfo] = useState('');
  const [decide, setDecide] = useState({ note: '', mrp: '', date: inDays(7) });
  const [change, setChange] = useState({ mrp: '', date: inDays(7), note: '' });
  const img = useSignedUrls('os-catalogue', [sheet?.image_path]);

  useEffect(() => {
    if (!sheet) return;
    setForm({ name: sheet.name, type_label: sheet.type_label || '', size_label: sheet.size_label || '', price_group: sheet.price_group || '', notes: sheet.notes || '' });
    setProduct(sheet.product ? { id: sheet.product.id, name: sheet.product.name, code: sheet.product.code, legacy_code: null, mrp: sheet.product.mrp } : null);
    setDecide((d) => ({ ...d, mrp: String(Math.round(Number(sheet.suggested_mrp) || 0)) }));
    setChange((c) => ({ ...c, mrp: String(Math.round(Number(sheet.approved_mrp || sheet.suggested_mrp) || 0)) }));
    setDirty(false);
  }, [sheet]);

  useEffect(() => {
    const s = pq.trim().replace(/[%,()]/g, ' ');
    if (s.length < 2) { setFound([]); return; }
    const t = setTimeout(async () => {
      const { data } = await supabase.from('products').select('id, name, code, legacy_code, mrp').eq('is_catalogue', true).eq('archived', false)
        .or(`name.ilike.%${s}%,code.ilike.%${s}%,legacy_code.ilike.%${s}%`).order('name').limit(10);
      setFound((data as ProductLite[]) || []);
    }, 250);
    return () => clearTimeout(t);
  }, [pq]);

  const run = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setError(''); setInfo('');
    const { data, error: e } = await supabase.rpc(fn, args);
    setBusy(false);
    if (e) { setError(rpcError(e)); return null; }
    setInfo(ok);
    reload();
    return data ?? true;
  };
  const saveDetails = () => run('os_cost_sheet_save', { p_sheet: id, p: { ...form, product_id: product?.id || '' } }, 'Details saved.').then(() => setDirty(false));

  if (loadError) return <Notice tone="bad">{loadError}</Notice>;
  if (!sheet) return <p className="text-sm text-ms-muted">Loading…</p>;
  const set = (k: keyof typeof form, v: string) => { setForm({ ...form, [k]: v }); setDirty(true); };

  return (
    <>
      <div className="mb-2 text-xs text-ms-muted"><Link href="/costing/sheets" className="hover:underline">Cost sheets</Link>
        {sheet.request && <> / <Link href={`/costing/requests/${sheet.request.id}`} className="hover:underline">{sheet.request.number}</Link></>}</div>
      <PageHeader
        title={<span className="flex flex-wrap items-center gap-2">{sheet.name}
          <Badge tone={SHEET_TONE[sheet.status]}>{SHEET_STATUS[sheet.status]}</Badge>
          {sheet.version > 1 && <Badge>v{sheet.version}</Badge>}
          {sheet.kind === 'custom' && <Badge tone="accent">Custom item</Badge>}
          {sheet.source === 'excel' && <Badge>From Excel</Badge>}{sheet.source === 'size' && <Badge>New size, priced automatically</Badge>}</span>}
        subtitle={[sheet.type_label, sheet.size_label, sheet.brand_code, sheet.category_name].filter(Boolean).join(' · ')}
        actions={<>
          <AdminDelete kind="cost_sheet" id={id} after="/costing/sheets" />
          {sheet.can_submit && <Button variant="accent" disabled={busy || dirty} onClick={() => run('os_cost_sheet_submit', { p_sheet: id }, 'Sent to the GM / MD for approval.')}>Submit for approval</Button>}
          {sheet.can_new_version && <Button variant="ghost" disabled={busy}
            onClick={async () => { const v = await run('os_cost_sheet_new_version', { p_sheet: id }, ''); if (typeof v === 'string') router.push(`/costing/sheets/${v}`); }}>New version</Button>}
        </>}
      />
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {info && <div className="mb-3"><Notice tone="ok">{info}</Notice></div>}
      {sheet.status === 'superseded' && <div className="mb-3"><Notice>An old version. The current one is in the versions list.</Notice></div>}
      {sheet.decision_note && sheet.status === 'rejected' && <div className="mb-3"><Notice tone="warn">Sent back: {sheet.decision_note}</Notice></div>}

      <div className="grid gap-5 xl:grid-cols-[1fr_320px]">
        <div className="space-y-4">
          <SheetEditor sheet={sheet} onSaved={reload} />
        </div>
        <div className="space-y-4">
          {sheet.image_path && img[sheet.image_path] && (
            // eslint-disable-next-line @next/next/no-img-element
            <img src={img[sheet.image_path]} alt={sheet.name} className="w-full rounded-ms border border-ms-line object-contain" />
          )}
          <Card title="Details">
            <div className="space-y-2.5 text-sm">
              <Field label="Name"><Input value={form.name} disabled={!sheet.can_edit} onChange={(e) => set('name', e.target.value)} /></Field>
              <Field label="Type"><Input value={form.type_label} disabled={!sheet.can_edit} onChange={(e) => set('type_label', e.target.value)} /></Field>
              <Field label="Size"><Input value={form.size_label} disabled={!sheet.can_edit} onChange={(e) => set('size_label', e.target.value)} /></Field>
              <Field label="Multiplier group">
                <Select value={form.price_group} disabled={!sheet.can_edit} onChange={(e) => set('price_group', e.target.value)}>
                  <option value="">Brand / category multiplier</option><option value="alu_framing">Alu framing (×2.8)</option>
                </Select>
              </Field>
              <Field label="Catalogue product">
                {product ? (
                  <div className="flex items-center justify-between gap-2 rounded-ms border border-ms-line px-2 py-1.5">
                    <span className="truncate">{product.name} <span className="text-xs text-ms-muted">{rupees(product.mrp)}</span></span>
                    {sheet.can_edit && <button className="text-xs text-ms-muted hover:text-ms-bad" onClick={() => { setProduct(null); setDirty(true); }}>Unlink</button>}
                  </div>
                ) : sheet.can_edit ? (
                  <>
                    <Input value={pq} placeholder="Search the catalogue" onChange={(e) => setPq(e.target.value)} />
                    {found.length > 0 && (
                      <ul className="mt-1 max-h-56 overflow-y-auto rounded-ms border border-ms-line">
                        {found.map((p) => (
                          <li key={p.id}><button className="w-full px-2 py-1.5 text-left hover:bg-ms-surface-2" onClick={() => { setProduct(p); setPq(''); setDirty(true); }}>
                            {p.name} <span className="text-xs text-ms-muted">{p.code || p.legacy_code} · {rupees(p.mrp)}</span></button></li>
                        ))}
                      </ul>
                    )}
                  </>
                ) : <span className="text-ms-muted">Not linked</span>}
              </Field>
              <Field label="Notes"><Input value={form.notes} disabled={!sheet.can_edit} onChange={(e) => set('notes', e.target.value)} /></Field>
              {sheet.can_edit && <Button size="sm" onClick={saveDetails} disabled={busy || !dirty}>{dirty ? 'Save details' : 'Saved'}</Button>}
              {!sheet.can_edit && sheet.status === 'approved' && <p className="text-xs text-ms-muted">Approved sheets are locked. Start a new version to change them.</p>}
            </div>
          </Card>

          {sheet.can_decide && (
            <Card title="Approve this sheet">
              <div className="space-y-2 text-sm">
                <Field label="New MRP for the product (optional)" hint={sheet.product ? `Today ${rupees(sheet.product.mrp)}. Leave as is to keep it.` : 'Link a product to change its MRP.'}>
                  <Input value={decide.mrp} disabled={!sheet.product} inputMode="numeric" onChange={(e) => setDecide({ ...decide, mrp: e.target.value.replace(/[^\d]/g, '') })} />
                </Field>
                <Field label="MRP effective from"><Input type="date" value={decide.date} disabled={!sheet.product} onChange={(e) => setDecide({ ...decide, date: e.target.value })} /></Field>
                <Input placeholder="Note (needed to send back)" value={decide.note} onChange={(e) => setDecide({ ...decide, note: e.target.value })} />
                <div className="flex gap-2">
                  <Button variant="accent" disabled={busy} onClick={() => run('os_cost_sheet_decide', {
                    p_sheet: id, p_approve: true, p_note: decide.note || null,
                    p_new_mrp: sheet.product && Number(decide.mrp) && Number(decide.mrp) !== Number(sheet.product.mrp) ? Number(decide.mrp) : null,
                    p_effective: decide.date || null }, 'Approved.')}>Approve</Button>
                  <Button variant="ghost" disabled={busy} onClick={() => run('os_cost_sheet_decide', { p_sheet: id, p_approve: false, p_note: decide.note || null }, 'Sent back.')}>Send back</Button>
                </div>
              </div>
            </Card>
          )}

          {sheet.can_price_change && sheet.product && (
            <Card title="Change the product's MRP">
              <div className="space-y-2 text-sm">
                <p className="text-xs text-ms-muted">Today {rupees(sheet.product.mrp)} · suggested {rupees(sheet.suggested_mrp)}. Quotes already sent keep their price; the new MRP applies from the date.</p>
                <div className="grid grid-cols-2 gap-2">
                  <Input value={change.mrp} inputMode="numeric" onChange={(e) => setChange({ ...change, mrp: e.target.value.replace(/[^\d]/g, '') })} />
                  <Input type="date" value={change.date} onChange={(e) => setChange({ ...change, date: e.target.value })} />
                </div>
                <Input placeholder="Note (optional)" value={change.note} onChange={(e) => setChange({ ...change, note: e.target.value })} />
                <Button size="sm" disabled={busy || !Number(change.mrp)} onClick={() => run('os_price_change_schedule', {
                  p_product: sheet.product!.id, p_new_mrp: Number(change.mrp), p_effective: change.date || null, p_sheet: id, p_note: change.note || null },
                  'MRP change scheduled. Sales sees it in MRP changes.')}>Schedule MRP change</Button>
              </div>
            </Card>
          )}

          {sheet.price_changes.length > 0 && (
            <Card title="MRP changes for this product">
              <ul className="space-y-1 text-sm">
                {sheet.price_changes.map((c) => (
                  <li key={c.id} className="flex justify-between gap-2"><span>{rupees(c.old_mrp)} → <b>{rupees(c.new_mrp)}</b></span>
                    <span className="text-xs text-ms-muted">{when(c.effective_on, false)} · {c.status}</span></li>
                ))}
              </ul>
            </Card>
          )}

          {sheet.versions.length > 1 && (
            <Card title="Versions">
              <ul className="space-y-1 text-sm">
                {sheet.versions.map((v) => (
                  <li key={v.id} className="flex justify-between gap-2">
                    {v.id === sheet.id ? <b>v{v.version}</b> : <Link href={`/costing/sheets/${v.id}`} className="hover:underline">v{v.version}</Link>}
                    <span className="text-xs text-ms-muted">{SHEET_STATUS[v.status]} · {rupees(v.approved_unit_cost ?? v.unit_cost)}{v.approved_at ? ` · ${when(v.approved_at, false)}` : ''}</span>
                  </li>
                ))}
              </ul>
            </Card>
          )}
        </div>
      </div>
    </>
  );
}
