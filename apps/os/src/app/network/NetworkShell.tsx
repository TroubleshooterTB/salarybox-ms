'use client';

import WorkspaceShell, { type NavItem } from '@/components/os/WorkspaceShell';

const NAV: NavItem[] = [
  { href: '/network', label: 'Partners', module: 'partners', exact: true },
  { href: '/network/orders', label: 'Partner orders', module: 'partners' },
  { href: '/network/requests', label: 'Partner requests', module: 'partners' },
  { href: '/network/samples', label: 'Sample sets', module: 'partners' },
  { href: '/network/showrooms', label: 'Our showrooms', module: 'partners' },
  { href: '/network/fees', label: 'Architect fees', module: 'partners' },
  { href: '/network/emails', label: 'Emails', module: 'partners' },
  { href: '/orders/tasks', label: 'My tasks' },
];

export default function NetworkShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="Partners" feature="module_partners" nav={NAV}>{children}</WorkspaceShell>;
}
