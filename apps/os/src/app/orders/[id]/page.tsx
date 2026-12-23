'use client';

// One order: the four kickoff checks with their actions (payments, client PO, material approval, site details),
// release (OM; GM/MD may override with a reason), cancel (GM/MD exception), items, timeline and files.
// Every action is checked again on the server.

import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, Select } from '@ms/ui/components';
import { Steps } from '@ms/ui/components';
import { ArrowRight, CalendarDays, ChevronRight, IndianRupee, MapPin, UserRound } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { type Attachment, openAttachment } from '@/lib/files';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import Attachments from '@/components/os/Attachments';
import FileButton from '@/components/orders/FileButton';
import OrderKickoff from '@/components/orders/OrderKickoff';
import OrderFactoryProgress from '@/components/factory/OrderFactoryProgress';
import ProductPhoto from '@/components/products/ProductPhoto';
import { lineText } from '@/lib/lineText';
import { WORK_STATUS, type WorkStatus } from '@/lib/factory';
import { useSignedUrls } from '@/lib/files';
import MaterialStatus from '@/components/purchase/MaterialStatus';
import OutsideWorkStatus from '@/components/purchase/OutsideWorkStatus';
import OrderProgress from '@/components/production/OrderProgress';
import OrderRealCost from '@/components/production/OrderRealCost';
import OrderPlanPanel from '@/components/production/OrderPlanPanel';
import OrderDispatchPanel from '@/components/dispatch/OrderDispatchPanel';
import OrderCustomerPanel from '@/components/dispatch/OrderCustomerPanel';
import OrderServicePanel from '@/components/service/OrderServicePanel';
import OrderExportPanel from '@/components/exports/OrderExportPanel';
import OrderArchitectPanel from '@/components/network/OrderArchitectPanel';
import AskHelp from '@/components/sales/AskHelp';
import ApprovalLinkPanel from '@/components/orders/ApprovalLinkPanel';
import PayLinkPanel from '@/components/orders/PayLinkPanel';
import {
  type FactoryByOrder, type Gate, type OrderRow, type PaymentRow, HANGING, MAT_METHOD, PAY_KIND, PAY_MODE, PO_STATUS,
  STAGE_LABEL, orderRef, orderStage } from '@/lib/orders';
import { money, rpcError, useSalesSettings, when } from '@/lib/sales';
import { BOM_STATUS, BOM_TONE } from '@/lib/production';

interface Line { id: string; quote_line_id: string | null; sort: number; line_kind: string; description: string | null; qty: number; unit_mrp: number | null; discount_pct: number; amount: number | null; customisation_note: string | null; image_path: string | null; product: { name: string; image_path: string | null } | null }
interface MatSet { id: string; line_id: string; qty: number; approved_at: string | null; choices: { slot_key: string; finish: { name: string; code: string | null; image_path?: string | null } | null }[] }
interface Event { id: number; kind: string; body: string | null; created_by_name: string | null; created_at: string }

const today = () => new Date().toISOString().slice(0, 10);

export default function OrderPage() {
  const { id } = useParams<{ id: string }>();
  const access = useWorkspaceAccess();
  const settings = useSalesSettings();
  const [o, setO] = useState<OrderRow | null>(null);
  const [gate, setGate] = useState<Gate | null>(null);
  const [lines, setLines] = useState<Line[]>([]);
  const [sets, setSets] = useState<MatSet[]>([]);
  const [slotNames, setSlotNames] = useState<Record<string, string>>({});
  const [payments, setPayments] = useState<PaymentRow[]>([]);
  const [events, setEvents] = useState<Event[]>([]);
  const [files, setFiles] = useState<Record<string, Attachment>>({});
  const [topExec, setTopExec] = useState(false);
  const [notFound, setNotFound] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [info, setInfo] = useState('');
  const [tick, setTick] = useState(0);
  const [fac, setFac] = useState<FactoryByOrder | null>(null);
  const [tab, setTabState] = useState<Tab>('overview');
  const setTab = (t: Tab) => { setTabState(t); if (typeof window !== 'undefined') history.replaceState(null, '', `#${t}`); };
  useEffect(() => { const h = window.location.hash.slice(1) as Tab; if (h) setTabState(h); }, []);

  const load = useCallback(async () => {
    const { data } = await supabase.from('sales_order_list').select('*').eq('id', id).maybeSingle();
    if (!data) { setNotFound(true); return; }
    const row = data as OrderRow;
    setO(row);
    const [g, ln, pay, ev, te, sl, fo] = await Promise.all([
      supabase.rpc('os_order_gate', { p_order: id }),
      supabase.from('order_lines').select('*, product:products(name, image_path)').eq('order_id', id).order('sort'),
      supabase.from('sales_order_payment_list').select('*').eq('order_id', id).order('created_at'),
      supabase.from('order_event_list').select('*').eq('order_id', id).order('created_at', { ascending: false }).limit(100),
      supabase.rpc('os_is_top_exec'),
      supabase.from('material_slots').select('key, name'),
      supabase.from('mo_by_order').select('*').eq('order_id', id).maybeSingle(),
    ]);
    setFac((fo.data as FactoryByOrder) || null);
    setGate((g.data as Gate) || null);
    const ls = (ln.data as Line[]) || [];
    setLines(ls);
    setPayments((pay.data as PaymentRow[]) || []);
    setEvents((ev.data as Event[]) || []);
    setTopExec(te.data === true);
    setSlotNames(Object.fromEntries(((sl.data as { key: string; name: string }[]) || []).map((s) => [s.key, s.name])));
    const qlIds = ls.map((l) => l.quote_line_id).filter(Boolean) as string[];
    if (qlIds.length) {
      const { data: s } = await supabase.from('quote_line_material_sets')
        .select('id, line_id, qty, approved_at, choices:quote_material_choices(slot_key, finish:finish_options(name, code, image_path))')
        .in('line_id', qlIds).order('sort');
      setSets((s as unknown as MatSet[]) || []);
    } else setSets([]);
    const fileIds = [row.po_attachment_id, row.materials_proof_id, ...((pay.data as PaymentRow[]) || []).map((p) => p.attachment_id)].filter(Boolean) as string[];
    if (fileIds.length) {
      const { data: a } = await supabase.from('attachments').select('*').in('id', fileIds);
      setFiles(Object.fromEntries(((a as Attachment[]) || []).map((x) => [x.id, x])));
    }
    setTick((t) => t + 1);
  }, [id]);
  useEffect(() => { load(); }, [load]);

  const rpc = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setError(''); setInfo('');
    const { error: e } = await supabase.rpc(fn, args);
    setBusy(false);
    if (e) { setError(rpcError(e)); return false; }
    setInfo(ok);
    await load();
    return true;
  };

  const swatches = useSignedUrls('os-catalogue', sets.flatMap((x) => x.choices.map((c) => c.finish?.image_path)));
  useEffect(() => { if (o?.status === 'booked' && !window.location.hash) setTabState('checks'); }, [o?.status]);

  if (notFound) return <Notice>This order doesn&apos;t exist or you can&apos;t see it.</Notice>;
  if (!o) return <p className="text-sm text-ms-muted">Loading…</p>;

  const salesSide = access.can('sales.quotes', 'edit') || access.can('sales.orders', 'edit');
  const verifier = access.can('accounts', 'create') || access.permissions.get('sales.orders:edit') === 'all' || access.isSuperAdmin;
  const payApprover = access.can('accounts', 'approve');
  const booked = o.status === 'booked';
  const live = !o.imported && o.status !== 'cancelled';
  const open = (fid: string | null) => fid && files[fid] && (
    <button className="text-xs font-semibold text-ms-accent hover:underline" onClick={() => openAttachment(files[fid])}>Open file</button>
  );

  const products = lines.filter((l) => l.line_kind === 'product');
  // what the customer actually gets (not delivery, installation or deduction lines): for the photos
  const goods = products.filter((l) => !CHARGE.test(lineText(l.description, l.product?.name).name));
  const stage = orderStage(o, fac);
  // index of the step being worked on now (earlier steps show as done)
  const stageAt = ({ booked: 1, released: 2, in_design: 1, in_production: 2, ready: 3, dispatched: 4, delivered: o.installation_needed ? 6 : 7, closed: 7 } as Record<string, number>)[stage] ?? 1;
  const paidPct = o.amount_total > 0 ? Math.min(100, Math.round((o.paid_verified / o.amount_total) * 100)) : 0;
  const next = nextStep(o, gate, stage, fac);
  // the factory sheet names items its own way ("ZEN CT", "STELLER 1 SEATER SOFA"): find the order line it means
  const photoFor = (name: string) => {
    const a = itemWords(name);
    if (!a.length) return null;
    let best: { l: Line; s: number } | null = null;
    for (const l of goods) {
      const b = itemWords(lineText(l.description, l.product?.name).name);
      if (!b.length || !same(a[0], b[0])) continue; // collection name must match
      const s = a.filter((x) => b.some((y) => same(x, y))).length / Math.max(a.length, b.length);
      if (!best || s > best.s) best = { l, s };
    }
    return best && best.s >= 0.75 ? { own: best.l.image_path, catalogue: best.l.product?.image_path } : null;
  };
  const tabs: [Tab, string, number?][] = [
    ...(live && booked ? [['checks', 'Start-up checks', gate?.open] as [Tab, string, number?]] : []),
    ['overview', 'Overview'], ['items', 'Items', products.length],
    ['factory', 'Factory', fac?.items_total || undefined], ['money', 'Money'], ['files', 'Files and notes'], ['more', 'More'],
  ];
  const current = tabs.some(([k]) => k === tab) ? tab : tabs[0][0];

  return (
    <>
      <div className="mb-3 flex items-center gap-1.5 text-xs text-ms-muted">
        <Link href={booked ? '/orders' : '/orders/all'} className="hover:text-ms-ink hover:underline">{booked ? 'Order start-up' : 'All orders'}</Link>
        {o.lead_id && <><ChevronRight className="h-3 w-3" /><Link href={`/sales/leads/${o.lead_id}`} className="hover:text-ms-ink hover:underline">Enquiry</Link></>}
        <ChevronRight className="h-3 w-3" /><span className="text-ms-ink">{orderRef(o)}</span>
      </div>

      {/* ── Who, what and where it is ─────────────────────────────────────────── */}
      <section className="mb-5 overflow-hidden rounded-ms border border-ms-line/70 bg-ms-surface shadow-ms">
        <div className="flex flex-col gap-5 p-5 md:flex-row md:p-6">
          <PhotoMosaic lines={goods} />
          <div className="min-w-0 flex-1">
            <div className="flex flex-wrap items-center gap-2 text-xs font-semibold text-ms-muted">
              <span>Order {orderRef(o)}</span>
              {o.quote_ref && <><span>·</span><Link href={`/sales/quotes/${o.quote_id}`} className="hover:text-ms-accent hover:underline">Quote {o.quote_ref}</Link></>}
              {o.brand_name && <><span>·</span><span>{o.brand_name}</span></>}
              {o.imported && <span className="rounded-full bg-ms-surface-2 px-2 py-0.5 text-[10px] uppercase tracking-wide">From Odoo</span>}
              {o.order_kind === 'prototype' && <Badge tone="accent">Prototype</Badge>}
            </div>
            <h1 className="mt-1 text-2xl font-bold tracking-tight text-ms-ink md:text-[28px]">{o.contact_name || o.lead_title || orderRef(o)}</h1>
            <div className="mt-1.5 flex flex-wrap gap-x-4 gap-y-1 text-sm text-ms-muted">
              {o.site_city && <span className="inline-flex items-center gap-1"><MapPin className="h-3.5 w-3.5" />{o.site_city}</span>}
              {o.salesperson_name && <span className="inline-flex items-center gap-1"><UserRound className="h-3.5 w-3.5" />{o.salesperson_name}</span>}
              <span className="inline-flex items-center gap-1"><CalendarDays className="h-3.5 w-3.5" />Booked {when(o.order_date, false)}</span>
              {o.segment_code && <span>{settings.segmentName(o.segment_code)}</span>}
            </div>
            <div className="mt-4 flex flex-wrap items-center gap-2">
              <span className={`rounded-full px-3 py-1 text-sm font-bold ${STAGE_PILL[stage] || 'bg-ms-surface-2 text-ms-ink'}`}>{STAGE_LABEL[stage] || stage}</span>
              {o.release_override && <Badge tone="warn">Started before all checks were done</Badge>}
              {o.bom_status && o.bom_status !== 'none' && <Badge tone={BOM_TONE[o.bom_status]}>Materials list: {BOM_STATUS[o.bom_status]}</Badge>}
            </div>
          </div>
          <div className="flex shrink-0 flex-row flex-wrap gap-2 md:flex-col md:items-stretch">
            {o.quote_id && <Link href={`/sales/quotes/${o.quote_id}`}><Button variant="ghost" className="w-full">Open quote</Button></Link>}
            {o.bom_status && o.bom_status !== 'none' && access.can('production', 'view') && <Link href={`/production/orders/${o.id}`}><Button variant="ghost" className="w-full">Materials and steps</Button></Link>}
            {fac?.first_mo_id && access.can('production', 'view') && <Link href={`/production/mo/${fac.first_mo_id}`}><Button variant="ghost" className="w-full">Factory order</Button></Link>}
            {o.status !== 'cancelled' && access.can('sales.quotes', 'create') && <Link href={`/sales/costing/new?order=${o.id}`}><Button variant="ghost" className="w-full">Request costing</Button></Link>}
          </div>
        </div>

        {/* journey + next step */}
        {o.status !== 'cancelled' && (
          <div className="border-t border-ms-line/70 bg-ms-surface-2/40 px-5 pb-4 pt-5 md:px-6">
            <Steps steps={JOURNEY} current={stageAt} />
            {next && (
              <div className="mt-4 flex items-center gap-3 rounded-[12px] bg-ms-accent-soft px-4 py-3">
                <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-ms-accent text-white"><ArrowRight className="h-4 w-4" /></span>
                <div className="text-sm"><span className="font-bold text-ms-accent">Next: </span><span className="font-semibold text-ms-ink">{next}</span></div>
              </div>
            )}
          </div>
        )}

        {/* four facts */}
        <div className="grid grid-cols-2 divide-ms-line/70 border-t border-ms-line/70 md:grid-cols-4 md:divide-x">
          <Fact label="Order value" value={money(o.amount_total)} note={`${o.price_includes_gst ? 'GST included' : '+ GST'} · ${products.length} ${products.length === 1 ? 'item' : 'items'}`} />
          <Fact label="Paid" value={o.imported ? '—' : `${paidPct}%`} note={o.imported ? 'Payments come in at cutover' : `${money(o.paid_verified)} received${o.paid_pending > 0 ? ` · ${money(o.paid_pending)} to verify` : ''}`}
            bar={o.imported ? undefined : paidPct} />
          <Fact label="In the factory" value={fac?.items_total ? `${fac.items_ready} of ${fac.items_total}` : fac ? 'Yes' : '—'}
            note={fac ? `items ready · ${fac.mo_numbers}` : 'Not sent to the factory yet'} bar={fac?.items_total ? Math.round(((fac.items_ready || 0) / fac.items_total) * 100) : undefined} />
          <Fact label="Balance" value={o.imported ? '—' : money(o.balance_due)} note={o.imported ? 'Old order: see Odoo for payments' : `Advance ${Number(o.advance_pct)}%: ${money(o.advance_due)}`} />
        </div>
      </section>

      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {info && <div className="mb-3"><Notice tone="ok">{info}</Notice></div>}
      {o.status === 'cancelled' && <div className="mb-3"><Notice tone="bad">Cancelled {when(o.cancelled_at)}: {o.cancel_reason}</Notice></div>}

      {/* ── Tabs ──────────────────────────────────────────────────────────────── */}
      <div className="sticky top-0 z-10 -mx-1 mb-4 flex gap-1 overflow-x-auto border-b border-ms-line bg-ms-bg/95 px-1 backdrop-blur">
        {tabs.map(([k, label, n]) => (
          <button key={k} onClick={() => setTab(k)}
            className={`-mb-px whitespace-nowrap border-b-2 px-3.5 py-2.5 text-sm font-semibold transition ${current === k ? 'border-ms-accent text-ms-ink' : 'border-transparent text-ms-muted hover:text-ms-ink'}`}>
            {label}{n ? <span className={`ml-1.5 rounded-full px-1.5 py-0.5 text-[11px] ${current === k ? 'bg-ms-accent-soft text-ms-accent' : 'bg-ms-surface-2'}`}>{n}</span> : null}
          </button>
        ))}
      </div>

      <div className="grid gap-5 xl:grid-cols-[1fr_320px]">
        <div className="min-w-0 space-y-4">
          {current === 'checks' && live && gate && (() => { const first = [gate.advance.ok, gate.po.ok, gate.materials.ok, gate.site.ok].findIndex((x: boolean) => !x) + 1 || undefined; return (
            <div className="space-y-3">
              <Check first={first} n={1} title="Advance" ok={gate.advance.ok}
                status={gate.advance.ok ? `Received ${money(gate.advance.verified)} of ${money(gate.advance.due)} due`
                  : `${money(gate.advance.verified)} verified of ${money(gate.advance.due)} due${gate.advance.pending ? ` · ${money(gate.advance.pending)} waiting for Accounts` : ''}`}>
                <PaymentList rows={payments} files={files} approver={payApprover} busy={busy}
                  onDecide={(p, ok, note) => rpc('os_order_payment_verify', { p_payment: p.id, p_approve: ok, p_note: note || null },
                    ok ? 'Payment verified.' : 'Payment declined. The salesperson was told.')} />
                {(salesSide || access.can('accounts', 'create')) && (
                  <PaymentForm key={`pay${tick}`} order={o} busy={busy} suggest={Math.max(o.advance_due - o.paid_verified - o.paid_pending, 0)}
                    onSave={(p) => rpc('os_order_payment_add', p, payApprover ? 'Payment recorded and verified.' : 'Payment recorded. Accounts will verify it.')} />
                )}
              </Check>
              <Check first={first} n={2} title="Client PO or signed quote" ok={gate.po.ok}
                status={`${PO_STATUS[o.po_status]}${o.po_kind ? ` · ${o.po_kind === 'client_po' ? `PO ${o.po_ref || ''}` : 'signed quote'}` : ''}`}>
                {o.po_attachment_id && <div className="mb-2 flex items-center gap-3">{open(o.po_attachment_id)}{o.po_note && <span className="text-xs text-ms-muted">“{o.po_note}”</span>}</div>}
                {o.po_status === 'submitted' && verifier && (
                  <Decide busy={busy} label="Verify document"
                    onDecide={(ok, note) => rpc('os_order_verify_po', { p_order: o.id, p_approve: ok, p_note: note || null }, ok ? 'Client PO verified.' : 'Declined. The salesperson was told.')} />
                )}
                {o.po_status !== 'verified' && o.po_status !== 'submitted' && (salesSide || verifier) && (
                  <PoForm key={`po${tick}`} orderId={o.id} busy={busy}
                    onSave={(kind, att, ref) => rpc('os_order_submit_po', { p_order: o.id, p_kind: kind, p_attachment: att, p_ref: ref || null }, 'Uploaded. Admin or Accounts will verify it.')} />
                )}
              </Check>
              <Check first={first} n={3} title="Materials approved by the customer" ok={gate.materials.ok}
                status={o.materials_status === 'approved' ? `Approved ${when(o.materials_approved_at)} · ${MAT_METHOD[o.materials_method || ''] || ''}`
                  : gate.materials.gaps.length ? `${gate.materials.gaps.length} item(s) still need a finish choice for every piece` : 'Finish choices complete · customer approval not recorded yet'}>
                <MaterialSummary lines={lines} sets={sets} slotNames={slotNames} gaps={gate.materials.gaps} />
                {o.materials_proof_id && <div className="mt-2">{open(o.materials_proof_id)}</div>}
                {salesSide && o.materials_status === 'open' && (
                  <div className="mt-3 space-y-3 border-t border-ms-line pt-3">
                    {o.quote_id && <Link href={`/sales/quotes/${o.quote_id}`} className="text-sm font-semibold text-ms-accent hover:underline">Choose or change materials on the quote →</Link>}
                    <MaterialApprove key={`mat${tick}`} orderId={o.id} busy={busy} disabled={gate.materials.gaps.length > 0}
                      onSave={(method, proof, note) => rpc('os_order_materials_approve', { p_order: o.id, p_method: method, p_proof: proof, p_note: note || null }, 'Customer approval recorded. Materials are locked.')} />
                  </div>
                )}
                {salesSide && o.materials_status === 'approved' && (
                  <Reason busy={busy} button="Reopen materials" placeholder="Why the customer wants a change"
                    onSave={(r) => rpc('os_order_materials_reopen', { p_order: o.id, p_reason: r }, 'Materials reopened for changes.')} />
                )}
              </Check>
              <Check first={first} n={4} title="Site details" ok={gate.site.ok} status={gate.site.ok ? 'All captured' : `Missing: ${gate.site.missing.join(', ')}`}>
                <SiteForm key={`site${tick}`} order={o} busy={busy} editable={salesSide}
                  onSave={(p) => rpc('os_order_set_site', { p_order: o.id, p }, 'Site details saved.')} />
              </Check>
              <Card title="Release to design and production">
                <p className="mb-3 text-sm text-ms-muted">{gate.all_ok ? 'All four checks are done.' : `${gate.open} check${gate.open === 1 ? ' is' : 's are'} still open. The Operations Manager starts the order once all are done.`}</p>
                {access.can('sales.orders', 'approve') && gate.all_ok && (
                  <Button variant="accent" disabled={busy}
                    onClick={() => confirm('Release this order to design and production?') && rpc('os_order_release', { p_order: o.id }, 'Released. Design and production can start.')}>Release order</Button>
                )}
                {topExec && !gate.all_ok && (
                  <Reason busy={busy} button="Release with checks open" placeholder="Reason (GM/MD override, recorded)" danger
                    onSave={(r) => rpc('os_order_release', { p_order: o.id, p_override_reason: r }, 'Started before all checks were done. The reason is on the timeline.')} />
                )}
              </Card>
            </div>
          ); })()}

          {current === 'overview' && <>
            {live && !booked && <OrderKickoff orderId={o.id} lines={lines} canRaise={salesSide || access.can('sales.orders', 'view')} canOpenDesign={access.can('design', 'view')} onChanged={load} />}
            <Card title="What the customer bought" actions={goods.length > 4 ? <button className="text-xs font-semibold text-ms-accent hover:underline" onClick={() => setTab('items')}>All {products.length} items →</button> : undefined}>
              <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
                {goods.slice(0, 4).map((l) => { const t = lineText(l.description, l.product?.name); return (
                  <button key={l.id} onClick={() => setTab('items')} className="group text-left">
                    <ProductPhoto own={l.image_path} catalogue={l.product?.image_path} name={t.name} size="xl" className="!h-36 !w-full transition group-hover:opacity-90" />
                    <div className="mt-2 line-clamp-2 text-sm font-semibold leading-snug">{t.name}</div>
                    <div className="text-xs text-ms-muted">× {Number(l.qty)} · {money(l.amount)}</div>
                  </button>
                ); })}
              </div>
            </Card>
            {fac && (
              <Card title="In the factory" actions={<button className="text-xs font-semibold text-ms-accent hover:underline" onClick={() => setTab('factory')}>Item by item →</button>}>
                <div className="flex flex-wrap items-center gap-4">
                  <div className="text-3xl font-bold tabular-nums">{fac.items_ready ?? 0}<span className="text-lg text-ms-muted"> / {fac.items_total || '—'}</span></div>
                  <div className="min-w-[200px] flex-1">
                    <div className="text-sm font-semibold">items ready · {STAGE_LABEL[fac.factory_stage || 'in_production']}</div>
                    <div className="mt-1.5 h-2 overflow-hidden rounded-full bg-ms-surface-2"><div className="h-full rounded-full bg-ms-ok" style={{ width: `${fac.items_total ? ((fac.items_ready || 0) / fac.items_total) * 100 : 0}%` }} /></div>
                    <div className="mt-1 text-xs text-ms-muted">{fac.mo_numbers}{fac.work_status ? ` · ${WORK_STATUS[fac.work_status as WorkStatus] || ''}` : ''}</div>
                  </div>
                </div>
              </Card>
            )}
            <Card title="Latest" actions={events.length > 4 ? <button className="text-xs font-semibold text-ms-accent hover:underline" onClick={() => setTab('files')}>Full timeline →</button> : undefined}>
              <Timeline events={events.slice(0, 4)} />
            </Card>
          </>}

          {current === 'items' && (
            <div className="space-y-3">
              {lines.map((l) => l.line_kind !== 'product' ? (
                l.line_kind === 'section' ? <h3 key={l.id} className="pt-2 text-xs font-bold uppercase tracking-wider text-ms-muted">{l.description}</h3>
                  : <p key={l.id} className="text-xs italic text-ms-muted">{l.description}</p>
              ) : <ItemCard key={l.id} line={l} sets={sets.filter((s) => s.line_id === l.quote_line_id)} slotNames={slotNames} swatches={swatches} />)}
              <div className="flex justify-end gap-8 rounded-ms bg-ms-surface-2/60 px-5 py-3 text-sm">
                <span className="text-ms-muted">{products.length} items</span>
                <span>Total <b className="ml-2 text-base">{money(o.amount_total)}</b></span>
              </div>
            </div>
          )}

          {current === 'factory' && <>
            <OrderFactoryProgress orderId={o.id} canOpenMo={access.can('production', 'view')} photoFor={photoFor} />
            {o.bom_status === 'locked' && <OrderProgress orderId={o.id} />}
            {o.bom_status === 'locked' && <MaterialStatus orderId={o.id} locked />}
            {o.bom_status === 'locked' && <OutsideWorkStatus orderId={o.id} />}
            {live && <OrderPlanPanel orderId={o.id} />}
          </>}

          {current === 'money' && <>
            <Card title="Payments">
              {o.imported ? <p className="text-sm text-ms-muted">This order came from Odoo. Its payments are added at cutover.</p> : <>
                <PaymentList rows={payments} files={files} approver={payApprover} busy={busy}
                  onDecide={(p, ok, note) => rpc('os_order_payment_verify', { p_payment: p.id, p_approve: ok, p_note: note || null }, ok ? 'Payment verified.' : 'Payment declined. The salesperson was told.')} />
                {live && (salesSide || access.can('accounts', 'create')) && (
                  <PaymentForm key={`pay2${tick}`} order={o} busy={busy} suggest={Math.max(o.balance_due - o.paid_pending, 0)}
                    onSave={(p) => rpc('os_order_payment_add', p, payApprover ? 'Payment recorded and verified.' : 'Payment recorded. Accounts will verify it.')} />
                )}
              </>}
            </Card>
            {live && (salesSide || access.can('accounts', 'edit')) && o.balance_due > 0 && (
              <PayLinkPanel orderId={o.id} number={o.number} customer={o.contact_name} phone={o.phone_visible ? o.site_contact_phone : null} />)}
          </>}

          {current === 'files' && <>
            <Attachments entityType="order" entityId={o.id} canAdd={live && (salesSide || verifier)} canRemove={payApprover} title="Files on this order" />
            <Card title="Timeline">
              <Timeline events={events} />
              {(salesSide || verifier) && o.status !== 'cancelled' && (
                <Reason busy={busy} button="Add note" placeholder="Note for the team (shows on the timeline)"
                  onSave={(t) => rpc('os_order_note', { p_order: o.id, p_body: t }, 'Note added.')} />
              )}
            </Card>
            {live && salesSide && <AskHelp orderId={o.id} compact />}
          </>}

          {current === 'more' && <>
            {live && ['in_production', 'ready', 'dispatched', 'delivered'].includes(o.status) && (
              <OrderDispatchPanel orderId={o.id} customerPhone={o.phone_visible ? o.site_contact_phone : null} />)}
            {live && !['booked', 'cancelled'].includes(o.status) && (
              <OrderCustomerPanel orderId={o.id} status={o.status} number={o.number} contactName={o.contact_name} phone={o.phone_visible ? o.site_contact_phone : null} />)}
            {live && salesSide && !['delivered', 'closed', 'cancelled'].includes(o.status) && (
              <ApprovalLinkPanel orderId={o.id} customer={o.contact_name} phone={o.phone_visible ? o.site_contact_phone : null} approved={o.materials_status === 'approved'} />)}
            {o.status !== 'cancelled' && <OrderArchitectPanel orderId={o.id} />}
            {live && <OrderExportPanel orderId={o.id} />}
            {o.bom_status === 'locked' && <OrderRealCost orderId={o.id} />}
            {topExec && live && !['dispatched', 'delivered', 'closed'].includes(o.status) && (
              <Card title="Cancel order">
                <p className="mb-2 text-xs text-ms-muted">Confirmed orders are non-cancellable. Only the GM or MD can make an exception. Refunds are handled by Accounts.</p>
                <Reason busy={busy} button="Cancel this order" placeholder="Reason (required)" danger
                  onSave={(r) => confirm('Cancel this order? This cannot be undone.') && rpc('os_order_cancel', { p_order: o.id, p_reason: r }, 'Order cancelled.')} />
              </Card>
            )}
          </>}
        </div>

        {/* ── Always at hand ───────────────────────────────────────────────────── */}
        <aside className="space-y-4">
          <Card title="Customer and site" icon={<MapPin />}>
            <dl className="space-y-2 text-sm">
              <Row k="Customer" v={o.contact_name || '—'} />
              {o.site_contact_name && <Row k="Site contact" v={o.site_contact_name} />}
              {o.site_contact_phone && <Row k="Phone" v={o.phone_visible ? <a href={`tel:${o.site_contact_phone}`} className="text-ms-accent hover:underline">{o.site_contact_phone}</a> : o.site_contact_phone} />}
              <Row k="Site" v={[o.site_address, o.site_city, o.site_pincode].filter(Boolean).join(', ') || <span className="text-ms-muted">Not given yet</span>} />
              {o.installation_needed != null && <Row k="Installation" v={o.installation_needed ? 'By us' : 'Delivery only'} />}
            </dl>
            {live && !booked && access.can('sales.orders', 'edit') && (
              <details className="mt-3 text-sm"><summary className="cursor-pointer font-semibold text-ms-accent">Change site details</summary>
                <div className="mt-3"><SiteForm key={`site2${tick}`} order={o} busy={busy} editable onSave={(p) => rpc('os_order_set_site', { p_order: o.id, p }, 'Site details saved.')} /></div>
              </details>
            )}
          </Card>
          <Card title="Money" icon={<IndianRupee />}>
            <dl className="space-y-1.5 text-sm">
              <Row k="Order value" v={<span className="font-bold">{money(o.amount_total)}</span>} />
              <Row k="GST" v={o.price_includes_gst ? 'Included' : 'Extra'} />
              <Row k={`Advance (${Number(o.advance_pct)}%)`} v={money(o.advance_due)} />
              {!o.imported && <>
                <Row k="Received" v={<span className="text-ms-ok">{money(o.paid_verified)}</span>} />
                {o.paid_pending > 0 && <Row k="Waiting for Accounts" v={<span className="text-ms-warn">{money(o.paid_pending)}</span>} />}
                <Row k="Balance" v={<b>{money(o.balance_due)}</b>} />
              </>}
            </dl>
          </Card>
          {(o.imported || ['dispatched', 'delivered', 'closed'].includes(o.status)) && o.status !== 'cancelled' && <OrderServicePanel orderId={o.id} />}
          {o.released_at && !o.imported && (
            <Card title="Started"><p className="text-sm">{when(o.released_at)}</p>
              {o.release_reason && <p className="mt-1 text-sm text-ms-warn">Started before all checks were done: {o.release_reason}</p>}</Card>
          )}
          {o.imported && <p className="px-1 text-xs text-ms-muted">Imported from Odoo ({o.legacy_number}){o.legacy_stage ? `. Last Odoo stage: ${o.legacy_stage}` : ''}.</p>}
        </aside>
      </div>
    </>
  );
}

const ITEM_ALIAS: Record<string, string[]> = { CT: ['CENTER', 'TABLE'], ST: ['SIDE', 'TABLE'], CENTRE: ['CENTER'], ONE: ['1'], SINGLE: ['1'],
  TWO: ['2'], DOUBLE: ['2'], THREE: ['3'], SEATER: [], SOFA: ['SOFA'], SET: [] };
const itemWords = (s: string) => s.toUpperCase().replace(/(\d)/g, ' $1 ').split(/[^A-Z0-9]+/).filter((w) => w.length > 0 && w !== '-')
  .flatMap((w) => ITEM_ALIAS[w] ?? [w]).filter((w) => w.length > 1 || /\d/.test(w));
const same = (x: string, y: string) => x === y || (x.length > 4 && y.length > 4 && x.slice(0, 5) === y.slice(0, 5));
const CHARGE = /delivery|installation charge|transport|freight|deduction|discount|packing charge/i;
type Tab = 'checks' | 'overview' | 'items' | 'factory' | 'money' | 'files' | 'more';
const JOURNEY = ['Booked', 'Started', 'In the factory', 'Ready', 'On the way', 'Delivered', 'Installed'];
const STAGE_PILL: Record<string, string> = {
  booked: 'bg-ms-warn/15 text-ms-warn', released: 'bg-ms-info/15 text-ms-info', in_design: 'bg-ms-accent-soft text-ms-accent',
  in_production: 'bg-ms-accent-soft text-ms-accent', ready: 'bg-ms-ok/15 text-ms-ok', dispatched: 'bg-ms-info/15 text-ms-info',
  delivered: 'bg-ms-ok/15 text-ms-ok', closed: 'bg-ms-surface-2 text-ms-ink', cancelled: 'bg-ms-bad/15 text-ms-bad',
};

// eslint-disable-next-line @typescript-eslint/no-explicit-any
function nextStep(o: any, gate: any, stage: string, fac: FactoryByOrder | null): string {
  if (o.status === 'booked' && gate) {
    if (!gate.advance.ok) return gate.advance.pending ? 'Accounts to verify the advance payment' : 'Record the advance payment from the customer';
    if (!gate.po.ok) return o.po_status === 'submitted' ? "Admin or Accounts to check the customer's PO or signed quote" : "Upload the customer's PO or signed quote";
    if (!gate.materials.ok) return gate.materials.gaps.length ? 'Choose a finish for every piece on the quote' : "Record the customer's approval of the materials";
    if (!gate.site.ok) return 'Fill in the site details';
    return 'Operations to release the order to design and production';
  }
  if (stage === 'in_design') return 'Design team is preparing the drawings for approval';
  if (stage === 'in_production') return fac?.items_total ? `The factory is making it: ${fac.items_ready} of ${fac.items_total} items ready` : 'Being made in the factory';
  if (stage === 'ready') return o.imported ? 'Ready in the factory: plan delivery with the customer' : o.balance_due > 1 ? 'Collect the balance, then pack and ship' : 'Pack, raise the invoice and ship';
  if (stage === 'dispatched') return 'On the way to the customer';
  if (stage === 'delivered') return o.imported ? '' : o.installation_needed ? 'Installation by the team, then customer sign-off' : 'Share the customer link for the warranty card';
  if (stage === 'released') return o.imported ? 'Not found in the factory sheet yet: check with the factory' : '';
  return '';
}

function Fact({ label, value, note, bar }: { label: string; value: string; note?: string; bar?: number }) {
  return (
    <div className="px-5 py-4 md:px-6">
      <div className="text-[11px] font-bold uppercase tracking-wider text-ms-muted">{label}</div>
      <div className="mt-1 text-xl font-bold tabular-nums text-ms-ink">{value}</div>
      {bar != null && <div className="mt-1.5 h-1.5 overflow-hidden rounded-full bg-ms-surface-2"><div className="h-full rounded-full bg-ms-ok" style={{ width: `${bar}%` }} /></div>}
      {note && <div className="mt-1 truncate text-xs text-ms-muted" title={note}>{note}</div>}
    </div>
  );
}

function PhotoMosaic({ lines }: { lines: Line[] }) {
  const shown = lines.slice(0, 4);
  if (!shown.length) return null;
  if (shown.length === 1) return <ProductPhoto own={shown[0].image_path} catalogue={shown[0].product?.image_path} name={lineText(shown[0].description).name} size="xl" className="!h-36 !w-36" />;
  return (
    <div className="grid w-36 shrink-0 grid-cols-2 content-start gap-1">
      {shown.map((l, i) => (
        <div key={l.id} className="relative">
          <ProductPhoto own={l.image_path} catalogue={l.product?.image_path} name={lineText(l.description).name} size="lg" rounded="rounded-[8px]" className="!h-[70px] !w-[70px]" />
          {i === 3 && lines.length > 4 && <span className="absolute inset-0 flex items-center justify-center rounded-[8px] bg-black/45 text-sm font-bold text-white">+{lines.length - 3}</span>}
        </div>
      ))}
    </div>
  );
}

function ItemCard({ line: l, sets, slotNames, swatches }: { line: Line; sets: MatSet[]; slotNames: Record<string, string>; swatches: Record<string, string> }) {
  const t = lineText(l.description, l.product?.name);
  return (
    <article className="flex flex-col gap-4 rounded-ms border border-ms-line/70 bg-ms-surface p-4 shadow-ms sm:flex-row">
      <ProductPhoto own={l.image_path} catalogue={l.product?.image_path} name={t.name} size="xl" className="!h-40 !w-full sm:!w-40" />
      <div className="min-w-0 flex-1">
        <div className="flex flex-wrap items-start justify-between gap-3">
          <div className="min-w-0">
            {t.brand && <div className="text-[11px] font-bold uppercase tracking-wider text-ms-accent">{t.brand}</div>}
            <h3 className="text-base font-bold leading-snug">{t.name}</h3>
            {t.size && <div className="mt-0.5 text-sm text-ms-muted">{t.size}</div>}
          </div>
          <div className="text-right">
            <div className="text-lg font-bold tabular-nums">{money(l.amount)}</div>
            <div className="text-xs text-ms-muted">{Number(l.qty)} × {money(l.unit_mrp)}{Number(l.discount_pct) ? ` · ${Number(l.discount_pct)}% off` : ''}</div>
          </div>
        </div>
        {t.specs.length > 0 && (
          <dl className="mt-3 grid gap-x-6 gap-y-1 text-sm sm:grid-cols-2">
            {t.specs.map((s, i) => <div key={i} className="flex gap-2"><dt className="shrink-0 text-ms-muted">{s.label}</dt><dd className="min-w-0 font-medium">{s.value}</dd></div>)}
          </dl>
        )}
        {(t.notes.length > 0 || l.customisation_note) && (
          <div className="mt-2 rounded-[10px] bg-ms-warn/10 px-3 py-2 text-xs text-ms-ink">{[l.customisation_note, ...t.notes].filter(Boolean).join(' · ')}</div>
        )}
        {sets.length > 0 && (
          <div className="mt-3 space-y-2 border-t border-ms-line/70 pt-3">
            {sets.map((s, i) => (
              <div key={s.id}>
                <div className="mb-1 text-xs font-semibold text-ms-muted">Finish choice {sets.length > 1 ? i + 1 : ''} · {Number(s.qty)} {Number(s.qty) === 1 ? 'piece' : 'pieces'}{s.approved_at ? ' · approved' : ''}</div>
                <div className="flex flex-wrap gap-2">
                  {s.choices.map((c, j) => (
                    <span key={j} className="inline-flex items-center gap-1.5 rounded-full border border-ms-line bg-ms-surface-2/60 py-0.5 pl-0.5 pr-2.5 text-xs">
                      {c.finish?.image_path && swatches[c.finish.image_path] ? <img src={swatches[c.finish.image_path]} alt="" className="h-5 w-5 rounded-full object-cover" />
                        : <span className="h-5 w-5 rounded-full bg-ms-line" />}
                      <span className="text-ms-muted">{slotNames[c.slot_key] || c.slot_key}</span> <b className="font-semibold">{c.finish?.name || '—'}</b>
                    </span>
                  ))}
                </div>
              </div>
            ))}
          </div>
        )}
      </div>
    </article>
  );
}

function Timeline({ events }: { events: Event[] }) {
  if (!events.length) return <p className="text-sm text-ms-muted">Nothing yet.</p>;
  return (
    <ol className="relative space-y-3 border-l border-ms-line pl-5">
      {events.map((e) => (
        <li key={e.id} className="relative text-sm">
          <span className="absolute -left-[25px] top-1.5 h-2.5 w-2.5 rounded-full border-2 border-ms-surface bg-ms-accent" />
          <div>{e.body || e.kind.replace(/_/g, ' ')}</div>
          <div className="text-xs text-ms-muted">{e.created_by_name || 'System'} · {when(e.created_at)}</div>
        </li>
      ))}
    </ol>
  );
}

function Row({ k, v }: { k: string; v: React.ReactNode }) {
  return <div className="flex justify-between gap-3"><dt className="shrink-0 text-ms-muted">{k}</dt><dd className="min-w-0 text-right">{v}</dd></div>;
}

function Check({ n, title, ok, status, children, first }: { n: number; title: string; ok: boolean; status: string; children: React.ReactNode; first?: number }) {
  return (
    <details open={!ok && (first === undefined || first === n)} className={`group rounded-ms border bg-ms-surface shadow-ms ${ok ? 'border-ms-ok/30' : 'border-ms-line/70'}`}>
      <summary className="flex cursor-pointer list-none items-start gap-3 px-5 py-4">
        <span className={`flex h-7 w-7 shrink-0 items-center justify-center rounded-full text-xs font-bold ${ok ? 'bg-ms-ok text-white' : 'bg-ms-accent-soft text-ms-accent'}`}>{ok ? '✓' : n}</span>
        <div className="min-w-0 flex-1">
          <h2 className="text-[15px] font-bold">{title}</h2>
          <p className={`text-xs ${ok ? 'text-ms-ok' : 'text-ms-muted'}`}>{status}</p>
        </div>
        <span className="text-xs font-semibold text-ms-muted group-open:hidden">{ok ? 'Done · show' : 'Show'}</span>
      </summary>
      <div className="border-t border-ms-line/70 px-5 py-4">{children}</div>
    </details>
  );
}

function Decide({ busy, label, onDecide }: { busy: boolean; label: string; onDecide: (ok: boolean, note: string) => void }) {
  const [note, setNote] = useState('');
  return (
    <div className="mb-2 flex flex-wrap items-center gap-2">
      <Input placeholder="Note (needed to decline)" value={note} onChange={(e) => setNote(e.target.value)} className="h-8 w-full sm:w-64" />
      <Button size="sm" disabled={busy} onClick={() => onDecide(true, note)}>{label}</Button>
      <Button size="sm" variant="ghost" disabled={busy || !note.trim()} onClick={() => onDecide(false, note)}>Decline</Button>
    </div>
  );
}

function Reason({ busy, button, placeholder, danger, onSave }:
  { busy: boolean; button: string; placeholder: string; danger?: boolean; onSave: (r: string) => unknown }) {
  const [r, setR] = useState('');
  return (
    <div className="mt-3 flex flex-col gap-2 sm:flex-row">
      <Input value={r} onChange={(e) => setR(e.target.value)} placeholder={placeholder} />
      <Button size="sm" variant={danger ? 'danger' : 'ghost'} disabled={busy || !r.trim()}
        onClick={async () => { if (await onSave(r.trim())) setR(''); }} className="shrink-0">{button}</Button>
    </div>
  );
}

function PaymentList({ rows, files, approver, busy, onDecide }: {
  rows: PaymentRow[]; files: Record<string, Attachment>; approver: boolean; busy: boolean;
  onDecide: (p: PaymentRow, ok: boolean, note: string) => void;
}) {
  const [notes, setNotes] = useState<Record<string, string>>({});
  if (!rows.length) return <p className="text-sm text-ms-muted">No payments recorded yet.</p>;
  return (
    <ul className="divide-y divide-ms-line">
      {rows.map((p) => (
        <li key={p.id} className="py-2 text-sm">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div>
              <span className="font-semibold">{money(p.amount)}</span>
              <span className="text-ms-muted"> · {PAY_MODE[p.mode]} · {PAY_KIND[p.kind]} · {when(p.received_on, false)}</span>
              {p.reference && <span className="ml-1 font-mono text-xs">{p.reference}</span>}
              {p.attachment_id && files[p.attachment_id] && (
                <button className="ml-2 text-xs font-semibold text-ms-accent hover:underline" onClick={() => openAttachment(files[p.attachment_id!])}>Proof</button>
              )}
            </div>
            <div className="text-right text-xs">
              <Badge tone={p.status === 'verified' ? 'ok' : p.status === 'rejected' ? 'bad' : 'warn'}>
                {p.status === 'verified' ? 'Verified' : p.status === 'rejected' ? 'Declined' : 'Waiting for Accounts'}</Badge>
              {p.voucher_number && <div className="mt-0.5 font-mono text-ms-muted">{p.voucher_number}</div>}
            </div>
          </div>
          {p.decision_note && <div className="text-xs text-ms-muted">“{p.decision_note}”</div>}
          {p.status === 'pending' && approver && (
            <div className="mt-1.5 flex flex-wrap gap-2">
              <Input placeholder="Note (needed to decline)" value={notes[p.id] || ''} className="h-8 w-full sm:w-56"
                onChange={(e) => setNotes({ ...notes, [p.id]: e.target.value })} />
              <Button size="sm" disabled={busy} onClick={() => onDecide(p, true, notes[p.id] || '')}>Verify</Button>
              <Button size="sm" variant="ghost" disabled={busy || !(notes[p.id] || '').trim()} onClick={() => onDecide(p, false, notes[p.id])}>Decline</Button>
            </div>
          )}
        </li>
      ))}
    </ul>
  );
}

function PaymentForm({ order, busy, suggest, onSave }: {
  order: OrderRow; busy: boolean; suggest: number; onSave: (p: Record<string, unknown>) => Promise<boolean>;
}) {
  const [show, setShow] = useState(false);
  const [mode, setMode] = useState('upi');
  const [kind, setKind] = useState(order.paid_verified >= order.advance_due ? 'balance' : 'advance');
  const [amount, setAmount] = useState(suggest ? String(Math.round(suggest)) : '');
  const [date, setDate] = useState(today());
  const [ref, setRef] = useState('');
  const [note, setNote] = useState('');
  const [file, setFile] = useState<Attachment | null>(null);
  const needsFile = mode === 'cash' || mode === 'cheque';
  const ok = Number(amount) > 0 && date && (needsFile ? !!file : !!ref.trim());
  if (!show) return <Button size="sm" variant="ghost" className="mt-3" onClick={() => setShow(true)}>+ Record a payment</Button>;
  return (
    <div className="mt-3 space-y-3 rounded-ms bg-ms-surface-2 p-3">
      <div className="grid gap-3 sm:grid-cols-3">
        <Field label="Mode">
          <Select value={mode} onChange={(e) => setMode(e.target.value)}>
            {['upi', 'bank', 'card', 'cash', 'cheque'].map((m) => <option key={m} value={m}>{PAY_MODE[m]}</option>)}
          </Select>
        </Field>
        <Field label="Amount (₹)">
          <Input value={amount} inputMode="decimal" onChange={(e) => setAmount(e.target.value.replace(/[^\d.]/g, ''))} />
        </Field>
        <Field label="Received on">
          <Input type="date" value={date} max={today()} onChange={(e) => setDate(e.target.value)} />
        </Field>
        <Field label="For">
          <Select value={kind} onChange={(e) => setKind(e.target.value)}>
            {Object.entries(PAY_KIND).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
          </Select>
        </Field>
        <Field label={mode === 'cheque' ? 'Cheque number' : needsFile ? 'Receipt number (optional)' : 'UTR / UPI reference'}>
          <Input value={ref} onChange={(e) => setRef(e.target.value)} />
        </Field>
        <Field label={needsFile ? 'Photo of receipt or cheque' : 'Screenshot (optional)'}>
          <FileButton orderId={order.id} label={needsFile ? (mode === 'cash' ? 'Receipt photo' : 'Cheque photo') : 'Payment screenshot'}
            file={file} onFile={setFile} capture={needsFile} />
        </Field>
      </div>
      <Input placeholder="Note (optional)" value={note} onChange={(e) => setNote(e.target.value)} />
      <div className="flex gap-2">
        <Button size="sm" disabled={busy || !ok} onClick={async () => {
          if (await onSave({ p_order: order.id, p_mode: mode, p_amount: Number(amount), p_received_on: date, p_reference: ref || null,
            p_attachment: file?.id || null, p_kind: kind, p_note: note || null })) setShow(false);
        }}>Save payment</Button>
        <Button size="sm" variant="ghost" onClick={() => setShow(false)}>Cancel</Button>
      </div>
      <p className="text-xs text-ms-muted">{needsFile ? 'Cash and cheque need a photo.' : 'Bank, UPI and card need the transaction reference.'} Accounts verifies every payment before it counts.</p>
    </div>
  );
}

function PoForm({ orderId, busy, onSave }: { orderId: string; busy: boolean; onSave: (kind: string, att: string, ref: string) => void }) {
  const [kind, setKind] = useState('client_po');
  const [ref, setRef] = useState('');
  const [file, setFile] = useState<Attachment | null>(null);
  return (
    <div className="space-y-3">
      <div className="flex flex-wrap gap-4 text-sm">
        {[['client_po', 'Client PO'], ['signed_quote', 'Signed quote']].map(([k, v]) => (
          <label key={k} className="flex items-center gap-1.5"><input type="radio" checked={kind === k} onChange={() => setKind(k)} />{v}</label>
        ))}
      </div>
      <div className="grid gap-3 sm:grid-cols-2">
        {kind === 'client_po' && <Field label="PO number"><Input value={ref} onChange={(e) => setRef(e.target.value)} /></Field>}
        <Field label={kind === 'client_po' ? 'PO file' : 'Signed quote (scan or photo)'}>
          <FileButton orderId={orderId} label={kind === 'client_po' ? 'Client PO' : 'Signed quote'} file={file} onFile={setFile} />
        </Field>
      </div>
      <Button size="sm" disabled={busy || !file || (kind === 'client_po' && !ref.trim())} onClick={() => file && onSave(kind, file.id, ref)}>Send for verification</Button>
    </div>
  );
}

function MaterialSummary({ lines, sets, slotNames, gaps }: {
  lines: Line[]; sets: MatSet[]; slotNames: Record<string, string>; gaps: Gate['materials']['gaps'];
}) {
  const products = lines.filter((l) => l.line_kind === 'product');
  // what the customer actually gets (not delivery, installation or deduction lines): for the photos
  const goods = products.filter((l) => !CHARGE.test(lineText(l.description, l.product?.name).name));
  const gapIds = new Set(gaps.map((g) => g.id));
  return (
    <ul className="space-y-3 text-sm">
      {products.map((l) => {
        const ls = sets.filter((s) => s.line_id === l.quote_line_id);
        const covered = ls.reduce((a, s) => a + Number(s.qty), 0);
        return (
          <li key={l.id} className="flex gap-3">
            <ProductPhoto own={l.image_path} catalogue={l.product?.image_path} name={lineText(l.description).name} size="sm" />
            <div className="min-w-0 flex-1">
            <div className="flex items-center justify-between gap-2">
              <span className="font-semibold">{lineText(l.description, l.product?.name).name}</span>
              <span className={`shrink-0 text-xs ${gapIds.has(l.id) ? 'font-semibold text-ms-warn' : 'text-ms-muted'}`}>
                {ls.length ? `${covered} of ${Number(l.qty)} pieces in ${ls.length} finish choice${ls.length > 1 ? 's' : ''}` : gapIds.has(l.id) ? 'No materials yet' : 'No materials needed'}
              </span>
            </div>
            {ls.map((s, i) => (
              <div key={s.id} className="text-xs text-ms-muted">
                Finish choice {i + 1} — {Number(s.qty)} piece{Number(s.qty) === 1 ? '' : 's'}: {s.choices.length
                  ? s.choices.map((c) => `${slotNames[c.slot_key] || c.slot_key} ${c.finish?.name || ''}${c.finish?.code ? ` (${c.finish.code})` : ''}`).join(' · ')
                  : <span className="text-ms-warn">nothing chosen</span>}
              </div>
            ))}
            </div>
          </li>
        );
      })}
    </ul>
  );
}

function MaterialApprove({ orderId, busy, disabled, onSave }: {
  orderId: string; busy: boolean; disabled: boolean; onSave: (method: string, proof: string, note: string) => void;
}) {
  const [method, setMethod] = useState('whatsapp');
  const [file, setFile] = useState<Attachment | null>(null);
  const [note, setNote] = useState('');
  return (
    <div className="space-y-3">
      <p className="text-xs text-ms-muted">Send the material-selection pages to the customer. When they approve, record it here with proof. Materials are then locked.</p>
      <div className="grid gap-3 sm:grid-cols-2">
        <Field label="How did the customer approve?">
          <Select value={method} onChange={(e) => setMethod(e.target.value)}>
            {Object.entries(MAT_METHOD).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
          </Select>
        </Field>
        <Field label="Proof">
          <FileButton orderId={orderId} label="Approval proof" file={file} onFile={setFile} />
        </Field>
      </div>
      <Input placeholder="Note (optional)" value={note} onChange={(e) => setNote(e.target.value)} />
      <Button size="sm" disabled={busy || disabled || !file} onClick={() => file && onSave(method, file.id, note)}>Record customer approval</Button>
      {disabled && <p className="text-xs text-ms-warn">Finish the finish choices on the quote first.</p>}
    </div>
  );
}

function SiteForm({ order: o, busy, editable, onSave }: {
  order: OrderRow; busy: boolean; editable: boolean; onSave: (p: Record<string, unknown>) => void;
}) {
  const [f, setF] = useState({
    site_address: o.site_address || '', site_city: o.site_city || '', site_pincode: o.site_pincode || '',
    site_contact_name: o.site_contact_name || '', site_contact_phone: o.site_contact_phone || '',
    site_ready_date: o.site_ready_date || '', site_access: o.site_access || '',
    installation_needed: o.installation_needed == null ? '' : String(o.installation_needed),
    swing_hanging: o.swing_hanging || '', site_notes: o.site_notes || '',
  });
  const [dirty, setDirty] = useState(false);
  const set = (k: keyof typeof f, v: string) => { setF({ ...f, [k]: v }); setDirty(true); };
  const masked = !o.phone_visible;
  return (
    <div className="space-y-3">
      <div className="grid gap-3 sm:grid-cols-2">
        <div className="sm:col-span-2">
          <Field label="Site address"><Input value={f.site_address} disabled={!editable} onChange={(e) => set('site_address', e.target.value)} /></Field>
        </div>
        <Field label="City"><Input value={f.site_city} disabled={!editable} onChange={(e) => set('site_city', e.target.value)} /></Field>
        <Field label="Pincode"><Input value={f.site_pincode} disabled={!editable} inputMode="numeric" maxLength={6}
          onChange={(e) => set('site_pincode', e.target.value.replace(/\D/g, ''))} /></Field>
        <Field label="Site contact"><Input value={f.site_contact_name} disabled={!editable} onChange={(e) => set('site_contact_name', e.target.value)} /></Field>
        <Field label="Contact phone" hint={masked ? 'Hidden for privacy. Type a new number to replace it.' : undefined}>
          <Input value={f.site_contact_phone} disabled={!editable} inputMode="tel"
            onFocus={() => { if (masked && f.site_contact_phone.includes('•')) set('site_contact_phone', ''); }}
            onChange={(e) => set('site_contact_phone', e.target.value)} /></Field>
        <Field label="Site ready by"><Input type="date" value={f.site_ready_date} disabled={!editable} onChange={(e) => set('site_ready_date', e.target.value)} /></Field>
        <Field label="Installation by us?">
          <Select value={f.installation_needed} disabled={!editable} onChange={(e) => set('installation_needed', e.target.value)}>
            <option value="">Choose…</option><option value="true">Yes, we install</option><option value="false">No, delivery only</option>
          </Select>
        </Field>
        <div className="sm:col-span-2">
          <Field label="Access" hint="Floor, lift size, stairs, parking, working hours">
            <Input value={f.site_access} disabled={!editable} onChange={(e) => set('site_access', e.target.value)} /></Field>
        </div>
        {(o.has_uj || f.swing_hanging) && (
          <Field label="Swing hanging" hint="Ceiling hanging needs a site check before installation">
            <Select value={f.swing_hanging} disabled={!editable} onChange={(e) => set('swing_hanging', e.target.value)}>
              <option value="">Choose…</option>
              {Object.entries(HANGING).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
            </Select>
          </Field>
        )}
        <div className="sm:col-span-2">
          <Field label="Notes for delivery team"><Input value={f.site_notes} disabled={!editable} onChange={(e) => set('site_notes', e.target.value)} /></Field>
        </div>
      </div>
      {editable && (
        <Button size="sm" disabled={busy || !dirty} onClick={() => {
          const p: Record<string, unknown> = { ...f };
          if (masked && f.site_contact_phone.includes('•')) delete p.site_contact_phone;
          onSave(p);
          setDirty(false);
        }}>Save site details</Button>
      )}
    </div>
  );
}
