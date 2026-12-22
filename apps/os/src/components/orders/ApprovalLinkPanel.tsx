'use client';

// On an order: send the customer a link to approve the materials and drawings themselves (typed name as signature).
// Their answer is recorded on the order and the salesperson and designer are told. A new link closes the old one.
import { useState } from 'react';
import { Button, Card, Notice } from '@ms/ui/components';
import { copyText, makeShareLink } from '@/lib/salesTools';
import { waHref } from '@/lib/sales';

export default function ApprovalLinkPanel({ orderId, phone, customer, approved }: { orderId: string; phone: string | null; customer: string | null; approved: boolean }) {
  const [link, setLink] = useState<string | null>(null);
  const [err, setErr] = useState('');
  const text = (u: string) => `Hello${customer ? ' ' + customer.split(' ')[0] : ''}, please check and approve the materials and drawings for your order here: ${u}`;
  const make = async () => {
    setErr('');
    const r = await makeShareLink('approval', orderId);
    if (r.error || !r.url) setErr(r.error || 'Could not make the link'); else setLink(r.url);
  };
  return (
    <Card title="Customer approval link">
      <p className="mb-2 text-sm text-ms-muted">{approved ? 'Materials are approved. You can still send drawings for approval.' : 'Let the customer approve the materials and drawings on their phone.'}</p>
      <Button size="sm" variant="ghost" onClick={make}>{link ? 'Make a new link' : 'Make the link'}</Button>
      {link && (
        <div className="mt-2 rounded-ms bg-ms-surface-2 p-2 text-sm">
          <p className="break-all text-xs">{link}</p>
          <div className="mt-1 flex gap-2">
            {phone && <a href={waHref(phone, text(link))} target="_blank" rel="noreferrer"><Button size="sm">WhatsApp</Button></a>}
            <Button size="sm" variant="ghost" onClick={() => copyText(text(link))}>Copy</Button>
          </div>
        </div>
      )}
      {err && <div className="mt-2"><Notice tone="bad">{err}</Notice></div>}
    </Card>
  );
}
