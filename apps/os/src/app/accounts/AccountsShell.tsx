'use client';

import WorkspaceShell, { type NavItem } from '@/components/os/WorkspaceShell';

const NAV: NavItem[] = [
  { href: '/accounts/invoices', label: 'Invoices', module: 'accounts' },
  { href: '/accounts/balances', label: 'Balances to collect', module: 'accounts' },
  { href: '/orders/payments', label: 'Payments to check', module: 'accounts' },
  { href: '/orders/tasks', label: 'My tasks' },
];

export default function AccountsShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="Accounts" feature="module_accounts" nav={NAV}>{children}</WorkspaceShell>;
}
