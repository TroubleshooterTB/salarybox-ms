'use client';

// Leads: customers we passed to you from your territory, and your own walk-ins. Call new leads within 24 hours.
// A customer who wants Minimal Stroke furniture you do not sell can be passed to us: you earn an incentive when they buy.
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, waHref, when } from '@/lib/sales';
import { LEAD_STAGE } from '@/lib/partners';

interface Lead {
  id: string; title: string; customer_name: string | null; phone: string | null; city: string | null; pincode: string | null;
  product_interest: string | null; stage: string; partner_note: string | null; next_followup_at: string | null;
  created_at: string; from_ms: boolean; brand_name: string | null;
}

export default function PortalLeads() {
  const [rows, setRows] = useState<Lead[]>([]);
  const [tab, setTab] = useState<'open' | 'closed'>('open');
  const [show, setShow] = useState(false);
  const [f, setF] = useState({ name: '', phone: '', city: '', pincode: '', interest: '', note: '', for_ms: false });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const { data } = await supabase.from('partner_lead_list').select('*').order('created_at', { ascending: false }).limit(300);
    setRows((data as Lead[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  const shown = useMemo(() => rows.filter((r) => (tab === 'open') === !['won', 'lost'].includes(r.stage)), [rows, tab]);
  const add = async () => {
    setMsg(null);
    const { error } = await supabase.rpc('os_partner_lead_save', { p: f });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) });
    else { setMsg({ tone: 'ok', text: f.for_ms ? 'Passed to Minimal Stroke. You earn an incentive if they buy.' : 'Lead added.' }); setF({ name: '', phone: '', city: '', pincode: '', interest: '', note: '', for_ms: false }); setShow(false); load(); }
  };
  const upd = async (l: Lead, stage: string, note?: string, next?: string) => {
    const { error } = await supabase.rpc('os_partner_lead_save', { p: { lead_id: l.id, stage, note: note ?? null, ...(next !== undefined ? { next_followup_at: next } : {}) } });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else load();
  };
  return (
    <>
      <PageHeader title="Leads" subtitle="Leads we pass to you from your territory and your own walk-ins. Call new leads within 24 hours."
        actions={<Button onClick={() => setShow(!show)}>{show ? 'Close' : 'Add a lead'}</Button>} />
      {show && (
        <Card title="New lead" className="mb-5">
          <div className="grid gap-3 sm:grid-cols-3">
            <Field label="Customer's name"><Input value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} /></Field>
            <Field label="Phone"><Input value={f.phone} onChange={(e) => setF({ ...f, phone: e.target.value })} inputMode="tel" /></Field>
            <Field label="City"><Input value={f.city} onChange={(e) => setF({ ...f, city: e.target.value })} /></Field>
            <Field label="Pincode"><Input value={f.pincode} onChange={(e) => setF({ ...f, pincode: e.target.value })} /></Field>
            <Field label="Looking for"><Input value={f.interest} onChange={(e) => setF({ ...f, interest: e.target.value })} /></Field>
            <Field label="Note"><Input value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} /></Field>
          </div>
          <label className="mt-3 flex items-center gap-2 text-sm">
            <input type="checkbox" checked={f.for_ms} onChange={(e) => setF({ ...f, for_ms: e.target.checked })} />
            Pass this customer to Minimal Stroke (furniture I don&apos;t sell). I earn an incentive when they buy.
          </label>
          {msg && <div className="mt-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
          <div className="mt-3"><Button onClick={add} disabled={!f.name.trim()}>Save lead</Button></div>
        </Card>
      )}
      {!show && msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-4 flex gap-2">
        <Button size="sm" variant={tab === 'open' ? 'primary' : 'ghost'} onClick={() => setTab('open')}>Open</Button>
        <Button size="sm" variant={tab === 'closed' ? 'primary' : 'ghost'} onClick={() => setTab('closed')}>Won and lost</Button>
      </div>
      {shown.length === 0 ? <Card><p className="text-sm text-ms-muted">{tab === 'open' ? 'No open leads.' : 'Nothing closed yet.'}</p></Card> : (
        <Table head={['Customer', 'Looking for', 'From', 'Stage', 'Next call', '']}>
          {shown.map((l) => {
            const late = l.next_followup_at && new Date(l.next_followup_at) < new Date();
            return (
              <tr key={l.id} className="border-t border-ms-line align-top">
                <td className="py-2 pr-3 font-medium">{l.customer_name}<div className="text-xs font-normal text-ms-muted">{[l.city, l.pincode].filter(Boolean).join(' · ')}</div>
                  {l.phone && <a className="text-xs underline" href={waHref(l.phone, `Hello ${l.customer_name || ''}`)} target="_blank" rel="noreferrer">WhatsApp {l.phone}</a>}</td>
                <td className="py-2 pr-3 text-xs">{l.product_interest || '—'}{l.partner_note && <div className="text-ms-muted">{l.partner_note}</div>}</td>
                <td className="py-2 pr-3 text-xs">{l.from_ms ? <Badge tone="accent">From us</Badge> : 'Your own'}<div className="text-ms-muted">{when(l.created_at, false)}</div></td>
                <td className="py-2 pr-3">
                  <Select className="w-32" value={l.stage} onChange={(e) => upd(l, e.target.value)}>
                    {Object.entries(LEAD_STAGE).map(([k, s]) => <option key={k} value={k}>{s.label}</option>)}
                  </Select>
                </td>
                <td className={`py-2 pr-3 text-xs ${late ? 'font-semibold text-ms-bad' : ''}`}>
                  <Input type="date" className="w-36" value={(l.next_followup_at || '').slice(0, 10)}
                    onChange={(e) => upd(l, l.stage, undefined, e.target.value ? `${e.target.value}T11:00:00+05:30` : '')} />
                  {late && 'Overdue'}
                </td>
                <td className="py-2 pr-3"><a className="text-sm underline" href={`/p/quotes?lead=${l.id}&name=${encodeURIComponent(l.customer_name || '')}&city=${encodeURIComponent(l.city || '')}`}>Make a quote</a></td>
              </tr>
            );
          })}
        </Table>
      )}
    </>
  );
}
