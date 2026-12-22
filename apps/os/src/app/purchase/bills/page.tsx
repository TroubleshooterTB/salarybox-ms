'use client';

import BillsToApprove from '@/components/accounts/BillsToApprove';

const KINDS = ['purchase', 'job_work', 'other'] as const;
export default function PurchaseBills() {
  return <BillsToApprove kinds={[...KINDS]} base="/purchase/bills"
    subtitle="Vendor bills that charge more than was received or passed, or above the agreed rate. Approve them so Accounts can pay." />;
}
