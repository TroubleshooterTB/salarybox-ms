'use client';

import WorkspaceShell, { type NavItem } from '@/components/os/WorkspaceShell';

const NAV: NavItem[] = [
  { href: '/mis', label: 'Overview', module: 'mis.reports', exact: true },
  { href: '/mis/sales', label: 'Sales report', module: 'mis.reports' },
  { href: '/mis/money', label: 'Money to collect', module: 'mis.reports' },
  { href: '/mis/operations', label: 'Factory and delivery', module: 'mis.reports' },
  { href: '/mis/targets', label: 'Sales targets', module: 'mis.reports' },
  { href: '/mis/brief', label: 'Morning brief', module: 'mis.reports' },
  { href: '/mis/week', label: 'Weekly pack', module: 'mis.reports' },
  { href: '/mis/actions', label: 'Action points' },
  { href: '/mis/scorecards', label: 'Scorecards' },
  { href: '/orders/tasks', label: 'My tasks' },
];

export default function MisShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="Reports" feature="module_mis" nav={NAV}>{children}</WorkspaceShell>;
}
