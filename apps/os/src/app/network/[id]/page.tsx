'use client';

// One partner: details and onboarding status, brands with discount and target, credit and incentive terms,
// territory pincodes, logins with their discount limits, the account statement and their orders.
import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat, Table } from '@ms/ui/components';
import { AlertTriangle, CreditCard, PiggyBank, Receipt, Settings2, Wallet } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import ProductStrip from '@/components/orders/ProductStrip';
import { useLinePhotos } from '@/components/orders/useLinePhotos';
import { money, moneyShort, rpcError, useSalesSettings } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import {
  LEDGER_LABEL, ORDER_STATUS, STATUS, STATUS_FLOW, TYPE_LABEL, orderProgress,
  type Exposure, type PartnerOrderRow, type PartnerRow, type PartnerStatus,
} from '@/lib/partners';

interface StatementRow { date: string; kind: string; ref: string | null; description: string; amount: number; due_date: string | null }
interface Statement { opening: number; rows: StatementRow[]; exposure: Exposure }

export default function PartnerPage() {
  const { id } = useParams<{ id: string }>();
  const access = useWorkspaceAccess();
  const canEdit = access.can('partners', 'edit') || access.can('partners', 'create');
  const [p, setP] = useState<PartnerRow | null>(null);
  const [loaded, setLoaded] = useState(false);
  const [top, setTop] = useState(false);
  const [orders, setOrders] = useState<PartnerOrderRow[]>([]);
  const photos = useLinePhotos('partner_orders', orders.map((o) => o.id));
  const [stmt, setStmt] = useState<Statement | null>(null);

  const load = useCallback(async () => {
    const [a, o, s] = await Promise.all([
      supabase.from('partner_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('partner_order_list').select('*').eq('partner_id', id).order('created_at', { ascending: false }).limit(50),
      supabase.rpc('os_partner_statement', { p_partner: id }),
    ]);
    setP(a.data as PartnerRow | null); setOrders((o.data as PartnerOrderRow[]) || []);
    setStmt(s.error ? null : (s.data as Statement)); setLoaded(true);
  }, [id]);
  useEffect(() => { load(); supabase.rpc('os_is_top_exec').then(({ data }) => setTop(data === true)); }, [load]);

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!p) return <Card><p className="text-sm text-ms-muted">Partner not found, or you cannot see it.</p></Card>;
  const ex = stmt?.exposure;
  return (
    <>
      <PageHeader title={p.name}
        subtitle={`${TYPE_LABEL[p.partner_type]}${p.city ? ` · ${p.city}` : ''}${p.parent_name ? ` · under ${p.parent_name}` : ''}`}
        actions={<Badge tone={STATUS[p.status].tone}>{STATUS[p.status].label}</Badge>} />
      {p.status_note && <div className="mb-4"><Notice tone={p.status === 'suspended' ? 'bad' : 'neutral'}>{p.status_note}</Notice></div>}
      {ex && p.partner_type !== 'architect' && (
        <div className="mb-4 grid grid-cols-2 gap-3 sm:grid-cols-5">
          <Stat label="Balance due" icon={<Wallet />} tone="accent" value={moneyShort(ex.balance)} note={ex.balance < 0 ? 'we owe them' : undefined} />
          <Stat label="Overdue" icon={<AlertTriangle />} tone={ex.overdue > 0 ? 'bad' : 'ok'} value={moneyShort(ex.overdue)} />
          <Stat icon={<Receipt />} label="Orders not yet billed" value={moneyShort(ex.open_orders)} />
          <Stat icon={<CreditCard />} label="Credit left" value={ex.limit > 0 ? moneyShort(ex.available) : '—'} note={ex.limit > 0 ? `of ${moneyShort(ex.limit)}` : 'pays before dispatch'} />
          <Stat icon={<PiggyBank />} label="Security deposit" value={moneyShort(ex.deposit)} />
        </div>
      )}
      {p.partner_type !== 'architect' && (
        <Card title="Orders" className="mb-5">
          {orders.length === 0 ? <p className="text-sm text-ms-muted">No orders yet.</p> : (
            <Table head={['Order', 'Placed', 'Status', 'Where it is', 'Value']}>
              {orders.map((o) => (
                <tr key={o.id} className="border-t border-ms-line">
                  <td className="py-2 pr-3"><Link className="underline" href={`/network/orders/${o.id}`}>{o.number || 'Draft'}</Link>
                    {o.order_number && <div className="text-xs text-ms-muted">{o.order_number}</div>}<ProductStrip lines={photos[o.id]} max={4} /></td>
                  <td className="py-2 pr-3 text-xs">{shortDate(o.submitted_at || o.created_at)}</td>
                  <td className="py-2 pr-3"><Badge tone={ORDER_STATUS[o.status].tone}>{ORDER_STATUS[o.status].label}</Badge></td>
                  <td className="py-2 pr-3 text-xs">{o.order_status ? orderProgress(o.order_status) : '—'}</td>
                  <td className="py-2 pr-3">{money(o.total)}</td>
                </tr>
              ))}
            </Table>
          )}
        </Card>
      )}
      {stmt && <StatementCard p={p} stmt={stmt} onDone={load} />}
      <details open={p.status !== 'active'} className="mt-5 rounded-ms border border-ms-line/70 bg-ms-surface px-5 py-4 shadow-ms">
        <summary className="flex cursor-pointer items-center gap-2 font-bold"><Settings2 className="h-4 w-4 text-ms-muted" />Details, terms, territory and logins</summary>
        <div className="mt-4">
      <div className="grid gap-5 lg:grid-cols-2">
        <StatusCard p={p} canEdit={canEdit} top={top} onDone={load} />
        <Details p={p} canEdit={canEdit} onDone={load} />
        {p.partner_type !== 'architect' && <Terms p={p} top={top} onDone={load} />}
        {p.partner_type === 'architect' && <ArchitectTerms p={p} top={top} onDone={load} />}
        {p.partner_type !== 'architect' && <Territory p={p} canEdit={canEdit} onDone={load} />}
        <Logins p={p} canEdit={canEdit} onDone={load} />
      </div>
        </div>
      </details>
    </>
  );
}

function StatusCard({ p, canEdit, top, onDone }: { p: PartnerRow; canEdit: boolean; top: boolean; onDone: () => void }) {
  const [note, setNote] = useState('');
  const [err, setErr] = useState('');
  const move = async (s: PartnerStatus) => {
    setErr('');
    const { error } = await supabase.rpc('os_partner_status', { p_partner: p.id, p_status: s, p_note: note || null });
    if (error) setErr(rpcError(error)); else { setNote(''); onDone(); }
  };
  const i = STATUS_FLOW.indexOf(p.status);
  const next = i >= 0 && i < STATUS_FLOW.length - 1 ? STATUS_FLOW[i + 1] : p.status === 'suspended' ? 'active' : null;
  return (
    <Card title="Onboarding">
      <ol className="mb-3 flex flex-wrap gap-2 text-xs">
        {STATUS_FLOW.map((s, k) => (
          <li key={s} className={`rounded-ms border px-2 py-1 ${p.status === s ? 'border-ms-accent font-semibold' : k < i ? 'border-ms-line text-ms-muted line-through' : 'border-ms-line text-ms-muted'}`}>
            {STATUS[s].label}
          </li>
        ))}
      </ol>
      <p className="mb-3 text-sm text-ms-muted">{STATUS[p.status].help}.</p>
      {canEdit && p.status !== 'exited' && (
        <>
          <Field label="Note" hint="Needed to suspend or close"><Input value={note} onChange={(e) => setNote(e.target.value)} /></Field>
          <div className="mt-2 flex flex-wrap gap-2">
            {next && <Button size="sm" onClick={() => move(next)}>Move to {STATUS[next].label}</Button>}
            {p.status === 'active' && <Button size="sm" variant="danger" onClick={() => move('suspended')}>Suspend (block orders)</Button>}
            {top && <Button size="sm" variant="ghost" onClick={() => move('exited')}>Close partnership</Button>}
          </div>
        </>
      )}
      {err && <div className="mt-3"><Notice tone="bad">{err}</Notice></div>}
    </Card>
  );
}

function Details({ p, canEdit, onDone }: { p: PartnerRow; canEdit: boolean; onDone: () => void }) {
  const init = {
    contact_id: p.id, name: p.name, partner_type: p.partner_type, parent_id: p.parent_id || '', model: p.model || '',
    phone: p.phone || '', email: p.email || '', address: p.address || '', city: p.city || '', pincode: p.pincode || '',
    gstin: p.gstin || '', pan: p.pan || '', lat: p.lat ?? '', lng: p.lng ?? '', radius_km: p.radius_km ?? '',
    agreement_from: p.agreement_from || '', agreement_to: p.agreement_to || '', fee_amount: p.fee_amount || '', deposit_amount: p.deposit_amount || '',
  };
  const [f, setF] = useState(init);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const set = (k: keyof typeof f) => (e: { target: { value: string } }) => setF({ ...f, [k]: e.target.value });
  const save = async () => {
    const { error } = await supabase.rpc('os_partner_save', { p: f });
    setMsg(error ? { tone: 'bad', text: rpcError(error) } : { tone: 'ok', text: 'Saved.' });
    if (!error) onDone();
  };
  const ro = !canEdit;
  return (
    <Card title="Details">
      <div className="grid gap-3 sm:grid-cols-2">
        <Field label="Name"><Input value={f.name} onChange={set('name')} disabled={ro} /></Field>
        <Field label="Phone"><Input value={f.phone} onChange={set('phone')} disabled={ro} /></Field>
        <Field label="Email"><Input value={f.email} onChange={set('email')} disabled={ro} /></Field>
        <Field label="GSTIN"><Input value={f.gstin} onChange={set('gstin')} disabled={ro} /></Field>
        <Field label="PAN"><Input value={f.pan} onChange={set('pan')} disabled={ro} /></Field>
        <Field label="Store address"><Input value={f.address} onChange={set('address')} disabled={ro} /></Field>
        <Field label="City"><Input value={f.city} onChange={set('city')} disabled={ro} /></Field>
        <Field label="Pincode"><Input value={f.pincode} onChange={set('pincode')} disabled={ro} /></Field>
        {p.partner_type.startsWith('franchise') && <>
          <Field label="Store map pin" hint="Latitude, longitude">
            <div className="flex gap-2">
              <Input value={String(f.lat)} onChange={set('lat')} disabled={ro} placeholder="19.99" />
              <Input value={String(f.lng)} onChange={set('lng')} disabled={ro} placeholder="73.78" />
            </div>
          </Field>
          <Field label="Exclusive radius (km)" hint="Urban Jula units: 5 km by default"><Input value={String(f.radius_km)} onChange={set('radius_km')} disabled={ro} /></Field>
          <Field label="Franchise fee (₹)"><Input value={String(f.fee_amount)} onChange={set('fee_amount')} disabled={ro} /></Field>
          <Field label="Security deposit agreed (₹)"><Input value={String(f.deposit_amount)} onChange={set('deposit_amount')} disabled={ro} /></Field>
        </>}
        <Field label="Agreement from"><Input type="date" value={f.agreement_from} onChange={set('agreement_from')} disabled={ro} /></Field>
        <Field label="Agreement until" hint="Renewal alert 30 days before"><Input type="date" value={f.agreement_to} onChange={set('agreement_to')} disabled={ro} /></Field>
      </div>
      {msg && <div className="mt-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {canEdit && <div className="mt-3"><Button size="sm" onClick={save}>Save details</Button></div>}
    </Card>
  );
}

function Terms({ p, top, onDone }: { p: PartnerRow; top: boolean; onDone: () => void }) {
  const { brands } = useSalesSettings();
  const [rows, setRows] = useState<Record<string, { on: boolean; discount: string; target: string }>>({});
  const [f, setF] = useState({ credit_days: String(p.credit_days), credit_limit: String(p.credit_limit),
    royalty_pct: p.royalty_pct ?? '', lead_commission_pct: p.lead_commission_pct ?? '', territory_commission_pct: p.territory_commission_pct ?? '' });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  useEffect(() => {
    const d = p.partner_type.startsWith('franchise') ? '60' : '50';
    const m: typeof rows = {};
    for (const b of brands) {
      const have = p.brands.find((x) => x.brand_id === b.id);
      m[b.id] = { on: !!have?.active, discount: String(have?.discount_pct ?? d), target: have?.monthly_target ? String(have.monthly_target) : '' };
    }
    setRows(m);
  }, [brands, p]);
  const save = async () => {
    const list = brands.filter((b) => rows[b.id] && (rows[b.id].on || p.brands.some((x) => x.brand_id === b.id)))
      .map((b) => ({ brand_id: b.id, discount_pct: rows[b.id].discount, monthly_target: rows[b.id].target, active: rows[b.id].on }));
    const { error } = await supabase.rpc('os_partner_terms', { p_partner: p.id, p: { ...f, brands: list } });
    setMsg(error ? { tone: 'bad', text: rpcError(error) } : { tone: 'ok', text: 'Saved.' });
    if (!error) onDone();
  };
  const franchise = p.partner_type.startsWith('franchise');
  return (
    <Card title="Brands, discount and credit">
      {!top && <p className="mb-3 text-xs text-ms-muted">Only the GM or MD change these.</p>}
      <Table head={['Brand', 'Sells it', 'Discount off MRP', 'Monthly target (₹)']}>
        {brands.map((b) => {
          const r = rows[b.id]; if (!r) return null;
          const upd = (k: 'on' | 'discount' | 'target', v: string | boolean) => setRows({ ...rows, [b.id]: { ...r, [k]: v } });
          return (
            <tr key={b.id} className="border-t border-ms-line">
              <td className="py-2 pr-3">{b.name}</td>
              <td className="py-2 pr-3"><input type="checkbox" checked={r.on} disabled={!top} onChange={(e) => upd('on', e.target.checked)} aria-label={`Sells ${b.name}`} /></td>
              <td className="py-2 pr-3"><Input className="w-20" value={r.discount} disabled={!top || !r.on} onChange={(e) => upd('discount', e.target.value)} /></td>
              <td className="py-2 pr-3"><Input className="w-32" value={r.target} disabled={!top || !r.on} onChange={(e) => upd('target', e.target.value)} placeholder={franchise ? '1500000' : ''} /></td>
            </tr>
          );
        })}
      </Table>
      <div className="mt-3 grid gap-3 sm:grid-cols-2">
        <Field label="Credit days" hint="0 = pays before dispatch, like customers">
          <Input value={f.credit_days} disabled={!top} onChange={(e) => setF({ ...f, credit_days: e.target.value })} /></Field>
        <Field label="Credit limit (₹)" hint="Orders above it, or with overdue bills, go on hold">
          <Input value={f.credit_limit} disabled={!top} onChange={(e) => setF({ ...f, credit_limit: e.target.value })} /></Field>
        {franchise && <>
          {p.partner_type === 'franchise_master' && <Field label="Royalty from its units (%)" hint="Blank = 5% (setting)">
            <Input value={String(f.royalty_pct)} disabled={!top} onChange={(e) => setF({ ...f, royalty_pct: e.target.value })} /></Field>}
          <Field label="Incentive on leads passed to us (%)" hint="Blank = 5%">
            <Input value={String(f.lead_commission_pct)} disabled={!top} onChange={(e) => setF({ ...f, lead_commission_pct: e.target.value })} /></Field>
          <Field label="Incentive on our sales in their territory (%)" hint="Blank = 5%">
            <Input value={String(f.territory_commission_pct)} disabled={!top} onChange={(e) => setF({ ...f, territory_commission_pct: e.target.value })} /></Field>
        </>}
      </div>
      {msg && <div className="mt-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {top && <div className="mt-3"><Button size="sm" onClick={save}>Save terms</Button></div>}
    </Card>
  );
}

function ArchitectTerms({ p, top, onDone }: { p: PartnerRow; top: boolean; onDone: () => void }) {
  const [pct, setPct] = useState(String(p.architect_fee_pct ?? ''));
  const [msg, setMsg] = useState('');
  const save = async () => {
    const { error } = await supabase.rpc('os_partner_terms', { p_partner: p.id, p: { architect_fee_pct: pct } });
    setMsg(error ? rpcError(error) : 'Saved.'); if (!error) onDone();
  };
  return (
    <Card title="Fee">
      <Field label="Usual fee (% of the order before GST)" hint="Blank = 10%. Each order can still have its own agreed fee.">
        <Input value={pct} disabled={!top} onChange={(e) => setPct(e.target.value)} /></Field>
      <p className="mt-2 text-xs text-ms-muted">The fee becomes due once the client has paid in full, and shows on the architect&apos;s page.</p>
      {msg && <p className="mt-2 text-sm">{msg}</p>}
      {top && <div className="mt-3"><Button size="sm" onClick={save}>Save</Button></div>}
    </Card>
  );
}

function Territory({ p, canEdit, onDone }: { p: PartnerRow; canEdit: boolean; onDone: () => void }) {
  const { brands } = useSalesSettings();
  const mine = brands.filter((b) => p.brands.some((x) => x.brand_id === b.id));
  const [brand, setBrand] = useState('');
  const [text, setText] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  useEffect(() => { if (!brand && mine[0]) setBrand(mine[0].id); }, [mine, brand]);
  useEffect(() => { setText(p.territory.filter((t) => t.brand_id === brand).map((t) => t.pincode).join(', ')); }, [brand, p.territory]);
  const save = async () => {
    const pins = text.split(/[\s,;]+/).map((x) => x.trim()).filter(Boolean);
    const { data, error } = await supabase.rpc('os_partner_territory', { p_partner: p.id, p_brand: brand, p_pincodes: pins });
    setMsg(error ? { tone: 'bad', text: rpcError(error) } : { tone: 'ok', text: `${data} pincodes saved.` });
    if (!error) onDone();
  };
  return (
    <Card title="Territory">
      {mine.length === 0 ? <p className="text-sm text-ms-muted">Give the partner a brand first.</p> : <>
        <p className="mb-3 text-xs text-ms-muted">Pincodes are exclusive per brand: leads there go to this partner, and our own sales there earn them a territory incentive.</p>
        <Field label="Brand">
          <Select value={brand} onChange={(e) => setBrand(e.target.value)}>
            {mine.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
          </Select>
        </Field>
        <div className="mt-3">
          <Field label="Pincodes" hint="Separate with commas or spaces">
            <textarea className="min-h-[80px] w-full rounded-ms border border-ms-line bg-ms-surface p-2 text-sm" value={text} disabled={!canEdit}
              onChange={(e) => setText(e.target.value)} placeholder="422005, 422002, 422013" />
          </Field>
        </div>
        {msg && <div className="mt-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
        {canEdit && <div className="mt-3"><Button size="sm" onClick={save}>Save territory</Button></div>}
      </>}
    </Card>
  );
}

function Logins({ p, canEdit, onDone }: { p: PartnerRow; canEdit: boolean; onDone: () => void }) {
  const [email, setEmail] = useState('');
  const [type, setType] = useState(p.partner_type === 'architect' ? 'architect' : 'partner_owner');
  const [limit, setLimit] = useState('0');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad' | 'warn'; text: string } | null>(null);
  const link = async () => {
    setMsg(null);
    const f = await supabase.rpc('os_partner_find_login', { p_email: email });
    if (f.error) { setMsg({ tone: 'bad', text: rpcError(f.error) }); return; }
    const u = f.data as { user_id: string; name: string } | null;
    if (!u) { setMsg({ tone: 'warn', text: 'No account with that email yet. New partner accounts are not created from here yet.' }); return; }
    const { error } = await supabase.rpc('os_partner_user', { p_user: u.user_id, p_partner: p.id, p_type: type, p_max_discount: Number(limit) || 0, p_active: true });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setEmail(''); setMsg({ tone: 'ok', text: `${u.name || 'Login'} linked.` }); onDone(); }
  };
  const toggle = async (l: PartnerRow['logins'][number]) => {
    const { error } = await supabase.rpc('os_partner_user', { p_user: l.user_id, p_partner: p.id, p_type: l.type, p_max_discount: l.max_discount_pct || 0, p_active: !l.active });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else onDone();
  };
  const TYPE: Record<string, string> = { partner_owner: 'Owner', partner_staff: 'Staff', architect: 'Architect' };
  return (
    <Card title="Logins">
      {p.logins.length === 0 ? <p className="text-sm text-ms-muted">No logins yet.</p> : (
        <Table head={['Person', 'Type', 'Can give up to', '']}>
          {p.logins.map((l) => (
            <tr key={l.user_id} className="border-t border-ms-line">
              <td className="py-2 pr-3">{l.name || '—'}{!l.active && <Badge tone="neutral">switched off</Badge>}</td>
              <td className="py-2 pr-3">{TYPE[l.type] || l.type}</td>
              <td className="py-2 pr-3">{l.type === 'partner_staff' ? `${l.max_discount_pct ?? 0}% off MRP` : l.type === 'partner_owner' ? 'their own discount' : '—'}</td>
              <td className="py-2 pr-3">{canEdit && <Button size="sm" variant="ghost" onClick={() => toggle(l)}>{l.active ? 'Switch off' : 'Switch on'}</Button>}</td>
            </tr>
          ))}
        </Table>
      )}
      {canEdit && p.status !== 'exited' && (
        <div className="mt-3 grid gap-2 sm:grid-cols-[1fr_140px_100px_auto] sm:items-end">
          <Field label="Link an existing account (email)"><Input value={email} onChange={(e) => setEmail(e.target.value)} type="email" /></Field>
          <Field label="As">
            <Select value={type} onChange={(e) => setType(e.target.value)}>
              {p.partner_type === 'architect' ? <option value="architect">Architect</option> : <>
                <option value="partner_owner">Owner</option><option value="partner_staff">Staff</option></>}
            </Select>
          </Field>
          <Field label="Discount limit %"><Input value={limit} onChange={(e) => setLimit(e.target.value)} disabled={type !== 'partner_staff'} /></Field>
          <Button size="sm" onClick={link} disabled={!email.trim()}>Link</Button>
        </div>
      )}
      <p className="mt-2 text-xs text-ms-muted">Staff logins see MRP only, never the partner&apos;s price or account. Owners can add their own staff from the portal.</p>
      {msg && <div className="mt-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
    </Card>
  );
}

function StatementCard({ p, stmt, onDone }: { p: PartnerRow; stmt: Statement; onDone: () => void }) {
  const access = useWorkspaceAccess();
  const canAdd = access.can('accounts', 'edit') || access.can('accounts', 'create');
  const [f, setF] = useState({ kind: p.partner_type === 'architect' ? 'architect_fee_paid' : 'fee', amount: '', note: '', entry_date: '' });
  const [err, setErr] = useState('');
  let run = stmt.opening;
  const add = async () => {
    setErr('');
    const { error } = await supabase.rpc('os_partner_ledger_add', { p: { ...f, partner_id: p.id } });
    if (error) setErr(rpcError(error)); else { setF({ ...f, amount: '', note: '' }); onDone(); }
  };
  const KINDS = p.partner_type === 'architect' ? ['architect_fee_paid', 'adjustment'] : ['fee', 'deposit_in', 'deposit_refund', 'scheme_credit', 'adjustment'];
  return (
    <Card title="Account statement (last 12 months)" className="mt-5">
      <p className="mb-2 text-xs text-ms-muted">Plus = they owe us; minus = we owe them. Security deposits are listed but kept out of the balance.</p>
      <Table head={['Date', 'Entry', 'Reference', 'Amount', 'Balance']}>
        <tr className="border-t border-ms-line text-ms-muted"><td className="py-2 pr-3" colSpan={4}>Opening balance</td><td className="py-2 pr-3">{money(stmt.opening)}</td></tr>
        {stmt.rows.map((r, i) => {
          const dep = r.kind === 'deposit_in' || r.kind === 'deposit_refund';
          if (!dep) run += Number(r.amount);
          return (
            <tr key={i} className="border-t border-ms-line">
              <td className="py-2 pr-3 text-xs">{shortDate(r.date)}</td>
              <td className="py-2 pr-3">{LEDGER_LABEL[r.kind] || r.kind}<div className="text-xs text-ms-muted">{r.description}</div></td>
              <td className="py-2 pr-3 text-xs">{r.ref || '—'}{r.due_date && <div className="text-ms-muted">due {shortDate(r.due_date)}</div>}</td>
              <td className={`py-2 pr-3 ${Number(r.amount) < 0 ? 'text-ms-ok' : ''}`}>{money(r.amount)}</td>
              <td className="py-2 pr-3">{dep ? '—' : money(run)}</td>
            </tr>
          );
        })}
      </Table>
      {canAdd && (
        <div className="mt-4 grid gap-2 sm:grid-cols-[180px_120px_1fr_140px_auto] sm:items-end">
          <Field label="Add an entry">
            <Select value={f.kind} onChange={(e) => setF({ ...f, kind: e.target.value })}>
              {KINDS.map((k) => <option key={k} value={k}>{LEDGER_LABEL[k]}</option>)}
            </Select>
          </Field>
          <Field label="Amount (₹)"><Input value={f.amount} onChange={(e) => setF({ ...f, amount: e.target.value })} inputMode="decimal" /></Field>
          <Field label="Note"><Input value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} placeholder="Cheque 004512, Nov fee" /></Field>
          <Field label="Date"><Input type="date" value={f.entry_date} onChange={(e) => setF({ ...f, entry_date: e.target.value })} /></Field>
          <Button size="sm" onClick={add} disabled={!f.amount || !f.note}>Add</Button>
        </div>
      )}
      {err && <div className="mt-3"><Notice tone="bad">{err}</Notice></div>}
    </Card>
  );
}
