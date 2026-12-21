'use client';

import { useParams } from 'next/navigation';
import IdeaView from '@/components/npd/IdeaView';

export default function MyIdeaPage() {
  const { id } = useParams<{ id: string }>();
  return <IdeaView id={id} backHref="/ideas" backLabel="My ideas" />;
}
