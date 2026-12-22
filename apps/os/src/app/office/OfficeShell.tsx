'use client';

import WorkspaceShell, { type NavItem } from '@/components/os/WorkspaceShell';

const NAV: NavItem[] = [
  { href: '/office', label: 'Deadlines', module: 'office', exact: true },
  { href: '/office/documents', label: 'Documents', module: 'office' },
  { href: '/office/insurance', label: 'Insurance', module: 'office' },
  { href: '/office/gate', label: 'Gate log', module: 'office', action: 'create' },
  { href: '/office/cover', label: 'Approval cover' },
  { href: '/office/year-end', label: 'Year end', module: 'accounts' },
];

export default function OfficeShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="Office" feature="module_office" nav={NAV}>{children}</WorkspaceShell>;
}
