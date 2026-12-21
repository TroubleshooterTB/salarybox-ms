'use client';

// Stores: one outside-work challan. Send it, share the vendor link, and count the work back in.

import { useParams } from 'next/navigation';
import ChallanView from '@/components/purchase/ChallanView';

export default function StoresChallan() {
  const { id } = useParams<{ id: string }>();
  return <ChallanView id={id} backHref="/stores/outside" backLabel="Send for outside work" />;
}
