'use client';

import WorkspaceShell, { type NavItem } from '@/components/os/WorkspaceShell';

const NAV: NavItem[] = [
  { href: '/orders', label: 'Order start-up', module: 'sales.orders', exact: true },
  { href: '/orders/all', label: 'All orders', module: 'sales.orders' },
  { href: '/orders/tasks', label: 'My tasks' },
  { href: '/orders/payments', label: 'Payments to verify', module: 'accounts', action: 'approve' },
  { href: '/orders/documents', label: 'Documents to verify', module: 'accounts', action: 'create' },
];

export default function OrdersShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="Orders" feature="module_sales" nav={NAV}>{children}</WorkspaceShell>;
}
