'use client';

import WorkspaceShell, { type NavItem } from '@/components/os/WorkspaceShell';

const NAV: NavItem[] = [
  { href: '/dispatch', label: 'To pack and ship', module: 'dispatch', exact: true },
  { href: '/dispatch/on-the-way', label: 'On the way', module: 'dispatch' },
  { href: '/dispatch/specs', label: 'How products are packed', module: 'dispatch' },
  { href: '/dispatch/install', label: 'Installations', module: 'installation' },
  { href: '/dispatch/teams', label: 'Installation teams', module: 'installation' },
  { href: '/dispatch/bills', label: 'Contractor bills', module: 'installation', action: 'approve' },
  { href: '/dispatch/reports', label: 'Problems and ratings', module: 'installation' },
  { href: '/orders/tasks', label: 'My tasks' },
];

export default function DispatchShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="Dispatch" feature="module_dispatch" nav={NAV}>{children}</WorkspaceShell>;
}
