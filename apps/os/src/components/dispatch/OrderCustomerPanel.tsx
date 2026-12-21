'use client';

// "Customer link and installation" on the order page: the customer's own page (follow the order, pay, warranty and invoices),
// whether they opened it, the WhatsApp message for this stage, and where the installation stands.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, waHref, when } from '@/lib/sales';
import { INSTALL_STATUS, SLOT, dayLabel, stageMessage, type Installation } from '@/lib/install';

interface LinkRow { order_id: string; created_at: string; created_by_name: string | null; last_seen_at: string | null; seen_count: number }

export default function OrderCustomerPanel({ orderId, status, number, contactName, phone }:
  { orderId: string; status: string; number: string | null; contactName: string | null; phone: string | null }) {
  const [link, setLink] = useState<LinkRow | null>(null);
  const [job, setJob] = useState<Pick<Installation, 'id' | 'status' | 'scheduled_on' | 'slot' | 'team_name' | 'site_check' | 'done_at' | 'signed_by_name'> | null>(null);
  const [url, setUrl] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const [a, b] = await Promise.all([
      supabase.from('customer_link_list').select('*').eq('order_id', orderId).maybeSingle(),
      supabase.from('installation_list').select('id,status,scheduled_on,slot,team_name,site_check,done_at,signed_by_name')
        .eq('order_id', orderId).neq('status', 'cancelled').maybeSingle(),
    ]);
    setLink((a.data as LinkRow) || null); setJob((b.data as typeof job) || null);
  }, [orderId]);
  useEffect(() => { load(); }, [load]);

  const make = async () => {
    if (link && !confirm('Make a new link? The old link stops working.')) return;
    setBusy(true); setMsg(null);
    const { data, error } = await supabase.rpc('os_link_create', { p_kind: 'customer', p_ref: orderId });
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setUrl(`${window.location.origin}/c/${data}`); load();
  };

  const stage = status === 'delivered' ? 'delivered' : status === 'dispatched' ? 'dispatched' : status === 'ready' ? 'ready' : 'link';
  const text = url ? stageMessage(stage, contactName, number, url) : '';
  const st = job ? INSTALL_STATUS[job.status] : null;

  return (
    <Card title="Customer link">
      {msg && <div className="mb-2"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <p className="mb-2 text-xs text-ms-muted">The customer's own page: where the order is, what is left to pay, and after delivery the warranty card, care guide and invoices. No login.</p>
      {link && <p className="mb-2 text-sm">Made {when(link.created_at)}{link.created_by_name ? ` by ${link.created_by_name}` : ''} ·{' '}
        {link.seen_count ? <span className="text-ms-ok">opened {link.seen_count} time{link.seen_count === 1 ? '' : 's'}, last {when(link.last_seen_at)}</span>
          : <span className="text-ms-muted">not opened yet</span>}</p>}
      {url ? (
        <div className="space-y-2">
          <Input readOnly value={url} onFocus={(e) => e.target.select()} />
          <p className="text-xs text-ms-muted">{text}</p>
          <div className="flex flex-wrap gap-2">
            {phone && <a href={waHref(phone, text)} target="_blank" rel="noopener noreferrer"><Button size="sm">Send on WhatsApp</Button></a>}
            <Button size="sm" variant="ghost" onClick={() => navigator.clipboard?.writeText(url)}>Copy link</Button>
          </div>
        </div>
      ) : (
        <Button size="sm" variant={link ? 'ghost' : 'primary'} disabled={busy} onClick={make}>{link ? 'Make a new link to send' : 'Make the customer link'}</Button>
      )}
      {link && !url && <p className="mt-2 text-xs text-ms-muted">For safety we keep only a fingerprint of the link, so to send it again make a new one.</p>}

      {job && st && (
        <div className="mt-4 border-t border-ms-line pt-3 text-sm">
          <div className="mb-1 flex items-center justify-between"><span className="font-medium">Installation</span><Badge tone={st.tone}>{st.label}</Badge></div>
          {job.status === 'done' ? <div>Installed {when(job.done_at)} · signed by {job.signed_by_name}</div>
            : job.scheduled_on ? <div>{dayLabel(job.scheduled_on)}{job.slot ? ` · ${SLOT[job.slot]}` : ''} · {job.team_name}</div>
            : <div className="text-ms-muted">{job.site_check === 'needed' ? 'Site check first, then a date.' : job.site_check === 'failed' ? 'Site not ready yet.' : 'Waiting for a date.'}</div>}
          <Link className="text-xs underline" href={`/dispatch/install/${job.id}`}>Open the installation job</Link>
        </div>
      )}
    </Card>
  );
}
