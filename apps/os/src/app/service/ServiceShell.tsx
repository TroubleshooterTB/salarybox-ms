'use client';

import WorkspaceShell, { type NavItem } from '@/components/os/WorkspaceShell';

const NAV: NavItem[] = [
  { href: '/service', label: 'Service tickets', module: 'service' },
  { href: '/service/spares', label: 'Spare parts', module: 'service' },
  { href: '/service/care', label: 'Yearly care calls', module: 'service' },
  { href: '/service/rates', label: 'Repair rates', module: 'service' },
  { href: '/orders/tasks', label: 'My tasks' },
];

export default function ServiceShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="After-sales" feature="module_service" nav={NAV}>{children}</WorkspaceShell>;
}
