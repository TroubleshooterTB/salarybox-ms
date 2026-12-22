'use client';

import WorkspaceShell, { type NavItem } from '@/components/os/WorkspaceShell';

const NAV: NavItem[] = [
  { href: '/purchase', label: 'My day', module: 'purchase', exact: true },
  { href: '/purchase/requests', label: 'Items to buy', module: 'purchase' },
  { href: '/purchase/quotes', label: 'Quote requests', module: 'purchase' },
  { href: '/purchase/orders', label: 'Purchase orders', module: 'purchase' },
  { href: '/purchase/outside', label: 'Job work', module: 'purchase' },
  { href: '/purchase/vendors', label: 'Vendors', module: 'purchase' },
  { href: '/purchase/rates', label: 'Job work rate card', module: 'purchase' },
  { href: '/purchase/emails', label: 'Emails', module: 'purchase' },
  { href: '/purchase/bills', label: 'Bills to approve', module: 'purchase', action: 'approve' },
  { href: '/purchase/scores', label: 'Vendor scores', module: 'purchase' },
  { href: '/purchase/items', label: 'Stock items', module: 'purchase' },
  { href: '/purchase/counts', label: 'Stock counts', module: 'inventory' },
  { href: '/purchase/places', label: 'Stock places', module: 'purchase' },
  { href: '/orders/tasks', label: 'My tasks' },
];

export default function PurchaseShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="Purchase" feature="module_purchase" nav={NAV}>{children}</WorkspaceShell>;
}
