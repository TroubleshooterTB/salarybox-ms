'use client';

// My day (sales): follow-ups due, new leads waiting for a first call, quotes waiting on approval or expiring,
// costing prices ready to use and questions from Costing.

import CashToClose from '@/components/accounts/CashToClose';
import MyTickets from '@/components/service/MyTickets';
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Button, Card, EmptyState, Notice, PageHeader, Stat } from '@ms/ui/components';
import { BadgeCheck, CheckCircle2, FileText, PhoneCall, Trophy, Users } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import ContactButtons from '@/components/sales/ContactButtons';
import IncentiveCard from '@/components/sales/IncentiveCard';
import { TeamAsksCard } from '@/components/sales/HelpList';
import CollaboratorsDue from '@/components/sales/CollaboratorsDue';
import ReconnectCard from '@/components/sales/Reconnect';
import NudgesCard from '@/components/sales/NudgesCard';
import { PaymentChaseCard } from '@/components/sales/PaymentChase';
import { QuoteRequestsCard } from '@/components/sales/BriefList';
import { LapsingCard, QuietCard } from '@/components/sales/QuoteSend';
import { CalendarClock } from 'lucide-react';
import GateChips from '@/components/orders/GateChips';
import { DelaysToSend } from '@/components/production/PlanCards';
import { type OrderRow, orderRef } from '@/lib/orders';
import {
  type LeadRow, type QuoteRow, APPROVAL, QUOTE_TYPE, TEMP_TONE, isOverdue, money, moneyShort,
  useSalesSettings, when, leadSubtitle } from '@/lib/sales';

interface Data {
  due: LeadRow[]; fresh: LeadRow[]; drafts: QuoteRow[]; expiring: QuoteRow[]; orders: OrderRow[];
  approvals: number; inboxReview: number; costing: { id: string; number: string; title: string; status: string; unit_mrp: number | null; contact_name: string | null }[]; drawings: { id: string; order_id: string; order_ref: string | null; contact_name: string | null; waiting_customer: number }[]; openCount: number; openValue: number; wonMonth: number;
}

export default function MyDay() {
  const { session } = useStore();
  const me = session?.user?.id;
  const access = useWorkspaceAccess();
  const settings = useSalesSettings();
  const [d, setD] = useState<Data | null>(null);
  const [error, setError] = useState('');

  useEffect(() => {
    if (!me) return;
    (async () => {
      const endToday = new Date(); endToday.setHours(23, 59, 59, 999);
      const monthStart = new Date(); monthStart.setDate(1); monthStart.setHours(0, 0, 0, 0);
      const in3 = new Date(); in3.setDate(in3.getDate() + 3);
      const open = ['new', 'qualified', 'site_visit', 'quote_sent', 'negotiation'];
      const [due, fresh, drafts, expiring, appr, openAgg, won, orders, inbox, drawings, costing] = await Promise.all([
        supabase.from('sales_lead_list').select('*').eq('owner_id', me).in('stage_code', open).is('deleted_at', null)
          .lte('next_followup_at', endToday.toISOString()).order('next_followup_at').limit(50),
        supabase.from('sales_lead_list').select('*').eq('owner_id', me).eq('stage_code', 'new').is('first_response_at', null)
          .is('deleted_at', null).is('legacy_odoo_id', null).order('created_at').limit(20),
        supabase.from('sales_quote_list').select('*').eq('salesperson_id', me).eq('state', 'draft')
          .in('approval_status', ['needed', 'rejected', 'approved', 'pending']).order('updated_at', { ascending: false }).limit(20),
        supabase.from('sales_quote_list').select('*').eq('salesperson_id', me).eq('state', 'sent')
          .lte('valid_until', in3.toISOString().slice(0, 10)).order('valid_until').limit(20),
        access.can('sales.quotes', 'approve')
          ? Promise.all([supabase.rpc('os_my_quote_approvals'), supabase.rpc('os_my_terms_approvals')])
              .then(([a, t]) => ({ data: [...((a.data as unknown[]) || []), ...((t.data as unknown[]) || [])], error: a.error }))
          : Promise.resolve({ data: [], error: null }),
        supabase.from('sales_lead_list').select('expected_value').eq('owner_id', me).in('stage_code', open)
          .is('deleted_at', null).eq('archived', false),
        supabase.from('sales_lead_list').select('expected_value').eq('owner_id', me).eq('stage_code', 'won')
          .gte('closed_at', monthStart.toISOString()),
        supabase.from('sales_order_list').select('*').eq('salesperson_id', me).eq('status', 'booked').order('order_date').limit(20),
        access.can('sales.inbox', 'approve')
          ? supabase.from('sales_inbox_list').select('id', { count: 'exact', head: true }).eq('status', 'needs_review')
          : Promise.resolve({ count: 0, error: null }),
        supabase.from('design_job_list').select('id, order_id, order_ref, contact_name, waiting_customer')
          .eq('salesperson_id', me).gt('waiting_customer', 0).limit(20),
        supabase.from('costing_request_list').select('id, number, title, status, unit_mrp, contact_name, used_at')
          .eq('requested_by', me).in('status', ['costed', 'approved', 'need_info']).is('used_at', null).order('updated_at', { ascending: false }).limit(20),
      ]);
      const err = [due, fresh, drafts, expiring, openAgg, won].find((r) => r.error)?.error;
      if (err) setError(err.message);
      const sum = (rows: { expected_value: number | null }[] | null) => (rows || []).reduce((a, r) => a + Number(r.expected_value || 0), 0);
      setD({
        due: (due.data as LeadRow[]) || [], fresh: (fresh.data as LeadRow[]) || [],
        drafts: (drafts.data as QuoteRow[]) || [], expiring: (expiring.data as QuoteRow[]) || [],
        orders: (orders.data as OrderRow[]) || [],
        approvals: ((appr.data as unknown[]) || []).length, inboxReview: inbox.count || 0,
        drawings: (drawings.data as Data['drawings']) || [], costing: (costing.data as Data['costing']) || [],
        openCount: (openAgg.data || []).length, openValue: sum(openAgg.data), wonMonth: sum(won.data),
      });
    })();
  }, [me, access]);

  const hello = new Date().getHours() < 12 ? 'Good morning' : new Date().getHours() < 17 ? 'Good afternoon' : 'Good evening';
  const overdue = d?.due.filter((l) => isOverdue(l.next_followup_at)) || [];
  type Call = { kind: string; lead: LeadRow; why: string; sub: string; tone: 'bad' | 'warn' | 'neutral'; rank: number };
  const calls: Call[] = !d ? [] : [
    ...d.fresh.map((l) => {
      const sla = settings.sources.find((x) => x.code === l.source_code)?.sla_minutes || 480;
      const late = Date.now() - new Date(l.created_at).getTime() > sla * 60000;
      return { kind: 'new', lead: l, rank: late ? 0 : 1, tone: (late ? 'bad' : 'warn') as Call['tone'],
        sub: `New enquiry · ${settings.sourceName(l.source_code)}${l.city ? ` · ${l.city}` : ''}`,
        why: late ? `First call is late · came in ${when(l.created_at)}` : `First call within ${sla >= 60 ? `${sla / 60} h` : `${sla} min`} · came in ${when(l.created_at)}` };
    }),
    ...d.due.filter((l) => !d.fresh.some((f) => f.id === l.id)).map((l) => {
      const late = isOverdue(l.next_followup_at);
      return { kind: 'due', lead: l, rank: late ? 2 : 3, tone: (late ? 'bad' : 'neutral') as Call['tone'],
        sub: `${settings.stageName(l.stage_code)}${leadSubtitle(l) ? ` · ${leadSubtitle(l)}` : ''}`,
        why: `${late ? 'Follow-up overdue' : 'Follow-up today'} · ${when(l.next_followup_at)}` };
    }),
  ].sort((a, b) => a.rank - b.rank);
  type Todo = { key: string; href: string; title: string; sub: string; badge: string; tone: 'ok' | 'warn' | 'bad'; extra?: React.ReactNode };
  const todo: Todo[] = !d ? [] : [
    ...d.drafts.map((q) => ({ key: 'q' + q.id, href: `/sales/quotes/${q.id}`, title: `${q.contact_name || q.lead_title}`,
      sub: `${q.number} · ${QUOTE_TYPE[q.quote_type || ''] || 'Quote'} · ${money(q.amount_total)}`,
      tone: (q.approval_status === 'approved' ? 'ok' : q.approval_status === 'rejected' ? 'bad' : 'warn') as Todo['tone'],
      badge: q.approval_status === 'approved' ? 'Approved · send it' : APPROVAL[q.approval_status] })),
    ...d.costing.map((c) => ({ key: 'c' + c.id, href: `/sales/costing/${c.id}`, title: c.title, sub: `${c.number} · ${c.contact_name || 'No enquiry'}`,
      tone: (c.status === 'need_info' ? 'warn' : 'ok') as Todo['tone'], badge: c.status === 'need_info' ? 'Costing asked you' : `${money(c.unit_mrp)} · use in quote` })),
    ...d.orders.map((o) => ({ key: 'o' + o.id, href: `/orders/${o.id}`, title: `${o.contact_name || o.lead_title}`,
      sub: `${orderRef(o)} · ${money(o.amount_total)}`, tone: 'warn' as const, badge: 'Start-up checks',
      extra: <span className="mt-1 block"><GateChips order={o} /></span> })),
    ...d.expiring.map((q) => ({ key: 'e' + q.id, href: `/sales/quotes/${q.id}`, title: `${q.contact_name || q.lead_title}`,
      sub: `${q.number} · ${money(q.amount_total)}`, tone: 'warn' as const, badge: `Ends ${when(q.valid_until, false)}` })),
  ];
  const quoteCount = todo.length;

  return (
    <>
      <PageHeader title={hello} subtitle="Who to call, and which quotes and orders need you today."
        actions={<div className="flex gap-2">{access.can('sales.quotes', 'create') && <Link href="/sales/quote-requests/new"><Button variant="ghost">{access.can('sales.leads', 'approve') ? 'Ask for a quote' : 'Note a request from the MD'}</Button></Link>}<Link href="/sales/tomorrow"><Button variant="ghost"><CalendarClock className="h-4 w-4" /> Tomorrow&apos;s plan</Button></Link>
          {access.can('sales.leads', 'create') && <Link href="/sales/leads/new"><Button variant="accent">+ New enquiry</Button></Link>}</div>} />
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      {!d ? <p className="text-sm text-ms-muted">Loading…</p> : (
        <div className="space-y-5">
          <QuoteRequestsCard />
          <PaymentChaseCard />
          <LapsingCard />
          <QuietCard />
          {me && <DelaysToSend me={me} />}
          <CashToClose href="/sales/cash" />
          <MyTickets />
          {d.inboxReview > 0 && (
            <Notice tone="warn">
              <Link href="/sales/inbox" className="font-semibold hover:underline">
                {d.inboxReview} {d.inboxReview === 1 ? 'enquiry is' : 'enquiries are'} waiting in the lead inbox
              </Link>{' '}for an owner. The rules could not place {d.inboxReview === 1 ? 'it' : 'them'}.
            </Notice>
          )}
          {d.drawings.length > 0 && (
            <Notice tone="warn">
              Drawings are waiting for your customer&apos;s answer:{' '}
              {d.drawings.map((j, i) => (
                <span key={j.id}>{i > 0 && ', '}<Link href={`/orders/${j.order_id}`} className="font-semibold hover:underline">{j.order_ref} ({j.contact_name})</Link></span>
              ))}. Share them and record the answer on the order.
            </Notice>
          )}
          <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
            <Stat icon={<PhoneCall />} tone={overdue.length ? 'bad' : 'ok'} label="Calls to make today" value={calls.length}
              note={overdue.length ? `${overdue.length} follow-ups overdue` : 'None overdue'} />
            <Stat icon={<Users />} label="Open enquiries" value={d.openCount} note={moneyShort(d.openValue) + ' expected'} />
            <Stat icon={<Trophy />} tone="ok" label="Won this month" value={moneyShort(d.wonMonth)} />
            {access.can('sales.quotes', 'approve')
              ? <Stat icon={<BadgeCheck />} tone={d.approvals ? 'warn' : 'neutral'} label="Discounts and terms to approve"
                  value={<Link href="/sales/approvals" className="hover:underline">{d.approvals}</Link>} />
              : <Stat icon={<FileText />} tone={quoteCount ? 'warn' : 'neutral'} label="Quotes and orders to act on" value={quoteCount} />}
          </div>

          <div className="grid items-start gap-5 xl:grid-cols-[1.35fr_1fr]">
            <Card title="Call these first" subtitle="New enquiries, then overdue follow-ups, then today's" icon={<PhoneCall />}>
              {calls.length === 0 ? <EmptyState icon={<CheckCircle2 />} title="No calls waiting">Every enquiry is contacted and nothing is due today.</EmptyState> : (
                <Short items={calls} n={6} render={(c) => {
                  const l = c.lead;
                  return (
                    <li key={c.kind + l.id} className="flex items-center gap-3 py-3">
                      <Link href={`/sales/leads/${l.id}`} className="flex min-w-0 flex-1 items-center gap-3">
                        <span className={`flex h-10 w-10 shrink-0 items-center justify-center rounded-full text-xs font-bold ${c.tone === 'bad' ? 'bg-ms-bad-soft text-ms-bad' : c.tone === 'warn' ? 'bg-ms-warn-soft text-ms-warn' : 'bg-ms-surface-2 text-ms-muted'}`}>
                          {initials(l.contact_name || l.title)}</span>
                        <span className="min-w-0">
                          <span className="flex items-center gap-2">
                            <span className="truncate text-sm font-bold text-ms-ink">{l.contact_name || l.title}</span>
                            {l.temperature && <Badge tone={TEMP_TONE[l.temperature]}>{l.temperature}</Badge>}
                          </span>
                          <span className="block truncate text-xs text-ms-muted">{c.sub}</span>
                          <span className={`block text-xs font-semibold ${c.tone === 'bad' ? 'text-ms-bad' : c.tone === 'warn' ? 'text-ms-warn' : 'text-ms-muted'}`}>{c.why}</span>
                        </span>
                      </Link>
                      <ContactButtons lead={l} />
                    </li>
                  );
                }} />
              )}
            </Card>

            <div className="space-y-5">
              <TeamAsksCard />
              <ReconnectCard />
              <IncentiveCard />
              <Card title="Quotes and orders" subtitle="Only what needs you" icon={<FileText />}>
                {quoteCount === 0 ? <EmptyState icon={<CheckCircle2 />} title="Nothing waiting">No quotes or orders need you right now.</EmptyState> : (
                  <Short items={todo} n={5} render={(t) => (
                    <li key={t.key} className="py-3">
                      <Link href={t.href} className="flex items-center justify-between gap-3">
                        <span className="min-w-0">
                          <span className="block truncate text-sm font-bold text-ms-ink">{t.title}</span>
                          <span className="block truncate text-xs text-ms-muted">{t.sub}</span>
                          {t.extra}
                        </span>
                        <Badge tone={t.tone}>{t.badge}</Badge>
                      </Link>
                    </li>
                  )} />
                )}
              </Card>
              <NudgesCard />
              {me && <CollaboratorsDue me={me} />}
            </div>
          </div>
        </div>
      )}
    </>
  );
}

function initials(name: string | null) {
  return (name || '?').split(/\s+/).filter(Boolean).slice(0, 2).map((w) => w[0]).join('').toUpperCase();
}

/** Shows the first n rows and a "Show all" link, so a long list does not take over the page. */
function Short<T>({ items, n, render }: { items: T[]; n: number; render: (t: T) => React.ReactNode }) {
  const [all, setAll] = useState(false);
  return (
    <>
      <ul className="divide-y divide-ms-line/70">{(all ? items : items.slice(0, n)).map(render)}</ul>
      {items.length > n && (
        <button onClick={() => setAll(!all)} className="mt-2 text-sm font-bold text-ms-accent hover:underline">
          {all ? 'Show fewer' : `Show all ${items.length}`}</button>
      )}
    </>
  );
}
