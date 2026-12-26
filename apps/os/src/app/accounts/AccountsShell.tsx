'use client';

import WorkspaceShell, { type NavItem } from '@/components/os/WorkspaceShell';

const NAV: NavItem[] = [
  { href: '/accounts', label: 'Accounts day', module: 'accounts', exact: true },
  { href: '/accounts/invoices', label: 'Invoices', module: 'accounts' },
  { href: '/accounts/balances', label: 'Balances to collect', module: 'accounts' },
  { href: '/accounts/exports', label: 'Exports', module: 'accounts' },
  { href: '/orders/payments', label: 'Payments to check', module: 'accounts' },
  { href: '/accounts/bills', label: 'Vendor bills', module: 'accounts' },
  { href: '/accounts/payables', label: 'Payments to make', module: 'accounts' },
  { href: '/accounts/cash-forecast', label: 'Cash forecast', module: 'accounts' },
  { href: '/accounts/gst-match', label: 'GST purchase match', module: 'accounts' },
  { href: '/accounts/vendors', label: 'Vendors', module: 'accounts' },
  { href: '/accounts/credit-notes', label: 'Credit and debit notes', module: 'accounts' },
  { href: '/accounts/bank', label: 'Bank matching', module: 'accounts' },
  { href: '/accounts/emails', label: 'Emails', module: 'accounts' },
  { href: '/accounts/cash', label: 'Cash closing', module: 'accounts' },
  { href: '/accounts/tally', label: 'Send to Tally', module: 'accounts' },
  { href: '/accounts/ca-pack', label: 'Pack for the CA', module: 'accounts' },
  { href: '/orders/tasks', label: 'My tasks' },
];

export default function AccountsShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="Accounts" feature="module_accounts" nav={NAV}>{children}</WorkspaceShell>;
}
