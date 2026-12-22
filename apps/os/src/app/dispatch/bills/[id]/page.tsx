'use client';

import { useParams } from 'next/navigation';
import BillDetail from '@/components/accounts/BillDetail';

export default function BillPage() {
  const { id } = useParams<{ id: string }>();
  return <BillDetail id={id} backHref="/dispatch/bills" backLabel="Contractor bills" />;
}
