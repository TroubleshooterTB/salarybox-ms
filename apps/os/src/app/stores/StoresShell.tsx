'use client';

import WorkspaceShell, { type NavItem } from '@/components/os/WorkspaceShell';

const NAV: NavItem[] = [
  { href: '/stores', label: 'Deliveries due', module: 'inventory', exact: true },
  { href: '/stores/qc', label: 'Quality check', module: 'inventory' },
  { href: '/stores/issue', label: 'Give to factory', module: 'inventory' },
  { href: '/stores/outside', label: 'Send for job work', module: 'inventory', exact: true },
  { href: '/stores/coating', label: 'Coating by colour', module: 'inventory' },
  { href: '/stores/outside/at-vendors', label: 'Job work at vendors', module: 'inventory' },
  { href: '/stores/transfers', label: 'Transfers', module: 'inventory' },
  { href: '/stores/count', label: "Today's count", module: 'inventory' },
  { href: '/stores/stock', label: 'Stock in hand', module: 'inventory' },
  { href: '/stores/history', label: 'Old stock register', module: 'inventory' },
  { href: '/orders/tasks', label: 'My tasks' },
];

export default function StoresShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="Stores" feature="module_inventory" nav={NAV}>{children}</WorkspaceShell>;
}
