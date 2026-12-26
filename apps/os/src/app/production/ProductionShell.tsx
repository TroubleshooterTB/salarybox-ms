'use client';

import WorkspaceShell, { type NavItem } from '@/components/os/WorkspaceShell';

const NAV: NavItem[] = [
  { href: '/production/mo', label: 'Manufacturing orders', module: 'production' },
  { href: '/production/floor', label: 'Floor today', module: 'production' },
  { href: '/production/plan', label: 'Daily plan', module: 'production' },
  { href: '/production/cutting', label: 'Cutting plans', module: 'production' },
  { href: '/production/times', label: 'Standard times', module: 'production' },
  { href: '/production/checks', label: 'Quality checks', module: 'qc' },
  { href: '/production/rework', label: 'Failed pieces', module: 'production' },
  { href: '/production', label: 'Materials and making steps', module: 'production', exact: true },
  { href: '/production/work-centres', label: 'Work centres', module: 'production' },
  { href: '/production/templates', label: 'Making-step templates', module: 'production' },
  { href: '/production/checklists', label: 'Checklists', module: 'production' },
  { href: '/production/skills', label: 'Skills', module: 'production' },
  { href: '/production/machines', label: 'Machines', module: 'production' },
  { href: '/production/tablets', label: 'Tablets and badges', module: 'production' },
  { href: '/orders/tasks', label: 'My tasks' },
];

export default function ProductionShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="Production" feature="module_production" nav={NAV}>{children}</WorkspaceShell>;
}
