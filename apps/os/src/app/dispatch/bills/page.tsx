'use client';

import BillsToApprove from '@/components/accounts/BillsToApprove';

const KINDS = ['contractor'] as const;
export default function ContractorBills() {
  return <BillsToApprove kinds={[...KINDS]} base="/dispatch/bills"
    subtitle="Bills from installation contractors for jobs that are not signed off, already billed, or at a different rate. Approve them so Accounts can pay." />;
}
