'use client';

// Vendors: contact and tax details, payment terms, and what each one supplies at what agreed rate.
// Bank details are seen and changed by Accounts only.

import { useSearchParams } from 'next/navigation';
import { Suspense, useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages, allRows } from '@/lib/allRows';
import { rpcError } from '@/lib/sales';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { qty, rate, type StockItem, type Vendor, type VendorItem } from '@/lib/purchase';
import { pct, PROCESS_UNITS, type VendorProcess, type VendorScore } from '@/lib/outside';

export default function VendorsPage() {
  return <Suspense fallback={null}><Vendors /></Suspense>;
}

function Vendors() {
  const params = useSearchParams();
  const access = useWorkspaceAccess();
  const canEdit = access.can('purchase', 'edit');
  const [rows, setRows] = useState<Vendor[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [q, setQ] = useState('');
  const [showInactive, setShowInactive] = useState(false);
  const [openId, setOpenId] = useState<string | null>(params.get('open'));

  const load = useCallback(async () => {
    const { data } = await allPages(() => supabase.from('vendor_list').select('*').order('name').order('id'));
    setRows((data as Vendor[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const s = q.trim().toLowerCase();
  const shown = rows.filter((r) => (showInactive || r.is_active) && (!s || [r.name, r.city, r.gstin, r.phone].some((x) => x?.toLowerCase().includes(s))));
  const open = openId === 'new' ? null : rows.find((r) => r.id === openId) || null;

  return (
    <>
      <PageHeader title="Vendors" subtitle="Who we buy from, their terms, and what each supplies at an agreed rate. The starred vendor for an item is used first when working out what to buy."
        actions={canEdit ? <Button onClick={() => setOpenId('new')}>Add a vendor</Button> : undefined} />
      <div className="grid gap-4 lg:grid-cols-5">
        <div className="lg:col-span-2">
          <div className="mb-3 flex items-center gap-3">
            <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search name, city, GSTIN" />
            <label className="flex items-center gap-2 text-sm"><Toggle checked={showInactive} onChange={setShowInactive} label="Show inactive" /> Show inactive</label>
          </div>
          {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? <Notice>No vendors yet.</Notice> : (
            <ul className="divide-y divide-ms-line rounded-ms border border-ms-line bg-ms-surface">
              {shown.map((v) => (
                <li key={v.id}>
                  <button onClick={() => setOpenId(v.id)} className={`flex w-full items-center justify-between gap-2 px-4 py-3 text-left text-sm hover:bg-ms-bg ${openId === v.id ? 'bg-ms-bg' : ''}`}>
                    <div className="min-w-0">
                      <div className="truncate font-semibold">{v.name}</div>
                      <div className="text-xs text-ms-muted">{[v.city, `${v.item_count} item${v.item_count === 1 ? '' : 's'}`, v.open_pos ? `${v.open_pos} open PO${v.open_pos === 1 ? '' : 's'}` : null].filter(Boolean).join(' · ')}</div>
                    </div>
                    <div className="flex shrink-0 gap-1">{v.is_msme && <Badge tone="accent">MSME</Badge>}{!v.is_active && <Badge>Inactive</Badge>}</div>
                  </button>
                </li>
              ))}
            </ul>
          )}
        </div>
        <div className="lg:col-span-3">
          {openId ? <VendorPanel key={`${openId}-${open ? 1 : 0}`} vendor={open} canEdit={canEdit} seesBank={access.can('accounts', 'view')}
            onSaved={(id) => { setOpenId(id); load(); }} /> : <Notice>Pick a vendor to see their details and items.</Notice>}
        </div>
      </div>
    </>
  );
}

function VendorPanel({ vendor, canEdit, seesBank, onSaved }: { vendor: Vendor | null; canEdit: boolean; seesBank: boolean; onSaved: (id: string) => void }) {
  const [f, setF] = useState<Record<string, string | boolean>>(() => ({
    name: vendor?.name || '', contact_person: vendor?.contact_person || '', phone: vendor?.phone || '', email: vendor?.email || '',
    street: vendor?.street || '', city: vendor?.city || '', state: vendor?.state || 'Maharashtra', pincode: vendor?.pincode || '',
    gstin: vendor?.gstin || '', pan: vendor?.pan || '', payment_days: String(vendor?.payment_days ?? 30), lead_days: String(vendor?.lead_days ?? 7),
    is_msme: vendor?.is_msme || false, udyam_no: vendor?.udyam_no || '', is_active: vendor?.is_active ?? true, notes: vendor?.notes || '',
    bank_name: vendor?.bank_name || '', bank_account: vendor?.bank_account || '', bank_ifsc: vendor?.bank_ifsc || '',
  }));
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [saved, setSaved] = useState(false);
  const set = (k: string, v: string | boolean) => { setF((x) => ({ ...x, [k]: v })); setSaved(false); };
  const save = async () => {
    setBusy(true); setError('');
    const p: Record<string, unknown> = { ...f, id: vendor?.id || null };
    if (!seesBank) { delete p.bank_name; delete p.bank_account; delete p.bank_ifsc; }
    const { data, error: e } = await supabase.rpc('os_vendor_save', { p });
    setBusy(false);
    if (e) { setError(rpcError(e)); return; }
    setSaved(true); onSaved(data as string);
  };
  const ro = !canEdit;
  const txt = (k: string, label: string, hint?: string) => (
    <Field label={label} hint={hint}><Input value={String(f[k] ?? '')} disabled={ro} onChange={(e) => set(k, e.target.value)} /></Field>
  );
  return (
    <div className="space-y-4">
      <Card title={vendor ? vendor.name : 'New vendor'}>
        <div className="grid gap-3 sm:grid-cols-2">
          {txt('name', 'Name')}{txt('contact_person', 'Contact person')}
          {txt('phone', 'Phone', 'Used to send purchase orders on WhatsApp')}{txt('email', 'Email')}
          {txt('street', 'Address')}{txt('city', 'City')}{txt('state', 'State')}{txt('pincode', 'PIN code')}
          {txt('gstin', 'GSTIN')}{txt('pan', 'PAN')}
          {txt('payment_days', 'Payment terms (days)')}{txt('lead_days', 'Usual delivery time (days)')}
          <div className="flex items-center gap-4 sm:col-span-2">
            <label className="flex items-center gap-2 text-sm"><Toggle checked={!!f.is_msme} onChange={(v) => !ro && set('is_msme', v)} label="Registered MSME (pay within 45 days)" /> Registered MSME (pay within 45 days)</label>
            <label className="flex items-center gap-2 text-sm"><Toggle checked={!!f.is_active} onChange={(v) => !ro && set('is_active', v)} label="Active" /> Active</label>
          </div>
          {f.is_msme && txt('udyam_no', 'Udyam number')}
          <div className="sm:col-span-2">{txt('notes', 'Notes')}</div>
          {seesBank && <>{txt('bank_name', 'Bank')}{txt('bank_account', 'Account number')}{txt('bank_ifsc', 'IFSC')}</>}
        </div>
        {error && <div className="mt-3"><Notice tone="bad">{error}</Notice></div>}
        {canEdit && <div className="mt-3 flex items-center gap-3"><Button onClick={save} disabled={busy || !String(f.name).trim()}>{busy ? 'Saving…' : 'Save'}</Button>
          {saved && <span className="text-sm text-ms-ok">Saved</span>}</div>}
      </Card>
      {vendor && <VendorItems vendorId={vendor.id} canEdit={canEdit} />}
      {vendor && <VendorProcesses vendorId={vendor.id} canEdit={canEdit} />}
      {vendor && <VendorScoreCard vendorId={vendor.id} />}
    </div>
  );
}

function VendorItems({ vendorId, canEdit }: { vendorId: string; canEdit: boolean }) {
  const [rows, setRows] = useState<VendorItem[]>([]);
  const [items, setItems] = useState<StockItem[]>([]);
  const [edit, setEdit] = useState<Record<string, string | boolean> | null>(null);
  const [error, setError] = useState('');
  const load = useCallback(async () => {
    const { data } = await supabase.from('vendor_item_list').select('*').eq('vendor_id', vendorId).order('item_name');
    setRows((data as VendorItem[]) || []);
  }, [vendorId]);
  useEffect(() => { load(); }, [load]);
  useEffect(() => {
    if (canEdit) allRows<StockItem>('stock_item_list', '*', { is_active: true }, ['name', 'id']).then(setItems);
  }, [canEdit]);
  const save = async () => {
    if (!edit) return;
    setError('');
    const { error: e } = await supabase.rpc('os_vendor_item_save', { p: { ...edit, vendor_id: vendorId } });
    if (e) { setError(rpcError(e)); return; }
    setEdit(null); load();
  };
  const remove = async (id: string) => {
    if (!confirm('Remove this item from the vendor?')) return;
    const { error: e } = await supabase.rpc('os_vendor_item_remove', { p_id: id });
    if (e) setError(rpcError(e)); else load();
  };
  const blank = { item_id: '', vendor_code: '', rate: '', min_qty: '', lead_days: '', preferred: false };
  return (
    <Card title="What they supply" actions={canEdit && !edit ? <Button size="sm" variant="ghost" onClick={() => setEdit(blank)}>Add an item</Button> : undefined}>
      {edit && (
        <div className="mb-4 rounded-ms border border-ms-line p-3">
          <div className="grid gap-2 sm:grid-cols-3">
            <Field label="Item">
              <Select value={String(edit.item_id)} onChange={(e) => setEdit({ ...edit, item_id: e.target.value })}>
                <option value="">Pick…</option>
                {items.map((i) => <option key={i.id} value={i.id}>{i.name} ({i.unit})</option>)}
              </Select>
            </Field>
            <Field label="Their code" hint="Printed on the purchase order"><Input value={String(edit.vendor_code)} onChange={(e) => setEdit({ ...edit, vendor_code: e.target.value })} /></Field>
            <Field label="Agreed rate before GST" hint="Per stock unit"><Input type="number" min="0" step="any" value={String(edit.rate)} onChange={(e) => setEdit({ ...edit, rate: e.target.value })} /></Field>
            <Field label="Smallest order"><Input type="number" min="0" step="any" value={String(edit.min_qty)} onChange={(e) => setEdit({ ...edit, min_qty: e.target.value })} /></Field>
            <Field label="Delivery time (days)"><Input type="number" min="0" value={String(edit.lead_days)} onChange={(e) => setEdit({ ...edit, lead_days: e.target.value })} /></Field>
            <div className="flex items-end pb-2"><label className="flex items-center gap-2 text-sm"><Toggle checked={!!edit.preferred} onChange={(v) => setEdit({ ...edit, preferred: v })} label="Buy from them first" /> Buy from them first</label></div>
          </div>
          <p className="mt-2 text-xs text-ms-muted">A new agreed rate for the first-choice vendor is sent to Costing to approve as the material rate.</p>
          {error && <div className="mt-2"><Notice tone="bad">{error}</Notice></div>}
          <div className="mt-3 flex gap-2"><Button size="sm" onClick={save} disabled={!edit.item_id}>Save</Button><Button size="sm" variant="ghost" onClick={() => setEdit(null)}>Cancel</Button></div>
        </div>
      )}
      {rows.length === 0 ? <p className="text-sm text-ms-muted">No items yet.</p> : (
        <ul className="divide-y divide-ms-line text-sm">
          {rows.map((r) => (
            <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 py-2">
              <div className="min-w-0">
                <div className="font-semibold">{r.preferred && <span title="First choice" className="text-ms-accent">★ </span>}{r.item_name}</div>
                <div className="text-xs text-ms-muted">{[r.vendor_code ? 'their code ' + r.vendor_code : null, r.min_qty ? 'smallest order ' + qty(r.min_qty, r.unit) : null,
                  r.lead_days != null ? r.lead_days + ' days to deliver' : null].filter(Boolean).join(' · ')}</div>
              </div>
              <div className="flex items-center gap-3">
                <span className="font-semibold">{r.rate != null ? `${rate(r.rate)} / ${r.unit}` : ''}</span>
                {canEdit && <>
                  <button className="text-xs font-semibold text-ms-accent" onClick={() => setEdit({ item_id: r.item_id, vendor_code: r.vendor_code || '', rate: r.rate == null ? '' : String(r.rate),
                    min_qty: r.min_qty == null ? '' : String(r.min_qty), lead_days: r.lead_days == null ? '' : String(r.lead_days), preferred: r.preferred })}>Edit</button>
                  <button className="text-xs font-semibold text-ms-muted hover:text-ms-bad" onClick={() => remove(r.id)}>Remove</button>
                </>}
              </div>
            </li>
          ))}
        </ul>
      )}
    </Card>
  );
}

interface WorkCentre { id: string; name: string; default_mode: string }

function VendorProcesses({ vendorId, canEdit }: { vendorId: string; canEdit: boolean }) {
  const [rows, setRows] = useState<VendorProcess[]>([]);
  const [centres, setCentres] = useState<WorkCentre[]>([]);
  const [edit, setEdit] = useState<Record<string, string | boolean> | null>(null);
  const [error, setError] = useState('');
  const load = useCallback(async () => {
    const { data } = await supabase.from('vendor_process_list').select('*').eq('vendor_id', vendorId).order('work_centre_name');
    setRows((data as VendorProcess[]) || []);
  }, [vendorId]);
  useEffect(() => { load(); }, [load]);
  useEffect(() => {
    if (canEdit) supabase.from('work_centre_list').select('*').order('sort').then(({ data }) => setCentres(((data as WorkCentre[]) || []).filter((w) => w.default_mode !== 'in_house')));
  }, [canEdit]);
  const save = async () => {
    if (!edit) return;
    setError('');
    const { error: e } = await supabase.rpc('os_vendor_process_save', { p: { ...edit, vendor_id: vendorId } });
    if (e) { setError(rpcError(e)); return; }
    setEdit(null); load();
  };
  const remove = async (id: string) => {
    if (!confirm('Remove this work from the vendor?')) return;
    const { error: e } = await supabase.rpc('os_vendor_process_remove', { p_id: id });
    if (e) setError(rpcError(e)); else load();
  };
  const blank = { work_centre_id: '', rate: '', unit: 'piece', lead_days: '', preferred: false, notes: '' };
  return (
    <Card title="Job work they do" actions={canEdit && !edit ? <Button size="sm" variant="ghost" onClick={() => setEdit(blank)}>Add work</Button> : undefined}>
      <p className="mb-3 text-xs text-ms-muted">Coating, cushions, wood work and similar work this vendor does for us. The usual vendor for each kind of work is suggested first on new job work.</p>
      {edit && (
        <div className="mb-4 rounded-ms border border-ms-line p-3">
          <div className="grid gap-2 sm:grid-cols-3">
            <Field label="Work">
              <Select value={String(edit.work_centre_id)} onChange={(e) => setEdit({ ...edit, work_centre_id: e.target.value })}>
                <option value="">Pick…</option>
                {centres.map((w) => <option key={w.id} value={w.id}>{w.name}</option>)}
              </Select>
            </Field>
            <Field label="Agreed rate before GST (₹)"><Input type="number" min="0" step="any" value={String(edit.rate)} onChange={(e) => setEdit({ ...edit, rate: e.target.value })} /></Field>
            <Field label="Rate is">
              <Select value={String(edit.unit)} onChange={(e) => setEdit({ ...edit, unit: e.target.value })}>
                {Object.entries(PROCESS_UNITS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
              </Select>
            </Field>
            <Field label="Days to do it"><Input type="number" min="0" value={String(edit.lead_days)} onChange={(e) => setEdit({ ...edit, lead_days: e.target.value })} /></Field>
            <Field label="Note"><Input value={String(edit.notes)} onChange={(e) => setEdit({ ...edit, notes: e.target.value })} placeholder="e.g. Collects from factory" /></Field>
            <div className="flex items-end pb-2"><label className="flex items-center gap-2 text-sm"><Toggle checked={!!edit.preferred} onChange={(v) => setEdit({ ...edit, preferred: v })} label="Usual vendor for this work" /> Usual vendor for this work</label></div>
          </div>
          {error && <div className="mt-2"><Notice tone="bad">{error}</Notice></div>}
          <div className="mt-3 flex gap-2"><Button size="sm" onClick={save} disabled={!edit.work_centre_id}>Save</Button><Button size="sm" variant="ghost" onClick={() => setEdit(null)}>Cancel</Button></div>
        </div>
      )}
      {rows.length === 0 ? <p className="text-sm text-ms-muted">No job work yet.</p> : (
        <ul className="divide-y divide-ms-line text-sm">
          {rows.map((r) => (
            <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 py-2">
              <div className="min-w-0">
                <div className="font-semibold">{r.preferred && <span title="Usual vendor" className="text-ms-accent">★ </span>}{r.work_centre_name}</div>
                <div className="text-xs text-ms-muted">{[r.lead_days != null ? r.lead_days + ' days' : null, r.notes].filter(Boolean).join(' · ')}</div>
              </div>
              <div className="flex items-center gap-3">
                <span className="font-semibold">{r.rate != null ? `${rate(r.rate)} ${PROCESS_UNITS[r.unit] || ''}` : ''}</span>
                {canEdit && <>
                  <button className="text-xs font-semibold text-ms-accent" onClick={() => setEdit({ work_centre_id: r.work_centre_id, rate: r.rate == null ? '' : String(r.rate), unit: r.unit,
                    lead_days: r.lead_days == null ? '' : String(r.lead_days), preferred: r.preferred, notes: r.notes || '' })}>Edit</button>
                  <button className="text-xs font-semibold text-ms-muted hover:text-ms-bad" onClick={() => remove(r.id)}>Remove</button>
                </>}
              </div>
            </li>
          ))}
        </ul>
      )}
    </Card>
  );
}

function VendorScoreCard({ vendorId }: { vendorId: string }) {
  const [s, setS] = useState<VendorScore | null>(null);
  useEffect(() => {
    supabase.from('vendor_scorecard').select('*').eq('vendor_id', vendorId).maybeSingle().then(({ data }) => setS(data as VendorScore | null));
  }, [vendorId]);
  if (!s || (Number(s.delivery_lines) === 0 && Number(s.outside_returns) === 0)) return null;
  return (
    <Card title="Scores, last 6 months" actions={s.flagged ? <Badge tone="bad">Below the mark</Badge> : <Badge tone="ok">Fine</Badge>}>
      <div className="grid grid-cols-2 gap-3 text-sm sm:grid-cols-3">
        <div><div className="text-xs text-ms-muted">Deliveries on time</div><div className="text-lg font-bold">{pct(s.delivery_on_time_pct)}</div></div>
        <div><div className="text-xs text-ms-muted">Deliveries rejected</div><div className="text-lg font-bold">{pct(s.delivery_rejected_pct)}</div></div>
        <div><div className="text-xs text-ms-muted">Job work back on time</div><div className="text-lg font-bold">{pct(s.outside_on_time_pct)}</div></div>
        <div><div className="text-xs text-ms-muted">Job work rejected</div><div className="text-lg font-bold">{pct(s.outside_rejected_pct)}</div></div>
        <div><div className="text-xs text-ms-muted">Average days late</div><div className="text-lg font-bold">{s.avg_days_late == null ? '—' : Number(s.avg_days_late).toFixed(1)}</div></div>
        <div><div className="text-xs text-ms-muted">Late right now</div><div className="text-lg font-bold">{s.open_late}</div></div>
      </div>
    </Card>
  );
}
