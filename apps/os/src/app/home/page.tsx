'use client';

// My day: one page with everything waiting for this person, from every area they work in. Each line is a count of
// what needs doing and opens the list where it gets done. The lists only hold what the person is allowed to see.
import Link from 'next/link';
import { useEffect, useMemo, useState } from 'react';
import { Card, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { useMyMenu, useVisibleAreas } from '@/components/os/AppSidebar';

type Q = any; // a Supabase query being built
interface Line { label: string; href: string; table: string; filter: (q: Q, ctx: Ctx) => Q; tone?: 'bad' | 'warn'; module?: string; action?: 'view' | 'create' | 'edit' | 'approve'; wide?: boolean }
interface Ctx { me: string; today: string; endOfToday: string; in3: string; in7: string }

// Area key (lib/menu.ts) → the lines shown for it.
const LINES: Record<string, Line[]> = {
  mine: [
    { label: 'My tasks still open', href: '/orders/tasks', table: 'order_task_list', filter: (q, c) => q.eq('assigned_to', c.me).eq('status', 'open') },
    { label: '… of them late', href: '/orders/tasks', table: 'order_task_list', filter: (q, c) => q.eq('assigned_to', c.me).eq('status', 'open').eq('overdue', true), tone: 'bad' },
  ],
  sales: [
    { label: 'Follow-ups due today or late', href: '/sales', table: 'sales_lead_list', tone: 'warn',
      filter: (q, c) => q.eq('archived', false).is('deleted_at', null).not('stage_code', 'in', '(won,lost)').lte('next_followup_at', c.endOfToday) },
    { label: 'New enquiries not yet answered', href: '/sales/pipeline', table: 'sales_lead_list', tone: 'bad',
      filter: (q) => q.eq('archived', false).is('deleted_at', null).eq('stage_code', 'new').is('first_response_at', null) },
    { label: 'Open enquiries', href: '/sales/pipeline', table: 'sales_lead_list',
      filter: (q) => q.eq('archived', false).is('deleted_at', null).not('stage_code', 'in', '(won,lost)') },
    { label: 'Discounts waiting for your approval', href: '/sales/approvals', table: 'sales_quote_list', module: 'sales.quotes', action: 'approve', tone: 'warn',
      filter: (q) => q.eq('approval_status', 'pending') },
    { label: 'Sent quotes ending in 3 days', href: '/sales/quotes', table: 'sales_quote_list',
      filter: (q, c) => q.eq('state', 'sent').eq('archived', false).lte('valid_until', c.in3).gte('valid_until', c.today) },
    { label: 'Costing requests priced, ready to use', href: '/sales/costing', table: 'costing_request_list',
      filter: (q) => q.eq('status', 'costed') },
  ],
  orders: [
    { label: 'Orders waiting for start-up', href: '/orders', table: 'sales_order_list', filter: (q) => q.eq('status', 'booked') },
    { label: 'Payments to verify', href: '/orders/payments', table: 'sales_order_payment_list', module: 'accounts', action: 'approve', tone: 'warn', filter: (q) => q.eq('status', 'pending') },
    { label: 'Delay messages to send', href: '/orders/all', table: 'order_delay_notice_list', tone: 'bad', filter: (q) => q.eq('status', 'draft') },
  ],
  costing: [
    { label: 'Costing requests open', href: '/costing', table: 'costing_queue', filter: (q) => q.in('status', ['new', 'in_progress', 'need_info']) },
    { label: '… past their time', href: '/costing', table: 'costing_queue', tone: 'bad', filter: (q) => q.in('status', ['new', 'in_progress']).eq('overdue', true) },
  ],
  design: [
    { label: 'Design jobs open', href: '/design', table: 'design_job_list', filter: (q) => q.in('status', ['open', 'in_progress', 'customer_review']) },
    { label: '… late', href: '/design', table: 'design_job_list', tone: 'bad', filter: (q) => q.in('status', ['open', 'in_progress', 'customer_review']).eq('overdue', true) },
  ],
  factory: [
    { wide: true, module: 'production', label: 'Manufacturing orders open', href: '/production/mo', table: 'mo_list', filter: (q) => q.eq('status', 'open') },
    { label: 'Job cards waiting or running', href: '/production/floor', table: 'job_card_list', filter: (q) => q.in('status', ['ready', 'in_progress']) },
    { label: 'Job cards late', href: '/production/floor', table: 'job_card_list', tone: 'bad', filter: (q) => q.in('status', ['waiting', 'ready', 'in_progress']).eq('late', true) },
    { wide: true, module: 'production', label: 'Failed pieces to decide', href: '/production/rework', table: 'rework_request_list', tone: 'warn', filter: (q) => q.eq('status', 'to_approve') },
    { wide: true, module: 'production', label: 'Material asked for by the floor', href: '/stores/issue', table: 'material_request_list', filter: (q) => q.eq('status', 'open') },
  ],
  purchase: [
    { label: 'Items to buy', href: '/purchase/requests', table: 'purchase_request_list', filter: (q) => q.eq('status', 'open') },
    { label: 'Purchase orders to approve', href: '/purchase/orders', table: 'purchase_order_list', tone: 'warn', filter: (q) => q.eq('status', 'to_approve').eq('can_approve', true) },
    { label: 'Deliveries late', href: '/purchase/orders', table: 'purchase_order_list', tone: 'bad', filter: (q) => q.in('status', ['approved', 'sent', 'partial']).eq('late', true) },
    { label: 'Job work late back', href: '/purchase/outside', table: 'job_work_challan_list', tone: 'bad', filter: (q) => q.eq('late', true) },
  ],
  stores: [
    { label: 'Deliveries due today or late', href: '/stores', table: 'purchase_order_list', tone: 'warn', filter: (q, c) => q.in('status', ['approved', 'sent', 'partial']).lte('due_date', c.today) },
    { label: 'Material asked for by the floor', href: '/stores/issue', table: 'material_request_list', filter: (q) => q.eq('status', 'open') },
  ],
  dispatch: [
    { label: 'Orders to pack and ship', href: '/dispatch', table: 'dispatch_order_list', filter: (q) => q.in('status', ['ready']) },
    { label: 'Installations to plan', href: '/dispatch/install', table: 'installation_list', tone: 'warn', filter: (q) => q.eq('status', 'to_plan') },
    { label: 'Installations planned', href: '/dispatch/install', table: 'installation_list', filter: (q) => q.in('status', ['planned', 'on_site']) },
  ],
  accounts: [
    { label: 'Payments to check', href: '/orders/payments', table: 'sales_order_payment_list', tone: 'warn', filter: (q) => q.eq('status', 'pending') },
    { label: 'Vendor bills to approve', href: '/accounts/bills', table: 'vendor_bill_list', filter: (q) => q.eq('status', 'to_approve') },
    { label: 'Vendor bills overdue', href: '/accounts/payables', table: 'vendor_bill_list', tone: 'bad', filter: (q) => q.in('status', ['approved', 'part_paid']).eq('overdue', true) },
    { label: 'Invoices in draft', href: '/accounts/invoices', table: 'invoice_list', filter: (q) => q.eq('status', 'draft') },
  ],
  service: [
    { label: 'Service tickets open', href: '/service', table: 'service_ticket_list', filter: (q) => q.not('status', 'in', '(resolved,cancelled)') },
    { label: '… late', href: '/service', table: 'service_ticket_list', tone: 'bad', filter: (q) => q.not('status', 'in', '(resolved,cancelled)').eq('late', true) },
  ],
  marketing: [
    { label: 'Posts waiting for approval', href: '/marketing/calendar', table: 'content_post_list', tone: 'warn', filter: (q) => q.eq('status', 'to_approve') },
  ],
  partners: [
    { label: 'Partner orders to review', href: '/network/orders', table: 'partner_order_list', tone: 'warn', filter: (q) => q.in('status', ['to_review', 'on_hold']) },
    { label: 'Partner requests open', href: '/network/requests', table: 'partner_request_list', filter: (q) => q.in('status', ['open', 'in_progress']) },
  ],
  hr: [
    { label: 'Candidates in interviews', href: '/hr/hiring', table: 'candidate_list', filter: (q) => q.in('stage', ['screening', 'interview', 'offer']) },
    { label: 'Probation ending in 15 days', href: '/hr', table: 'hr_probation_list', tone: 'warn', filter: (q) => q.in('status', ['on', 'extended']).lte('days_left', 15) },
  ],
  office: [
    { label: 'Filings due in 7 days or late', href: '/office', table: 'compliance_task_list', tone: 'warn', filter: (q) => q.eq('status', 'open').lte('days_left', 7) },
  ],
};

export default function MyDay() {
  const access = useWorkspaceAccess();
  const { session, userProfile } = useStore();
  const menu = useMyMenu();
  const areas = useVisibleAreas(access);
  const [counts, setCounts] = useState<Record<string, number | null>>({});
  const ctx = useMemo<Ctx>(() => {
    const d = new Date(); const iso = (x: Date) => x.toISOString().slice(0, 10);
    const end = new Date(d); end.setHours(23, 59, 59, 999);
    const in3 = new Date(d); in3.setDate(d.getDate() + 3);
    const in7 = new Date(d); in7.setDate(d.getDate() + 7);
    return { me: session?.user?.id || '', today: iso(d), endOfToday: end.toISOString(), in3: iso(in3), in7: iso(in7) };
  }, [session]);

  const cards = useMemo(() => {
    const keys = ['mine', ...areas.map((a) => a.key)];
    return keys.filter((k) => LINES[k]).map((k) => ({
      key: k, title: k === 'mine' ? 'My tasks' : areas.find((a) => a.key === k)!.label, home: k === 'mine' ? '/orders/tasks' : areas.find((a) => a.key === k)!.home,
      lines: LINES[k].filter((l) => (!l.module || access.can(l.module, l.action || 'view'))
        && (!l.wide || !l.module || access.isSuperAdmin || access.permissions.get(`${l.module}:${l.action || 'view'}`) !== 'own')),
    })).filter((c) => c.lines.length > 0);
  }, [areas, access]);

  useEffect(() => {
    if (!ctx.me || cards.length === 0) return;
    let alive = true;
    for (const c of cards) for (const l of c.lines) {
      const id = `${c.key}:${l.label}`;
      l.filter(supabase.from(l.table).select('*', { count: 'exact', head: true }), ctx).then(({ count, error }: { count: number | null; error: unknown }) => {
        if (alive) setCounts((p) => ({ ...p, [id]: error ? null : count ?? 0 }));
      });
    }
    return () => { alive = false; };
  }, [cards, ctx]);

  const hour = new Date().getHours();
  const hello = hour < 12 ? 'Good morning' : hour < 17 ? 'Good afternoon' : 'Good evening';
  const first = (userProfile?.full_name || '').split(' ')[0];
  return (
    <>
      <PageHeader title={`${hello}${first ? `, ${first}` : ''}`}
        subtitle={`Everything waiting for you today, from every area you work in${menu?.role_name ? ` as ${menu.role_name}` : ''}. Tap a line to open the list.`} />
      {menu && cards.length <= 1 && areas.length === 0 && (
        <Card><p className="text-sm text-ms-muted">You have no work areas yet. Ask the Super Admin to give you a role in Admin Studio → Users &amp; access.</p></Card>
      )}
      <div className="grid gap-4 md:grid-cols-2 xl:grid-cols-3">
        {cards.map((c) => (
          <Card key={c.key} title={c.title} actions={<Link href={c.home} className="text-xs font-semibold text-ms-muted hover:text-ms-ink">Open →</Link>}>
            <ul className="divide-y divide-ms-line">
              {c.lines.map((l) => {
                const n = counts[`${c.key}:${l.label}`];
                const tone = n && n > 0 && l.tone ? (l.tone === 'bad' ? 'text-ms-bad' : 'text-ms-warn') : n ? 'text-ms-ink' : 'text-ms-muted';
                return (
                  <li key={l.label}>
                    <Link href={l.href} className="flex items-center justify-between gap-3 py-2 text-sm hover:underline">
                      <span className={n ? '' : 'text-ms-muted'}>{l.label}</span>
                      <span className={`text-base font-extrabold tabular-nums ${tone}`}>{n === undefined ? '…' : n === null ? '–' : n}</span>
                    </Link>
                  </li>
                );
              })}
            </ul>
          </Card>
        ))}
      </div>
    </>
  );
}
