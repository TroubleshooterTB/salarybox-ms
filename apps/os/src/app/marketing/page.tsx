'use client';

// Campaigns and events: what each one cost, the enquiries and orders it brought, and the return on the money.
// Enquiries carry the campaign tag from the ad form or website link; event leads are tagged on the lead page.
import { Fragment, useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat, Table } from '@ms/ui/components';
import { IndianRupee, Inbox, Plus, ShoppingBag, TrendingUp } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { money, moneyShort, rpcError, useSalesSettings } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { CHANNEL, SPEND_KIND, useMarketingRole } from '@/lib/marketing';

interface Camp {
  id: string; name: string; code: string | null; brand_name: string | null; channel: string; starts_on: string; ends_on: string | null;
  budget: number | null; venue: string | null; city: string | null; note: string | null; active: boolean;
  spend: number; leads: number; won: number; orders: number; order_value: number; cost_per_lead: number | null; cost_per_order: number | null; return_x: number | null;
}
interface Spend { id: string; campaign_id: string; spent_on: string; amount: number; kind: string; note: string | null; created_by_name: string | null }

const today = () => new Date().toISOString().slice(0, 10);

export default function CampaignsPage() {
  const role = useMarketingRole();
  const settings = useSalesSettings();
  const [rows, setRows] = useState<Camp[]>([]);
  const [open, setOpen] = useState<string | null>(null);
  const [spends, setSpends] = useState<Spend[]>([]);
  const [showAll, setShowAll] = useState(false);
  const [form, setForm] = useState<Record<string, string>>({ channel: 'meta_ads', starts_on: today() });
  const [sp, setSp] = useState<Record<string, string>>({ kind: 'ads', spent_on: today() });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const { data } = await supabase.from('marketing_campaign_list').select('*').order('starts_on', { ascending: false }).limit(200);
    setRows((data as Camp[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  useEffect(() => {
    if (!open) return;
    supabase.from('marketing_spend_list').select('*').eq('campaign_id', open).order('spent_on', { ascending: false }).then(({ data }) => setSpends((data as Spend[]) || []));
  }, [open, rows]);

  const run = async (fn: () => PromiseLike<{ error: { message?: string } | null }>, ok: string, after?: () => void) => {
    setMsg(null);
    const { error } = await fn();
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok }); after?.(); load(); }
  };

  const list = rows.filter((r) => showAll || r.active);
  const tot = list.reduce((a, r) => ({ spend: a.spend + Number(r.spend), leads: a.leads + Number(r.leads), orders: a.orders + Number(r.orders), value: a.value + Number(r.order_value) }),
    { spend: 0, leads: 0, orders: 0, value: 0 });
  const isEvent = form.channel === 'exhibition';

  return (
    <>
      <PageHeader title="Campaigns and events" subtitle="What each ad campaign or exhibition cost, the enquiries and orders it brought, and what came back for each rupee." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-4 grid gap-3 sm:grid-cols-4">
        <Stat label="Spent" value={moneyShort(tot.spend)} icon={<IndianRupee />} />
        <Stat icon={<Inbox />} label="Enquiries" value={String(tot.leads)} note={tot.leads ? `${money(Math.round(tot.spend / tot.leads))} each` : undefined} />
        <Stat icon={<ShoppingBag />} label="Orders" value={String(tot.orders)} note={tot.orders ? `${money(Math.round(tot.spend / tot.orders))} each` : undefined} />
        <Stat icon={<TrendingUp />} tone="ok" label="Order value" value={moneyShort(tot.value)} note={tot.spend ? `${(tot.value / tot.spend).toFixed(1)}× the spend` : undefined} />
      </div>

      <Card title="Campaigns" actions={<label className="text-xs text-ms-muted"><input type="checkbox" checked={showAll} onChange={(e) => setShowAll(e.target.checked)} /> Show finished</label>}>
        {list.length === 0 ? <p className="text-sm text-ms-muted">No campaigns yet.</p> : (
          <Table head={['Campaign', 'Where', 'Spent', 'Enquiries', 'Won', 'Orders', 'Cost per order', 'Return', '']}>
            {list.map((r) => (
              <Fragment key={r.id}>
                <tr>
                  <td>
                    <p className="font-medium">{r.name}</p>
                    <p className="text-xs text-ms-muted">{r.brand_name || 'All brands'} · {shortDate(r.starts_on)}{r.ends_on ? ` – ${shortDate(r.ends_on)}` : ''}{r.code ? ` · tag ${r.code}` : ''}</p>
                  </td>
                  <td>{CHANNEL[r.channel] || r.channel}{r.venue ? <p className="text-xs text-ms-muted">{r.venue}{r.city ? `, ${r.city}` : ''}</p> : null}</td>
                  <td>{money(r.spend)}{r.budget ? <p className="text-xs text-ms-muted">of {moneyShort(r.budget)}</p> : null}</td>
                  <td>{r.leads}{r.cost_per_lead ? <p className="text-xs text-ms-muted">{money(r.cost_per_lead)} each</p> : null}</td>
                  <td>{r.won}</td>
                  <td>{r.orders}{r.orders ? <p className="text-xs text-ms-muted">{moneyShort(r.order_value)}</p> : null}</td>
                  <td>{r.cost_per_order ? money(r.cost_per_order) : '—'}</td>
                  <td>{r.return_x != null ? <Badge tone={Number(r.return_x) >= 5 ? 'ok' : Number(r.return_x) >= 2 ? 'warn' : 'bad'}>{Number(r.return_x)}×</Badge> : '—'}</td>
                  <td className="whitespace-nowrap">
                    <Button size="sm" variant="ghost" onClick={() => setOpen(open === r.id ? null : r.id)}>{open === r.id ? 'Close' : 'Spend'}</Button>
                    {role.staff && r.active && <Button size="sm" variant="ghost" onClick={() => run(() => supabase.rpc('os_mkt_campaign_save', { p: { ...r, ends_on: r.ends_on || today(), active: false } }), 'Marked finished.')}>Finish</Button>}
                  </td>
                </tr>
                {open === r.id && (
                  <tr><td colSpan={9} className="bg-ms-surface-2">
                    {role.staff && (
                      <div className="mb-3 grid items-end gap-2 sm:grid-cols-5">
                        <Field label="Date"><Input type="date" value={sp.spent_on} max={today()} onChange={(e) => setSp({ ...sp, spent_on: e.target.value })} /></Field>
                        <Field label="Amount (₹)"><Input type="number" value={sp.amount || ''} onChange={(e) => setSp({ ...sp, amount: e.target.value })} /></Field>
                        <Field label="For"><Select value={sp.kind} onChange={(e) => setSp({ ...sp, kind: e.target.value })}>{Object.entries(SPEND_KIND).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</Select></Field>
                        <Field label="Note"><Input value={sp.note || ''} onChange={(e) => setSp({ ...sp, note: e.target.value })} /></Field>
                        <Button onClick={() => run(() => supabase.rpc('os_mkt_spend_add', { p_campaign: r.id, p_on: sp.spent_on, p_amount: Number(sp.amount), p_kind: sp.kind, p_note: sp.note || null }), 'Spend added.', () => setSp({ kind: 'ads', spent_on: today() }))}>Add spend</Button>
                      </div>
                    )}
                    {spends.length === 0 ? <p className="text-sm text-ms-muted">No spend recorded yet.</p> : (
                      <ul className="text-sm">{spends.map((s) => <li key={s.id}>{shortDate(s.spent_on)} · {SPEND_KIND[s.kind]} · <b>{money(s.amount)}</b>{s.note ? ` · ${s.note}` : ''} <span className="text-xs text-ms-muted">({s.created_by_name})</span></li>)}</ul>
                    )}
                    {r.note && <p className="mt-2 text-xs text-ms-muted">{r.note}</p>}
                  </td></tr>
                )}
              </Fragment>
            ))}
          </Table>
        )}
        <p className="mt-2 text-xs text-ms-muted">Enquiries from an ad form or website link carry the campaign tag automatically. Exhibition leads are tagged on the lead page. Orders count once booked; the return is order value ÷ spend.</p>
      </Card>

      {role.staff && (
        <details className="mt-4 rounded-ms border border-ms-line/70 bg-ms-surface px-5 py-4 shadow-ms">
          <summary className="flex cursor-pointer items-center gap-2 font-bold"><Plus className="h-4 w-4 text-ms-accent" />New campaign or event</summary>
          <div className="mt-4">
          <div className="grid gap-3 sm:grid-cols-3">
            <Field label="Name"><Input value={form.name || ''} placeholder="Monsoon swings – Pune" onChange={(e) => setForm({ ...form, name: e.target.value })} /></Field>
            <Field label="Type"><Select value={form.channel} onChange={(e) => setForm({ ...form, channel: e.target.value })}>{Object.entries(CHANNEL).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</Select></Field>
            <Field label="Brand"><Select value={form.brand_id || ''} onChange={(e) => setForm({ ...form, brand_id: e.target.value })}><option value="">All brands</option>{settings.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</Select></Field>
            <Field label="Starts"><Input type="date" value={form.starts_on} onChange={(e) => setForm({ ...form, starts_on: e.target.value })} /></Field>
            <Field label="Ends (optional)"><Input type="date" value={form.ends_on || ''} onChange={(e) => setForm({ ...form, ends_on: e.target.value })} /></Field>
            <Field label="Budget ₹ (optional)"><Input type="number" value={form.budget || ''} onChange={(e) => setForm({ ...form, budget: e.target.value })} /></Field>
            <Field label="Tag on enquiries" hint="The same word in the ad form or the website link, e.g. monsoon-pune"><Input value={form.code || ''} onChange={(e) => setForm({ ...form, code: e.target.value })} /></Field>
            {isEvent && <Field label="Venue"><Input value={form.venue || ''} onChange={(e) => setForm({ ...form, venue: e.target.value })} /></Field>}
            {isEvent && <Field label="City"><Input value={form.city || ''} onChange={(e) => setForm({ ...form, city: e.target.value })} /></Field>}
            <Field label="Note"><Input value={form.note || ''} onChange={(e) => setForm({ ...form, note: e.target.value })} /></Field>
          </div>
          <div className="mt-3"><Button onClick={() => run(() => supabase.rpc('os_mkt_campaign_save', { p: form }), 'Campaign saved.', () => setForm({ channel: 'meta_ads', starts_on: today() }))}>Save campaign</Button></div>
        </div>
        </details>
      )}
    </>
  );
}
