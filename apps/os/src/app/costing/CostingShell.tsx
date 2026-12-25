'use client';

import WorkspaceShell, { type NavItem } from '@/components/os/WorkspaceShell';

const NAV: NavItem[] = [
  { href: '/costing', label: 'Costing queue', module: 'costing', exact: true },
  { href: '/costing/calculator', label: 'Cost a new product', module: 'costing' },
  { href: '/costing/sheets', label: 'Cost sheets', module: 'costing' },
  { href: '/costing/sizes', label: 'Size pricing', module: 'costing' },
  { href: '/costing/rates', label: 'Rates', module: 'costing' },
  { href: '/costing/prices', label: 'MRP changes', module: 'costing' },
  { href: '/costing/settings', label: 'Costing settings', module: 'costing' },
  { href: '/orders/tasks', label: 'My tasks' },
];

export default function CostingShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="Costing" feature="module_costing" nav={NAV}>{children}</WorkspaceShell>;
}
