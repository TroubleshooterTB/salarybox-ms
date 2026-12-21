'use client';

import { useParams } from 'next/navigation';
import IdeaView from '@/components/npd/IdeaView';

export default function NpdIdeaPage() {
  const { id } = useParams<{ id: string }>();
  return <IdeaView id={id} backHref="/design/npd" backLabel="New products" />;
}
