'use client';

// Purchase: one outside-work challan. Approve it, move it to another vendor, check rates, share the vendor link.

import { useParams } from 'next/navigation';
import ChallanView from '@/components/purchase/ChallanView';

export default function PurchaseChallan() {
  const { id } = useParams<{ id: string }>();
  return <ChallanView id={id} backHref="/purchase/outside" backLabel="Outside work" />;
}
