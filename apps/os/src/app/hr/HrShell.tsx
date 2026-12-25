'use client';

import WorkspaceShell, { type NavItem } from '@/components/os/WorkspaceShell';

const NAV: NavItem[] = [
  { href: '/hr', label: 'People', module: 'hr.recruitment', exact: true },
  { href: '/hr/hiring', label: 'Hiring' },
  { href: '/hr/reviews', label: 'Reviews' },
  { href: '/hr/promotions', label: 'Promotions', module: 'hr.recruitment' },
  { href: '/hr/jd', label: 'Job descriptions' },
  { href: '/hr/letters', label: 'Letters', module: 'hr.recruitment' },
  { href: '/hr/assets', label: 'Company items' },
  { href: '/hr/announcements', label: 'Announcements', module: 'hr.recruitment' },
  { href: '/hr/purchases', label: 'Staff purchases and incentives', module: 'hr.recruitment' },
  { href: '/me', label: 'My page' },
];

export default function HrShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="HR" feature="module_hr" nav={NAV}>{children}</WorkspaceShell>;
}
