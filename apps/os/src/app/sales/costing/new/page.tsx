'use client';

// Request costing for a custom item: what it is, size, materials, photos from the camera or gallery. Opened from a
// lead or a quote (?lead= / ?quote=) or on its own. The Cost Accountant prices it within 24 h (8 h when urgent).

import Link from 'next/link';
import { useRouter, useSearchParams } from 'next/navigation';
import { Suspense, useEffect, useRef, useState } from 'react';
import { Button, Card, Field, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { uploadAttachment } from '@/lib/files';
import { DIM_FIELDS, MATERIAL_FIELDS } from '@/lib/costing';
import { rpcError, useSalesSettings } from '@/lib/sales';
import { ClientOrderPicker, type ClientPick } from '@/components/sales/ContactExtras';

interface ProductLite { id: string; name: string; code: string | null; legacy_code: string | null; brand_id: string | null }

export default function NewCostingRequestPage() {
  return <Suspense fallback={<p className="text-sm text-ms-muted">Loading…</p>}><NewCostingRequest /></Suspense>;
}

function NewCostingRequest() {
  const params = useSearchParams();
  const router = useRouter();
  const settings = useSalesSettings();
  const leadId = params.get('lead');
  const orderParam = params.get('order');
  const quoteId = params.get('quote');
  const [context, setContext] = useState<{ label: string; brand_id: string | null } | null>(null);
  const [f, setF] = useState({ title: '', qty: '1', brand_id: '', similar_to: '', notes: '', required_by: '', urgent: false, expected_discount_pct: '' });
  const [dims, setDims] = useState<Record<string, string>>({});
  const [mats, setMats] = useState<Record<string, string>>({});
  const [base, setBase] = useState<ProductLite | null>(null);
  const [link, setLink] = useState<ClientPick | null>(null);
  const [pq, setPq] = useState('');
  const [found, setFound] = useState<ProductLite[]>([]);
  const [files, setFiles] = useState<File[]>([]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const input = useRef<HTMLInputElement>(null);

  useEffect(() => {
    (async () => {
      if (quoteId) {
        const { data } = await supabase.from('sales_quote_list').select('number, contact_name, brand_id, discount_pct').eq('id', quoteId).maybeSingle();
        if (data) {
          setContext({ label: `Quote ${data.number} · ${data.contact_name || ''}`, brand_id: data.brand_id });
          setF((x) => ({ ...x, brand_id: data.brand_id || '', expected_discount_pct: data.discount_pct ? String(Math.round(Number(data.discount_pct))) : '' }));
        }
      } else if (orderParam) {
        const { data } = await supabase.from('sales_order_list').select('id, number, contact_name, brand_id').eq('id', orderParam).maybeSingle();
        if (data) { setLink({ kind: 'order', id: data.id, label: data.contact_name || data.number, sub: `Order ${data.number}` }); setF((x) => ({ ...x, brand_id: data.brand_id || '' })); }
      } else if (leadId) {
        const { data } = await supabase.from('sales_lead_list').select('title, contact_name, brand_id').eq('id', leadId).maybeSingle();
        if (data) { setContext({ label: `Lead · ${data.contact_name || data.title}`, brand_id: data.brand_id }); setF((x) => ({ ...x, brand_id: data.brand_id || '' })); }
      }
    })();
  }, [leadId, quoteId, orderParam]);

  useEffect(() => {
    const s = pq.trim().replace(/[%,()]/g, ' ');
    if (s.length < 2) { setFound([]); return; }
    const t = setTimeout(async () => {
      const { data } = await supabase.from('products').select('id, name, code, legacy_code, brand_id').eq('is_catalogue', true).eq('archived', false)
        .or(`name.ilike.%${s}%,code.ilike.%${s}%,legacy_code.ilike.%${s}%`).order('name').limit(8);
      setFound((data as ProductLite[]) || []);
    }, 250);
    return () => clearTimeout(t);
  }, [pq]);

  const submit = async () => {
    setBusy(true); setError('');
    const payload = {
      ...f, lead_id: leadId || null, quote_id: quoteId || null, base_product_id: base?.id || null,
      dims: Object.fromEntries(Object.entries(dims).filter(([, v]) => v.trim())),
      materials: Object.fromEntries(Object.entries(mats).filter(([, v]) => v.trim())),
    };
    const { data, error: e } = await supabase.rpc('os_costing_request_create', { p: payload });
    if (e) { setBusy(false); return setError(rpcError(e)); }
    const id = data as string;
    // The client or order it is for
    if (link) {
      const { error: le } = await supabase.rpc('os_costing_request_link', { p_request: id, p: link.kind === 'order' ? { order_id: link.id } : { lead_id: link.id } });
      if (le) setError(`The request was sent, but linking it failed (${rpcError(le)}).`);
    }
    try {
      for (const file of files) await uploadAttachment('costing_request', id, file);
    } catch (err) {
      setBusy(false);
      setError(`The request was sent, but a photo failed to upload (${rpcError(err as Error)}). Add it again on the request page.`);
      setTimeout(() => router.push(`/sales/costing/${id}`), 2500);
      return;
    }
    router.push(`/sales/costing/${id}?sent=1`);
  };

  return (
    <>
      <div className="mb-2 text-xs text-ms-muted"><Link href="/sales/costing" className="hover:underline">Costing requests</Link></div>
      <PageHeader title="Request costing" subtitle={context ? `For ${context.label}` : 'For a custom item or a change to a catalogue product. You get the MRP back, usually within 24 hours.'} />
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {!context && (
        <Card title="For which client or order?" subtitle="Optional, but it helps Costing see the whole job. Search a client's name or an order number." className="mb-5">
          {link ? (
            <div className="flex h-9 items-center justify-between rounded-ms border border-ms-line px-3 text-sm sm:max-w-md">
              <span className="truncate"><span className="font-semibold">{link.label}</span> <span className="text-ms-muted">· {link.sub}</span></span>
              <button type="button" className="text-xs text-ms-muted hover:text-ms-bad" onClick={() => setLink(null)}>Remove</button>
            </div>
          ) : <div className="sm:max-w-md"><ClientOrderPicker onPick={setLink} /></div>}
        </Card>
      )}
      <div className="grid gap-5 lg:grid-cols-2">
        <Card title="The item">
          <div className="space-y-3">
            <Field label="What is it?"><Input value={f.title} onChange={(e) => setF({ ...f, title: e.target.value })} placeholder="3-seater sofa like Cloud 9, 2.4 m long" /></Field>
            <div className="grid grid-cols-2 gap-3">
              <Field label="Quantity"><Input value={f.qty} inputMode="numeric" onChange={(e) => setF({ ...f, qty: e.target.value.replace(/[^\d.]/g, '') })} /></Field>
              <Field label="Brand">
                <Select value={f.brand_id} onChange={(e) => setF({ ...f, brand_id: e.target.value })}>
                  <option value="">{context ? "Same as the lead / quote" : "Minimal Stroke"}</option>
                  {settings.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
                </Select>
              </Field>
            </div>
            <Field label="Based on a catalogue product (optional)">
              {base ? (
                <div className="flex items-center justify-between rounded-ms border border-ms-line px-2 py-1.5 text-sm">
                  <span>{base.name} <span className="text-xs text-ms-muted">{base.code || base.legacy_code}</span></span>
                  <button className="text-xs text-ms-muted hover:text-ms-bad" onClick={() => setBase(null)}>Remove</button>
                </div>
              ) : (
                <>
                  <Input value={pq} onChange={(e) => setPq(e.target.value)} placeholder="Search the catalogue" />
                  {found.length > 0 && (
                    <ul className="mt-1 rounded-ms border border-ms-line text-sm">
                      {found.map((p) => <li key={p.id}><button className="w-full px-2 py-1.5 text-left hover:bg-ms-surface-2" onClick={() => { setBase(p); setPq(''); }}>{p.name} <span className="text-xs text-ms-muted">{p.code || p.legacy_code}</span></button></li>)}
                    </ul>
                  )}
                </>
              )}
            </Field>
            <Field label="Similar to / what changes"><Input value={f.similar_to} onChange={(e) => setF({ ...f, similar_to: e.target.value })} placeholder="Like Reva 2-seater but deeper seat" /></Field>
            <Field label="Size (inches or mm)">
              <div className="grid grid-cols-3 gap-2 sm:grid-cols-6">
                {DIM_FIELDS.map(([k, l]) => <Input key={k} value={dims[k] || ''} placeholder={l} onChange={(e) => setDims({ ...dims, [k]: e.target.value })} />)}
              </div>
            </Field>
          </div>
        </Card>
        <div className="space-y-5">
          <Card title="Materials">
            <div className="grid gap-3 sm:grid-cols-2">
              {MATERIAL_FIELDS.map(([k, l]) => <Field key={k} label={l}><Input value={mats[k] || ''} onChange={(e) => setMats({ ...mats, [k]: e.target.value })} /></Field>)}
            </div>
          </Card>
          <Card title="Photos, sketches and notes">
            <input ref={input} type="file" accept="image/*,application/pdf" multiple capture={undefined} className="hidden"
              onChange={(e) => { setFiles([...files, ...Array.from(e.target.files || [])]); if (input.current) input.current.value = ''; }} />
            <div className="flex flex-wrap items-center gap-2">
              <Button variant="ghost" onClick={() => input.current?.click()}>Add photos</Button>
              {files.map((file, i) => (
                <span key={i} className="flex items-center gap-1 rounded-ms bg-ms-surface-2 px-2 py-1 text-xs">{file.name}
                  <button className="text-ms-muted hover:text-ms-bad" onClick={() => setFiles(files.filter((_, j) => j !== i))}>✕</button></span>
              ))}
            </div>
            <div className="mt-3 space-y-3">
              <Field label="Notes for costing"><Input value={f.notes} onChange={(e) => setF({ ...f, notes: e.target.value })} placeholder="Customer's budget, finish, anything special" /></Field>
              <div className="grid grid-cols-2 gap-3">
                <Field label="Needed by"><Input type="date" value={f.required_by} onChange={(e) => setF({ ...f, required_by: e.target.value })} /></Field>
                <Field label="Discount you expect to give %"><Input value={f.expected_discount_pct} inputMode="decimal" onChange={(e) => setF({ ...f, expected_discount_pct: e.target.value.replace(/[^\d.]/g, '') })} /></Field>
              </div>
              <label className="flex items-center gap-2 text-sm"><Toggle checked={f.urgent} onChange={(v) => setF({ ...f, urgent: v })} /> Urgent (8-hour target)</label>
            </div>
          </Card>
          <Button variant="accent" disabled={busy || !f.title.trim()} onClick={submit}>{busy ? 'Sending…' : 'Send to costing'}</Button>
        </div>
      </div>
    </>
  );
}
