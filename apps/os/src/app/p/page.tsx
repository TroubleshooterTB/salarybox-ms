'use client';

// Partner portal home: open orders, anything on hold, leads to follow up and (owners only) this month's target and
// the account. Architects see their referred clients, orders and fees, and refer a new client here.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, moneyShort, rpcError, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { ORDER_STATUS, TYPE_LABEL, orderProgress } from '@/lib/partners';
import { usePartner } from './PartnerShell';

export default function PortalHome() {
  const { home } = usePartner();
  if (home.user_type === 'architect') return <ArchitectHome />;
  const a = home.account;
  return (
    <>
      <PageHeader title={`Hello, ${home.partner.name}`} subtitle={`${TYPE_LABEL[home.partner.type]}${home.partner.city ? ` · ${home.partner.city}` : ''}. Your orders, leads and account in one place.`}
        actions={<Link href="/p/catalogue"><Button>Place an order</Button></Link>} />
      {home.orders.on_hold > 0 && (
        <div className="mb-4"><Notice tone="bad">{home.orders.on_hold} order{home.orders.on_hold > 1 ? 's are' : ' is'} on hold for payment. {home.owner ? <Link className="underline" href="/p/account">See the account</Link> : 'Your owner can see the account.'}</Notice></div>
      )}
      <div className="mb-5 grid grid-cols-2 gap-3 sm:grid-cols-4">
        <Stat label="Open orders" value={home.orders.open} />
        <Stat label="Leads to follow up" value={home.leads.open} note={home.leads.due ? `${home.leads.due} due now` : undefined} />
        {a && <Stat label="Balance due" value={moneyShort(a.balance)} note={a.overdue > 0 ? `${moneyShort(a.overdue)} overdue` : 'nothing overdue'} />}
        {a && <Stat label="Credit left" value={a.limit > 0 ? moneyShort(a.available) : '—'} note={a.limit > 0 ? `of ${moneyShort(a.limit)}` : 'pay before dispatch'} />}
      </div>
      {home.owner && home.brands.some((b) => b.target) && (
        <Card title="This month's target" className="mb-5">
          <div className="space-y-3">
            {home.brands.filter((b) => b.target).map((b) => {
              const pct = Math.min(100, Math.round(((b.achieved || 0) / (b.target || 1)) * 100));
              return (
                <div key={b.brand_id}>
                  <div className="flex justify-between text-sm"><span>{b.brand}</span><span>{moneyShort(b.achieved)} of {moneyShort(b.target)} at MRP · {pct}%</span></div>
                  <div className="mt-1 h-2 rounded-full bg-ms-surface-2"><div className="h-2 rounded-full bg-ms-accent" style={{ width: `${pct}%` }} /></div>
                </div>
              );
            })}
          </div>
        </Card>
      )}
      <Card title="Recent orders" actions={<Link className="text-sm underline" href="/p/orders">All orders</Link>}>
        {home.orders.recent.length === 0 ? <p className="text-sm text-ms-muted">No orders yet. Pick items from the catalogue to place your first order.</p> : (
          <Table head={['Order', 'Placed', 'Status', 'Where it is', ...(home.owner ? ['Value'] : [])]}>
            {home.orders.recent.map((o) => (
              <tr key={o.id} className="border-t border-ms-line">
                <td className="py-2 pr-3"><Link className="underline" href={`/p/orders/${o.id}`}>{o.number || 'Not sent yet'}</Link></td>
                <td className="py-2 pr-3 text-xs">{shortDate(o.submitted_at || o.created_at)}</td>
                <td className="py-2 pr-3"><Badge tone={ORDER_STATUS[o.status].tone}>{ORDER_STATUS[o.status].label}</Badge></td>
                <td className="py-2 pr-3 text-xs">{o.order_status ? orderProgress(o.order_status) : '—'}{o.promised_date && <div className="text-ms-muted">ready by {shortDate(o.forecast_date || o.promised_date)}</div>}</td>
                {home.owner && <td className="py-2 pr-3">{money(o.total)}</td>}
              </tr>
            ))}
          </Table>
        )}
      </Card>
    </>
  );
}

interface ArchHome {
  name: string;
  leads: { title: string; customer: string | null; city: string | null; stage: string | null; created_at: string }[];
  orders: { number: string | null; customer: string | null; value: number; status: string; promised: string | null; fee: number; fee_due: boolean }[];
  fees: { earned: number; paid: number };
}

function ArchitectHome() {
  const { home } = usePartner();
  const [a, setA] = useState<ArchHome | null>(null);
  const [brands, setBrands] = useState<{ id: string; name: string }[]>([]);
  const [f, setF] = useState({ name: '', phone: '', city: '', pincode: '', interest: '', brand_id: '' });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const { data } = await supabase.rpc('os_architect_home'); setA(data as ArchHome);
  }, []);
  useEffect(() => { load(); supabase.from('brands').select('id, name').eq('is_active', true).order('sort').then(({ data }) => setBrands(data || [])); }, [load]);
  const refer = async () => {
    setMsg(null);
    const { error } = await supabase.rpc('os_architect_referral', { p: f });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) });
    else { setMsg({ tone: 'ok', text: `Thank you. Our sales team will call ${f.name} within a day.` }); setF({ name: '', phone: '', city: '', pincode: '', interest: '', brand_id: '' }); load(); }
  };
  const set = (k: keyof typeof f) => (e: { target: { value: string } }) => setF({ ...f, [k]: e.target.value });
  if (!a) return <p className="text-sm text-ms-muted">Loading…</p>;
  const due = a.fees.earned - a.fees.paid;
  return (
    <>
      <PageHeader title={`Hello, ${home.partner.name}`} subtitle="Clients you brought, their orders at MRP values, and your collaboration. It falls due once the client has paid in full." />
      <div className="mb-5 grid grid-cols-2 gap-3 sm:grid-cols-4">
        <Stat label="Clients referred" value={a.leads.length} />
        <Stat label="Orders" value={a.orders.length} />
        <Stat label="Collaboration earned" value={moneyShort(a.fees.earned)} />
        <Stat label="Still to receive" value={moneyShort(due)} />
      </div>
      <Card title="Refer a client" className="mb-5">
        <div className="grid gap-3 sm:grid-cols-3">
          <Field label="Client's name"><Input value={f.name} onChange={set('name')} /></Field>
          <Field label="Phone"><Input value={f.phone} onChange={set('phone')} inputMode="tel" /></Field>
          <Field label="City"><Input value={f.city} onChange={set('city')} /></Field>
          <Field label="Pincode"><Input value={f.pincode} onChange={set('pincode')} inputMode="numeric" /></Field>
          <Field label="Looking for"><Input value={f.interest} onChange={set('interest')} placeholder="Terrace seating for 6, a swing" /></Field>
          <Field label="Brand">
            <Select value={f.brand_id} onChange={set('brand_id')}>
              <option value="">Not sure</option>
              {brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
            </Select>
          </Field>
        </div>
        {msg && <div className="mt-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
        <div className="mt-3"><Button onClick={refer} disabled={!f.name.trim() || !f.phone.trim()}>Send referral</Button></div>
      </Card>
      <Card title="Orders from your clients" className="mb-5">
        {a.orders.length === 0 ? <p className="text-sm text-ms-muted">No orders yet.</p> : (
          <Table head={['Order', 'Client', 'Order value', 'Where it is', 'Your collaboration']}>
            {a.orders.map((o, i) => (
              <tr key={i} className="border-t border-ms-line">
                <td className="py-2 pr-3">{o.number}</td>
                <td className="py-2 pr-3">{o.customer}</td>
                <td className="py-2 pr-3">{money(o.value)}</td>
                <td className="py-2 pr-3 text-xs">{orderProgress(o.status)}{o.promised && <div className="text-ms-muted">promised {shortDate(o.promised)}</div>}</td>
                <td className="py-2 pr-3">{money(o.fee)} {o.fee_due ? <Badge tone="ok">due</Badge> : <Badge tone="neutral">after full payment</Badge>}</td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
      <Card title="Clients you referred">
        {a.leads.length === 0 ? <p className="text-sm text-ms-muted">No referrals yet.</p> : (
          <Table head={['Client', 'City', 'Stage', 'Referred']}>
            {a.leads.map((l, i) => (
              <tr key={i} className="border-t border-ms-line">
                <td className="py-2 pr-3">{l.customer || l.title}</td>
                <td className="py-2 pr-3">{l.city || '—'}</td>
                <td className="py-2 pr-3">{l.stage || '—'}</td>
                <td className="py-2 pr-3 text-xs">{when(l.created_at, false)}</td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
    </>
  );
}
