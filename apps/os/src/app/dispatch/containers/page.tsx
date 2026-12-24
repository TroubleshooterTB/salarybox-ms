'use client';

// Container planner: export orders still to ship by sea, with their volume, grouped into 20 ft / 40 ft containers per
// port. "Suggest orders" fills a container with the earliest-ready orders for its port; when it sails, its number,
// seal and vessel are written on every order in it.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, EmptyState, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { errorText } from '@/lib/os';
import { shortDate } from '@/lib/purchase';

interface Vol { source: 'boxes' | 'estimate'; cbm: number; kg: number; kg_known: boolean; no_size?: number; boxes?: number }
interface Ord { id: string; number: string | null; status: string; buyer: string; country: string; pol: string | null; pod: string | null; incoterm: string; ready_by: string | null; ready: boolean; vol: Vol; container_id: string | null }
interface Cont { id: string; label: string; size: string; pol: string | null; pod: string | null; planned_on: string | null; status: string; container_no: string | null; seal_no: string | null; vessel: string | null; sailed_on: string | null; note: string | null; orders: { id: string; number: string | null; buyer: string; vol: Vol }[] }
interface Board { sizes: Record<string, { name: string; cbm: number; kg: number }>; can_edit: boolean; orders: Ord[]; containers: Cont[] }

const STATUS: Record<string, string> = { planned: 'Planned', stuffed: 'Loaded', sailed: 'Sailed' };

export default function ContainersPage() {
  const [b, setB] = useState<Board | null>(null);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [nf, setNf] = useState({ size: '40hc', pod: '', planned_on: '' });
  const [sail, setSail] = useState<Record<string, { container_no: string; seal_no: string; vessel: string; sailed_on: string }>>({});
  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('os_container_board');
    if (error) setMsg({ tone: 'bad', text: errorText(error) }); else setB(data as Board);
  }, []);
  useEffect(() => { load(); }, [load]);
  const run = async (p: PromiseLike<{ error: { message: string } | null; data?: unknown }>, ok?: string) => {
    const { error, data } = await p;
    if (error) setMsg({ tone: 'bad', text: errorText(error) }); else { if (ok) setMsg({ tone: 'ok', text: ok.replace('{n}', String(data ?? '')) }); load(); }
  };
  if (!b) return msg ? <Notice tone={msg.tone}>{msg.text}</Notice> : <p className="text-sm text-ms-muted">Loading…</p>;
  const free = b.orders.filter((o) => !o.container_id);
  const ports = [...new Set(b.orders.map((o) => o.pod).filter(Boolean))] as string[];
  const open = b.containers.filter((c) => c.status !== 'sailed');

  return (
    <>
      <PageHeader title="Containers" subtitle="Export orders still to ship by sea, grouped into containers per port. Volumes come from packed boxes, else from product sizes plus packing."
        actions={<Link href="/accounts/exports" className="text-sm font-semibold text-ms-accent underline">Export orders</Link>} />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}

      {b.can_edit && (
        <Card title="Plan a container" className="mb-4">
          <div className="flex flex-wrap items-end gap-2">
            <Field label="Size"><Select value={nf.size} onChange={(e) => setNf({ ...nf, size: e.target.value })}>
              {Object.entries(b.sizes).map(([k, s]) => <option key={k} value={k}>{s.name} · {s.cbm} m³</option>)}
            </Select></Field>
            <Field label="To port"><Input list="ports" value={nf.pod} onChange={(e) => setNf({ ...nf, pod: e.target.value })} placeholder="e.g. Jebel Ali" /></Field>
            <datalist id="ports">{ports.map((p) => <option key={p} value={p} />)}</datalist>
            <Field label="Planned for"><Input type="date" value={nf.planned_on} onChange={(e) => setNf({ ...nf, planned_on: e.target.value })} /></Field>
            <Button onClick={() => run(supabase.rpc('os_container_save', { p: { size: nf.size, pod: nf.pod, planned_on: nf.planned_on } }), 'Container added.')}>Add container</Button>
          </div>
        </Card>
      )}

      <div className="grid gap-4 lg:grid-cols-[1fr_380px]">
        <div className="space-y-4">
          {open.length === 0 && <EmptyState title="No containers planned">Add one above, then fill it with orders.</EmptyState>}
          {open.map((c) => {
            const cap = b.sizes[c.size] || { name: c.size, cbm: 1, kg: 1 };
            const cbm = c.orders.reduce((a, o) => a + Number(o.vol.cbm || 0), 0);
            const kg = c.orders.reduce((a, o) => a + Number(o.vol.kg || 0), 0);
            const pct = Math.round((cbm / cap.cbm) * 100);
            const s = sail[c.id] || { container_no: '', seal_no: '', vessel: '', sailed_on: new Date().toISOString().slice(0, 10) };
            return (
              <Card key={c.id}>
                <div className="flex flex-wrap items-center gap-2">
                  <p className="flex-1 font-bold">{c.label} · {cap.name}{c.pod ? ` → ${c.pod}` : ''}</p>
                  <Badge tone={c.status === 'stuffed' ? 'warn' : 'neutral'}>{STATUS[c.status]}</Badge>
                  {c.planned_on && <span className="text-xs text-ms-muted">for {shortDate(c.planned_on)}</span>}
                </div>
                <div className="mt-2 h-3 overflow-hidden rounded-full bg-ms-surface-2">
                  <div className={`h-full ${pct > 100 ? 'bg-ms-bad' : pct > 85 ? 'bg-ms-ok' : 'bg-ms-accent'}`} style={{ width: `${Math.min(pct, 100)}%` }} />
                </div>
                <p className={`mt-1 text-xs ${pct > 100 ? 'text-ms-bad' : 'text-ms-muted'}`}>{cbm.toFixed(1)} of {cap.cbm} m³ ({pct}%){kg > 0 ? ` · ${Math.round(kg).toLocaleString('en-IN')} of ${cap.kg.toLocaleString('en-IN')} kg` : ''}{pct > 100 ? ' · too full: move an order out' : ''}</p>
                <ul className="mt-3 divide-y divide-ms-line text-sm">
                  {c.orders.map((o) => (
                    <li key={o.id} className="flex items-center gap-2 py-1.5">
                      <Link href={`/orders/${o.id}/export`} className="flex-1 hover:underline"><b>{o.number || '—'}</b> · {o.buyer}</Link>
                      <span className="text-xs text-ms-muted">{o.vol.cbm} m³{o.vol.source === 'estimate' ? ' (estimate)' : ''}</span>
                      {b.can_edit && c.status !== 'sailed' && <button className="text-xs text-ms-muted underline" onClick={() => run(supabase.rpc('os_container_assign', { p_container: c.id, p_order: o.id, p_on: false }))}>Take out</button>}
                    </li>
                  ))}
                  {c.orders.length === 0 && <li className="py-1.5 text-ms-muted">No orders yet.</li>}
                </ul>
                {b.can_edit && (
                  <>
                    <div className="mt-3 flex flex-wrap gap-2">
                      {c.status === 'planned' && <Button size="sm" variant="ghost" onClick={() => run(supabase.rpc('os_container_suggest', { p_container: c.id }), 'Added {n} order(s).')}>Suggest orders</Button>}
                      {c.status === 'planned' && c.orders.length > 0 && <Button size="sm" variant="ghost" onClick={() => run(supabase.rpc('os_container_save', { p: { id: c.id, size: c.size, pod: c.pod, pol: c.pol, planned_on: c.planned_on, status: 'stuffed' } }))}>Mark loaded</Button>}
                      <Button size="sm" variant="ghost" onClick={() => { if (confirm('Cancel this container? Its orders go back to the list.')) run(supabase.rpc('os_container_save', { p: { id: c.id, size: c.size, status: 'cancelled' } })); }}>Cancel</Button>
                    </div>
                    {c.orders.length > 0 && (
                      <div className="mt-3 grid gap-2 rounded-[12px] bg-ms-surface-2 p-3 sm:grid-cols-5">
                        <Input placeholder="Container no." value={s.container_no} onChange={(e) => setSail({ ...sail, [c.id]: { ...s, container_no: e.target.value } })} />
                        <Input placeholder="Seal no." value={s.seal_no} onChange={(e) => setSail({ ...sail, [c.id]: { ...s, seal_no: e.target.value } })} />
                        <Input placeholder="Vessel" value={s.vessel} onChange={(e) => setSail({ ...sail, [c.id]: { ...s, vessel: e.target.value } })} />
                        <Input type="date" value={s.sailed_on} onChange={(e) => setSail({ ...sail, [c.id]: { ...s, sailed_on: e.target.value } })} />
                        <Button size="sm" onClick={() => run(supabase.rpc('os_container_sail', { p_container: c.id, p: s }), 'Sailed. The container details are on each order.')}>It sailed</Button>
                      </div>
                    )}
                  </>
                )}
              </Card>
            );
          })}
          {b.containers.filter((c) => c.status === 'sailed').length > 0 && (
            <Card title="Sailed in the last 60 days">
              <ul className="text-sm">{b.containers.filter((c) => c.status === 'sailed').map((c) => (
                <li key={c.id} className="py-1">{c.label} · {c.container_no} · {c.vessel || '—'} · {shortDate(c.sailed_on)} · {c.orders.length} order(s)</li>
              ))}</ul>
            </Card>
          )}
        </div>

        <Card title={`Not in a container (${free.length})`} subtitle="Export orders going by sea, earliest first.">
          {free.length === 0 ? <p className="text-sm text-ms-muted">Every export order is planned.</p> : (
            <ul className="divide-y divide-ms-line text-sm">{free.map((o) => {
              const fit = open.filter((c) => c.status === 'planned' && (!c.pod || !o.pod || c.pod.toLowerCase() === o.pod.toLowerCase()));
              return (
                <li key={o.id} className="py-2">
                  <div className="flex items-center gap-2">
                    <Link href={`/orders/${o.id}/export`} className="flex-1 hover:underline"><b>{o.number || '—'}</b> · {o.buyer}</Link>
                    {o.ready ? <Badge tone="ok">Ready</Badge> : o.ready_by && <span className="text-xs text-ms-muted">by {shortDate(o.ready_by)}</span>}
                  </div>
                  <p className="text-xs text-ms-muted">{o.pod || 'port not set'} · {o.vol.cbm} m³{o.vol.source === 'estimate' ? ' (estimate' + (o.vol.no_size ? `, ${o.vol.no_size} item(s) without size` : '') + ')' : ` · ${o.vol.boxes} boxes`}{o.vol.kg ? ` · ${Math.round(o.vol.kg)} kg` : ''}</p>
                  {b.can_edit && fit.length > 0 && (
                    <Select className="mt-1" value="" onChange={(e) => e.target.value && run(supabase.rpc('os_container_assign', { p_container: e.target.value, p_order: o.id, p_on: true }))}>
                      <option value="">Put in a container…</option>
                      {fit.map((c) => <option key={c.id} value={c.id}>{c.label} · {b.sizes[c.size]?.name}{c.pod ? ` → ${c.pod}` : ''}</option>)}
                    </Select>
                  )}
                </li>
              );
            })}</ul>
          )}
        </Card>
      </div>
    </>
  );
}
