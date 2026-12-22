'use client';

// My day (sales): follow-ups due, new leads waiting for a first call, quotes waiting on approval or expiring,
// costing prices ready to use and questions from Costing.

import CashToClose from '@/components/accounts/CashToClose';
import MyTickets from '@/components/service/MyTickets';
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Button, Card, Notice, PageHeader, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import ContactButtons from '@/components/sales/ContactButtons';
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
        access.can('sales.quotes', 'approve') ? supabase.rpc('os_my_quote_approvals') : Promise.resolve({ data: [], error: null }),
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

  return (
    <>
      <PageHeader title={hello} subtitle="Your follow-ups, new enquiries and quotes for today."
        actions={access.can('sales.leads', 'create') && <Link href="/sales/leads/new"><Button variant="accent">+ New enquiry</Button></Link>} />
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      {!d ? <p className="text-sm text-ms-muted">Loading…</p> : (
        <div className="space-y-5">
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
            <Stat label="Follow-ups today" value={d.due.length} note={overdue.length ? `${overdue.length} overdue` : 'None overdue'} />
            <Stat label="Open leads" value={d.openCount} note={moneyShort(d.openValue) + ' expected'} />
            <Stat label="Won this month" value={moneyShort(d.wonMonth)} />
            {access.can('sales.quotes', 'approve')
              ? <Stat label="Approvals for you" value={<Link href="/sales/approvals" className="hover:underline">{d.approvals}</Link>} />
              : <Stat label="New, not yet called" value={d.fresh.length} />}
          </div>

          <div className="grid gap-5 lg:grid-cols-2">
            <Card title={`Follow-ups due (${d.due.length})`}>
              {d.due.length === 0 ? <Empty text="Nothing due today. Good work." /> : (
                <ul className="divide-y divide-ms-line">
                  {d.due.map((l) => (
                    <li key={l.id} className="flex items-center justify-between gap-3 py-2.5">
                      <Link href={`/sales/leads/${l.id}`} className="min-w-0 flex-1">
                        <div className="truncate text-sm font-semibold">{l.contact_name || l.title}</div>
                        <div className="truncate text-xs text-ms-muted">
                          {settings.stageName(l.stage_code)}{leadSubtitle(l) ? ` · ${leadSubtitle(l)}` : ''}
                        </div>
                        <div className={`text-xs font-semibold ${isOverdue(l.next_followup_at) ? 'text-ms-bad' : 'text-ms-muted'}`}>
                          {isOverdue(l.next_followup_at) ? 'Overdue · ' : ''}{when(l.next_followup_at)}
                        </div>
                      </Link>
                      <ContactButtons lead={l} />
                    </li>
                  ))}
                </ul>
              )}
            </Card>

            <Card title={`New enquiries waiting for a first call (${d.fresh.length})`}>
              {d.fresh.length === 0 ? <Empty text="Every new enquiry has been contacted." /> : (
                <ul className="divide-y divide-ms-line">
                  {d.fresh.map((l) => {
                    const sla = settings.sources.find((s) => s.code === l.source_code)?.sla_minutes || 480;
                    const late = Date.now() - new Date(l.created_at).getTime() > sla * 60000;
                    return (
                      <li key={l.id} className="flex items-center justify-between gap-3 py-2.5">
                        <Link href={`/sales/leads/${l.id}`} className="min-w-0 flex-1">
                          <div className="flex items-center gap-2">
                            <span className="truncate text-sm font-semibold">{l.contact_name || l.title}</span>
                            {l.temperature && <Badge tone={TEMP_TONE[l.temperature]}>{l.temperature}</Badge>}
                          </div>
                          <div className="truncate text-xs text-ms-muted">{settings.sourceName(l.source_code)} · {l.city || '—'}</div>
                          <div className={`text-xs font-semibold ${late ? 'text-ms-bad' : 'text-ms-warn'}`}>
                            {late ? 'Response time missed · ' : 'Call within ' + (sla >= 60 ? `${sla / 60} h` : `${sla} min`) + ' · '}
                            arrived {when(l.created_at)}
                          </div>
                        </Link>
                        <ContactButtons lead={l} />
                      </li>
                    );
                  })}
                </ul>
              )}
            </Card>

            {d.costing.length > 0 && (
              <Card title={`Costing: prices ready and questions (${d.costing.length})`}>
                <ul className="divide-y divide-ms-line">
                  {d.costing.map((c) => (
                    <li key={c.id} className="py-2.5">
                      <Link href={`/sales/costing/${c.id}`} className="flex items-center justify-between gap-3">
                        <div className="min-w-0">
                          <div className="truncate text-sm font-semibold">{c.number} · {c.title}</div>
                          <div className="text-xs text-ms-muted">{c.contact_name || 'No lead'}</div>
                        </div>
                        {c.status === 'need_info' ? <Badge tone="warn">Costing asked you</Badge>
                          : <Badge tone="ok">{money(c.unit_mrp)} · use in quote</Badge>}
                      </Link>
                    </li>
                  ))}
                </ul>
              </Card>
            )}

            <Card title="My quotes needing action">
              {d.drafts.length === 0 ? <Empty text="No drafts waiting on approval." /> : (
                <ul className="divide-y divide-ms-line">
                  {d.drafts.map((q) => (
                    <li key={q.id} className="py-2.5">
                      <Link href={`/sales/quotes/${q.id}`} className="flex items-center justify-between gap-3">
                        <div className="min-w-0">
                          <div className="truncate text-sm font-semibold">{q.number} · {q.contact_name || q.lead_title}</div>
                          <div className="text-xs text-ms-muted">{QUOTE_TYPE[q.quote_type || ''] || 'Quote'} · {money(q.amount_total)} · max disc {q.max_line_discount}%</div>
                        </div>
                        <Badge tone={q.approval_status === 'approved' ? 'ok' : q.approval_status === 'rejected' ? 'bad' : 'warn'}>
                          {q.approval_status === 'approved' ? 'Approved, ready to send' : APPROVAL[q.approval_status]}
                        </Badge>
                      </Link>
                    </li>
                  ))}
                </ul>
              )}
            </Card>

            {(d.orders.length > 0 || access.can('sales.orders', 'view')) && (
              <Card title={`My orders waiting for start-up checks (${d.orders.length})`}>
                {d.orders.length === 0 ? <Empty text="No booked orders waiting." /> : (
                  <ul className="divide-y divide-ms-line">
                    {d.orders.map((o) => (
                      <li key={o.id} className="py-2.5">
                        <Link href={`/orders/${o.id}`} className="block">
                          <div className="flex items-center justify-between gap-3">
                            <div className="truncate text-sm font-semibold">{orderRef(o)} · {o.contact_name || o.lead_title}</div>
                            <span className="shrink-0 text-sm">{money(o.amount_total)}</span>
                          </div>
                          <div className="mt-1"><GateChips order={o} /></div>
                        </Link>
                      </li>
                    ))}
                  </ul>
                )}
              </Card>
            )}

            <Card title="Sent quotes expiring in 3 days">
              {d.expiring.length === 0 ? <Empty text="None expiring soon." /> : (
                <ul className="divide-y divide-ms-line">
                  {d.expiring.map((q) => (
                    <li key={q.id} className="py-2.5">
                      <Link href={`/sales/quotes/${q.id}`} className="flex items-center justify-between gap-3">
                        <div className="min-w-0">
                          <div className="truncate text-sm font-semibold">{q.number} · {q.contact_name || q.lead_title}</div>
                          <div className="text-xs text-ms-muted">{money(q.amount_total)}</div>
                        </div>
                        <span className="text-xs font-semibold text-ms-warn">Valid till {when(q.valid_until, false)}</span>
                      </Link>
                    </li>
                  ))}
                </ul>
              )}
            </Card>
          </div>
        </div>
      )}
    </>
  );
}

function Empty({ text }: { text: string }) {
  return <p className="py-4 text-center text-sm text-ms-muted">{text}</p>;
}
