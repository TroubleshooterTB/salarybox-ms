'use client';

// The vendor's secret link for one purchase order or challan. The vendor opens it on their phone, with no login, to
// confirm the date, say how the work is going and upload their invoice. The link is shown only once when made;
// making a new one switches the old one off.

import { useState } from 'react';
import { Button, Card, Notice } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, waHref, when } from '@/lib/sales';

interface Props {
  refType: 'purchase_order' | 'job_work_challan';
  refId: string;
  vendorPhone: string | null;
  vendorEmail: string | null;
  docLabel: string; // e.g. "Purchase order PO/26-27/0012"
  createdAt: string | null;
  seenAt: string | null;
  onMade?: () => void;
}

export default function VendorLinkCard({ refType, refId, vendorPhone, vendorEmail, docLabel, createdAt, seenAt, onMade }: Props) {
  const [url, setUrl] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [copied, setCopied] = useState(false);

  const make = async () => {
    setBusy(true); setError(''); setCopied(false);
    const { data, error: e } = await supabase.rpc('os_vendor_link_create', { p_ref_type: refType, p_ref_id: refId });
    setBusy(false);
    if (e) { setError(rpcError(e)); return; }
    setUrl(`${window.location.origin}/v/${data as string}`);
    onMade?.();
  };
  const text = `${docLabel} from Minimal Stroke Studio.\nOpen this link to confirm the date${refType === 'job_work_challan' ? ', tell us how the work is going' : ''} and upload your invoice:\n${url}`;
  const copy = async () => { try { await navigator.clipboard.writeText(url); setCopied(true); } catch { setCopied(false); } };

  return (
    <Card title="Vendor link">
      <p className="mb-3 text-sm text-ms-muted">
        A private link for this vendor only. They open it on their phone, with no login, to confirm the date{refType === 'job_work_challan' ? ', mark the work as started or ready' : ''} and upload their invoice. It stops working once everything is received.
      </p>
      {createdAt && !url && (
        <p className="mb-3 text-sm">Link made {when(createdAt)}{seenAt ? ` · vendor last opened it ${when(seenAt)}` : ' · not opened yet'}. Making a new link switches the old one off.</p>
      )}
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {url ? (
        <>
          <div className="mb-3 break-all rounded-ms border border-ms-line bg-ms-bg p-2 font-mono text-xs">{url}</div>
          <p className="mb-3 text-xs text-ms-muted">Send it now: this link is shown only once.</p>
          <div className="flex flex-wrap gap-2">
            <Button onClick={() => window.open(waHref(vendorPhone, text), '_blank')} disabled={!vendorPhone}>WhatsApp{vendorPhone ? '' : ' (no phone saved)'}</Button>
            <Button variant="ghost" onClick={() => window.open(`mailto:${vendorEmail || ''}?subject=${encodeURIComponent(docLabel)}&body=${encodeURIComponent(text)}`, '_blank')}>Email</Button>
            <Button variant="ghost" onClick={copy}>{copied ? 'Copied' : 'Copy link'}</Button>
          </div>
        </>
      ) : (
        <Button onClick={make} disabled={busy}>{busy ? 'Making…' : createdAt ? 'Make a new link' : 'Make vendor link'}</Button>
      )}
    </Card>
  );
}
