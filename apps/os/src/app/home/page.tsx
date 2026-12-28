'use client';

// My day: one page with everything waiting for this person, from every area they work in. Each line is a count of
// what needs doing and opens the list where it gets done. The lists only hold what the person is allowed to see.
import Link from 'next/link';
import { useEffect, useMemo, useState } from 'react';
import { Card, EmptyState } from '@ms/ui/components';
import { ArrowRight, CheckCircle2, ChevronRight, Sparkles } from 'lucide-react';
import { AREA_ICON } from '@/lib/menuIcons';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { useMyMenu, useVisibleAreas } from '@/components/os/AppSidebar';
import TodayStrip from '@/components/os/TodayStrip';
import NoticedStrip from '@/components/noticed/NoticedStrip';

type Q = any; // a Supabase query being built
interface Line { label: string; href: string; table: string; filter: (q: Q, ctx: Ctx) => Q; tone?: 'bad' | 'warn'; module?: string; action?: 'view' | 'create' | 'edit' | 'approve'; wide?: boolean; sub?: boolean }
interface Ctx { me: string; today: string; endOfToday: string; in3: string; in7: string; ago3: string }

// Area key (lib/menu.ts) → the lines shown for it.
const LINES: Record<string, Line[]> = {
  mine: [
    { label: 'My tasks still open', href: '/orders/tasks', table: 'order_task_list', filter: (q, c) => q.eq('assigned_to', c.me).eq('status', 'open') },
    { sub: true, label: 'My tasks late', href: '/orders/tasks', table: 'order_task_list', filter: (q, c) => q.eq('assigned_to', c.me).eq('status', 'open').eq('overdue', true), tone: 'bad' },
    { label: 'Salespeople asking you for help', href: '/sales/help', table: 'help_request_list', tone: 'bad', filter: (q) => q.eq('for_me', true).eq('status', 'open') },
    { label: 'Answers to your requests for help', href: '/sales/help', table: 'help_request_list', tone: 'warn', filter: (q) => q.eq('mine', true).eq('status', 'answered') },
    { label: 'Discussions you were tagged in (3 days)', href: '/sales/help', table: 'lead_comment_list', tone: 'warn', filter: (q, c) => q.eq('mentions_me', true).gte('created_at', c.ago3) },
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
    { label: 'Collaborators to meet (architects, IDs…)', href: '/sales/collaborators', table: 'collaborator_list', tone: 'warn',
      filter: (q, c) => q.eq('owner_id', c.me).lte('next_meet_on', c.today) },
  ],
  orders: [
    { label: 'Orders waiting for start-up', href: '/orders', table: 'sales_order_list', filter: (q) => q.eq('status', 'booked') },
    { label: 'Payments to verify', href: '/orders/payments', table: 'sales_order_payment_list', module: 'accounts', action: 'approve', tone: 'warn', filter: (q) => q.eq('status', 'pending') },
    { label: 'Delay messages to send', href: '/orders/all', table: 'order_delay_notice_list', tone: 'bad', filter: (q) => q.eq('status', 'draft') },
  ],
  costing: [
    { label: 'Costing requests open', href: '/costing/requests', table: 'costing_queue', filter: (q) => q.in('status', ['new', 'in_progress', 'need_info']) },
    { sub: true, label: 'Costing requests overdue', href: '/costing/requests', table: 'costing_queue', tone: 'bad', filter: (q) => q.in('status', ['new', 'in_progress']).eq('overdue', true) },
  ],
  design: [
    { label: 'Design jobs open', href: '/design', table: 'design_job_list', filter: (q) => q.in('status', ['open', 'in_progress', 'customer_review']) },
    { sub: true, label: 'Design jobs late', href: '/design', table: 'design_job_list', tone: 'bad', filter: (q) => q.in('status', ['open', 'in_progress', 'customer_review']).eq('overdue', true) },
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
    { sub: true, label: 'Service tickets late', href: '/service', table: 'service_ticket_list', tone: 'bad', filter: (q) => q.not('status', 'in', '(resolved,cancelled)').eq('late', true) },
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
    const ago3 = new Date(d); ago3.setDate(d.getDate() - 3);
    return { me: session?.user?.id || '', today: iso(d), endOfToday: end.toISOString(), in3: iso(in3), in7: iso(in7), ago3: ago3.toISOString() };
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
  const [showAll, setShowAll] = useState(false);
  const loaded = cards.length > 0 && cards.every((c) => c.lines.every((l) => counts[`${c.key}:${l.label}`] !== undefined));

  // What needs this person now: every flagged line with something in it, red before amber, bigger first.
  const urgent = cards.flatMap((c) => c.lines.filter((l) => l.tone && (counts[`${c.key}:${l.label}`] || 0) > 0).map((l) => ({
    area: c.key, areaTitle: c.title, label: l.label, href: l.href, tone: l.tone!, n: counts[`${c.key}:${l.label}`] as number,
  }))).sort((a, b) => (a.tone === b.tone ? b.n - a.n : a.tone === 'bad' ? -1 : 1));
  const shown = showAll ? urgent : urgent.slice(0, 6);
  const today = new Date().toLocaleDateString('en-IN', { weekday: 'long', day: 'numeric', month: 'long' });

  return (
    <>
      <section className="relative mb-6 overflow-hidden rounded-[18px] bg-gradient-to-br from-[#2b221c] via-[#3a2a20] to-[#5a3424] px-6 py-7 text-white shadow-ms-lg md:px-8">
        <div className="absolute -right-16 -top-16 h-56 w-56 rounded-full bg-ms-accent/30 blur-3xl" />
        <div className="relative">
          <div className="text-xs font-semibold uppercase tracking-[0.16em] text-white/60">{today}</div>
          <h1 className="mt-2 text-3xl font-extrabold tracking-tight md:text-[34px]">{hello}{first ? `, ${first}` : ''}</h1>
          <p className="mt-2 max-w-xl text-sm text-white/75">
            {!loaded ? 'Getting your day ready…'
              : urgent.length === 0 ? 'Nothing urgent is waiting for you. Pick up where you left off below.'
              : `${urgent.length} ${urgent.length === 1 ? 'thing needs' : 'things need'} you today${menu?.role_name ? ` as ${menu.role_name}` : ''}. Start at the top.`}
          </p>
        </div>
      </section>

      <TodayStrip />
      <NoticedStrip />

      {menu && cards.length <= 1 && areas.length === 0 && (
        <Card><p className="text-sm text-ms-muted">You have no work areas yet. Ask the Super Admin to give you a role in Admin Studio → Users &amp; access.</p></Card>
      )}

      <div className="grid gap-6 xl:grid-cols-[1.25fr_1fr]">
        <Card className="self-start" title="Needs you now" subtitle="Most urgent first" icon={<Sparkles />}>
          {loaded && urgent.length === 0 ? (
            <EmptyState icon={<CheckCircle2 />} title="All clear">Nothing late or waiting on you right now.</EmptyState>
          ) : (
            <ul className="space-y-2">
              {shown.map((u) => {
                const Icon = AREA_ICON[u.area] || AREA_ICON.tasks;
                return (
                  <li key={u.area + u.label}>
                    <Link href={u.href} className="group flex items-center gap-3 rounded-[12px] border border-ms-line/70 bg-ms-surface px-3 py-3 transition hover:border-ms-accent/40 hover:shadow-ms">
                      <span className={`flex h-10 w-10 shrink-0 items-center justify-center rounded-[10px] ${u.tone === 'bad' ? 'bg-ms-bad-soft text-ms-bad' : 'bg-ms-warn-soft text-ms-warn'}`}><Icon className="h-5 w-5" /></span>
                      <span className="min-w-0 flex-1">
                        <span className="block truncate text-sm font-semibold text-ms-ink">{u.label}</span>
                        <span className="block text-xs text-ms-muted">{u.areaTitle}</span>
                      </span>
                      <span className={`rounded-full px-2.5 py-1 text-sm font-extrabold tabular-nums ${u.tone === 'bad' ? 'bg-ms-bad-soft text-ms-bad' : 'bg-ms-warn-soft text-ms-warn'}`}>{u.n}</span>
                      <ChevronRight className="h-4 w-4 text-ms-muted transition group-hover:translate-x-0.5 group-hover:text-ms-accent" />
                    </Link>
                  </li>
                );
              })}
              {!loaded && <li className="py-6 text-center text-sm text-ms-muted">Loading…</li>}
            </ul>
          )}
          {urgent.length > 6 && (
            <button onClick={() => setShowAll((v) => !v)} className="mt-3 text-xs font-bold text-ms-accent">{showAll ? 'Show fewer' : `Show all ${urgent.length}`}</button>
          )}
        </Card>

        <div>
          <h2 className="mb-3 px-1 text-[15px] font-bold text-ms-ink">Your work areas</h2>
          <div className="grid gap-3 sm:grid-cols-2">
            {cards.map((c) => {
              const Icon = AREA_ICON[c.key === 'mine' ? 'tasks' : c.key] || AREA_ICON.tasks;
              const lines = c.lines.filter((l) => !l.sub);
              const main = lines[0]; const n = main ? counts[`${c.key}:${main.label}`] : undefined;
              const rest = lines.slice(1).filter((l) => (counts[`${c.key}:${l.label}`] || 0) > 0);
              return (
                <Link key={c.key} href={c.home} className="group rounded-ms border border-ms-line/70 bg-ms-surface px-4 py-3.5 shadow-ms transition hover:-translate-y-0.5 hover:shadow-ms-lg">
                  <div className="flex items-center justify-between">
                    <span className="flex h-9 w-9 items-center justify-center rounded-[10px] bg-ms-accent-soft text-ms-accent"><Icon className="h-[18px] w-[18px]" /></span>
                    <ArrowRight className="h-4 w-4 text-ms-muted transition group-hover:text-ms-accent" />
                  </div>
                  <div className="mt-2.5 text-sm font-bold text-ms-ink">{c.title}</div>
                  <div className="mt-0.5 flex items-baseline gap-1.5">
                    <span className="text-2xl font-extrabold tabular-nums text-ms-ink">{n === undefined ? '…' : n === null ? '–' : n}</span>
                    <span className="truncate text-xs text-ms-muted">{main?.label.toLowerCase()}</span>
                  </div>
                  {rest.length > 0 && (
                    <div className="mt-2 space-y-0.5 text-[11px] text-ms-muted">
                      {rest.slice(0, 2).map((l) => <div key={l.label} className="truncate">{counts[`${c.key}:${l.label}`]} · {l.label.toLowerCase()}</div>)}
                    </div>
                  )}
                </Link>
              );
            })}
          </div>
        </div>
      </div>
    </>
  );
}
