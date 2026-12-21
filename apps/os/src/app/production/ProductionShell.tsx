'use client';

import WorkspaceShell, { type NavItem } from '@/components/os/WorkspaceShell';

const NAV: NavItem[] = [
  { href: '/production', label: 'BOMs and routes', module: 'production', exact: true },
  { href: '/production/work-centres', label: 'Work centres', module: 'production' },
  { href: '/production/templates', label: 'Route templates', module: 'production' },
  { href: '/orders/tasks', label: 'My tasks' },
];

export default function ProductionShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="Production" feature="module_production" nav={NAV}>{children}</WorkspaceShell>;
}
