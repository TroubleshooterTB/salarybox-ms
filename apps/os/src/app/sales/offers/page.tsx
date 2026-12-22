'use client';

// Offers: campaign discounts (anyone may give them while they run, once the GM approves), quantity discounts,
// sets of products to add to a quote in one step, and festive "order by" dates for sales and customers.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError, useSalesSettings } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { CAMPAIGN_STATUS } from '@/lib/salesTools';
import { ProductPicker, type PickedProduct } from '@/components/sales/Pickers';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';

interface Campaign { id: string; name: string; brand_names: string | null; discount_pct: number; starts_on: string; ends_on: string; status: string; running: boolean; created_by_name: string | null; note: string | null }
interface Break { id: string; brand_name: string | null; category_name: string | null; product_name: string | null; min_qty: number; discount_pct: number; active: boolean }
interface Bundle { id: string; name: string; brand_name: string | null; bundle_price: number | null; total_mrp: number | null; active: boolean; items: { product_id: string; name: string; qty: number; mrp: number }[] }
interface Festive { id: string; name: string; deliver_by: string; brand_name: string; order_by: string; days_left: number }

type Tab = 'campaigns' | 'qty' | 'sets' | 'festive';

export default function OffersPage() {
  const access = useWorkspaceAccess();
  const settings = useSalesSettings();
  const [tab, setTab] = useState<Tab>('campaigns');
  const [camps, setCamps] = useState<Campaign[]>([]);
  const [breaks, setBreaks] = useState<Break[]>([]);
  const [sets, setSets] = useState<Bundle[]>([]);
  const [fest, setFest] = useState<Festive[]>([]);
  const [cats, setCats] = useState<{ id: string; name: string }[]>([]);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const isGm = access.can('sales.quotes', 'approve');

  const load = useCallback(async () => {
    const [c, b, s, f] = await Promise.all([
      supabase.from('campaign_list').select('*').order('starts_on', { ascending: false }).limit(100),
      supabase.from('volume_break_list').select('*').order('created_at', { ascending: false }),
      supabase.from('bundle_list').select('*').order('name'),
      supabase.from('festive_cutoff_list').select('*').order('order_by'),
    ]);
    setCamps((c.data as Campaign[]) || []); setBreaks((b.data as Break[]) || []); setSets((s.data as Bundle[]) || []); setFest((f.data as Festive[]) || []);
  }, []);
  useEffect(() => { load(); supabase.from('product_categories').select('id, name').eq('is_active', true).order('name').then(({ data }) => setCats(data || [])); }, [load]);
  const run = async (fn: () => PromiseLike<{ error: { message?: string } | null }>, ok: string) => {
    setMsg(null);
    const { error } = await fn();
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok }); load(); }
  };

  return (
    <>
      <PageHeader title="Offers" subtitle="Campaign and quantity discounts that need no approval while they apply, sets of products, and festive order-by dates." />
      <div className="mb-4 flex flex-wrap gap-2">
        {([['campaigns', 'Campaigns'], ['qty', 'Quantity discounts'], ['sets', 'Sets'], ['festive', 'Festive dates']] as [Tab, string][]).map(([k, l]) => (
          <Button key={k} size="sm" variant={tab === k ? 'primary' : 'ghost'} onClick={() => setTab(k)}>{l}</Button>
        ))}
      </div>
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}

      {tab === 'campaigns' && (
        <>
          <CampaignForm brands={settings.brands} onSave={(p) => run(() => supabase.rpc('os_campaign_save', { p }), 'Campaign saved.')} />
          <Card title="Campaigns" className="mt-4">
            {camps.length === 0 ? <p className="text-sm text-ms-muted">No campaigns yet.</p> : (
              <Table head={['Campaign', 'Brands', 'Discount', 'Dates', 'Status', '']}>
                {camps.map((c) => (
                  <tr key={c.id}>
                    <td><p className="font-medium">{c.name}</p>{c.note && <p className="text-xs text-ms-muted">{c.note}</p>}</td>
                    <td>{c.brand_names || 'All brands'}</td>
                    <td>{Number(c.discount_pct)}%</td>
                    <td>{shortDate(c.starts_on)} – {shortDate(c.ends_on)}</td>
                    <td>{c.running ? <Badge tone="ok">Running</Badge> : <Badge tone={CAMPAIGN_STATUS[c.status]?.tone || 'neutral'}>{CAMPAIGN_STATUS[c.status]?.label || c.status}</Badge>}</td>
                    <td className="whitespace-nowrap">
                      {isGm && c.status === 'to_approve' && <>
                        <Button size="sm" onClick={() => run(() => supabase.rpc('os_campaign_decide', { p_id: c.id, p_status: 'approved' }), 'Approved.')}>Approve</Button>{' '}
                        <Button size="sm" variant="ghost" onClick={() => run(() => supabase.rpc('os_campaign_decide', { p_id: c.id, p_status: 'declined' }), 'Declined.')}>Decline</Button>
                      </>}
                      {isGm && c.status === 'approved' && <Button size="sm" variant="ghost" onClick={() => run(() => supabase.rpc('os_campaign_decide', { p_id: c.id, p_status: 'stopped' }), 'Stopped.')}>Stop</Button>}
                    </td>
                  </tr>
                ))}
              </Table>
            )}
            <p className="mt-2 text-xs text-ms-muted">Campaigns do not add up: a line can carry the higher of the campaign discount and the person&apos;s own limit.</p>
          </Card>
        </>
      )}

      {tab === 'qty' && (
        <>
          <BreakForm brands={settings.brands} cats={cats} onSave={(p) => run(() => supabase.rpc('os_volume_break_save', { p }), 'Quantity discount saved.')} />
          <Card title="Quantity discounts" className="mt-4">
            {breaks.length === 0 ? <p className="text-sm text-ms-muted">None yet.</p> : (
              <Table head={['Applies to', 'From', 'Discount', '']}>
                {breaks.map((b) => (
                  <tr key={b.id}>
                    <td>{b.product_name || b.category_name || b.brand_name}</td>
                    <td>{Number(b.min_qty)} pieces</td>
                    <td>{Number(b.discount_pct)}%</td>
                    <td>{b.active ? <Button size="sm" variant="ghost" onClick={() => run(() => supabase.rpc('os_volume_break_save', { p: { id: b.id, min_qty: b.min_qty, discount_pct: b.discount_pct, active: false } }), 'Switched off.')}>Switch off</Button> : <Badge>Off</Badge>}</td>
                  </tr>
                ))}
              </Table>
            )}
          </Card>
        </>
      )}

      {tab === 'sets' && (
        <>
          <SetForm brands={settings.brands} onSave={(p) => run(() => supabase.rpc('os_bundle_save', { p }), 'Set saved.')} />
          <div className="mt-4 grid gap-3 sm:grid-cols-2">
            {sets.map((s) => (
              <Card key={s.id} title={s.name}>
                <p className="text-xs text-ms-muted">{s.brand_name}</p>
                <ul className="my-2 text-sm">{s.items.map((i) => <li key={i.product_id}>{i.qty} × {i.name} <span className="text-ms-muted">{money(i.mrp)}</span></li>)}</ul>
                <p className="text-sm">MRP {money(s.total_mrp || 0)}{s.bundle_price ? <> · set price <b>{money(s.bundle_price)}</b> ({Math.round((1 - Number(s.bundle_price) / Number(s.total_mrp || 1)) * 100)}% off)</> : null}</p>
              </Card>
            ))}
          </div>
        </>
      )}

      {tab === 'festive' && (
        <>
          <FestiveForm brands={settings.brands} onSave={(p) => run(() => supabase.rpc('os_festive_save', { p }), 'Saved.')} />
          <Card title="Order by" className="mt-4">
            {fest.length === 0 ? <p className="text-sm text-ms-muted">No festive dates set.</p> : (
              <Table head={['Festival', 'Brand', 'Deliver by', 'Order by', '']}>
                {fest.map((f) => (
                  <tr key={f.id + f.brand_name}>
                    <td>{f.name}</td><td>{f.brand_name}</td><td>{shortDate(f.deliver_by)}</td><td className="font-semibold">{shortDate(f.order_by)}</td>
                    <td>{f.days_left < 0 ? <Badge tone="bad">Passed</Badge> : f.days_left <= 14 ? <Badge tone="warn">{f.days_left} days left</Badge> : <Badge>{f.days_left} days left</Badge>}</td>
                  </tr>
                ))}
              </Table>
            )}
            <p className="mt-2 text-xs text-ms-muted">Order by = deliver by minus the brand&apos;s usual days from order to delivery (in settings).</p>
          </Card>
        </>
      )}
    </>
  );
}

type Save = (p: Record<string, unknown>) => void;
const today = () => new Date().toISOString().slice(0, 10);

function BrandChecks({ brands, value, onChange }: { brands: { id: string; name: string }[]; value: string[]; onChange: (v: string[]) => void }) {
  return (
    <div className="flex flex-wrap gap-3 text-sm">
      {brands.map((b) => (
        <label key={b.id} className="flex items-center gap-1">
          <input type="checkbox" checked={value.includes(b.id)} onChange={(e) => onChange(e.target.checked ? [...value, b.id] : value.filter((x) => x !== b.id))} />{b.name}
        </label>
      ))}
      <span className="text-xs text-ms-muted">(none ticked = all brands)</span>
    </div>
  );
}

function CampaignForm({ brands, onSave }: { brands: { id: string; name: string }[]; onSave: Save }) {
  const [f, setF] = useState({ name: '', discount_pct: '', starts_on: today(), ends_on: today(), note: '', brand_ids: [] as string[] });
  return (
    <Card title="New campaign">
      <div className="grid gap-3 sm:grid-cols-4">
        <Field label="Name"><Input value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} placeholder="Monsoon offer" /></Field>
        <Field label="Discount %"><Input type="number" value={f.discount_pct} onChange={(e) => setF({ ...f, discount_pct: e.target.value })} /></Field>
        <Field label="From"><Input type="date" value={f.starts_on} onChange={(e) => setF({ ...f, starts_on: e.target.value })} /></Field>
        <Field label="To"><Input type="date" value={f.ends_on} onChange={(e) => setF({ ...f, ends_on: e.target.value })} /></Field>
      </div>
      <div className="mt-3"><BrandChecks brands={brands} value={f.brand_ids} onChange={(v) => setF({ ...f, brand_ids: v })} /></div>
      <div className="mt-3 grid gap-3 sm:grid-cols-[1fr_auto]">
        <Input value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} placeholder="Note (optional)" />
        <Button onClick={() => onSave({ ...f, discount_pct: Number(f.discount_pct) })}>Save</Button>
      </div>
      <p className="mt-2 text-xs text-ms-muted">A campaign made by the Sales Head or digital marketer waits for the GM before it counts.</p>
    </Card>
  );
}

function BreakForm({ brands, cats, onSave }: { brands: { id: string; name: string }[]; cats: { id: string; name: string }[]; onSave: Save }) {
  const [f, setF] = useState({ brand_id: '', category_id: '', product: null as PickedProduct | null, min_qty: '10', discount_pct: '' });
  return (
    <Card title="New quantity discount">
      <div className="grid gap-3 sm:grid-cols-3">
        <Field label="Product">{f.product ? <p className="py-2 text-sm">{f.product.name} <button onClick={() => setF({ ...f, product: null })}>✕</button></p> : <ProductPicker onPick={(p) => setF({ ...f, product: p })} />}</Field>
        <Field label="Or a category"><Select value={f.category_id} onChange={(e) => setF({ ...f, category_id: e.target.value })}><option value="">—</option>{cats.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</Select></Field>
        <Field label="Or a brand"><Select value={f.brand_id} onChange={(e) => setF({ ...f, brand_id: e.target.value })}><option value="">—</option>{brands.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</Select></Field>
        <Field label="From pieces"><Input type="number" value={f.min_qty} onChange={(e) => setF({ ...f, min_qty: e.target.value })} /></Field>
        <Field label="Discount %"><Input type="number" value={f.discount_pct} onChange={(e) => setF({ ...f, discount_pct: e.target.value })} /></Field>
        <div className="flex items-end"><Button onClick={() => onSave({ product_id: f.product?.id || null, category_id: f.category_id || null, brand_id: f.brand_id || null, min_qty: Number(f.min_qty), discount_pct: Number(f.discount_pct) })}>Save</Button></div>
      </div>
    </Card>
  );
}

function SetForm({ brands, onSave }: { brands: { id: string; name: string }[]; onSave: Save }) {
  const [f, setF] = useState({ name: '', brand_id: '', bundle_price: '', description: '' });
  const [items, setItems] = useState<{ p: PickedProduct; qty: number }[]>([]);
  const mrp = items.reduce((s, i) => s + Number(i.p.mrp) * i.qty, 0);
  return (
    <Card title="New set">
      <div className="grid gap-3 sm:grid-cols-3">
        <Field label="Name"><Input value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} placeholder="Balcony set" /></Field>
        <Field label="Brand"><Select value={f.brand_id} onChange={(e) => setF({ ...f, brand_id: e.target.value })}><option value="">—</option>{brands.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</Select></Field>
        <Field label="Set price incl. GST (optional)" hint={mrp ? `MRP of the items: ${money(mrp)}` : undefined}><Input type="number" value={f.bundle_price} onChange={(e) => setF({ ...f, bundle_price: e.target.value })} /></Field>
      </div>
      <div className="mt-3"><ProductPicker onPick={(p) => setItems((l) => l.some((x) => x.p.id === p.id) ? l : [...l, { p, qty: 1 }])} placeholder="Add a product to the set" /></div>
      <ul className="mt-2 space-y-1 text-sm">
        {items.map((i) => (
          <li key={i.p.id} className="flex items-center gap-2">
            <Input type="number" className="w-20" value={i.qty} onChange={(e) => setItems((l) => l.map((x) => x.p.id === i.p.id ? { ...x, qty: Number(e.target.value) || 1 } : x))} />
            × {i.p.name} <span className="text-ms-muted">{money(i.p.mrp)}</span>
            <button className="text-ms-muted" onClick={() => setItems((l) => l.filter((x) => x.p.id !== i.p.id))}>✕</button>
          </li>
        ))}
      </ul>
      <Button className="mt-3" onClick={() => onSave({ ...f, brand_id: f.brand_id || null, items: items.map((i) => ({ product_id: i.p.id, qty: i.qty })) })}>Save set</Button>
      <p className="mt-2 text-xs text-ms-muted">The set price becomes a discount on each line, checked against the discount limits like any other.</p>
    </Card>
  );
}

function FestiveForm({ brands, onSave }: { brands: { id: string; name: string }[]; onSave: Save }) {
  const [f, setF] = useState({ name: '', deliver_by: '', brand_ids: [] as string[] });
  return (
    <Card title="New festive date">
      <div className="grid gap-3 sm:grid-cols-[1fr_200px_auto]">
        <Field label="Festival or season"><Input value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} placeholder="Diwali 2027" /></Field>
        <Field label="Deliver by"><Input type="date" value={f.deliver_by} onChange={(e) => setF({ ...f, deliver_by: e.target.value })} /></Field>
        <div className="flex items-end"><Button onClick={() => onSave(f)}>Save</Button></div>
      </div>
      <div className="mt-3"><BrandChecks brands={brands} value={f.brand_ids} onChange={(v) => setF({ ...f, brand_ids: v })} /></div>
    </Card>
  );
}
