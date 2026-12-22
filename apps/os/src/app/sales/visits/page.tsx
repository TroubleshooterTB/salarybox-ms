'use client';

// Visits: site visits, home consultations and measurements booked for me (and my team, for a Sales Head).
// A visit cannot be booked on a leave day or on top of another visit; after it, note what happened.
import Link from 'next/link';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { pushCalendar } from '@/lib/connect';
import useStore from '@/store';
import { rpcError, when } from '@/lib/sales';
import { VISIT_KIND, VISIT_STATUS } from '@/lib/salesTools';
import { LeadPicker, type PickedLead } from '@/components/sales/Pickers';

interface Visit {
  id: string; lead_id: string | null; person_id: string; person_name: string; kind: string; starts_at: string; ends_at: string;
  address: string | null; status: string; outcome: string | null; lead_title: string | null; customer_name: string | null; city: string | null;
}
interface Person { id: string; full_name: string }

const dayKey = (iso: string) => new Date(iso).toDateString();

export default function VisitsPage() {
  const { session } = useStore();
  const me = session?.user?.id;
  const [rows, setRows] = useState<Visit[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [people, setPeople] = useState<Person[]>([]);
  const [tab, setTab] = useState<'coming' | 'past'>('coming');
  const [form, setForm] = useState<{ lead: PickedLead | null; person: string; kind: string; date: string; time: string; address: string }>(
    { lead: null, person: '', kind: 'site_visit', date: new Date(Date.now() + 86400000).toISOString().slice(0, 10), time: '11:00', address: '' });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [closing, setClosing] = useState<{ id: string; status: string; note: string } | null>(null);

  const load = useCallback(async () => {
    const since = new Date(); since.setDate(since.getDate() - 30);
    const { data } = await supabase.from('visit_list').select('*').gte('starts_at', since.toISOString()).order('starts_at').limit(500);
    setRows((data as Visit[]) || []); setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);
  useEffect(() => { supabase.rpc('os_sales_people').then(({ data }) => setPeople(((data as Person[]) || []))); }, []);

  const shown = useMemo(() => {
    const list = rows.filter((v) => (tab === 'coming' ? v.status === 'booked' : v.status !== 'booked'));
    return tab === 'past' ? list.reverse() : list;
  }, [rows, tab]);
  const groups = useMemo(() => {
    const m = new Map<string, Visit[]>();
    shown.forEach((v) => { const k = dayKey(v.starts_at); m.set(k, [...(m.get(k) || []), v]); });
    return Array.from(m.entries());
  }, [shown]);

  const book = async () => {
    setMsg(null);
    const starts = new Date(`${form.date}T${form.time}:00`);
    const { error } = await supabase.rpc('os_visit_book', { p: {
      lead_id: form.lead?.id || null, person_id: form.person || me, kind: form.kind, starts_at: starts.toISOString(), address: form.address } });
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: 'Visit booked.' });
    pushCalendar();
    setForm((f) => ({ ...f, lead: null, address: '' }));
    load();
  };
  const close = async () => {
    if (!closing) return;
    const { error } = await supabase.rpc('os_visit_close', { p_id: closing.id, p_status: closing.status, p_outcome: closing.note });
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setClosing(null); load(); pushCalendar();
  };

  return (
    <>
      <PageHeader title="Visits" subtitle="Site visits, home consultations and measurements. Book one here or from a lead; note what happened afterwards." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="grid gap-4 lg:grid-cols-[1fr_340px]">
        <div>
          <div className="mb-3 flex gap-2">
            <Button size="sm" variant={tab === 'coming' ? 'primary' : 'ghost'} onClick={() => setTab('coming')}>Coming up</Button>
            <Button size="sm" variant={tab === 'past' ? 'primary' : 'ghost'} onClick={() => setTab('past')}>Done and cancelled</Button>
          </div>
          {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : groups.length === 0 ? <Card><p className="text-sm text-ms-muted">No visits here.</p></Card> : groups.map(([day, list]) => (
            <Card key={day} title={when(list[0].starts_at, false)} className="mb-3">
              {list.map((v) => (
                <div key={v.id} className="border-b border-ms-line py-2 last:border-0">
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <div>
                      <p className="font-medium">
                        {new Date(v.starts_at).toLocaleTimeString('en-IN', { hour: 'numeric', minute: '2-digit' })} · {VISIT_KIND[v.kind] || v.kind}
                        {v.lead_id ? <> · <Link className="underline" href={`/sales/leads/${v.lead_id}`}>{v.customer_name || v.lead_title}</Link></> : null}
                      </p>
                      <p className="text-sm text-ms-muted">{[v.address, v.city].filter(Boolean).join(', ')}{v.person_id !== me ? ` · ${v.person_name}` : ''}</p>
                      {v.outcome && <p className="text-sm">{v.outcome}</p>}
                    </div>
                    <div className="flex items-center gap-2">
                      <Badge tone={VISIT_STATUS[v.status]?.tone || 'neutral'}>{VISIT_STATUS[v.status]?.label || v.status}</Badge>
                      {v.status === 'booked' && <Button size="sm" variant="ghost" onClick={() => setClosing({ id: v.id, status: 'done', note: '' })}>Close</Button>}
                    </div>
                  </div>
                  {closing?.id === v.id && (
                    <div className="mt-2 grid gap-2 rounded-ms bg-ms-surface-2 p-2 sm:grid-cols-[160px_1fr_auto]">
                      <Select value={closing.status} onChange={(e) => setClosing({ ...closing, status: e.target.value })}>
                        <option value="done">Done</option><option value="no_show">Customer not there</option><option value="cancelled">Cancelled</option>
                      </Select>
                      <Input value={closing.note} placeholder="What happened (measurements, what they liked)" onChange={(e) => setClosing({ ...closing, note: e.target.value })} />
                      <Button size="sm" onClick={close}>Save</Button>
                    </div>
                  )}
                </div>
              ))}
            </Card>
          ))}
        </div>
        <Card title="Book a visit">
          <div className="space-y-3">
            <Field label="Lead (optional)">
              {form.lead ? (
                <div className="flex items-center justify-between rounded-ms border border-ms-line px-3 py-2 text-sm">
                  {form.lead.contact_name || form.lead.title}<button className="text-ms-muted" onClick={() => setForm({ ...form, lead: null })}>✕</button>
                </div>
              ) : <LeadPicker onPick={(l) => setForm({ ...form, lead: l })} />}
            </Field>
            <Field label="Kind"><Select value={form.kind} onChange={(e) => setForm({ ...form, kind: e.target.value })}>
              {Object.entries(VISIT_KIND).map(([k, l]) => <option key={k} value={k}>{l}</option>)}
            </Select></Field>
            {people.length > 1 && (
              <Field label="Who goes"><Select value={form.person} onChange={(e) => setForm({ ...form, person: e.target.value })}>
                <option value="">Me</option>
                {people.filter((p) => p.id !== me).map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}
              </Select></Field>
            )}
            <div className="grid grid-cols-2 gap-2">
              <Field label="Date"><Input type="date" value={form.date} onChange={(e) => setForm({ ...form, date: e.target.value })} /></Field>
              <Field label="Time"><Input type="time" value={form.time} onChange={(e) => setForm({ ...form, time: e.target.value })} /></Field>
            </div>
            <Field label="Address"><Input value={form.address} onChange={(e) => setForm({ ...form, address: e.target.value })} placeholder="Flat, society, area" /></Field>
            <Button onClick={book}>Book</Button>
            <p className="text-xs text-ms-muted">A visit takes 90 minutes unless changed in settings. It cannot be booked on a leave day.</p>
          </div>
        </Card>
      </div>
    </>
  );
}
