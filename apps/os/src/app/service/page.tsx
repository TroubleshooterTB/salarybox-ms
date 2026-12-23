'use client';

// Service tickets: problems with delivered orders. Each ticket belongs to the salesperson who sold the order; it shows
// what to do next and turns red when the customer has not been called back or the fix is late.
import Link from 'next/link';
import { useRouter, useSearchParams } from 'next/navigation';
import { Suspense, useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat, Table } from '@ms/ui/components';
import { AlertTriangle, Headphones, ShieldCheck, Zap } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import ProductStrip from '@/components/orders/ProductStrip';
import { useLinePhotos } from '@/components/orders/useLinePhotos';
import { rpcError, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import useStore from '@/store';
import { KIND, STAFF_KINDS, STATUS, nextStep, type TicketKind, type TicketRow } from '@/lib/service';

type Tab = 'mine' | 'open' | 'late' | 'resolved';
interface PickOrder { id: string; number: string | null; contact_name: string | null; site_city: string | null; delivered_at: string | null }

export default function ServicePage() {
  return <Suspense fallback={<p className="text-sm text-ms-muted">Loading…</p>}><Tickets /></Suspense>;
}

function Tickets() {
  const { session } = useStore();
  const me = session?.user?.id;
  const params = useSearchParams();
  const router = useRouter();
  const [rows, setRows] = useState<TicketRow[]>([]);
  const photos = useLinePhotos('tickets', rows.map((t) => t.id));
  const [loaded, setLoaded] = useState(false);
  const [tab, setTab] = useState<Tab>('open');
  const [q, setQ] = useState('');
  const [showNew, setShowNew] = useState(!!params.get('order'));

  const load = useCallback(async () => {
    let s = supabase.from('service_ticket_list').select('*').order('created_at', { ascending: false }).limit(300);
    s = tab === 'resolved' ? s.in('status', ['resolved', 'cancelled']) : s.not('status', 'in', '(resolved,cancelled)');
    const { data } = await s;
    setRows((data as TicketRow[]) || []); setLoaded(true);
  }, [tab]);
  useEffect(() => { load(); }, [load]);

  const shown = useMemo(() => {
    let r = rows;
    if (tab === 'mine') r = r.filter((t) => t.owner_id === me);
    if (tab === 'late') r = r.filter((t) => t.late);
    const k = q.trim().toLowerCase();
    if (k) r = r.filter((t) => [t.number, t.order_number, t.contact_name, t.title, t.site_city, t.owner_name].some((x) => (x || '').toLowerCase().includes(k)));
    return r;
  }, [rows, tab, q, me]);

  const open = rows.filter((t) => t.status !== 'resolved' && t.status !== 'cancelled');
  return (
    <>
      <PageHeader title="Service tickets" subtitle="Problems with delivered orders. The salesperson who sold the order owns the ticket until it is fixed."
        actions={<Button onClick={() => setShowNew(!showNew)}>{showNew ? 'Close' : 'Open a ticket'}</Button>} />
      {showNew && <NewTicket preset={params.get('order') || ''} onDone={(id) => router.push(`/service/${id}`)} />}
      {tab !== 'resolved' && (
        <div className="mb-4 grid grid-cols-2 gap-3 sm:grid-cols-4">
          <Stat label="Open" value={open.length} icon={<Headphones />} tone="accent" />
          <Stat label="Late" value={open.filter((t) => t.late).length} note="call-back or fix overdue" icon={<AlertTriangle />} tone={open.some((t) => t.late) ? 'bad' : 'ok'} />
          <Stat label="Warranty check" value={open.filter((t) => t.status === 'cover_check').length} icon={<ShieldCheck />} />
          <Stat label="Urgent" value={open.filter((t) => t.priority === 'urgent').length} icon={<Zap />} tone={open.some((t) => t.priority === 'urgent') ? 'warn' : 'neutral'} />
        </div>
      )}
      <div className="mb-4 flex flex-wrap gap-2">
        {(['open', 'mine', 'late', 'resolved'] as Tab[]).map((t) => (
          <Button key={t} size="sm" variant={tab === t ? 'primary' : 'ghost'} onClick={() => setTab(t)}>
            {t === 'open' ? 'All open' : t === 'mine' ? 'Mine' : t === 'late' ? 'Late' : 'Resolved'}
          </Button>
        ))}
        <Input className="max-w-xs" value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search customer, order, ticket" />
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? (
        <Card><p className="text-sm text-ms-muted">{tab === 'late' ? 'Nothing late.' : tab === 'resolved' ? 'Nothing resolved yet.' : 'No open tickets.'}</p></Card>
      ) : (
        <Table head={['Ticket', 'Customer', 'Problem', 'Owner', 'Next step', 'Fix by']}>
          {shown.map((t) => (
            <tr key={t.id} className="border-t border-ms-line align-top">
              <td className="py-2 pr-3">
                <Link className="font-medium underline" href={`/service/${t.id}`}>{t.number}</Link>
                <div className="mt-1 flex flex-wrap gap-1">
                  <Badge tone={STATUS[t.status].tone}>{STATUS[t.status].label}</Badge>
                  {t.priority === 'urgent' && <Badge tone="bad">Urgent</Badge>}
                </div>
              </td>
              <td className="py-2 pr-3">{t.contact_name || '—'}<div className="text-xs text-ms-muted">{t.order_number}{t.site_city ? ` · ${t.site_city}` : ''}</div></td>
              <td className="py-2 pr-3">{t.title}<div className="text-xs text-ms-muted">{KIND[t.kind]}{t.in_warranty === true ? ' · in warranty' : t.in_warranty === false ? ' · warranty over' : ''}</div><ProductStrip lines={photos[t.id]} max={3} /></td>
              <td className="py-2 pr-3">{t.owner_name || '—'}</td>
              <td className="py-2 pr-3">{t.status === 'resolved' ? `Resolved ${when(t.resolved_at)}` : nextStep(t)}{t.visit_on && t.status !== 'resolved' ? <div className="text-xs text-ms-muted">Visit {shortDate(t.visit_on)}{t.team_name ? ` · ${t.team_name}` : ''}</div> : null}</td>
              <td className={`py-2 pr-3 whitespace-nowrap ${t.late ? 'font-semibold text-ms-bad' : ''}`}>{t.status === 'resolved' || t.status === 'cancelled' ? '—' : shortDate(t.due_at)}{t.late && <div className="text-xs">late</div>}</td>
            </tr>
          ))}
        </Table>
      )}
    </>
  );
}

function NewTicket({ preset, onDone }: { preset: string; onDone: (id: string) => void }) {
  const [orders, setOrders] = useState<PickOrder[]>([]);
  const [orderId, setOrderId] = useState(preset);
  const [find, setFind] = useState('');
  const [pieces, setPieces] = useState<{ id: string; name: string }[]>([]);
  const [line, setLine] = useState('');
  const [kind, setKind] = useState<TicketKind>('defect');
  const [title, setTitle] = useState('');
  const [body, setBody] = useState('');
  const [urgent, setUrgent] = useState(false);
  const [err, setErr] = useState('');
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    supabase.from('service_order_picker').select('*').order('delivered_at', { ascending: false, nullsFirst: false }).limit(500)
      .then(({ data }) => setOrders((data as PickOrder[]) || []));
  }, []);
  useEffect(() => {
    setLine(''); setPieces([]);
    if (!orderId) return;
    supabase.from('order_lines').select('id, description, products(name)').eq('order_id', orderId).eq('line_kind', 'product').order('sort')
      .then(({ data }) => setPieces(((data as unknown as { id: string; description: string | null; products: { name: string } | null }[]) || [])
        .map((l) => ({ id: l.id, name: l.products?.name || l.description || 'Piece' }))));
  }, [orderId]);

  const list = useMemo(() => {
    const k = find.trim().toLowerCase();
    return (k ? orders.filter((o) => [o.number, o.contact_name, o.site_city].some((x) => (x || '').toLowerCase().includes(k))) : orders).slice(0, 60);
  }, [orders, find]);

  return (
    <Card title="Open a ticket" className="mb-4">
      <div className="grid gap-3 sm:grid-cols-2">
        <Field label="Find the order">
          <Input value={find} onChange={(e) => setFind(e.target.value)} placeholder="Customer, order number or city" />
        </Field>
        <Field label="Order">
          <Select value={orderId} onChange={(e) => setOrderId(e.target.value)}>
            <option value="">Pick the order</option>
            {orderId && !list.some((o) => o.id === orderId) && orders.filter((o) => o.id === orderId).map((o) => (
              <option key={o.id} value={o.id}>{o.number} · {o.contact_name}</option>))}
            {list.map((o) => <option key={o.id} value={o.id}>{o.number} · {o.contact_name}{o.site_city ? ` · ${o.site_city}` : ''}</option>)}
          </Select>
        </Field>
        {pieces.length > 0 && (
          <Field label="Which piece" hint="Leave empty if it is about the whole order">
            <Select value={line} onChange={(e) => setLine(e.target.value)}>
              <option value="">Whole order</option>
              {pieces.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
            </Select>
          </Field>
        )}
        <Field label="Kind of problem">
          <Select value={kind} onChange={(e) => setKind(e.target.value as TicketKind)}>
            {STAFF_KINDS.map((k) => <option key={k} value={k}>{KIND[k]}</option>)}
          </Select>
        </Field>
        <div className="sm:col-span-2">
          <Field label="The problem in one line"><Input value={title} onChange={(e) => setTitle(e.target.value)} placeholder="e.g. Swing chain makes a noise" /></Field>
        </div>
        <div className="sm:col-span-2">
          <Field label="Details (optional)">
            <textarea className="w-full rounded-ms border border-ms-line bg-ms-bg p-2 text-sm" rows={3} value={body} onChange={(e) => setBody(e.target.value)} />
          </Field>
        </div>
        <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={urgent} onChange={(e) => setUrgent(e.target.checked)} /> Urgent (fix within 3 days)</label>
      </div>
      {err && <div className="mt-3"><Notice tone="bad">{err}</Notice></div>}
      <Button className="mt-3" disabled={busy || !orderId || !title.trim()} onClick={async () => {
        setBusy(true); setErr('');
        const { data, error } = await supabase.rpc('os_service_create', { p: { order_id: orderId, line_id: line || null, kind, title, body, priority: urgent ? 'urgent' : 'normal' } });
        setBusy(false);
        if (error) setErr(rpcError(error)); else onDone(data as string);
      }}>Open ticket</Button>
    </Card>
  );
}
