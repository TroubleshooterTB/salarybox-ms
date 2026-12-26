'use client';

// One product, everything about it: photos, basics and size, price and its history, finish choices, how it is made
// and packed, where it has been used, and what changed. Design and Marketing edit; the GM approves.
import TopRuleCard from '@/components/products/TopRuleCard';
import { hasSize } from '@/lib/quoteGuard';
import Link from 'next/link';
import { useParams, useSearchParams } from 'next/navigation';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { ArrowLeft, ArrowRight, Check, ChevronLeft, ImagePlus, Star, Trash2 } from 'lucide-react';
import { Badge, Button, Card, Field, Input, Notice, Steps, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { useSignedUrls } from '@/lib/files';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import ProductPhoto from '@/components/products/ProductPhoto';
import ProductForm, { draftToJson, type ProductDraft } from '@/components/products/ProductForm';
import TidyCard, { tidyMissing } from '@/components/products/TidyCard';
import AdminDelete from '@/components/os/AdminDelete';
import {
  DIM_LABEL, STATUS_LABEL, STATUS_TONE, TYPE_LABEL, dimsText, loadMasters, rupees, uploadProductPhoto,
  type Masters, type ProductRow,
} from '@/lib/products';

type Tab = 'overview' | 'details' | 'photos' | 'price' | 'materials' | 'making' | 'history';
const TABS: { key: Tab; label: string }[] = [
  { key: 'overview', label: 'Overview' }, { key: 'details', label: 'Basics and size' }, { key: 'photos', label: 'Photos' },
  { key: 'price', label: 'Price' }, { key: 'materials', label: 'Finishes' }, { key: 'making', label: 'Making and packing' },
  { key: 'history', label: 'History' },
];
const fmtDate = (s: string | null | undefined) => (s ? new Date(s).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' }) : '—');
const EVENT_LABEL: Record<string, string> = {
  created: 'Started', edited: 'Changed', photos: 'Photos', materials: 'Finishes', submitted: 'Sent to GM', approved: 'Approved',
  returned: 'Sent back', retired: 'Retired', restored: 'Brought back', price_proposed: 'New MRP proposed',
  price_approved: 'New MRP approved', price_declined: 'New MRP declined',
};

export default function ProductPage() {
  const { id } = useParams<{ id: string }>();
  const sp = useSearchParams();
  const added = sp.get('added') === '1';
  const tidying = sp.get('tidy') === '1';
  const access = useWorkspaceAccess();
  const canEdit = access.can('catalogue', 'edit');
  const [p, setP] = useState<ProductRow | null>(null);
  const [missing, setMissing] = useState(false);
  const [m, setM] = useState<Masters | null>(null);
  const [top, setTop] = useState(false);
  const [tab, setTab] = useState<Tab>(added ? 'photos' : 'overview');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(added ? { tone: 'ok', text: 'Draft saved. Add photos next.' } : null);
  const [photos, setPhotos] = useState<{ path: string; caption: string }[]>([]);

  const load = useCallback(async () => {
    const [{ data }, ph] = await Promise.all([
      supabase.from('product_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('product_photos').select('path, caption, sort').eq('product_id', id).order('sort'),
    ]);
    if (!data) { setMissing(true); return; }
    const row = data as ProductRow;
    setP(row);
    const list = ((ph.data as { path: string; caption: string | null }[]) || []).map((x) => ({ path: x.path, caption: x.caption || '' }));
    setPhotos(list.length ? list : row.image_path ? [{ path: row.image_path, caption: '' }] : []);
  }, [id]);
  useEffect(() => { load(); loadMasters().then(setM); supabase.rpc('os_is_top_exec').then(({ data }) => setTop(!!data)); }, [load]);

  const run = async (fn: string, args: Record<string, unknown>, ok: string) => {
    const { error } = await supabase.rpc(fn, args);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return false; }
    setMsg({ tone: 'ok', text: ok }); await load(); return true;
  };

  if (missing) return <Notice tone="warn">This product is not there, or you do not have access to the product list.</Notice>;
  if (!p) return <p className="text-sm text-ms-muted">Loading…</p>;
  const step = p.status === 'draft' ? (p.photos ? 1 : 0) : p.status === 'to_approve' ? 2 : 3;

  return (
    <>
      <Link href={tidying ? '/products?tab=tidy' : '/products'} className="mb-3 inline-flex items-center gap-1 text-sm text-ms-muted hover:text-ms-ink"><ChevronLeft className="h-4 w-4" />{tidying ? 'Back to needs tidying' : 'All products'}</Link>
      <div className="mb-4 flex flex-wrap items-start gap-4">
        <ProductPhoto catalogue={p.image_path} name={p.name} size="lg" />
        <div className="min-w-0 flex-1">
          <div className="flex flex-wrap items-center gap-2">
            <h1 className="text-2xl font-bold text-ms-ink">{p.name}</h1>
            <Badge tone={STATUS_TONE[p.status]}>{STATUS_LABEL[p.status]}</Badge>
            <span className="ml-auto"><AdminDelete kind="product" id={id} after="/products" /></span>
          </div>
          <div className="mt-1 text-sm text-ms-muted">
            {[p.code || p.legacy_code, p.brand_name, p.series_name, p.collection_name, p.category_name].filter(Boolean).join(' · ') || 'Not sorted yet'}
          </div>
          <div className="mt-1 text-lg font-bold text-ms-ink">
            {rupees(p.status === 'active' || p.status === 'retired' ? p.mrp : p.proposed_mrp ?? p.mrp)}
            <span className="ml-1 text-xs font-medium text-ms-muted">{p.price_includes_gst ? 'incl. GST' : '+ GST'}</span>
            {p.pending_mrp != null && <span className="ml-2"><Badge tone="warn">{p.pending_status === 'proposed' ? `₹${Math.round(p.pending_mrp).toLocaleString('en-IN')} waiting for GM` : `₹${Math.round(p.pending_mrp).toLocaleString('en-IN')} from ${fmtDate(p.pending_from)}`}</Badge></span>}
          </div>
        </div>
      </div>

      {p.status !== 'retired' && p.status !== 'active' && <div className="mb-4"><Steps steps={['Basics', 'Photos and finishes', 'GM approves', 'In the catalogue']} current={step} /></div>}
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}

      {p.status === 'active' && (tidyMissing(p).length > 0 || tidying) && (canEdit
        ? <div className="mb-4"><TidyCard p={p} m={m} photos={photos}
            onSaved={async (t) => { setMsg({ tone: 'ok', text: t }); await load(); }} onError={(t) => setMsg({ tone: 'bad', text: t })}
            goToSize={() => setTab('details')} tidying={tidying} /></div>
        : tidyMissing(p).some((k) => k !== 'size') && <div className="mb-4"><Notice tone="warn">Still missing: {tidyMissing(p).filter((k) => k !== 'size').join(', ')}. Design or Marketing can fill these in.</Notice></div>)}
      <div className="mb-4 flex gap-1 overflow-x-auto border-b border-ms-line">
        {TABS.map((t) => (
          <button key={t.key} onClick={() => setTab(t.key)}
            className={`-mb-px whitespace-nowrap border-b-2 px-3 py-2 text-sm font-semibold ${tab === t.key ? 'border-ms-primary text-ms-ink' : 'border-transparent text-ms-muted hover:text-ms-ink'}`}>
            {t.label}{t.key === 'photos' && p.photos ? <span className="ml-1 text-ms-muted">{p.photos}</span> : null}
          </button>
        ))}
      </div>

      {tab === 'overview' && <Overview p={p} photos={photos} canEdit={canEdit} top={top} run={run} goTo={setTab} />}
      {tab === 'details' && m && <div className="space-y-4">
        <Details p={p} m={m} canEdit={canEdit} onSaved={async (t) => { setMsg({ tone: 'ok', text: t }); await load(); }} onError={(t) => setMsg({ tone: 'bad', text: t })} />
        <TopRuleCard productId={p.id} canEdit={canEdit} />
      </div>}
      {tab === 'photos' && <Photos p={p} initial={photos} canEdit={canEdit} run={run} />}
      {tab === 'price' && <Price p={p} canEdit={canEdit || access.can('costing', 'edit')} top={top} run={run} />}
      {tab === 'materials' && <Materials p={p} canEdit={canEdit} run={run} />}
      {tab === 'making' && <Making p={p} showCost={access.can('product_cost', 'view')} openSheets={access.can('costing', 'view')} />}
      {tab === 'history' && <History p={p} />}
    </>
  );
}

type Run = (fn: string, args: Record<string, unknown>, ok: string) => Promise<boolean>;

// ── Overview: photos, the key facts and the next step
function Overview({ p, photos, canEdit, top, run, goTo }: {
  p: ProductRow; photos: { path: string; caption: string }[]; canEdit: boolean; top: boolean; run: Run; goTo: (t: Tab) => void;
}) {
  const urls = useSignedUrls('os-catalogue', photos.map((x) => x.path));
  const [big, setBig] = useState(0);
  const [note, setNote] = useState('');
  const missing = [
    !p.brand_id && 'brand', !p.category_id && 'category', !p.image_path && 'a photo', (p.proposed_mrp ?? p.mrp) == null && 'the MRP',
  ].filter(Boolean) as string[];
  const shown = photos[big] ? urls[photos[big].path] : null;
  return (
    <div className="grid gap-4 lg:grid-cols-[minmax(0,1.1fr)_minmax(0,1fr)]">
      <Card>
        {shown ? <img src={shown} alt={p.name} className="aspect-[4/3] w-full rounded-[10px] bg-ms-surface-2 object-contain" />
          : <ProductPhoto catalogue={p.image_path} name={p.name} size="fill" className="!aspect-[4/3]" />}
        {photos.length > 1 && (
          <div className="mt-2 flex gap-2 overflow-x-auto">
            {photos.map((x, i) => (
              <button key={x.path} onClick={() => setBig(i)} className={`shrink-0 overflow-hidden rounded-[8px] border-2 ${i === big ? 'border-ms-primary' : 'border-transparent'}`}>
                {urls[x.path] ? <img src={urls[x.path]} alt="" className="h-16 w-16 object-cover" /> : <div className="h-16 w-16 bg-ms-surface-2" />}
              </button>
            ))}
          </div>
        )}
        {photos[big]?.caption && <p className="mt-1 text-xs text-ms-muted">{photos[big].caption}</p>}
      </Card>

      <div className="space-y-4">
        <NextStep p={p} canEdit={canEdit} top={top} run={run} missing={missing} note={note} setNote={setNote} goTo={goTo} />
        <Card title="At a glance">
          <dl className="grid grid-cols-2 gap-x-4 gap-y-2 text-sm">
            <Fact k="Size" v={dimsText(p.dims) || '—'} />
            <Fact k="Kind" v={TYPE_LABEL[p.product_type] || p.product_type} />
            <Fact k="Making time" v={p.lead_days ? `${p.lead_days} days` : '—'} />
            <Fact k="GST · HSN" v={`${p.gst_rate ?? 18}% · ${p.hsn_code || '—'}`} />
            <Fact k="On quotes" v={`${p.quote_lines} line${p.quote_lines === 1 ? '' : 's'}`} />
            <Fact k="On orders" v={`${p.order_lines} line${p.order_lines === 1 ? '' : 's'}${p.last_ordered ? ` · last ${fmtDate(p.last_ordered)}` : ''}`} />
          </dl>
          {p.spec_text && <><h4 className="mt-4 text-xs font-bold uppercase tracking-wide text-ms-muted">Printed on quotes</h4>
            <p className="mt-1 whitespace-pre-line text-sm text-ms-ink">{p.spec_text}</p></>}
          {p.description && <p className="mt-3 text-sm text-ms-muted">{p.description}</p>}
          {(hasSize(p.spec_text) || hasSize(p.description)) && (
            <p className="mt-2 rounded-[10px] bg-ms-warn-soft p-2 text-xs">This text has a size typed in. Quotes leave that line out and print the size from the size boxes, so keep the size in the Size fields of Details.</p>
          )}
        </Card>
      </div>
    </div>
  );
}
const Fact = ({ k, v }: { k: string; v: string }) => (<div><dt className="text-[11px] font-semibold uppercase tracking-wide text-ms-muted">{k}</dt><dd className="text-ms-ink">{v}</dd></div>);

function NextStep({ p, canEdit, top, run, missing, note, setNote, goTo }: {
  p: ProductRow; canEdit: boolean; top: boolean; run: Run; missing: string[]; note: string; setNote: (s: string) => void; goTo: (t: Tab) => void;
}) {
  if (p.status === 'draft') return (
    <Card title="Next: send it to the GM">
      {p.decision_note && <div className="mb-3"><Notice tone="warn">Sent back{p.decided_at ? ` on ${fmtDate(p.decided_at)}` : ''}: {p.decision_note}</Notice></div>}
      {missing.length ? <p className="text-sm text-ms-muted">Still needed: <b className="text-ms-ink">{missing.join(', ')}</b>.</p>
        : <p className="text-sm text-ms-muted">Everything needed is there. Check the finishes and the quote specification, then send it.</p>}
      {canEdit && <div className="mt-3 flex flex-wrap gap-2">
        {missing.includes('a photo') && <Button variant="ghost" onClick={() => goTo('photos')}><ImagePlus className="h-4 w-4" />Add photos</Button>}
        {missing.some((x) => x !== 'a photo') && <Button variant="ghost" onClick={() => goTo('details')}>Fill in basics</Button>}
        <Button disabled={missing.length > 0} onClick={() => run('os_product_submit', { p_id: p.id }, 'Sent to the GM. You will be told when it is decided.')}>Send to GM</Button>
      </div>}
    </Card>
  );
  if (p.status === 'to_approve') return (
    <Card title={top ? 'Approve this product?' : 'Waiting for the GM'}>
      <p className="text-sm text-ms-muted">Sent by {p.submitted_by_name || 'Design'} on {fmtDate(p.submitted_at)} · MRP {rupees(p.proposed_mrp ?? p.mrp)}</p>
      {top && <>
        <div className="mt-3"><Field label="Note (needed to send it back)"><Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="e.g. Use the Premium series photo" /></Field></div>
        <div className="mt-3 flex flex-wrap gap-2">
          <Button onClick={() => run('os_product_decide', { p_id: p.id, p_approve: true, p_note: note || null }, 'Approved. Sales can now quote it.')}><Check className="h-4 w-4" />Approve</Button>
          <Button variant="ghost" disabled={!note.trim()} onClick={() => run('os_product_decide', { p_id: p.id, p_approve: false, p_note: note }, 'Sent back to Design.')}>Send back</Button>
        </div>
      </>}
    </Card>
  );
  if (p.status === 'retired') return (
    <Card title="Retired">
      <p className="text-sm text-ms-muted">Not offered to Sales. {top ? 'You can bring it back.' : 'Only the GM or MD can bring it back.'}</p>
      {top && <div className="mt-3"><Button variant="ghost" onClick={() => run('os_product_retire', { p_id: p.id, p_retire: false, p_note: null }, 'Back in the catalogue.')}>Bring back</Button></div>}
    </Card>
  );
  return canEdit ? (
    <Card title="In the catalogue">
      <p className="text-sm text-ms-muted">Sales can quote it{p.decided_at ? ` · approved ${fmtDate(p.decided_at)}` : ''}. To stop selling it, give a reason and retire it.</p>
      <div className="mt-3 flex flex-wrap items-end gap-2">
        <div className="min-w-[14rem] flex-1"><Field label="Why retire it?"><Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="e.g. Replaced by Reva 2026" /></Field></div>
        <Button variant="danger" disabled={!note.trim()} onClick={() => run('os_product_retire', { p_id: p.id, p_retire: true, p_note: note }, 'Retired.')}>Retire</Button>
      </div>
    </Card>
  ) : null;
}

// ── Basics and size
function Details({ p, m, canEdit, onSaved, onError }: {
  p: ProductRow; m: Masters; canEdit: boolean; onSaved: (t: string) => void; onError: (t: string) => void;
}) {
  const toDraft = (): ProductDraft => {
    const dims = { l: '', w: '', h: '', sh: '', bh: '', dia: '' } as ProductDraft['dims'];
    for (const [k] of DIM_LABEL) if (p.dims?.[k]) dims[k] = String(p.dims[k]);
    return {
      name: p.name, code: p.code || '', brand_id: p.brand_id || '', series_id: p.series_id || '', collection_id: p.collection_id || '',
      category_id: p.category_id || '', product_type: p.product_type || 'made', mrp: String(p.proposed_mrp ?? p.mrp ?? ''),
      price_includes_gst: p.price_includes_gst, gst_rate: String(p.gst_rate ?? 18), hsn_code: p.hsn_code || '', dims,
      lead_days: p.lead_days ? String(p.lead_days) : '', description: p.description || '', spec_text: p.spec_text || '',
    };
  };
  const [d, setD] = useState<ProductDraft>(toDraft);
  const [busy, setBusy] = useState(false);
  const locked = p.status === 'active' || p.status === 'retired';
  const save = async () => {
    setBusy(true);
    const { error } = await supabase.rpc('os_product_save', { p_id: p.id, p: draftToJson(d, !locked) });
    setBusy(false);
    if (error) onError(rpcError(error)); else onSaved('Saved.');
  };
  return (
    <Card>
      {!canEdit && <div className="mb-3"><Notice tone="neutral">Only Design and Marketing change products. You are seeing it read-only.</Notice></div>}
      <fieldset disabled={!canEdit}><ProductForm d={d} set={(x) => setD((o) => ({ ...o, ...x }))} m={m} priceLocked={locked} /></fieldset>
      {canEdit && <div className="mt-5 flex justify-end gap-2">
        <Button variant="ghost" onClick={() => setD(toDraft())}>Undo changes</Button>
        <Button onClick={save} disabled={busy || !d.name.trim()}>{busy ? 'Saving…' : 'Save'}</Button>
      </div>}
    </Card>
  );
}

// ── Photos: add, order (first one shows everywhere), caption, remove
function Photos({ p, initial, canEdit, run }: { p: ProductRow; initial: { path: string; caption: string }[]; canEdit: boolean; run: Run }) {
  const [list, setList] = useState(initial);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');
  useEffect(() => setList(initial), [initial]);
  const urls = useSignedUrls('os-catalogue', list.map((x) => x.path));
  const dirty = JSON.stringify(list) !== JSON.stringify(initial);
  const add = async (files: FileList | null) => {
    if (!files?.length) return;
    setBusy(true); setErr('');
    try {
      const paths: string[] = [];
      for (const f of Array.from(files)) paths.push(await uploadProductPhoto(p.id, f));
      setList((l) => [...l, ...paths.map((path) => ({ path, caption: '' }))]);
    } catch (e) { setErr(rpcError(e as { message?: string })); }
    setBusy(false);
  };
  const move = (i: number, to: number) => setList((l) => { const n = [...l]; const [x] = n.splice(i, 1); n.splice(to, 0, x); return n; });
  return (
    <Card title="Photos" subtitle="The first photo is the one shown on quotes, orders, the factory and dispatch. Add the front, side, close-ups of finishes and a styled photo.">
      {err && <div className="mb-3"><Notice tone="bad">{err}</Notice></div>}
      <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-5">
        {list.map((x, i) => (
          <div key={x.path} className={`overflow-hidden rounded-[12px] border ${i === 0 ? 'border-ms-primary' : 'border-ms-line'} bg-ms-surface`}>
            <div className="relative">
              {urls[x.path] ? <img src={urls[x.path]} alt="" className="aspect-square w-full object-cover" /> : <div className="aspect-square w-full animate-pulse bg-ms-surface-2" />}
              {i === 0 && <span className="absolute left-2 top-2"><Badge tone="accent">Main photo</Badge></span>}
            </div>
            {canEdit && <div className="space-y-1.5 p-2">
              <Input className="h-8 text-xs" placeholder="Caption (optional)" value={x.caption} onChange={(e) => setList((l) => l.map((y, j) => (j === i ? { ...y, caption: e.target.value } : y)))} />
              <div className="flex justify-between">
                <div className="flex gap-1">
                  <IconBtn title="Move left" disabled={i === 0} onClick={() => move(i, i - 1)}><ArrowLeft className="h-3.5 w-3.5" /></IconBtn>
                  <IconBtn title="Move right" disabled={i === list.length - 1} onClick={() => move(i, i + 1)}><ArrowRight className="h-3.5 w-3.5" /></IconBtn>
                  <IconBtn title="Make main photo" disabled={i === 0} onClick={() => move(i, 0)}><Star className="h-3.5 w-3.5" /></IconBtn>
                </div>
                <IconBtn title="Remove" onClick={() => setList((l) => l.filter((_, j) => j !== i))}><Trash2 className="h-3.5 w-3.5" /></IconBtn>
              </div>
            </div>}
          </div>
        ))}
        {canEdit && (
          <label className={`flex aspect-square cursor-pointer flex-col items-center justify-center gap-2 rounded-[12px] border-2 border-dashed border-ms-line text-sm text-ms-muted hover:border-ms-primary hover:text-ms-ink ${busy ? 'opacity-50' : ''}`}>
            <ImagePlus className="h-6 w-6" />{busy ? 'Uploading…' : 'Add photos'}
            <input type="file" accept="image/*" multiple className="hidden" disabled={busy} onChange={(e) => { add(e.target.files); e.target.value = ''; }} />
          </label>
        )}
      </div>
      {!list.length && !canEdit && <p className="text-sm text-ms-muted">No photos yet.</p>}
      {canEdit && dirty && <div className="mt-4 flex justify-end gap-2">
        <Button variant="ghost" onClick={() => setList(initial)}>Undo</Button>
        <Button disabled={busy} onClick={() => run('os_product_photos_save', { p_id: p.id, p_photos: list }, 'Photos saved.')}>Save photos</Button>
      </div>}
    </Card>
  );
}
const IconBtn = ({ children, ...rest }: React.ButtonHTMLAttributes<HTMLButtonElement>) => (
  <button {...rest} className="rounded-md border border-ms-line p-1 text-ms-muted hover:text-ms-ink disabled:opacity-30">{children}</button>
);

// ── Price and its history
interface PriceRow { id: string; old_mrp: number | null; new_mrp: number; effective_on: string; status: string; note: string | null; created_at: string; applied_at: string | null; proposed_by_name: string | null; decided_by_name: string | null }
const PRICE_STATUS: Record<string, { t: string; tone: 'ok' | 'warn' | 'neutral' | 'bad' }> = {
  proposed: { t: 'Waiting for GM', tone: 'warn' }, scheduled: { t: 'Approved, starts soon', tone: 'warn' }, applied: { t: 'In use', tone: 'ok' },
  cancelled: { t: 'Replaced', tone: 'neutral' }, declined: { t: 'Declined', tone: 'bad' },
};
function Price({ p, canEdit, top, run }: { p: ProductRow; canEdit: boolean; top: boolean; run: Run }) {
  const [rows, setRows] = useState<PriceRow[]>([]);
  const [f, setF] = useState({ mrp: '', on: '', note: '' });
  const [why, setWhy] = useState('');
  const load = useCallback(async () => {
    const { data } = await supabase.from('product_price_history').select('*').eq('product_id', p.id).order('created_at', { ascending: false });
    setRows((data as PriceRow[]) || []);
  }, [p.id]);
  useEffect(() => { load(); }, [load, p.mrp, p.pending_mrp]);
  const change = f.mrp && p.mrp ? ((Number(f.mrp) - p.mrp) / p.mrp) * 100 : null;
  return (
    <div className="grid gap-4 lg:grid-cols-[minmax(0,1fr)_22rem]">
      <Card title="Price history">
        {rows.length ? (
          <Table head={['Date', 'MRP', 'From', 'Status', 'Who', 'Why']}>
            {rows.map((r) => (
              <tr key={r.id} className="border-t border-ms-line align-top">
                <td className="px-3 py-2 text-sm">{fmtDate(r.created_at)}</td>
                <td className="px-3 py-2 text-sm font-semibold">{rupees(r.new_mrp)}{r.old_mrp != null && <div className="text-[11px] font-normal text-ms-muted">was {rupees(r.old_mrp)}</div>}</td>
                <td className="px-3 py-2 text-sm">{fmtDate(r.effective_on)}</td>
                <td className="px-3 py-2"><Badge tone={(PRICE_STATUS[r.status] || PRICE_STATUS.cancelled).tone}>{(PRICE_STATUS[r.status] || PRICE_STATUS.cancelled).t}</Badge></td>
                <td className="px-3 py-2 text-xs text-ms-muted">{r.proposed_by_name || '—'}{r.decided_by_name && r.decided_by_name !== r.proposed_by_name ? ` · ${r.decided_by_name}` : ''}</td>
                <td className="px-3 py-2 text-xs text-ms-muted">
                  {r.note || ''}
                  {top && r.status === 'proposed' && (
                    <div className="mt-2 space-y-1.5">
                      <Input className="h-8 text-xs" placeholder="Note (needed to decline)" value={why} onChange={(e) => setWhy(e.target.value)} />
                      <div className="flex gap-1.5">
                        <Button size="sm" onClick={async () => { if (await run('os_price_change_decide', { p_id: r.id, p_approve: true, p_note: why || null }, 'New MRP approved.')) { setWhy(''); load(); } }}>Approve</Button>
                        <Button size="sm" variant="ghost" disabled={!why.trim()} onClick={async () => { if (await run('os_price_change_decide', { p_id: r.id, p_approve: false, p_note: why }, 'Declined.')) { setWhy(''); load(); } }}>Decline</Button>
                      </div>
                    </div>
                  )}
                </td>
              </tr>
            ))}
          </Table>
        ) : <p className="text-sm text-ms-muted">No price changes recorded yet. The MRP now is {rupees(p.mrp)}.</p>}
      </Card>
      {p.status === 'active' && canEdit && (
        <Card title={top ? 'Change the MRP' : 'Propose a new MRP'} subtitle={top ? 'Your change starts on the date you pick. Quotes already sent keep their price.' : 'The GM approves it. Quotes already sent keep their price.'}>
          <div className="space-y-3">
            <Field label="New MRP (₹)" hint={change != null ? `${change >= 0 ? '+' : ''}${change.toFixed(1)}% on ${rupees(p.mrp)}` : `Now ${rupees(p.mrp)}`}>
              <Input inputMode="numeric" value={f.mrp} onChange={(e) => setF({ ...f, mrp: e.target.value.replace(/[^0-9]/g, '') })} />
            </Field>
            <Field label="Starts on" hint="Empty: 7 days from today, so partners get notice"><Input type="date" value={f.on} onChange={(e) => setF({ ...f, on: e.target.value })} /></Field>
            <Field label="Why"><Input value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} placeholder="e.g. Aluminium rate up 8%" /></Field>
            <Button disabled={!f.mrp || !f.note.trim()} onClick={async () => {
              if (await run('os_price_change_propose', { p_product: p.id, p_new_mrp: Number(f.mrp), p_effective: f.on || null, p_note: f.note }, top ? 'New MRP set.' : 'Sent to the GM.')) { setF({ mrp: '', on: '', note: '' }); load(); }
            }}>{top ? 'Set new MRP' : 'Send to GM'}</Button>
          </div>
        </Card>
      )}
    </div>
  );
}

// ── Finish choices the product takes
interface Slot { key: string; family_code: string; name: string; sort: number }
function Materials({ p, canEdit, run }: { p: ProductRow; canEdit: boolean; run: Run }) {
  const [slots, setSlots] = useState<Slot[]>([]);
  const [families, setFamilies] = useState<Record<string, string>>({});
  const [on, setOn] = useState<Set<string>>(new Set());
  const [saved, setSaved] = useState<Set<string>>(new Set());
  useEffect(() => {
    (async () => {
      const [s, f, mine] = await Promise.all([
        supabase.from('material_slots').select('*').order('sort'),
        supabase.from('finish_families').select('code, name'),
        supabase.from('product_material_slots').select('slot_key').eq('product_id', p.id),
      ]);
      setSlots((s.data as Slot[]) || []);
      setFamilies(Object.fromEntries(((f.data as { code: string; name: string }[]) || []).map((x) => [x.code, x.name])));
      const k = new Set(((mine.data as { slot_key: string }[]) || []).map((x) => x.slot_key));
      setOn(k); setSaved(new Set(k));
    })();
  }, [p.id]);
  const groups = useMemo(() => {
    const g = new Map<string, Slot[]>();
    for (const s of slots) g.set(s.family_code, [...(g.get(s.family_code) || []), s]);
    return [...g.entries()];
  }, [slots]);
  const dirty = [...on].sort().join() !== [...saved].sort().join();
  return (
    <Card title="Finish choices" subtitle="Tick what the customer chooses for this product. Only these show on its material-selection page, and they feed the factory's materials list.">
      <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
        {groups.map(([fam, list]) => (
          <div key={fam}>
            <h4 className="mb-1.5 text-xs font-bold uppercase tracking-wide text-ms-muted">{families[fam] || fam}</h4>
            <div className="space-y-1">
              {list.map((s) => (
                <label key={s.key} className="flex items-center gap-2 text-sm text-ms-ink">
                  <input type="checkbox" disabled={!canEdit} checked={on.has(s.key)} className="h-4 w-4 accent-[var(--ms-primary)]"
                    onChange={(e) => setOn((o) => { const n = new Set(o); if (e.target.checked) n.add(s.key); else n.delete(s.key); return n; })} />
                  {s.name}
                </label>
              ))}
            </div>
          </div>
        ))}
      </div>
      {canEdit && dirty && <div className="mt-4 flex justify-end gap-2">
        <Button variant="ghost" onClick={() => setOn(new Set(saved))}>Undo</Button>
        <Button onClick={async () => { if (await run('os_product_slots_save', { p_id: p.id, p_keys: [...on] }, 'Finish choices saved.')) setSaved(new Set(on)); }}>Save</Button>
      </div>}
    </Card>
  );
}

// ── How it is made, what it costs (costing people only) and how it is packed
interface Sheet { id: string; name: string; version: number; status: string; unit_cost: number | null; suggested_mrp: number | null; margin_at_mrp: number | null; approved_at: string | null }
interface Route { template: string; steps: { name: string; mode: string; days: number }[] }
interface Pack { boxes: { label: string; l: number; w: number; h: number; kg: number }[] | null; note: string | null }
const MODE: Record<string, string> = { in_house: 'In our factory', job_work: 'Job work', bought: 'Bought in' };
function Making({ p, showCost, openSheets }: { p: ProductRow; showCost: boolean; openSheets: boolean }) {
  const [sheets, setSheets] = useState<Sheet[]>([]);
  const [route, setRoute] = useState<Route | null>(null);
  const [pack, setPack] = useState<Pack | null>(null);
  useEffect(() => {
    (async () => {
      const [r, k] = await Promise.all([
        supabase.rpc('os_product_route', { p_id: p.id }),
        supabase.from('packing_spec_list').select('boxes, note').eq('product_id', p.id).maybeSingle(),
      ]);
      setRoute((r.data as Route) || null); setPack((k.data as Pack) || null);
      if (showCost) {
        const { data } = await supabase.from('product_cost_list').select('id, name, version, status, unit_cost, suggested_mrp, margin_at_mrp, approved_at')
          .eq('product_id', p.id).neq('status', 'superseded').order('version', { ascending: false });
        setSheets((data as Sheet[]) || []);
      }
    })();
  }, [p.id, showCost]);
  return (
    <div className="grid items-start gap-4 lg:grid-cols-2">
      {showCost && (
        <Card title="Cost" subtitle="Only people with Product cost switched on see this.">
          {sheets.length ? sheets.map((s) => {
            const body = (<>
              <div><div className="text-sm font-semibold text-ms-ink">{s.name} · v{s.version}</div>
                <div className="text-xs text-ms-muted">{s.status === 'approved' ? `Approved ${fmtDate(s.approved_at)}` : s.status}</div></div>
              <div className="text-right text-sm">
                <div className="font-semibold">{rupees(s.unit_cost)} cost</div>
                <div className="text-xs text-ms-muted">suggests {rupees(s.suggested_mrp)}{s.margin_at_mrp != null ? ` · ${Math.round(s.margin_at_mrp)}% margin at MRP` : ''}</div>
              </div></>);
            const cls = 'mb-2 flex items-center justify-between rounded-[10px] border border-ms-line p-3';
            return openSheets ? <Link key={s.id} href={`/costing/sheets/${s.id}`} className={`${cls} hover:bg-ms-surface-2`}>{body}</Link> : <div key={s.id} className={cls}>{body}</div>;
          }) : <p className="text-sm text-ms-muted">No cost sheet linked to this product yet.{openSheets && <> <Link className="font-semibold underline" href="/costing/sheets">Cost sheets</Link></>}</p>}
        </Card>
      )}
      <Card title="Making steps" subtitle={route?.template ? `From the “${route.template}” route` : 'Worked out from the category and name'}>
        {route?.steps?.length ? (
          <ol className="space-y-1.5">
            {route.steps.map((s, i) => (
              <li key={i} className="flex items-center justify-between rounded-[8px] bg-ms-surface-2 px-3 py-1.5 text-sm">
                <span><span className="mr-2 text-ms-muted">{i + 1}.</span>{s.name}</span>
                <span className="text-xs text-ms-muted">{MODE[s.mode] || s.mode} · {s.days} d</span>
              </li>
            ))}
          </ol>
        ) : <p className="text-sm text-ms-muted">No making route matches this product yet. Production sets routes in Factory → Making steps.</p>}
      </Card>
      <Card title="Packing" subtitle="Set by Dispatch">
        {pack?.boxes?.length ? (
          <ul className="space-y-1 text-sm">
            {pack.boxes.map((b, i) => <li key={i}>{b.label || `Box ${i + 1}`}: {b.l} × {b.w} × {b.h} cm{b.kg ? ` · ${b.kg} kg` : ''}</li>)}
            {pack.note && <li className="text-xs text-ms-muted">{pack.note}</li>}
          </ul>
        ) : <p className="text-sm text-ms-muted">No packing set yet{p.dims && dimsText(p.dims) ? ': one box per piece from its size' : ''}. Dispatch sets it in How products are packed.</p>}
      </Card>
    </div>
  );
}

// ── What happened
function History({ p }: { p: ProductRow }) {
  const [rows, setRows] = useState<{ id: string; kind: string; note: string | null; created_at: string; by_name: string | null }[]>([]);
  useEffect(() => {
    supabase.from('product_event_list').select('*').eq('product_id', p.id).order('created_at', { ascending: false }).limit(200)
      .then(({ data }) => setRows((data as typeof rows) || []));
  }, [p.id, p.updated_at]);
  return (
    <Card title="History">
      {rows.length ? (
        <ol className="space-y-3">
          {rows.map((r) => (
            <li key={r.id} className="flex gap-3 text-sm">
              <span className="mt-1.5 h-2 w-2 shrink-0 rounded-full bg-ms-primary" />
              <div><span className="font-semibold text-ms-ink">{EVENT_LABEL[r.kind] || r.kind}</span>{r.note ? <span className="text-ms-ink"> · {r.note}</span> : null}
                <div className="text-xs text-ms-muted">{r.by_name || 'System'} · {new Date(r.created_at).toLocaleString('en-IN', { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' })}</div></div>
            </li>
          ))}
        </ol>
      ) : <p className="text-sm text-ms-muted">Nothing recorded yet. Changes from now on show here{p.source === 'odoo' ? ' (this product came from Odoo)' : ''}.</p>}
    </Card>
  );
}
