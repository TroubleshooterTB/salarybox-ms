'use client';

// One project presentation. Four steps:
//   1 Drawings and areas: upload the architect's PDF or pictures, drag a box over each part of the plan and name it.
//   2 Furniture: for each area, Option A, B and C with products, quantities and finishes (copy an option, or make a
//     lower-priced version in one tap).
//   3 Look: pick one of five templates, the cover photo, a partner logo, the price switch; see every slide.
//   4 Show and send: play it on the TV, save a PDF, send the client a link, and turn it into a Selection quote (every
//     option) or a Primary quote (the option picked for each area).
// Changes save by themselves a moment after you stop typing.
import Link from 'next/link';
import { useParams, useRouter } from 'next/navigation';
import { type PointerEvent as ReactPointerEvent, useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Copy, ImagePlus, MonitorPlay, Plus, Trash2, Upload } from 'lucide-react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';
import { uploadAttachment, useSignedUrls } from '@/lib/files';
import { imageSize, pdfToImages } from '@/lib/pdfPages';
import {
  AREA_COLORS, type Deck, type DeckArea, type DeckItem, type DeckOption, type Shape, type Sheet, TEMPLATES, type TemplateKey,
  buildSlides, deckPaths, optionPieces, optionTotal, sizeLine,
} from '@/lib/presentation';
import { ProductPicker, type PickedProduct } from '@/components/sales/Pickers';
import FinishPicker, { type FinishLite } from '@/components/sales/FinishPicker';
import { SlideCanvas, SlideView } from '@/components/presentation/Slides';
import AdminDelete from '@/components/os/AdminDelete';

type Tab = 'plan' | 'furniture' | 'look' | 'share';
interface Slot { key: string; family_code: string; name: string; sort: number }
interface Form { title: string; subtitle: string; intro: string; template: TemplateKey; show_prices: boolean; cover_path: string | null; partner_logo_path: string | null; partner_name: string }
const uid = () => crypto.randomUUID();
const TABS: [Tab, string][] = [['plan', '1 · Drawings and areas'], ['furniture', '2 · Furniture per area'], ['look', '3 · Look'], ['share', '4 · Show and send']];

export default function PresentationEditor() {
  const { id } = useParams<{ id: string }>();
  const router = useRouter();
  const [d, setD] = useState<Deck | null>(null);
  const [form, setForm] = useState<Form | null>(null);
  const [areas, setAreas] = useState<DeckArea[]>([]);
  const [sheets, setSheets] = useState<Sheet[]>([]);
  // ?step=share when it was just made from a quotation (one click: straight to Show and send)
  const [tab, setTab] = useState<Tab>(() => (typeof window !== 'undefined' && new URLSearchParams(window.location.search).get('step') === 'share' ? 'share' : 'plan'));
  const [dirty, setDirty] = useState(false);
  const [saving, setSaving] = useState(false);
  const [err, setErr] = useState('');
  const [info, setInfo] = useState('');
  const [slots, setSlots] = useState<Slot[]>([]);
  const [prodSlots, setProdSlots] = useState<Record<string, string[]>>({});
  const [fin, setFin] = useState<Record<string, FinishLite>>({});
  const [selArea, setSelArea] = useState<string | null>(null);

  const loadSlots = useCallback(async (pids: string[]) => {
    const ids = pids.filter(Boolean);
    if (!ids.length) return;
    const { data } = await supabase.from('product_material_slots').select('product_id, slot_key').in('product_id', ids);
    const m: Record<string, string[]> = Object.fromEntries(ids.map((x) => [x, [] as string[]]));
    for (const r of (data as { product_id: string; slot_key: string }[]) || []) m[r.product_id].push(r.slot_key);
    setProdSlots((p) => ({ ...p, ...m }));
  }, []);

  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('os_pres_get', { p_id: id });
    if (error) { setErr(rpcError(error)); return; }
    const x = data as Deck;
    setD(x);
    setForm({ title: x.title, subtitle: x.subtitle || '', intro: x.intro || '', template: x.template, show_prices: x.show_prices,
      cover_path: x.cover_path, partner_logo_path: x.partner_logo_path, partner_name: x.partner_name || '' });
    setAreas(x.areas);
    setSheets(x.sheets);
    setSelArea((s) => s || x.areas[0]?.id || null);
    const f: Record<string, FinishLite> = {};
    for (const a of x.areas) for (const o of a.options) for (const it of o.items) for (const z of it.finishes || []) f[z.id] = { id: z.id, family_code: z.family || '', code: z.code, name: z.name, maker: null, image_path: z.image_path };
    setFin((p) => ({ ...p, ...f }));
    loadSlots(Array.from(new Set(x.areas.flatMap((a) => a.options.flatMap((o) => o.items.map((i) => i.product_id || ''))))));
    setDirty(false);
  }, [id, loadSlots]);
  useEffect(() => { load(); }, [load]);
  useEffect(() => { supabase.from('material_slots').select('*').order('sort').then(({ data }) => setSlots((data as Slot[]) || [])); }, []);

  const payload = useCallback(() => form && ({
    title: form.title, subtitle: form.subtitle, intro: form.intro, template: form.template, show_prices: form.show_prices,
    cover_path: form.cover_path || '', partner_logo_path: form.partner_logo_path || '', partner_name: form.partner_name,
    areas: areas.map((a) => ({
      id: a.id, sheet_id: a.sheet_id, name: a.name, color: a.color, shape: a.shape, note: a.note, render_path: a.render_path || '', picked_option_id: a.picked_option_id,
      options: a.options.map((o) => ({ id: o.id, name: o.name, note: o.note,
        items: o.items.map((i) => ({ product_id: i.product_id, description: i.description, qty: i.qty, unit_mrp: i.unit_mrp, dims: i.dims, choices: i.choices, note: i.note })) })),
    })),
  }), [form, areas]);

  const save = useCallback(async () => {
    const p = payload();
    if (!p) return false;
    setSaving(true);
    const { error } = await supabase.rpc('os_pres_save', { p_id: id, p });
    setSaving(false);
    if (error) { setErr(rpcError(error)); return false; }
    setDirty(false);
    return true;
  }, [id, payload]);
  useEffect(() => {
    if (!dirty) return;
    const t = setTimeout(() => { save(); }, 1200);
    return () => clearTimeout(t);
  }, [dirty, form, areas, save]);

  const edit = (f: (x: Form) => Form) => { setForm((x) => (x ? f(x) : x)); setDirty(true); };
  const editAreas = (f: (a: DeckArea[]) => DeckArea[]) => { setAreas(f); setDirty(true); };
  const setArea = (aid: string, f: (a: DeckArea) => DeckArea) => editAreas((as) => as.map((a) => (a.id === aid ? f(a) : a)));

  // the deck as it looks right now, for previews
  const view: Deck | null = useMemo(() => {
    if (!d || !form) return null;
    const slotOf = (k: string) => slots.find((s) => s.key === k);
    return {
      ...d, title: form.title || d.title, subtitle: form.subtitle || null, intro: form.intro || null, template: form.template, show_prices: form.show_prices,
      cover_path: form.cover_path, partner_logo_path: form.partner_logo_path, partner_name: form.partner_name || null, sheets,
      areas: areas.map((a) => ({ ...a, options: a.options.map((o, k) => ({ ...o, label: String.fromCharCode(65 + k),
        items: o.items.map((i) => ({ ...i, finishes: Object.entries(i.choices).filter(([, v]) => fin[v]).map(([k2, v]) => ({
          slot: k2, id: v, name: fin[v].name, code: fin[v].code, family: slotOf(k2)?.family_code || fin[v].family_code, image_path: fin[v].image_path })) })) })) })),
    };
  }, [d, form, areas, sheets, fin, slots]);
  const paths = useMemo(() => (view ? deckPaths(view) : { files: [], catalogue: [] }), [view]);
  const fu = useSignedUrls('os-files', paths.files);
  const cu = useSignedUrls('os-catalogue', paths.catalogue);
  const url = useCallback((p: string | null | undefined) => (p ? fu[p] || cu[p] : undefined), [fu, cu]);

  const upload = async (file: File, label: string) => (await uploadAttachment('presentation', id, file, { label })).path;

  const go = async (t: Tab) => { if (dirty) await save(); setTab(t); };
  if (err && !d) return <Notice tone="bad">{err}</Notice>;
  if (!d || !form || !view) return <p className="text-sm text-ms-muted">Opening…</p>;
  const canEdit = d.can_edit !== false;

  return (
    <div className="space-y-4">
      <PageHeader title={form.title || 'Presentation'}
        subtitle={<span>{[d.customer, d.city].filter(Boolean).join(', ')}{d.lead_id ? <> · <Link className="underline" href={`/sales/leads/${d.lead_id}`}>open the enquiry</Link></> : null}</span>}
        actions={(
          <div className="flex items-center gap-2">
            <span className="text-xs text-ms-muted">{saving ? 'Saving…' : dirty ? 'Changes not saved yet' : 'All changes saved'}</span>
            <Button variant="dark" onClick={async () => { if (dirty) await save(); window.open(`/show/${id}`, '_blank'); }}><MonitorPlay size={16} className="mr-1 inline" />Show on TV</Button>
            <AdminDelete kind="presentation" id={id} after="/sales/presentations" />
          </div>
        )} />
      <div className="flex flex-wrap gap-1 rounded-ms border border-ms-line bg-ms-surface p-1">
        {TABS.map(([k, label]) => (
          <button key={k} type="button" onClick={() => go(k)}
            className={`rounded-ms px-3 py-2 text-sm font-medium ${tab === k ? 'bg-ms-primary text-ms-on-primary' : 'text-ms-muted hover:text-ms-ink'}`}>{label}</button>
        ))}
      </div>
      {err && <Notice tone="bad">{err}</Notice>}
      {info && <Notice tone="ok">{info}</Notice>}
      {!canEdit && <Notice tone="warn">You can look at this presentation but not change it.</Notice>}

      {tab === 'plan' && (
        <PlanStep id={id} sheets={sheets} setSheets={setSheets} areas={areas} editAreas={editAreas} setArea={setArea} url={url}
          sel={selArea} setSel={setSelArea} upload={upload} setErr={setErr} next={() => go('furniture')} />
      )}
      {tab === 'furniture' && (
        <FurnitureStep areas={areas} setArea={setArea} sel={selArea} setSel={setSelArea} slots={slots} prodSlots={prodSlots} loadSlots={loadSlots}
          fin={fin} setFin={setFin} upload={upload} url={url} prices={form.show_prices} setErr={setErr} setInfo={setInfo} next={() => go('look')} />
      )}
      {tab === 'look' && <LookStep form={form} edit={edit} view={view} url={url} upload={upload} id={id} />}
      {tab === 'share' && (
        <ShareStep id={id} d={d} view={view} dirty={dirty} save={save} reload={load} setErr={setErr} openQuote={(q) => router.push(`/sales/quotes/${q}`)} />
      )}
    </div>
  );
}

type Url = (p: string | null | undefined) => string | undefined;

// ─── 1 · Drawings and areas ─────────────────────────────────────────────────────────────────────────────────────
function PlanStep({ id, sheets, setSheets, areas, editAreas, setArea, url, sel, setSel, upload, setErr, next }: {
  id: string; sheets: Sheet[]; setSheets: (f: (s: Sheet[]) => Sheet[]) => void; areas: DeckArea[]; editAreas: (f: (a: DeckArea[]) => DeckArea[]) => void;
  setArea: (aid: string, f: (a: DeckArea) => DeckArea) => void; url: Url; sel: string | null; setSel: (s: string | null) => void;
  upload: (f: File, label: string) => Promise<string>; setErr: (s: string) => void; next: () => void;
}) {
  const [sheet, setSheet] = useState<string | null>(sheets[0]?.id || null);
  const [busy, setBusy] = useState('');
  const [remark, setRemark] = useState<string | null>(null); // area being marked again
  const file = useRef<HTMLInputElement>(null);
  useEffect(() => { if (!sheet && sheets[0]) setSheet(sheets[0].id); }, [sheets, sheet]);
  const cur = sheets.find((s) => s.id === sheet) || null;

  const addFiles = async (list: FileList | null) => {
    if (!list?.length) return;
    setErr('');
    try {
      for (const f of Array.from(list)) {
        const isPdf = f.type === 'application/pdf' || /\.pdf$/i.test(f.name);
        if (!isPdf && !f.type.startsWith('image/')) {
          setErr(/\.dwg$/i.test(f.name) ? 'A CAD (.dwg) file cannot be opened in the browser. Please ask the architect for a PDF of the drawing.' : `${f.name} is not a PDF or a picture.`);
          continue;
        }
        const pages = isPdf
          ? await pdfToImages(f, { onPage: (n, of) => setBusy(`Reading page ${n} of ${of} of ${f.name}…`) })
          : [{ file: f, page: 1, ...(await imageSize(f)) }];
        if (isPdf) { setBusy(`Keeping the original ${f.name}…`); await upload(f, 'Original drawing'); }
        for (const p of pages) {
          setBusy(`Uploading page ${p.page} of ${pages.length}…`);
          const path = await upload(p.file, 'Drawing sheet');
          const title = `${f.name.replace(/\.[a-z0-9]+$/i, '')}${pages.length > 1 ? ` · page ${p.page}` : ''}`;
          const { data, error } = await supabase.rpc('os_pres_sheet_add', { p_id: id, p_path: path, p_width: p.width, p_height: p.height, p_title: title });
          if (error) throw error;
          const s: Sheet = { id: data as string, title, file_path: path, width: p.width, height: p.height };
          setSheets((x) => [...x, s]);
          setSheet(s.id);
        }
      }
    } catch (e) {
      setErr(rpcError(e as { message?: string }) || 'Could not read the drawing. Try a PDF or a picture.');
    }
    setBusy('');
    if (file.current) file.current.value = '';
  };
  const removeSheet = async (s: Sheet) => {
    if (!confirm('Remove this drawing? Areas marked on it stay, without their mark.')) return;
    const { error } = await supabase.rpc('os_pres_sheet_remove', { p_sheet: s.id });
    if (error) { setErr(rpcError(error)); return; }
    setSheets((x) => x.filter((y) => y.id !== s.id));
    editAreas((as) => as.map((a) => (a.sheet_id === s.id ? { ...a, sheet_id: null, shape: null } : a)));
    setSheet(null);
  };
  const newArea = (shape: Shape | null): DeckArea => ({
    id: uid(), sheet_id: shape ? sheet : null, name: `Area ${areas.length + 1}`, color: AREA_COLORS[areas.length % AREA_COLORS.length], shape, note: null,
    render_path: null, picked_option_id: null, options: [{ id: uid(), name: null, note: null, items: [] }],
  });
  const onDraw = (shape: Shape) => {
    if (remark) { setArea(remark, (a) => ({ ...a, shape, sheet_id: sheet })); setSel(remark); setRemark(null); return; }
    const a = newArea(shape);
    editAreas((as) => [...as, a]);
    setSel(a.id!);
  };

  return (
    <div className="grid gap-4 lg:grid-cols-[minmax(0,1fr)_340px]">
      <Card title="The drawing" subtitle="Upload the PDF or pictures the architect or builder sent. Then drag a box over each part of the plan to make an area."
        actions={<Button size="sm" className="whitespace-nowrap" onClick={() => file.current?.click()} disabled={!!busy}><Upload size={14} className="mr-1 inline" />Upload drawing</Button>}>
        <input ref={file} type="file" accept="application/pdf,image/*,.dwg" multiple className="hidden" onChange={(e) => addFiles(e.target.files)} />
        {busy && <Notice>{busy}</Notice>}
        {sheets.length > 1 && (
          <div className="mb-3 flex flex-wrap gap-1.5">
            {sheets.map((s) => (
              <button key={s.id} type="button" onClick={() => setSheet(s.id)}
                className={`rounded-full border px-3 py-1 text-xs ${s.id === sheet ? 'border-ms-accent bg-ms-accent-soft' : 'border-ms-line'}`}>{s.title || 'Sheet'}</button>
            ))}
          </div>
        )}
        {cur ? (
          <>
            {remark && <Notice tone="accent">Drag a box on the plan for {areas.find((a) => a.id === remark)?.name}. <button type="button" className="underline" onClick={() => setRemark(null)}>Cancel</button></Notice>}
            <SheetDraw sheet={cur} src={url(cur.file_path)} areas={areas} sel={sel} onSelect={setSel} onDraw={onDraw} />
            <div className="mt-2 flex justify-between text-xs text-ms-muted">
              <span>Tip: drag from one corner of the area to the other.</span>
              <button type="button" className="text-ms-bad underline" onClick={() => removeSheet(cur)}>Remove this drawing</button>
            </div>
          </>
        ) : (
          <button type="button" onClick={() => file.current?.click()} className="flex h-64 w-full flex-col items-center justify-center gap-2 rounded-ms border border-dashed border-ms-line text-sm text-ms-muted">
            <Upload /> Upload the drawing (PDF or picture). A CAD file must be sent as PDF first.
          </button>
        )}
      </Card>
      <Card title={`Areas (${areas.length})`} subtitle="Name each area the way the client will understand it."
        actions={<Button size="sm" variant="soft" className="whitespace-nowrap" onClick={() => { const a = newArea(null); editAreas((as) => [...as, a]); setSel(a.id!); }}><Plus size={14} className="mr-1 inline" />Without a mark</Button>}>
        {!areas.length && <p className="text-sm text-ms-muted">No areas yet. Drag a box on the drawing to add one.</p>}
        <ul className="space-y-2">
          {areas.map((a, i) => (
            <li key={a.id} className={`rounded-ms border p-2 ${a.id === sel ? 'border-ms-accent' : 'border-ms-line'}`} onClick={() => setSel(a.id!)}>
              <div className="flex items-center gap-2">
                <span className="flex h-6 w-6 flex-none items-center justify-center rounded-full text-xs font-bold text-white" style={{ background: a.color }}>{i + 1}</span>
                <Input value={a.name} onChange={(e) => setArea(a.id!, (x) => ({ ...x, name: e.target.value }))} aria-label="Area name" />
              </div>
              {a.id === sel && (
                <div className="mt-2 space-y-2">
                  <div className="flex flex-wrap gap-1.5">
                    {AREA_COLORS.map((c) => (
                      <button key={c} type="button" aria-label={`Colour ${c}`} onClick={() => setArea(a.id!, (x) => ({ ...x, color: c }))}
                        className={`h-6 w-6 rounded-full border-2 ${a.color === c ? 'border-ms-ink' : 'border-transparent'}`} style={{ background: c }} />
                    ))}
                  </div>
                  <div className="flex flex-wrap gap-2 text-xs">
                    {cur && <button type="button" className="underline" onClick={() => setRemark(a.id!)}>{a.shape ? 'Mark again on this drawing' : 'Mark on this drawing'}</button>}
                    {a.shape && <button type="button" className="underline" onClick={() => setArea(a.id!, (x) => ({ ...x, shape: null, sheet_id: null }))}>Remove the mark</button>}
                    <button type="button" className="text-ms-bad underline" onClick={() => {
                      if (a.options.some((o) => o.items.length) && !confirm(`Remove ${a.name} and its furniture?`)) return;
                      editAreas((as) => as.filter((x) => x.id !== a.id));
                    }}>Remove area</button>
                  </div>
                  {!a.shape && <p className="text-xs text-ms-muted">Not marked on a drawing. It still gets its own slides.</p>}
                </div>
              )}
            </li>
          ))}
        </ul>
        {areas.length > 0 && <div className="mt-3"><Button onClick={next}>Next: furniture for each area</Button></div>}
      </Card>
    </div>
  );
}

function SheetDraw({ sheet, src, areas, sel, onSelect, onDraw }: {
  sheet: Sheet; src?: string; areas: DeckArea[]; sel: string | null; onSelect: (id: string) => void; onDraw: (s: Shape) => void;
}) {
  const box = useRef<HTMLDivElement>(null);
  const [drag, setDrag] = useState<{ x0: number; y0: number; x: number; y: number } | null>(null);
  const at = (e: ReactPointerEvent) => {
    const r = box.current!.getBoundingClientRect();
    return { x: Math.max(0, Math.min(1, (e.clientX - r.left) / r.width)), y: Math.max(0, Math.min(1, (e.clientY - r.top) / r.height)) };
  };
  const rect = drag && { x: Math.min(drag.x0, drag.x), y: Math.min(drag.y0, drag.y), w: Math.abs(drag.x - drag.x0), h: Math.abs(drag.y - drag.y0) };
  const ratio = sheet.width && sheet.height ? `${sheet.width} / ${sheet.height}` : '4 / 3';
  return (
    <div ref={box} className="relative w-full touch-none select-none overflow-hidden rounded-ms border border-ms-line bg-white" style={{ aspectRatio: ratio, cursor: 'crosshair' }}
      onPointerDown={(e) => { (e.target as HTMLElement).setPointerCapture?.(e.pointerId); const p = at(e); setDrag({ x0: p.x, y0: p.y, x: p.x, y: p.y }); }}
      onPointerMove={(e) => { if (drag) { const p = at(e); setDrag({ ...drag, x: p.x, y: p.y }); } }}
      onPointerUp={() => { if (rect && rect.w > 0.015 && rect.h > 0.015) onDraw(rect); setDrag(null); }}>
      {/* eslint-disable-next-line @next/next/no-img-element */}
      {src ? <img src={src} alt="Drawing" className="pointer-events-none h-full w-full object-contain" draggable={false} /> : <div className="p-4 text-sm text-ms-muted">Loading the drawing…</div>}
      {areas.map((a, i) => (a.sheet_id === sheet.id && a.shape ? (
        <div key={a.id} onPointerDown={(e) => { e.stopPropagation(); onSelect(a.id!); }}
          className="absolute rounded" style={{ left: `${a.shape.x * 100}%`, top: `${a.shape.y * 100}%`, width: `${a.shape.w * 100}%`, height: `${a.shape.h * 100}%`,
            border: `${a.id === sel ? 4 : 2}px solid ${a.color}`, background: `${a.color}${a.id === sel ? '40' : '22'}`, cursor: 'pointer' }}>
          <span className="absolute -left-2.5 -top-2.5 flex h-6 w-6 items-center justify-center rounded-full text-xs font-bold text-white" style={{ background: a.color }}>{i + 1}</span>
          <span className="absolute bottom-1 left-1 max-w-full truncate rounded bg-white/85 px-1 text-[11px] font-semibold" style={{ color: a.color }}>{a.name}</span>
        </div>
      ) : null))}
      {rect && <div className="absolute rounded border-2 border-dashed border-ms-accent bg-ms-accent/10" style={{ left: `${rect.x * 100}%`, top: `${rect.y * 100}%`, width: `${rect.w * 100}%`, height: `${rect.h * 100}%` }} />}
    </div>
  );
}

// ─── 2 · Furniture per area ─────────────────────────────────────────────────────────────────────────────────────
interface Swap { key: string; options: { product_id: string; name: string; mrp: number }[] }

function FurnitureStep({ areas, setArea, sel, setSel, slots, prodSlots, loadSlots, fin, setFin, upload, url, prices, setErr, setInfo, next }: {
  areas: DeckArea[]; setArea: (aid: string, f: (a: DeckArea) => DeckArea) => void; sel: string | null; setSel: (s: string) => void;
  slots: Slot[]; prodSlots: Record<string, string[]>; loadSlots: (ids: string[]) => Promise<void>; fin: Record<string, FinishLite>;
  setFin: (f: (x: Record<string, FinishLite>) => Record<string, FinishLite>) => void; upload: (f: File, l: string) => Promise<string>; url: Url; prices: boolean;
  setErr: (s: string) => void; setInfo: (s: string) => void; next: () => void;
}) {
  const a = areas.find((x) => x.id === sel) || areas[0];
  const [oi, setOi] = useState(0);
  const [picker, setPicker] = useState<{ item: number; slot: Slot } | null>(null);
  const [busy, setBusy] = useState(false);
  const render = useRef<HTMLInputElement>(null);
  useEffect(() => { setOi(0); }, [a?.id]);
  if (!a) return <Notice>Add an area on the drawing first (step 1).</Notice>;
  const o = a.options[Math.min(oi, a.options.length - 1)] || null;
  const setOpt = (f: (o: DeckOption) => DeckOption) => setArea(a.id!, (x) => ({ ...x, options: x.options.map((y, k) => (k === oi ? f(y) : y)) }));
  const setItem = (k: number, f: (i: DeckItem) => DeckItem) => setOpt((y) => ({ ...y, items: y.items.map((it, j) => (j === k ? f(it) : it)) }));

  const addProduct = async (p: PickedProduct) => {
    const { data } = await supabase.from('products').select('dims').eq('id', p.id).maybeSingle();
    await loadSlots([p.id]);
    setOpt((y) => ({ ...y, items: [...y.items, { product_id: p.id, description: null, qty: 1, unit_mrp: p.mrp, dims: ((data as { dims: Record<string, unknown> } | null)?.dims) || {}, choices: {}, note: null,
      name: p.name, code: p.code, image_path: p.image_path }] }));
  };
  const addOption = async (kind: 'empty' | 'copy' | 'cheaper') => {
    if (a.options.length >= 3) return;
    const src = o;
    let opt: DeckOption = { id: uid(), name: null, note: null, items: [] };
    if (kind === 'copy' && src) opt = { ...opt, name: src.name ? `${src.name} (copy)` : null, items: src.items.map((i) => ({ ...i, choices: { ...i.choices } })) };
    if (kind === 'cheaper' && src) {
      setBusy(true);
      const p = src.items.map((i, k) => ({ key: String(k), product_id: i.product_id, qty: Number(i.qty) || 1, mrp: Number(i.unit_mrp) || 0 })).filter((x) => x.product_id && x.mrp > 0);
      const { data, error } = await supabase.rpc('os_cheaper_options', { p });
      if (error) { setBusy(false); setErr(rpcError(error)); return; }
      const swaps = Object.fromEntries(((data as Swap[]) || []).filter((s) => s.options.length).map((s) => [s.key, s.options[0]]));
      const ids = Object.values(swaps).map((s) => s.product_id);
      const { data: prods } = ids.length ? await supabase.from('products').select('id, name, code, mrp, image_path, dims').in('id', ids) : { data: [] };
      const pm = Object.fromEntries(((prods as { id: string; name: string; code: string | null; mrp: number; image_path: string | null; dims: Record<string, unknown> | null }[]) || []).map((x) => [x.id, x]));
      await loadSlots(ids);
      let n = 0;
      opt = { ...opt, name: 'Lower priced', items: src.items.map((i, k) => {
        const s = swaps[String(k)]; const np = s && pm[s.product_id];
        if (!np) return { ...i, choices: { ...i.choices } };
        n += 1;
        return { ...i, product_id: np.id, name: np.name, code: np.code, image_path: np.image_path, unit_mrp: np.mrp, dims: np.dims || {}, choices: {} };
      }) };
      setBusy(false);
      setInfo(n ? `Made a lower-priced option: ${n} of ${src.items.length} pieces swapped for a similar, cheaper one. Check the finishes.` : 'No cheaper similar pieces were found, so this is a copy. Change pieces by hand.');
    }
    setArea(a.id!, (x) => ({ ...x, options: [...x.options, opt] }));
    setOi(a.options.length);
  };
  const removeOption = () => {
    if (a.options.length <= 1 || !o) return;
    if (o.items.length && !confirm(`Remove Option ${String.fromCharCode(65 + oi)}?`)) return;
    setArea(a.id!, (x) => ({ ...x, options: x.options.filter((_, k) => k !== oi), picked_option_id: x.picked_option_id === o.id ? null : x.picked_option_id }));
    setOi(0);
  };

  return (
    <div className="grid gap-4 lg:grid-cols-[240px_minmax(0,1fr)]">
      <Card title="Areas">
        <ul className="space-y-1">
          {areas.map((x, i) => {
            const filled = x.options.filter((y) => y.items.length).length;
            return (
              <li key={x.id}>
                <button type="button" onClick={() => setSel(x.id!)} className={`flex w-full items-center gap-2 rounded-ms px-2 py-2 text-left text-sm ${x.id === a.id ? 'bg-ms-accent-soft font-semibold' : 'hover:bg-ms-surface-2'}`}>
                  <span className="flex h-5 w-5 flex-none items-center justify-center rounded-full text-[10px] font-bold text-white" style={{ background: x.color }}>{i + 1}</span>
                  <span className="flex-1 truncate">{x.name}</span>
                  <span className="text-xs text-ms-muted">{filled ? `${filled} opt` : 'empty'}</span>
                </button>
              </li>
            );
          })}
        </ul>
        <div className="mt-3"><Button size="sm" variant="soft" onClick={next}>Next: the look</Button></div>
      </Card>
      <div className="space-y-4">
        <Card title={a.name} subtitle="Give the client two or three options for this area: for example Premium, Project Series and a lower-priced one.">
          <div className="flex flex-wrap items-center gap-1.5">
            {a.options.map((y, k) => (
              <button key={y.id} type="button" onClick={() => setOi(k)}
                className={`rounded-ms border px-3 py-1.5 text-sm ${k === oi ? 'border-ms-accent bg-ms-accent-soft font-semibold' : 'border-ms-line'}`}>
                Option {String.fromCharCode(65 + k)}{y.name ? ` · ${y.name}` : ''}{a.picked_option_id && a.picked_option_id === y.id ? ' ✓' : ''}
              </button>
            ))}
            {a.options.length < 3 && (
              <>
                <Button size="sm" variant="ghost" onClick={() => addOption('copy')} disabled={busy}><Copy size={14} className="mr-1 inline" />Copy this option</Button>
                <Button size="sm" variant="ghost" onClick={() => addOption('cheaper')} disabled={busy || !o?.items.length}>{busy ? 'Finding…' : 'Make a lower-priced option'}</Button>
                <Button size="sm" variant="ghost" onClick={() => addOption('empty')}><Plus size={14} className="mr-1 inline" />Empty option</Button>
              </>
            )}
          </div>
          {o && (
            <div className="mt-4 space-y-3">
              <div className="grid gap-3 sm:grid-cols-2">
                <Field label="Name of this option (optional)"><Input value={o.name || ''} placeholder="e.g. Premium, Natural look" onChange={(e) => setOpt((y) => ({ ...y, name: e.target.value || null }))} /></Field>
                <Field label="One line for the client (optional)"><Input value={o.note || ''} placeholder="e.g. All-weather Agora fabric, 5-year warranty" onChange={(e) => setOpt((y) => ({ ...y, note: e.target.value || null }))} /></Field>
              </div>
              <ProductPicker onPick={addProduct} placeholder="Add a product to this option: name or code" />
              {!o.items.length && <p className="text-sm text-ms-muted">No pieces yet. Search a product above.</p>}
              <ul className="divide-y divide-ms-line">
                {o.items.map((it, k) => {
                  const keys = (it.product_id && prodSlots[it.product_id]) || [];
                  const ss = keys.map((x) => slots.find((s) => s.key === x)).filter(Boolean) as Slot[];
                  return (
                    <li key={k} className="flex gap-3 py-3">
                      {/* eslint-disable-next-line @next/next/no-img-element */}
                      {url(it.image_path) ? <img src={url(it.image_path)} alt="" className="h-16 w-16 flex-none rounded-ms bg-white object-contain" /> : <div className="h-16 w-16 flex-none rounded-ms bg-ms-surface-2" />}
                      <div className="min-w-0 flex-1 space-y-1.5">
                        <div className="flex flex-wrap items-baseline justify-between gap-2">
                          <p className="font-medium">{it.name || it.description}{it.code ? <span className="ml-1 text-xs text-ms-muted">{it.code}</span> : null}</p>
                          <span className="text-sm text-ms-muted">{sizeLine(it.dims)}{prices && it.unit_mrp ? ` · ${money(Number(it.unit_mrp) * Number(it.qty))}` : ''}</span>
                        </div>
                        <div className="flex flex-wrap items-center gap-2">
                          <label className="flex items-center gap-1 text-sm">Qty
                            <Input type="number" min={1} className="w-20" value={String(it.qty)} onChange={(e) => setItem(k, (x) => ({ ...x, qty: Math.max(0, Number(e.target.value) || 0) }))} />
                          </label>
                          {ss.map((s) => {
                            const f = it.choices[s.key] ? fin[it.choices[s.key]] : null;
                            return (
                              <button key={s.key} type="button" onClick={() => setPicker({ item: k, slot: s })}
                                className={`flex items-center gap-1.5 rounded-full border px-2 py-1 text-xs ${f ? 'border-ms-line' : 'border-dashed border-ms-line text-ms-muted'}`}>
                                {/* eslint-disable-next-line @next/next/no-img-element */}
                                {f && url(f.image_path) ? <img src={url(f.image_path)} alt="" className="h-4 w-4 rounded-full object-cover" /> : null}
                                {s.name}: {f ? f.name : 'choose'}
                              </button>
                            );
                          })}
                        </div>
                        <Input value={it.note || ''} placeholder="Note on this piece (optional)" onChange={(e) => setItem(k, (x) => ({ ...x, note: e.target.value || null }))} />
                      </div>
                      <button type="button" aria-label="Remove piece" className="self-start p-1 text-ms-muted hover:text-ms-bad" onClick={() => setOpt((y) => ({ ...y, items: y.items.filter((_, j) => j !== k) }))}><Trash2 size={16} /></button>
                    </li>
                  );
                })}
              </ul>
              <div className="flex flex-wrap items-center justify-between gap-2 border-t border-ms-line pt-3 text-sm">
                <span className="text-ms-muted">{optionPieces(o)} pieces · {money(optionTotal(o))} at MRP</span>
                <div className="flex items-center gap-3">
                  <label className="flex items-center gap-2"><input type="radio" checked={!!o.id && a.picked_option_id === o.id} onChange={() => setArea(a.id!, (x) => ({ ...x, picked_option_id: o.id || null }))} />The client chose this option</label>
                  {a.options.length > 1 && <button type="button" className="text-ms-bad underline" onClick={removeOption}>Remove option</button>}
                </div>
              </div>
            </div>
          )}
        </Card>
        <Card title="3D picture of this area (optional)" subtitle="If the design team made a render, it goes beside the pieces on the slide.">
          <input ref={render} type="file" accept="image/*" className="hidden" onChange={async (e) => {
            const f = e.target.files?.[0]; if (!f) return;
            try { const p = await upload(f, '3D picture'); setArea(a.id!, (x) => ({ ...x, render_path: p })); } catch (x) { setErr(rpcError(x as { message?: string })); }
            e.target.value = '';
          }} />
          <div className="flex items-center gap-3">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            {a.render_path && url(a.render_path) && <img src={url(a.render_path)} alt="" className="h-24 w-40 rounded-ms object-cover" />}
            <Button size="sm" variant="soft" onClick={() => render.current?.click()}><ImagePlus size={14} className="mr-1 inline" />{a.render_path ? 'Change picture' : 'Add a picture'}</Button>
            {a.render_path && <button type="button" className="text-sm text-ms-bad underline" onClick={() => setArea(a.id!, (x) => ({ ...x, render_path: null }))}>Remove</button>}
          </div>
        </Card>
      </div>
      {picker && o && (
        <FinishPicker family={picker.slot.family_code} title={picker.slot.name} onClose={() => setPicker(null)} onPick={(f) => {
          if (f) setFin((x) => ({ ...x, [f.id]: f }));
          setItem(picker.item, (x) => { const c = { ...x.choices }; if (f) c[picker.slot.key] = f.id; else delete c[picker.slot.key]; return { ...x, choices: c }; });
          setPicker(null);
        }} />
      )}
    </div>
  );
}

// ─── 3 · Look ───────────────────────────────────────────────────────────────────────────────────────────────────
function LookStep({ form, edit, view, url, upload, id }: { form: Form; edit: (f: (x: Form) => Form) => void; view: Deck; url: Url; upload: (f: File, l: string) => Promise<string>; id: string }) {
  const slides = useMemo(() => buildSlides(view), [view]);
  const cover = useRef<HTMLInputElement>(null);
  const logo = useRef<HTMLInputElement>(null);
  const [err, setErr] = useState('');
  const pick = (ref: React.RefObject<HTMLInputElement | null>, key: 'cover_path' | 'partner_logo_path', label: string) => (
    <input ref={ref} type="file" accept="image/*" className="hidden" onChange={async (e) => {
      const f = e.target.files?.[0]; if (!f) return;
      try { const p = await upload(f, label); edit((x) => ({ ...x, [key]: p })); } catch (x) { setErr(rpcError(x as { message?: string })); }
      e.target.value = '';
    }} />
  );
  return (
    <div className="space-y-4">
      <Card title="Template" subtitle="The same content in a different style. You can change it any time, even just before the meeting.">
        <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-5">
          {(Object.keys(TEMPLATES) as TemplateKey[]).map((k) => (
            <button key={k} type="button" onClick={() => edit((x) => ({ ...x, template: k }))}
              className={`overflow-hidden rounded-ms border-2 text-left ${form.template === k ? 'border-ms-accent' : 'border-ms-line'}`}>
              <SlideCanvas><SlideView d={{ ...view, template: k }} slide={{ kind: 'cover' }} url={url} n={1} total={1} /></SlideCanvas>
              <div className="p-2"><p className="text-sm font-semibold">{TEMPLATES[k].name}</p><p className="text-xs text-ms-muted">{TEMPLATES[k].about}</p></div>
            </button>
          ))}
        </div>
      </Card>
      <Card title="Words and pictures">
        {err && <Notice tone="bad">{err}</Notice>}
        <div className="grid gap-3 sm:grid-cols-2">
          <Field label="Title on the cover"><Input value={form.title} onChange={(e) => edit((x) => ({ ...x, title: e.target.value }))} /></Field>
          <Field label="Line under the title"><Input value={form.subtitle} placeholder="e.g. Pune · Outdoor furniture proposal" onChange={(e) => edit((x) => ({ ...x, subtitle: e.target.value }))} /></Field>
        </div>
        <div className="mt-3">
          <Field label="A few lines about this proposal (optional, gets its own slide)">
            <textarea className="min-h-[90px] w-full rounded-ms border border-ms-line bg-ms-surface p-2 text-sm" value={form.intro} maxLength={1200}
              placeholder="e.g. For the Sharma villa we kept one calm palette across the pool deck, terrace and lawn, in all-weather materials that last."
              onChange={(e) => edit((x) => ({ ...x, intro: e.target.value }))} />
          </Field>
        </div>
        <div className="mt-3 grid gap-3 sm:grid-cols-2">
          <div className="space-y-2">
            <p className="text-sm font-medium">Cover photo</p>
            {pick(cover, 'cover_path', 'Cover photo')}
            <div className="flex items-center gap-2">
              {/* eslint-disable-next-line @next/next/no-img-element */}
              {form.cover_path && url(form.cover_path) && <img src={url(form.cover_path)} alt="" className="h-16 w-28 rounded-ms object-cover" />}
              <Button size="sm" variant="soft" onClick={() => cover.current?.click()}>{form.cover_path ? 'Change' : 'Add a photo'}</Button>
              {form.cover_path && <button type="button" className="text-sm text-ms-bad underline" onClick={() => edit((x) => ({ ...x, cover_path: null }))}>Remove</button>}
            </div>
            <p className="text-xs text-ms-muted">Without one, the first 3D picture of an area is used.</p>
          </div>
          <div className="space-y-2">
            <p className="text-sm font-medium">Architect or builder on the cover (optional)</p>
            <Input value={form.partner_name} placeholder="e.g. Ar. Kavita Rao Studio" onChange={(e) => edit((x) => ({ ...x, partner_name: e.target.value }))} />
            {pick(logo, 'partner_logo_path', 'Partner logo')}
            <div className="flex items-center gap-2">
              {/* eslint-disable-next-line @next/next/no-img-element */}
              {form.partner_logo_path && url(form.partner_logo_path) && <img src={url(form.partner_logo_path)} alt="" className="h-10 w-24 object-contain" />}
              <Button size="sm" variant="soft" onClick={() => logo.current?.click()}>{form.partner_logo_path ? 'Change logo' : 'Add their logo'}</Button>
              {form.partner_logo_path && <button type="button" className="text-sm text-ms-bad underline" onClick={() => edit((x) => ({ ...x, partner_logo_path: null }))}>Remove</button>}
            </div>
          </div>
        </div>
        <div className="mt-4">
          <Toggle checked={form.show_prices} onChange={(v) => edit((x) => ({ ...x, show_prices: v }))} label="Show prices (MRP) on the slides and the client's link" />
        </div>
      </Card>
      <Card title={`All slides (${slides.length})`} subtitle="Tap a slide to play from there.">
        <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-3">
          {slides.map((s, k) => (
            <a key={k} href={`/show/${id}?slide=${k}`} target="_blank" rel="noreferrer" className="block overflow-hidden rounded-ms border border-ms-line hover:border-ms-accent">
              <SlideCanvas><SlideView d={view} slide={s} url={url} n={k + 1} total={slides.length} /></SlideCanvas>
            </a>
          ))}
        </div>
      </Card>
    </div>
  );
}

// ─── 4 · Show and send ──────────────────────────────────────────────────────────────────────────────────────────
function ShareStep({ id, d, view, dirty, save, reload, setErr, openQuote }: {
  id: string; d: Deck; view: Deck; dirty: boolean; save: () => Promise<boolean>; reload: () => Promise<void>; setErr: (s: string) => void; openQuote: (q: string) => void;
}) {
  const [link, setLink] = useState('');
  const [busy, setBusy] = useState('');
  const [copied, setCopied] = useState(false);
  const missing = view.areas.filter((a) => a.options.some((o) => o.items.length) && !a.picked_option_id);
  const empty = view.areas.filter((a) => !a.options.some((o) => o.items.length));
  const share = async () => {
    if (dirty && !(await save())) return;
    setBusy('link');
    const { data, error } = await supabase.rpc('os_pres_share', { p_id: id });
    setBusy('');
    if (error) { setErr(rpcError(error)); return; }
    setLink(`${window.location.origin}/d/${data}`);
    reload();
  };
  const quote = async (kind: 'selection' | 'primary') => {
    if (dirty && !(await save())) return;
    setBusy(kind);
    const { data, error } = await supabase.rpc('os_pres_to_quote', { p_id: id, p_kind: kind });
    setBusy('');
    if (error) { setErr(rpcError(error)); return; }
    openQuote(data as string);
  };
  const wa = link ? `https://wa.me/?text=${encodeURIComponent(`Here is the furniture proposal for ${d.title}. You can pick an option for each area at the end: ${link}`)}` : '';
  return (
    <div className="grid gap-4 lg:grid-cols-2">
      <Card title="Show it" subtitle="On a TV: open it on the laptop connected to the TV, then press F for full screen. Arrow keys move between slides.">
        <div className="flex flex-wrap gap-2">
          <Button variant="dark" onClick={async () => { if (dirty) await save(); window.open(`/show/${id}`, '_blank'); }}><MonitorPlay size={16} className="mr-1 inline" />Show on TV</Button>
          <Button variant="soft" onClick={async () => { if (dirty) await save(); window.open(`/show/${id}?print=1`, '_blank'); }}>Save as PDF</Button>
        </div>
        {empty.length > 0 && <p className="mt-3 text-sm text-ms-warn">No furniture yet in: {empty.map((a) => a.name).join(', ')}.</p>}
      </Card>
      <Card title="Send to the client" subtitle="They can page through it on their phone and pick one option for each area. You get an alert when they open it and when they pick.">
        {d.link && <p className="mb-2 text-sm text-ms-muted">Last link: opened {d.link.views} {d.link.views === 1 ? 'time' : 'times'}{d.link.last_seen_at ? `, last on ${new Date(d.link.last_seen_at).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })}` : ''}.</p>}
        {link ? (
          <div className="space-y-2">
            <Input readOnly value={link} onFocus={(e) => e.target.select()} />
            <div className="flex flex-wrap gap-2">
              <Button size="sm" onClick={() => { navigator.clipboard?.writeText(link); setCopied(true); }}>{copied ? 'Copied' : 'Copy link'}</Button>
              <a href={wa} target="_blank" rel="noreferrer"><Button size="sm" variant="soft">Send on WhatsApp</Button></a>
            </div>
          </div>
        ) : (
          <Button onClick={share} disabled={busy === 'link'}>{busy === 'link' ? 'Making the link…' : d.link ? 'Make a new link' : 'Make the client link'}</Button>
        )}
        {d.link && !link && <p className="mt-2 text-xs text-ms-muted">A new link closes the old one.</p>}
      </Card>
      <Card title="What the client picked">
        {d.picks ? (
          <div className="space-y-2 text-sm">
            <p><b>{d.picks.name}</b> picked on {new Date(d.picks.at).toLocaleString('en-IN', { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' })}{d.picks.note ? `: “${d.picks.note}”` : ''}</p>
          </div>
        ) : <p className="text-sm text-ms-muted">Nothing yet. You can also mark the option they chose on step 2.</p>}
        <ul className="mt-2 space-y-1 text-sm">
          {view.areas.filter((a) => a.options.some((o) => o.items.length)).map((a) => {
            const o = a.options.find((x) => x.id === a.picked_option_id);
            return <li key={a.id} className="flex justify-between gap-2"><span>{a.name}</span>{o ? <Badge tone="ok">Option {o.label}{o.name ? ` · ${o.name}` : ''}</Badge> : <Badge>not chosen</Badge>}</li>;
          })}
        </ul>
        <div className="mt-2"><button type="button" className="text-xs underline" onClick={() => reload()}>Check again</button></div>
      </Card>
      <Card title="Turn it into a quotation" subtitle="Items, quantities, sizes and finishes go across. Discounts and the quote check work as usual.">
        <div className="space-y-3 text-sm">
          <div>
            <Button variant="soft" onClick={() => quote('selection')} disabled={!!busy}>{busy === 'selection' ? 'Making…' : 'Make a Selection quote (every option)'}</Button>
            <p className="mt-1 text-xs text-ms-muted">Each area and option becomes its own group, with no grand total.{d.selection_quote_number ? ` Last one: ${d.selection_quote_number}.` : ''}</p>
            {d.selection_quote_id && <Link className="text-xs underline" href={`/sales/quotes/${d.selection_quote_id}`}>Open {d.selection_quote_number || 'the Selection quote'}</Link>}
          </div>
          <div>
            <Button onClick={() => quote('primary')} disabled={!!busy || missing.length > 0}>{busy === 'primary' ? 'Making…' : 'Make the Primary quote (chosen options)'}</Button>
            <p className="mt-1 text-xs text-ms-muted">{missing.length ? `First pick an option for: ${missing.map((a) => a.name).join(', ')}.` : 'Only the chosen option of each area, with each area as a section and the full total.'}{d.primary_quote_number ? ` Last one: ${d.primary_quote_number}.` : ''}</p>
            {d.primary_quote_id && <Link className="text-xs underline" href={`/sales/quotes/${d.primary_quote_id}`}>Open {d.primary_quote_number || 'the Primary quote'}</Link>}
          </div>
        </div>
      </Card>
    </div>
  );
}
