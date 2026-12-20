'use client';

import { Button } from '@ms/ui/components';
import { type LeadRow, telHref, waHref } from '@/lib/sales';

/** Call and WhatsApp buttons; shows only the masked number when the person may not see it. */
export default function ContactButtons({ lead }: { lead: Pick<LeadRow, 'contact_phone' | 'phone_visible' | 'contact_name'> }) {
  if (!lead.contact_phone) return null;
  if (!lead.phone_visible) {
    return <span className="shrink-0 text-xs text-ms-muted">{lead.contact_phone}</span>;
  }
  return (
    <div className="flex shrink-0 gap-1.5">
      <a href={telHref(lead.contact_phone)}><Button size="sm" variant="ghost">Call</Button></a>
      <a href={waHref(lead.contact_phone, `Hello ${lead.contact_name || ''}, this is from Minimal Stroke.`)} target="_blank" rel="noreferrer">
        <Button size="sm" variant="ghost">WhatsApp</Button>
      </a>
    </div>
  );
}

