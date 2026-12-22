'use client';

// Help and team: requests for help asked to you (answer them here), your own requests, and discussions you were tagged in.

import { Card, PageHeader } from '@ms/ui/components';
import { AtSign, HandHelping, LifeBuoy } from 'lucide-react';
import { HelpRequests, TaggedDiscussions } from '@/components/sales/HelpList';

export default function HelpPage() {
  return (
    <>
      <PageHeader title="Help and team" subtitle="Questions salespeople asked you, your own requests for help, and discussions you were tagged in." />
      <div className="grid items-start gap-5 xl:grid-cols-2">
        <Card title="Asked to you" subtitle="Answer, or answer and close" icon={<HandHelping />}><HelpRequests mode="for_me" /></Card>
        <div className="space-y-5">
          <Card title="You asked" icon={<LifeBuoy />}><HelpRequests mode="mine" /></Card>
          <div id="tagged"><Card title="Tagged in" subtitle="Last 20 discussions where someone wrote @you" icon={<AtSign />}><TaggedDiscussions /></Card></div>
        </div>
      </div>
    </>
  );
}
