'use client';

import WorkspaceShell, { type NavItem } from '@/components/os/WorkspaceShell';

const NAV: NavItem[] = [
  { href: '/marketing', label: 'Campaigns and events', module: 'marketing', exact: true },
  { href: '/marketing/calendar', label: 'Post calendar', module: 'marketing' },
  { href: '/marketing/library', label: 'Photo library', module: 'marketing' },
  { href: '/marketing/broadcasts', label: 'Messages to customers', module: 'marketing' },
  { href: '/marketing/referrals', label: 'Referrals', module: 'marketing' },
  { href: '/marketing/reviews', label: 'Google reviews', module: 'marketing' },
  { href: '/orders/tasks', label: 'My tasks' },
];

export default function MarketingShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="Marketing" feature="module_marketing" nav={NAV}>{children}</WorkspaceShell>;
}
