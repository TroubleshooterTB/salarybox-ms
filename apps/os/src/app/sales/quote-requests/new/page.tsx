'use client';

// Ask a salesperson for a quote (GM, MD, Sales Head): say it once in a voice note and/or fill a short form, so the
// salesperson gets every detail at once. They must tick each point to confirm they understood it before starting.
import Link from 'next/link';
import { useRouter, useSearchParams } from 'next/navigation';
import { Suspense, useEffect, useState } from 'react';
import { Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { Plus, Sparkles, X } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { useSignedUrls } from '@/lib/files';
import { money, rpcError, toLocalInput, useSalesSettings } from '@/lib/sales';
import { type Brief, type BriefItem } from '@/lib/quoteBrief';
import { SIZE_LABEL } from '@/lib/quoteGuard';
import VoiceNote, { type Recording } from '@/components/sales/VoiceNote';

interface Person { id: string; full_name: string; job_title: string | null }
interface Lead { id: string; title: string; contact_name: string | null; city: string | null; brand_id: string | null; segment_code: string | null; owner_id: string | null; owner_name: string | null }
interface Prod { id: string; name: string; code: string | null; legacy_code: string | null; mrp: number | null; image_path: string | null; dims: Record<string, number> | null }
interface Schedule { code: string; name: string }
type Row = BriefItem & { key: string; product?: Prod | null; size: Record<string, string> };

const SIZE_KEYS = ['l', 'w', 'h', 'dia', 'sh', 'bh', 'top_l', 'top_w'];
const blank = (): Row => ({ key: Math.random().toString(36).slice(2), qty: '1', size: {}, finish: '', note: '', name: '' });
const at = (hours: number) => { const d = new Date(Date.now() + hours * 3600e3); return toLocalInput(d); };
const tomorrow11 = () => { const d = new Date(); d.setDate(d.getDate() + 1); d.setHours(11, 0, 0, 0); return toLocalInput(d); };
const today6 = () => { const d = new Date(); d.setHours(18, 0, 0, 0); if (d.getTime() < Date.now() + 3600e3) d.setDate(d.getDate() + 1); return toLocalInput(d); };

export default function Page() { return <Suspense><NewRequest /></Suspense>; }

function NewRequest() {
  const router = useRouter();
  const editId = useSearchParams().get('id');
  const settings = useSalesSettings();
  const [people, setPeople] = useState<Person[]>([]);
  const [schedules, setSchedules] = useState<Schedule[]>([]);
  const [to, setTo] = useState('');
  const [lead, setLead] = useState<Lead | null>(null);
  const [leadQ, setLeadQ] = useState('');
  const [leads, setLeads] = useState<Lead[]>([]);
  const [cust, setCust] = useState({ name: '', phone: '', city: '' });
  const [brand, setBrand] = useState('');
  const [segment, setSegment] = useState('');
  const [rows, setRows] = useState<Row[]>([blank()]);
  const [budget, setBudget] = useState('');
  const [disc, setDisc] = useState('');
  const [sched, setSched] = useState('');
  const [due, setDue] = useState(today6());
  const [delivery, setDelivery] = useState('');
  const [urgent, setUrgent] = useState(false);
  const [notes, setNotes] = useState('');
  const [rec, setRec] = useState<Recording | null>(null);
  const [words, setWords] = useState('');
  const [reading, setReading] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad' | 'warn'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const [allowed, setAllowed] = useState<boolean | null>(null);
  // Recording a request the MD, GM or Sales Head gave in person: who asked, and anyone in sales can make it
  const [opts, setOpts] = useState<{ can_ask: boolean; can_record: boolean; askers: Person[]; makers: Person[] } | null>(null);
  const [forWho, setForWho] = useState('');
  const [me, setMe] = useState('');

  useEffect(() => {
    (async () => {
      const [p, s, ok, u] = await Promise.all([
        supabase.rpc('os_sales_people', { p_module: 'sales.quotes' }),
        supabase.from('payment_schedules').select('code, name').eq('active', true).order('sort'),
        supabase.rpc('os_brief_record_options'),
        supabase.auth.getUser(),
      ]);
      const o = ok.data as typeof opts;
      const uid = u.data.user?.id || '';
      setPeople((p.data as Person[]) || []); setSchedules((s.data as Schedule[]) || []); setOpts(o); setMe(uid);
      setAllowed(!!o && (o.can_ask || o.can_record));
      if (o && !o.can_ask && !editId) { setTo(uid); if (o.askers.length === 1) setForWho(o.askers[0].id); }
      if (editId) {
        const { data } = await supabase.rpc('os_quote_brief_get', { p_id: editId });
        const b = data as Brief | null;
        if (!b) return;
        if (b.recorded_by_name && b.asked_by) setForWho(b.asked_by);
        setTo(b.assigned_to); setCust({ name: b.customer_name || '', phone: b.customer_phone || '', city: b.city || '' });
        setBrand(b.brand_id || ''); setSegment(b.segment_code || ''); setBudget(b.budget ? String(b.budget) : '');
        setDisc(b.max_discount_pct != null ? String(b.max_discount_pct) : ''); setSched(b.payment_schedule || '');
        setDue(b.due_at ? toLocalInput(new Date(b.due_at)) : today6()); setDelivery(b.delivery_by || ''); setUrgent(b.urgent);
        setNotes(b.instructions || ''); setWords(b.transcript || '');
        if (b.lead_id) setLead({ id: b.lead_id, title: b.customer_name || '', contact_name: b.customer_name, city: b.city, brand_id: b.brand_id, segment_code: b.segment_code, owner_id: null, owner_name: null });
        setRows(b.items.length ? b.items.map((it) => ({ ...it, key: Math.random().toString(36).slice(2),
          product: it.product_id ? { id: it.product_id, name: it.product_name || it.name || '', code: it.product_code || null, legacy_code: null, mrp: it.mrp ?? null, image_path: it.image_path || null, dims: (it.catalogue_dims as Record<string, number>) || null } : null,
          size: Object.fromEntries(Object.entries(it.dims || {}).map(([k, v]) => [k, String(v ?? '')])) })) : [blank()]);
      }
    })();
  }, [editId]);

  useEffect(() => {
    const s = leadQ.trim().replace(/[%,()]/g, ' ');
    if (s.length < 2) { setLeads([]); return; }
    const t = setTimeout(async () => {
      const { data } = await supabase.from('sales_lead_list').select('id, title, contact_name, city, brand_id, segment_code, owner_id, owner_name')
        .or(`contact_name.ilike.%${s}%,title.ilike.%${s}%`).is('deleted_at', null).eq('archived', false).order('updated_at', { ascending: false }).limit(8);
      setLeads((data as Lead[]) || []);
    }, 250);
    return () => clearTimeout(t);
  }, [leadQ]);

  const pickLead = (l: Lead) => {
    setLead(l); setLeads([]); setLeadQ('');
    if (l.brand_id) setBrand(l.brand_id);
    if (l.segment_code) setSegment(l.segment_code);
    if (l.owner_id && !to && people.some((p) => p.id === l.owner_id)) setTo(l.owner_id);
  };
  const setRow = (key: string, patch: Partial<Row>) => setRows((rs) => rs.map((r) => (r.key === key ? { ...r, ...patch } : r)));

  // Fill the form from what was said
  const fill = async () => {
    const said = words.trim();
    if (said.length < 5) return setMsg({ tone: 'warn', text: 'Say or type a little more first.' });
    setReading(true); setMsg(null);
    const { data: s } = await supabase.auth.getSession();
    const r = await fetch('/api/os/quote-brief/read', { method: 'POST', headers: { 'content-type': 'application/json', authorization: `Bearer ${s.session?.access_token || ''}` }, body: JSON.stringify({ words: said }) });
    const j = await r.json().catch(() => ({}));
    setReading(false);
    if (!r.ok) return setMsg({ tone: 'warn', text: j.error || 'Could not read that. Please fill the form.' });
    const f = j.fields as { customer_name: string | null; customer_phone: string | null; city: string | null; budget: number | null; max_discount_pct: number | null;
      payment: string | null; delivery_by: string | null; quote_ready: string | null; urgent: boolean | null; instructions: string | null;
      items: { name: string; qty: number | null; sizes: Record<string, number | null> | null; finish: string | null; note: string | null }[] };
    const m = (j.matches || []) as Prod[][];
    if (!lead) setCust((c) => ({ name: f.customer_name || c.name, phone: f.customer_phone || c.phone, city: f.city || c.city }));
    if (f.budget) setBudget(String(f.budget));
    if (f.max_discount_pct != null) setDisc(String(f.max_discount_pct));
    if (f.payment) setSched(f.payment);
    if (f.delivery_by) setDelivery(f.delivery_by);
    if (f.quote_ready) setDue(f.quote_ready === '1h' ? at(1) : f.quote_ready === '2h' ? at(2) : f.quote_ready === 'tomorrow' ? tomorrow11() : today6());
    if (f.urgent) setUrgent(true);
    if (f.instructions) setNotes((n) => (n ? n + '\n' : '') + f.instructions);
    if (f.items.length) {
      setRows(f.items.map((it, i) => ({ key: Math.random().toString(36).slice(2), qty: String(it.qty || 1), name: it.name, finish: it.finish || '', note: it.note || '',
        product: m[i]?.[0] || null, product_id: m[i]?.[0]?.id || null,
        size: Object.fromEntries(Object.entries(it.sizes || {}).filter(([, v]) => v != null).map(([k, v]) => [k, String(v)])) })));
    }
    setMsg({ tone: 'ok', text: 'Filled from what you said. Check each line, especially the products picked from the catalogue.' });
  };

  const send = async () => {
    setBusy(true); setMsg(null);
    const items = rows.filter((r) => r.product || (r.name || '').trim()).map((r) => ({
      product_id: r.product?.id || null, name: r.product?.name || (r.name || '').trim(), qty: r.qty || '1', finish: (r.finish || '').trim() || null, note: (r.note || '').trim() || null,
      dims: Object.fromEntries(Object.entries(r.size).filter(([, v]) => v && v.trim())),
    }));
    const { data, error } = await supabase.rpc('os_quote_brief_save', { p_id: editId, p: {
      on_behalf_of: forWho || null, assigned_to: to, lead_id: lead?.id || null, customer_name: lead ? null : cust.name, customer_phone: lead ? null : cust.phone, city: lead ? lead.city : cust.city,
      brand_id: brand || null, segment_code: segment || null, items, budget: budget || null, max_discount_pct: disc === '' ? null : disc,
      payment_schedule: sched || null, delivery_by: delivery || null, due_at: due ? new Date(due).toISOString() : null, urgent,
      instructions: notes, transcript: words || null } });
    if (error) { setBusy(false); return setMsg({ tone: 'bad', text: rpcError(error) }); }
    const id = data as string;
    if (rec) {
      const { data: s } = await supabase.auth.getSession();
      const fd = new FormData(); fd.append('id', id); fd.append('seconds', String(rec.seconds)); fd.append('file', rec.blob, 'voice');
      const r = await fetch('/api/os/quote-brief/voice', { method: 'POST', headers: { authorization: `Bearer ${s.session?.access_token || ''}` }, body: fd });
      if (!r.ok) { const j = await r.json().catch(() => ({})); setBusy(false); setMsg({ tone: 'warn', text: `Request sent, but the voice note was not kept: ${j.error || 'try again from the request page'}` }); return router.push(`/sales/quote-requests/${id}`); }
    }
    router.push(`/sales/quote-requests/${id}?sent=1`);
  };

  if (allowed === false) return <><PageHeader title="Ask for a quote" /><Notice tone="warn">Only the sales team, GM, MD and Sales Head can record quote requests.</Notice></>;
  const recording = !!forWho || (!!opts && !opts.can_ask);
  const makers = recording ? (opts?.makers || []) : people;
  const toName = makers.find((p) => p.id === to)?.full_name;
  const forName = opts?.askers.find((p) => p.id === forWho)?.full_name;

  return (
    <>
      <PageHeader title={editId ? 'Change the quote request' : recording ? 'Note a quote request' : 'Ask for a quote'}
        subtitle={recording
          ? 'The MD, GM or Sales Head asked you in person? Note it here while it is fresh: say it back in a voice note and fill the form. They are told, so they can check it is right.'
          : 'Say it once, fully. The salesperson hears your voice note, ticks every point to show they understood, and the quote starts with all of it filled in.'} />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="grid grid-cols-[minmax(0,1fr)] gap-5 xl:grid-cols-[minmax(0,1fr)_340px]">
        <div className="space-y-4">
          {opts?.can_record && (
            <Card title="Who asked for this quote?" subtitle={opts.can_ask ? 'Leave it as you, or note it for the MD, GM or Sales Head who asked in person.' : 'The person who asked you in person. They are told and can check it.'}>
              <Select value={forWho} onChange={(e) => { setForWho(e.target.value); if (e.target.value && !to) setTo(me); }}>
                {opts.can_ask ? <option value="">Me</option> : <option value="">Choose who asked…</option>}
                {opts.askers.map((p) => <option key={p.id} value={p.id}>{p.full_name}{p.job_title ? ` · ${p.job_title}` : ''}</option>)}
              </Select>
            </Card>
          )}
          <Card title="1. Say it" subtitle="Customer, items, sizes, finishes, discount, payment, when you need it. Any language.">
            <VoiceNote value={rec} onChange={(r) => { setRec(r); if (r?.words) setWords(r.words); }} />
            <div className="mt-3" /><Field label="What you said (correct it if needed)">
              <textarea rows={3} value={words} onChange={(e) => setWords(e.target.value)} className="w-full rounded-ms border border-ms-line bg-ms-surface p-2 text-sm"
                placeholder="Or type it here, e.g. “Kulkarni, Baner terrace. 1 Okinawa table 1000 by 750, teak polish. 4 planters 600 square. Max 12% off, 50% advance. Need it by 6 pm.”" />
            </Field>
            <div className="mt-2 flex flex-wrap items-center gap-2">
              <Button size="sm" variant="accent" disabled={reading || words.trim().length < 5} onClick={fill}><Sparkles className="h-4 w-4" /> {reading ? 'Reading…' : 'Fill the form from this'}</Button>
              <span className="text-xs text-ms-muted">You check everything before sending.</span>
            </div>
          </Card>

          <Card title="2. Customer">
            {lead ? (
              <div className="flex items-center justify-between rounded-ms bg-ms-surface-2 p-3 text-sm">
                <span><b>{lead.contact_name || lead.title}</b>{lead.city ? ` · ${lead.city}` : ''}{lead.owner_name ? <span className="text-ms-muted"> · enquiry of {lead.owner_name}</span> : null}</span>
                <button onClick={() => setLead(null)} className="text-ms-muted hover:text-ms-bad"><X className="h-4 w-4" /></button>
              </div>
            ) : (
              <>
                <Input placeholder="Find the enquiry: customer name…" value={leadQ} onChange={(e) => setLeadQ(e.target.value)} />
                {leads.length > 0 && (
                  <ul className="mt-1 divide-y divide-ms-line rounded-ms border border-ms-line">
                    {leads.map((l) => (
                      <li key={l.id}><button className="w-full px-3 py-2 text-left text-sm hover:bg-ms-surface-2" onClick={() => pickLead(l)}>
                        <b>{l.contact_name || l.title}</b> <span className="text-ms-muted">{l.city || ''} · {l.owner_name || ''}</span></button></li>
                    ))}
                  </ul>
                )}
                <p className="my-2 text-xs text-ms-muted">New customer? Type the details; the enquiry is made when the quote starts.</p>
                <div className="grid gap-2 sm:grid-cols-3">
                  <Input placeholder="Customer name" value={cust.name} onChange={(e) => setCust({ ...cust, name: e.target.value })} />
                  <Input placeholder="Mobile (optional)" inputMode="tel" value={cust.phone} onChange={(e) => setCust({ ...cust, phone: e.target.value })} />
                  <Input placeholder="City or area" value={cust.city} onChange={(e) => setCust({ ...cust, city: e.target.value })} />
                </div>
              </>
            )}
            <div className="mt-3 grid gap-2 sm:grid-cols-2">
              <Select value={brand} onChange={(e) => setBrand(e.target.value)}>
                <option value="">Brand…</option>{settings.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
              </Select>
              <Select value={segment} onChange={(e) => setSegment(e.target.value)}>
                <option value="">Customer type…</option>{settings.segments.map((s) => <option key={s.code} value={s.code}>{s.name}</option>)}
              </Select>
            </div>
          </Card>

          <Card title="3. Items" subtitle="Pick from the catalogue, or type a custom item. Sizes in mm; leave empty for the catalogue size.">
            <div className="space-y-3">
              {rows.map((r, i) => <ItemRow key={r.key} n={i + 1} r={r} onChange={(p) => setRow(r.key, p)} onRemove={rows.length > 1 ? () => setRows(rows.filter((x) => x.key !== r.key)) : undefined} />)}
            </div>
            <Button size="sm" variant="ghost" className="mt-3" onClick={() => setRows([...rows, blank()])}><Plus className="h-4 w-4" /> Another item</Button>
          </Card>
        </div>

        <div className="space-y-4">
          <Card title="4. Who makes it">
            <Select value={to} onChange={(e) => setTo(e.target.value)}>
              <option value="">Choose the salesperson…</option>
              {makers.map((p) => <option key={p.id} value={p.id}>{p.id === me ? 'Me' : p.full_name}{p.job_title ? ` · ${p.job_title}` : ''}</option>)}
            </Select>
            <p className="mt-3 text-xs font-semibold uppercase tracking-wide text-ms-muted">Quote needed by</p>
            <div className="mt-1 flex flex-wrap gap-1.5">
              {[['In 1 hour', at(1)], ['In 2 hours', at(2)], ['Today 6 pm', today6()], ['Tomorrow 11 am', tomorrow11()]].map(([l, v]) => (
                <button key={l} onClick={() => setDue(v)} className={`rounded-full border px-3 py-1 text-xs ${due === v ? 'border-ms-accent bg-ms-accent-soft font-semibold text-ms-accent' : 'border-ms-line'}`}>{l}</button>
              ))}
            </div>
            <Input type="datetime-local" className="mt-2" value={due} onChange={(e) => setDue(e.target.value)} />
            <label className="mt-2 flex items-center gap-2 text-sm"><input type="checkbox" checked={urgent} onChange={(e) => setUrgent(e.target.checked)} /> Urgent</label>
          </Card>
          <Card title="5. Price and terms">
            <div className="grid grid-cols-2 gap-2">
              <Field label="Budget (₹)"><Input inputMode="numeric" value={budget} onChange={(e) => setBudget(e.target.value.replace(/[^\d]/g, ''))} placeholder="Optional" /></Field>
              <Field label="Most discount (%)"><Input inputMode="decimal" value={disc} onChange={(e) => setDisc(e.target.value.replace(/[^\d.]/g, ''))} placeholder="e.g. 10" /></Field>
            </div>
            {budget && <p className="mt-1 text-xs text-ms-muted">{money(Number(budget))}</p>}
            <p className="mt-3 text-xs font-semibold uppercase tracking-wide text-ms-muted">Payment terms</p>
            <div className="mt-1 space-y-1">
              {schedules.map((s) => (
                <label key={s.code} className="flex items-center gap-2 text-sm"><input type="radio" checked={sched === s.code} onChange={() => setSched(s.code)} /> {s.name}</label>
              ))}
              <label className="flex items-center gap-2 text-sm text-ms-muted"><input type="radio" checked={!sched} onChange={() => setSched('')} /> Usual for the customer type</label>
            </div>
            <div className="mt-3" /><Field label="Customer wants delivery by"><Input type="date" value={delivery} onChange={(e) => setDelivery(e.target.value)} /></Field>
          </Card>
          <Card title="6. Anything else">
            <textarea rows={4} value={notes} onChange={(e) => setNotes(e.target.value)} className="w-full rounded-ms border border-ms-line bg-ms-surface p-2 text-sm"
              placeholder="One point per line: what to show, what not to promise, who to call…" />
          </Card>
          <Button className="w-full" disabled={busy || !to} onClick={send}>{busy ? 'Sending…' : `Send to ${toName || 'the salesperson'}`}</Button>
          <Link href="/sales/quote-requests" className="block text-center text-sm text-ms-muted hover:underline">Cancel</Link>
        </div>
      </div>
    </>
  );
}

function ItemRow({ n, r, onChange, onRemove }: { n: number; r: Row; onChange: (p: Partial<Row>) => void; onRemove?: () => void }) {
  const [q, setQ] = useState('');
  const [found, setFound] = useState<Prod[]>([]);
  const urls = useSignedUrls('os-catalogue', [r.product?.image_path, ...found.map((f) => f.image_path)]);
  const [more, setMore] = useState(false);
  useEffect(() => {
    const s = q.trim().replace(/[%,()]/g, ' ');
    if (s.length < 2) { setFound([]); return; }
    const t = setTimeout(async () => {
      const { data } = await supabase.from('products').select('id, name, code, legacy_code, mrp, image_path, dims')
        .or(`name.ilike.%${s}%,code.ilike.%${s}%,legacy_code.ilike.%${s}%`).eq('is_catalogue', true).eq('archived', false).order('use_count', { ascending: false }).limit(8);
      setFound((data as Prod[]) || []);
    }, 250);
    return () => clearTimeout(t);
  }, [q]);
  const cat = r.product?.dims || {};
  const keys = ['l', 'w', 'h', ...(more || ['dia', 'sh', 'bh', 'top_l', 'top_w'].some((k) => r.size[k] || cat[k]) ? ['dia', 'sh', 'bh', 'top_l', 'top_w'] : [])];
  return (
    <div className="rounded-ms border border-ms-line p-3">
      <div className="flex items-start gap-3">
        <span className="mt-2 text-xs font-bold text-ms-muted">{n}</span>
        <div className="min-w-0 flex-1 space-y-2">
          {r.product ? (
            <div className="flex items-center gap-2">
              <span className="h-10 w-10 shrink-0 overflow-hidden rounded-ms border border-ms-line bg-ms-surface-2">
                {r.product.image_path && urls[r.product.image_path] && <img src={urls[r.product.image_path]} alt="" className="h-full w-full object-cover" />}</span>
              <span className="min-w-0 flex-1 text-sm"><b>{r.product.name}</b> <span className="text-ms-muted">{r.product.code || r.product.legacy_code || ''} · {money(r.product.mrp)}</span>
                {r.name && r.name.toLowerCase() !== r.product.name.toLowerCase() && <span className="block text-xs text-ms-warn">You said “{r.name}”. Is this the right product?</span>}</span>
              <button className="text-xs text-ms-accent hover:underline" onClick={() => onChange({ product: null, product_id: null })}>Change</button>
            </div>
          ) : (
            <>
              <Input placeholder="Product name or code, or type a custom item" value={q || r.name || ''} onChange={(e) => { setQ(e.target.value); onChange({ name: e.target.value }); }} />
              {found.length > 0 && (
                <ul className="divide-y divide-ms-line rounded-ms border border-ms-line">
                  {found.map((p) => (
                    <li key={p.id}><button className="flex w-full items-center gap-2 px-2 py-1.5 text-left text-sm hover:bg-ms-surface-2" onClick={() => { onChange({ product: p, product_id: p.id }); setQ(''); setFound([]); }}>
                      <span className="h-8 w-8 shrink-0 overflow-hidden rounded border border-ms-line bg-ms-surface-2">{p.image_path && urls[p.image_path] && <img src={urls[p.image_path]} alt="" className="h-full w-full object-cover" />}</span>
                      <span className="flex-1 truncate"><b>{p.name}</b> <span className="text-ms-muted">{p.code || p.legacy_code || ''}</span></span><span>{money(p.mrp)}</span></button></li>
                  ))}
                </ul>
              )}
              {(r.name || '').trim() && !found.length && <p className="text-xs text-ms-muted">Custom item. Costing will price it.</p>}
            </>
          )}
          <div className="grid grid-cols-3 gap-2 sm:grid-cols-6">
            <label className="text-[11px] text-ms-muted">Qty<Input inputMode="numeric" value={String(r.qty ?? '')} onChange={(e) => onChange({ qty: e.target.value.replace(/[^\d]/g, '') })} /></label>
            {keys.map((k) => (
              <label key={k} className="text-[11px] text-ms-muted">{SIZE_LABEL[k] || k}
                <Input inputMode="numeric" placeholder={cat[k] ? String(cat[k]) : ''} value={r.size[k] || ''} onChange={(e) => onChange({ size: { ...r.size, [k]: e.target.value.replace(/[^\d.]/g, '') } })} />
              </label>
            ))}
          </div>
          {!more && keys.length === 3 && <button className="text-xs text-ms-accent hover:underline" onClick={() => setMore(true)}>+ Round, seat or top sizes</button>}
          <div className="grid gap-2 sm:grid-cols-2">
            <Input placeholder="Finish: fabric, colour, wood, rope…" value={r.finish || ''} onChange={(e) => onChange({ finish: e.target.value })} />
            <Input placeholder="Other change (no sizes here)" value={r.note || ''} onChange={(e) => onChange({ note: e.target.value })} />
          </div>
        </div>
        {onRemove && <button onClick={onRemove} className="mt-2 text-ms-muted hover:text-ms-bad"><X className="h-4 w-4" /></button>}
      </div>
    </div>
  );
}
