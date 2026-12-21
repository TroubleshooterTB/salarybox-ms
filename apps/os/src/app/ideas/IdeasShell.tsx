'use client';

// Ideas are open to every staff login, so this workspace has no feature switch.

import WorkspaceShell, { type NavItem } from '@/components/os/WorkspaceShell';

const NAV: NavItem[] = [
  { href: '/ideas', label: 'My ideas', exact: true },
  { href: '/orders/tasks', label: 'My tasks' },
];

export default function IdeasShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="Ideas" feature="" nav={NAV}>{children}</WorkspaceShell>;
}
