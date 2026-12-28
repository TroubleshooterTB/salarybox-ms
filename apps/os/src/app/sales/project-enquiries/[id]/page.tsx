'use client';

// One project enquiry: the client's files, what the AI read (rules for every item, questions to ask), and the item list with
// our closest product and a price at each item's own size. Check the list, then make the quote; items without a firm price go
// to Costing in one go. Salespeople see prices only, never costs.

import Link from 'next/link';
import { useParams, useRouter } from 'next/navigation';
import { Fragment, useCallback, useEffect, useMemo, useState } from 'react';
import * as XLSX from 'xlsx';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { Calculator, Download, FileSearch, ListChecks, Sparkles, Wallet } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { money, moneyShort, rpcError, when } from '@/lib/sales';
import Attachments from '@/components/os/Attachments';
import { ProductPicker } from '@/components/sales/Pickers';
import { ITEM_KIND, PENQ_STATUS, PRICE_STATUS, SIZE_LABELS } from '@/lib/projectEnquiry';

interface Enq {
  id: string; title: string; client_name: string | null; city: string | null; status: string; summary: {
    project?: { name: string | null; client: string | null; city: string | null; designer: string | null; revision: string | null };
    requirements?: string[]; questions?: string[]; scope_note?: string | null; skipped?: string[];
  }; quote_id: string | null; quote_number: string | null; read_at: string | null; can_edit: boolean; owner_name: string | null;
  collaborator_name: string | null; lead_id: string | null;
}
interface Item {
  id: string; sort: number; item_code: string | null; name: string; location: string | null; qty: number; unit: string | null;
  dims: Record<string, number>; dims_text: string | null; finish: string | null; materials: string | null; notes: string | null; kind: string;
  page: string | null; product_id: string | null; product_name: string | null; product_code: string | null; product_dims: Record<string, number> | null;
  catalogue_mrp: number | null; match_note: string | null; price_status: string; price_message: string | null; unit_mrp: number | null;
  change_pct: number | null; include: boolean; checked: boolean; costing_number: string | null; costing_status: string | null;
}

const sizeText = (d: Record<string, number> | null | undefined) =>
  d ? SIZE_LABELS.filter(([k]) => d[k]).map(([k, l]) => `${l} ${d[k]}`).join(' × ') : '';

export default function ProjectEnquiryPage() {
  const { id } = useParams<{ id: string }>();
  const router = useRouter();
  const [e, setE] = useState<Enq | null>(null);
  const [items, setItems] = useState<Item[]>([]);
  const [missing, setMissing] = useState(false);
  const [reading, setReading] = useState(false);
  const [busy, setBusy] = useState(false);
  const [open, setOpen] = useState<string | null>(null);
  const [filter, setFilter] = useState<'all' | 'todo' | 'priced' | 'off'>('all');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad' | 'warn'; text: string } | null>(null);

  const load = useCallback(async () => {
    const [a, b] = await Promise.all([
      supabase.from('project_enquiry_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('project_enquiry_item_list').select('*').eq('enquiry_id', id).order('sort'),
    ]);
    if (!a.data) { setMissing(true); return; }
    setE(a.data as Enq); setItems((b.data as Item[]) || []);
  }, [id]);
  useEffect(() => { load(); }, [load]);

  const totals = useMemo(() => {
    const inc = items.filter((i) => i.include);
    const firm = inc.filter((i) => ['same', 'ok', 'manual'].includes(i.price_status));
    const est = inc.filter((i) => i.price_status === 'estimate');
    const todo = inc.filter((i) => ['needs_costing', 'no_match', 'buy_in'].includes(i.price_status) && i.unit_mrp == null);
    const sum = (r: Item[]) => r.reduce((s, i) => s + (i.unit_mrp || 0) * i.qty, 0);
    return { inc: inc.length, firm: firm.length, firmValue: sum(firm), est: est.length, estValue: sum(est), todo: todo.length, off: items.length - inc.length };
  }, [items]);
  const shown = items.filter((i) => filter === 'all' ? true : filter === 'off' ? !i.include
    : filter === 'priced' ? i.include && i.unit_mrp != null : i.include && (i.unit_mrp == null || i.price_status === 'estimate'));

  if (missing) return <Notice>This enquiry does not exist or you cannot see it.</Notice>;
  if (!e) return <p className="text-sm text-ms-muted">Loading…</p>;
  const editable = e.can_edit && e.status !== 'quote_made' && e.status !== 'cancelled';

  const read = async () => {
    if (items.length && !window.confirm('Read the files again? The item list below is replaced, including your changes.')) return;
    setReading(true); setMsg(null);
    const { data: s } = await supabase.auth.getSession();
    const r = await fetch('/api/os/project-enquiry/read', { method: 'POST', headers: { 'content-type': 'application/json', authorization: `Bearer ${s.session?.access_token || ''}` }, body: JSON.stringify({ id }) });
    const j = await r.json().catch(() => ({}));
    setReading(false);
    if (!r.ok) return setMsg({ tone: 'bad', text: j.error || 'Could not read the files.' });
    setMsg({ tone: 'ok', text: `Read ${j.items} items.${j.skipped?.length ? ` Not read: ${j.skipped.join(', ')}.` : ''} Check each line below.` });
    load();
  };
  const saveItem = async (it: Item, p: Record<string, unknown>) => {
    setMsg(null);
    const { error } = await supabase.rpc('os_penq_item_save', { p_item: it.id, p });
    if (error) return setMsg({ tone: 'bad', text: rpcError(error) });
    load();
  };
  const run = async (fn: 'os_penq_ask_costing' | 'os_penq_make_quote') => {
    setBusy(true); setMsg(null);
    const { data, error } = await supabase.rpc(fn, { p_id: id });
    setBusy(false);
    if (error) return setMsg({ tone: 'bad', text: rpcError(error) });
    if (fn === 'os_penq_make_quote') return router.push(`/sales/quotes/${data}`);
    setMsg({ tone: 'ok', text: data ? `${data} item${data === 1 ? '' : 's'} sent to Costing. Their price comes back to the quote.` : 'Nothing left to send to Costing.' });
    load();
  };
  // the whole pack (files and items) to Costing as one costing project; prices come back to this enquiry when approved
  const wholePack = async () => {
    if (!window.confirm('Send the whole pack (files and every item) to Costing? Costing reads the drawings, prices every item, and the approved prices come back here.')) return;
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc('os_cproj_from_enquiry', { p_enquiry: id });
    setBusy(false);
    if (error) return setMsg({ tone: 'bad', text: rpcError(error) });
    setMsg({ tone: 'ok', text: 'Sent to Costing as one project. The approved prices will appear on these items.' });
  };
  const exportSheet = () => {
    const rows = items.map((i) => ({
      'Item code': i.item_code || '', Item: i.name, Where: i.location || '', Qty: i.qty, Size: i.dims_text || sizeText(i.dims), Finish: i.finish || '',
      'Our product': i.product_name || '', 'Price status': PRICE_STATUS[i.price_status]?.[0] || i.price_status, 'Unit price (₹, incl. GST)': i.unit_mrp ?? '',
      'Amount (₹)': i.unit_mrp != null ? Math.round(i.unit_mrp * i.qty) : '', 'In quote': i.include ? 'Yes' : 'No', Note: i.price_message || '',
    }));
    const wb = XLSX.utils.book_new();
    XLSX.utils.book_append_sheet(wb, XLSX.utils.json_to_sheet(rows), 'Items');
    XLSX.writeFile(wb, `${e.title.replace(/[^\w\- ]+/g, '')} - priced list.xlsx`);
  };
  const s = e.summary || {};

  return (
    <>
      <div className="mb-2 text-xs text-ms-muted"><Link href="/sales/project-enquiries" className="hover:underline">Project enquiries</Link> / {e.title}</div>
      <PageHeader title={<span className="flex flex-wrap items-center gap-2">{e.title} <Badge tone={PENQ_STATUS[e.status]?.[1]}>{PENQ_STATUS[e.status]?.[0]}</Badge></span>}
        subtitle={[e.client_name, e.city, e.collaborator_name && `Through ${e.collaborator_name}`, e.owner_name].filter(Boolean).join(' · ')}
        actions={e.quote_id ? <Link href={`/sales/quotes/${e.quote_id}`}><Button>Open quote {e.quote_number}</Button></Link> : undefined} />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}

      <div className="mb-5 grid gap-5 lg:grid-cols-[2fr_3fr]">
        <div className="space-y-5">
          <Attachments entityType="project_enquiry" entityId={e.id} canAdd={editable} canRemove={editable} title="Client's files"
            emptyText="Add the BOQ (Excel) and the specification PDFs." />
          {editable && (
            <Card icon={<Sparkles />} title="Read the files" subtitle="The AI reads every item, its size and finish, and suggests our closest product. A big spec book takes 2–4 minutes.">
              <Button onClick={read} disabled={reading}><FileSearch className="h-4 w-4" /> {reading ? 'Reading… keep this page open' : items.length ? 'Read again' : 'Read the files'}</Button>
              {e.read_at && <p className="mt-2 text-xs text-ms-muted">Last read {when(e.read_at)}</p>}
            </Card>
          )}
        </div>
        {(s.requirements?.length || s.questions?.length || s.scope_note) ? (
          <Card icon={<ListChecks />} title="What the documents ask" subtitle={[s.project?.designer && `Designer: ${s.project.designer}`, s.project?.revision].filter(Boolean).join(' · ') || undefined}>
            {s.scope_note && <p className="mb-3 text-sm">{s.scope_note}</p>}
            {!!s.requirements?.length && <><h4 className="text-xs font-semibold uppercase text-ms-muted">For every item</h4>
              <ul className="mb-3 list-disc pl-5 text-sm">{s.requirements.map((r, i) => <li key={i}>{r}</li>)}</ul></>}
            {!!s.questions?.length && <><h4 className="text-xs font-semibold uppercase text-ms-muted">Ask the client before quoting</h4>
              <ul className="list-disc pl-5 text-sm">{s.questions.map((r, i) => <li key={i}>{r}</li>)}</ul></>}
          </Card>
        ) : <Card title="What the documents ask"><p className="text-sm text-ms-muted">Shown here after the files are read.</p></Card>}
      </div>

      {items.length > 0 && (
        <>
          <div className="mb-4 grid grid-cols-2 gap-3 lg:grid-cols-4">
            <Stat icon={<ListChecks />} label="Items in the quote" value={`${totals.inc} of ${items.length}`} note={`${totals.off} left out`} />
            <Stat icon={<Wallet />} tone="ok" label="Firm price" value={moneyShort(totals.firmValue)} note={`${totals.firm} items`} />
            <Stat icon={<Calculator />} tone="warn" label="Estimate (Costing to confirm)" value={moneyShort(totals.estValue)} note={`${totals.est} items`} />
            <Stat icon={<Calculator />} tone="bad" label="No price yet" value={totals.todo} note="Pick a product, type a price, or send to Costing" />
          </div>
          <div className="mb-3 flex flex-wrap items-center gap-2">
            {([['all', 'All'], ['todo', 'Needs a price'], ['priced', 'Priced'], ['off', 'Left out']] as const).map(([k, l]) => (
              <Button key={k} size="sm" variant={filter === k ? 'primary' : 'ghost'} onClick={() => setFilter(k)}>{l}</Button>
            ))}
            <span className="flex-1" />
            <Button size="sm" variant="ghost" onClick={exportSheet}><Download className="h-3.5 w-3.5" /> Priced list (Excel)</Button>
            {editable && <Button size="sm" variant="ghost" disabled={busy} onClick={() => run('os_penq_ask_costing')}>Send unpriced items to Costing</Button>}
            {editable && <Button size="sm" variant="ghost" disabled={busy} onClick={wholePack}>Send the whole pack to Costing</Button>}
            {editable && <Button size="sm" disabled={busy} onClick={() => { if (window.confirm(`Make one quote with the ${totals.inc} ticked items?`)) run('os_penq_make_quote'); }}>Make the quote</Button>}
          </div>
          <div className="overflow-x-auto rounded-ms border border-ms-line">
            <table className="w-full text-sm">
              <thead className="bg-ms-surface-2 text-left text-xs text-ms-muted">
                <tr><th className="p-2">In</th><th className="p-2">Item</th><th className="p-2">Qty</th><th className="p-2">Size</th><th className="p-2">Our product</th><th className="p-2">Price</th><th className="p-2 text-right">Amount</th><th className="p-2"></th></tr>
              </thead>
              <tbody>
                {shown.map((i) => (
                  <Fragment key={i.id}>
                    <tr className={`border-t border-ms-line/70 align-top ${i.include ? '' : 'opacity-50'}`}>
                      <td className="p-2"><input type="checkbox" disabled={!editable} checked={i.include} onChange={(x) => saveItem(i, { include: x.target.checked })} /></td>
                      <td className="p-2"><div className="font-semibold">{i.item_code && <span className="mr-1 text-ms-muted">{i.item_code}</span>}{i.name}</div>
                        <div className="text-xs text-ms-muted">{[ITEM_KIND[i.kind], i.location, i.page && `spec p.${i.page}`].filter(Boolean).join(' · ')}</div>
                        {i.finish && <div className="text-xs">{i.finish}</div>}</td>
                      <td className="p-2 text-xs">{i.qty} {i.unit || ''}</td>
                      <td className="p-2 text-xs">{i.dims_text || sizeText(i.dims) || '—'}</td>
                      <td className="p-2 text-xs">{i.product_name ? <><div className="font-medium">{i.product_name}</div><div className="text-ms-muted">{sizeText(i.product_dims)}</div></> : <span className="text-ms-muted">—</span>}
                        {i.match_note && <div className="text-ms-muted">{i.match_note}</div>}</td>
                      <td className="p-2 text-xs"><Badge tone={PRICE_STATUS[i.price_status]?.[1]}>{PRICE_STATUS[i.price_status]?.[0]}</Badge>
                        {i.unit_mrp != null && <div className="mt-0.5 font-semibold">{money(i.unit_mrp)}</div>}
                        {i.change_pct ? <div className="text-ms-muted">{i.change_pct > 0 ? '+' : ''}{i.change_pct}% size</div> : null}
                        {i.costing_number && <div className="text-ms-muted">Costing {i.costing_number}</div>}</td>
                      <td className="p-2 text-right text-xs">{i.unit_mrp != null ? money(Math.round(i.unit_mrp * i.qty)) : '—'}</td>
                      <td className="p-2 text-xs">{editable && <button className="text-ms-accent hover:underline" onClick={() => setOpen(open === i.id ? null : i.id)}>{open === i.id ? 'Close' : 'Change'}</button>}</td>
                    </tr>
                    {open === i.id && editable && <tr className="bg-ms-surface-2/50"><td colSpan={8} className="p-3"><ItemEdit it={i} onSave={(p) => saveItem(i, p)} /></td></tr>}
                  </Fragment>
                ))}
              </tbody>
            </table>
          </div>
          <p className="mt-2 text-xs text-ms-muted">Prices include GST, like the catalogue. A new size is priced from its cost sheet once Costing has checked that product&apos;s size rules; until then it is an estimate.</p>
        </>
      )}
    </>
  );
}

function ItemEdit({ it, onSave }: { it: Item; onSave: (p: Record<string, unknown>) => void }) {
  const [qty, setQty] = useState(String(it.qty));
  const [dims, setDims] = useState<Record<string, string>>(Object.fromEntries(SIZE_LABELS.map(([k]) => [k, it.dims?.[k] ? String(it.dims[k]) : ''])));
  const [price, setPrice] = useState('');
  return (
    <div className="space-y-3">
      {it.price_message && <p className="text-xs text-ms-muted">{it.price_message}</p>}
      <div className="grid gap-3 sm:grid-cols-[2fr_1fr_1fr]">
        <Field label={it.product_name ? `Our product: ${it.product_name}` : 'Pick our product'}><ProductPicker onPick={(p) => onSave({ product_id: p.id })} /></Field>
        <Field label="What it is"><Select value={it.kind} onChange={(x) => onSave({ kind: x.target.value })}>
          {Object.entries(ITEM_KIND).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</Select></Field>
        <Field label="Quantity"><div className="flex gap-1"><Input inputMode="decimal" value={qty} onChange={(x) => setQty(x.target.value)} />
          <Button size="sm" variant="ghost" onClick={() => onSave({ qty })}>Save</Button></div></Field>
      </div>
      <div className="flex flex-wrap items-end gap-2">
        {SIZE_LABELS.map(([k, l]) => (
          <Field key={k} label={`${l} (mm)`}><Input className="w-20" inputMode="numeric" value={dims[k]} onChange={(x) => setDims({ ...dims, [k]: x.target.value })} /></Field>
        ))}
        <Button size="sm" variant="ghost" onClick={() => onSave({ dims: Object.fromEntries(Object.entries(dims).filter(([, v]) => Number(v) > 0).map(([k, v]) => [k, Number(v)])) })}>Save size and re-price</Button>
      </div>
      <div className="flex flex-wrap items-end gap-2">
        <Field label="Or type a price (₹ each, incl. GST)" hint="For items we buy in, or when Costing has told you the price"><Input className="w-36" inputMode="numeric" value={price} onChange={(x) => setPrice(x.target.value)} /></Field>
        <Button size="sm" variant="ghost" disabled={!price} onClick={() => onSave({ unit_mrp: price })}>Use this price</Button>
        {it.price_status === 'manual' && <Button size="sm" variant="ghost" onClick={() => onSave({ unit_mrp: '' })}>Back to automatic price</Button>}
      </div>
    </div>
  );
}
