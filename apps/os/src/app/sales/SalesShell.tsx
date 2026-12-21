'use client';

import WorkspaceShell, { type NavItem } from '@/components/os/WorkspaceShell';

const NAV: NavItem[] = [
  { href: '/sales', label: 'My day', module: 'sales.leads', exact: true },
  { href: '/sales/pipeline', label: 'Pipeline', module: 'sales.leads' },
  { href: '/sales/inbox', label: 'Lead inbox', module: 'sales.inbox' },
  { href: '/sales/leads/new', label: 'New enquiry', module: 'sales.leads', action: 'create' },
  { href: '/sales/quotes', label: 'Quotations', module: 'sales.quotes' },
  { href: '/sales/costing', label: 'Costing requests', module: 'sales.quotes' },
  { href: '/sales/approvals', label: 'Approvals', module: 'sales.quotes', action: 'approve' },
  { href: '/orders', label: 'Orders →', module: 'sales.orders' },
];

export default function SalesShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="Sales" feature="module_sales" nav={NAV}>{children}</WorkspaceShell>;
}
