'use client';

import { useParams } from 'next/navigation';
import BriefView from '@/components/mis/BriefView';

export default function Page() {
  const { id } = useParams<{ id: string }>();
  return <BriefView kind="weekly" id={id} />;
}
