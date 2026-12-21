'use client';

import WorkspaceShell, { type NavItem } from '@/components/os/WorkspaceShell';

const NAV: NavItem[] = [
  { href: '/design', label: 'Design jobs', module: 'design', exact: true },
  { href: '/design/team', label: 'Team board', module: 'design', action: 'approve' },
  { href: '/design/npd', label: 'New product ideas', module: 'design' },
  { href: '/orders/tasks', label: 'My tasks' },
];

export default function DesignShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="Design" feature="module_design" nav={NAV}>{children}</WorkspaceShell>;
}
