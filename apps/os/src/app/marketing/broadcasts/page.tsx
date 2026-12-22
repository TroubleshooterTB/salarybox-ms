'use client';

// Messages to customers: offers and launches, only to customers who said yes, each with a link to stop them.
// The GM approves before anything is sent; sending waits for the email (or WhatsApp) service to be connected.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, useSalesSettings, when } from '@/lib/sales';
import { BROADCAST_STATUS, useMarketingRole } from '@/lib/marketing';

interface Bc {
  id: string; name: string; brand_name: string | null; channel: string; audience: Record<string, string>; subject: string | null; body: string;
  status: string; recipients: number; sent: number; created_by_name: string | null; approved_by_name: string | null; queued_at: string | null; created_at: string;
}
const blank = { channel: 'email', bought: '', city: '', brand_id: '', name: '', subject: '', body: '' };

export default function BroadcastsPage() {
  const role = useMarketingRole();
  const settings = useSalesSettings();
  const [rows, setRows] = useState<Bc[]>([]);
  const [f, setF] = useState<Record<string, string>>(blank);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const { data } = await supabase.from('broadcast_list').select('*').order('created_at', { ascending: false }).limit(100);
    setRows((data as Bc[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  const run = async (fn: () => PromiseLike<{ data?: unknown; error: { message?: string } | null }>, ok: (d: unknown) => string, after?: () => void) => {
    setMsg(null);
    const { data, error } = await fn();
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok(data) }); after?.(); load(); }
  };
  const audienceText = (a: Record<string, string>) => [a.bought === 'true' ? 'customers who bought' : a.bought === 'false' ? 'enquiries who have not bought yet' : 'everyone who said yes', a.city ? `in ${a.city}` : ''].filter(Boolean).join(' ');
  const save = () => run(() => supabase.rpc('os_broadcast_save', { p: {
    id: f.id || null, name: f.name, channel: f.channel, brand_id: f.brand_id || null, subject: f.subject, body: f.body,
    audience: { bought: f.bought, city: f.city, brand_id: f.brand_id },
  } }), (d) => `Saved. ${(d as { recipients: number }).recipients} customers match today.`, () => setF(blank));

  return (
    <>
      <PageHeader title="Messages to customers" subtitle="Offers and new launches by email, only to customers who said yes to them. Every message has a link to stop them. The GM approves before anything goes out." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <Notice tone="warn">Sending waits for the email service to be connected. Approved messages are kept ready with the list of people; nothing is sent from here yet.</Notice>

      <Card title="Messages" className="mt-4">
        {rows.length === 0 ? <p className="text-sm text-ms-muted">No messages yet.</p> : (
          <Table head={['Message', 'To', 'People', 'Status', '']}>
            {rows.map((b) => (
              <tr key={b.id}>
                <td><p className="font-medium">{b.name}</p><p className="text-xs text-ms-muted">{b.channel === 'email' ? `Email: ${b.subject}` : 'WhatsApp'} · {b.brand_name || 'All brands'} · {b.created_by_name}, {when(b.created_at)}</p></td>
                <td className="text-sm">{audienceText(b.audience || {})}</td>
                <td>{b.recipients}{b.sent ? <p className="text-xs text-ms-muted">{b.sent} sent</p> : null}</td>
                <td><Badge tone={BROADCAST_STATUS[b.status]?.tone}>{BROADCAST_STATUS[b.status]?.label}</Badge>{b.approved_by_name && <p className="text-xs text-ms-muted">by {b.approved_by_name}</p>}</td>
                <td className="whitespace-nowrap">
                  {role.staff && b.status === 'draft' && <>
                    <Button size="sm" variant="ghost" onClick={() => setF({ id: b.id, name: b.name, channel: b.channel, subject: b.subject || '', body: b.body, bought: b.audience?.bought || '', city: b.audience?.city || '', brand_id: b.audience?.brand_id || '' })}>Change</Button>
                    <Button size="sm" onClick={() => run(() => supabase.rpc('os_broadcast_move', { p_id: b.id, p_step: 'submit' }), () => 'Sent to the GM.')}>Send for approval</Button>
                  </>}
                  {role.top && b.status === 'to_approve' && <Button size="sm" onClick={() => run(() => supabase.rpc('os_broadcast_move', { p_id: b.id, p_step: 'approve' }), () => 'Approved.')}>Approve</Button>}
                  {(role.top || role.staff) && b.status === 'approved' && <Button size="sm" onClick={() => run(() => supabase.rpc('os_broadcast_move', { p_id: b.id, p_step: 'queue' }), (n) => `Ready to send to ${n} people.`)}>Make ready to send</Button>}
                  {role.staff && ['draft', 'to_approve', 'approved'].includes(b.status) && <Button size="sm" variant="ghost" onClick={() => run(() => supabase.rpc('os_broadcast_move', { p_id: b.id, p_step: 'cancel' }), () => 'Cancelled.')}>Cancel</Button>}
                </td>
              </tr>
            ))}
          </Table>
        )}
      </Card>

      {role.staff && (
        <Card title={f.id ? 'Change message' : 'New message'} className="mt-4">
          <div className="grid gap-3 sm:grid-cols-3">
            <Field label="Name (for us)"><Input value={f.name} placeholder="Diwali swing offer" onChange={(e) => setF({ ...f, name: e.target.value })} /></Field>
            <Field label="Send by"><Select value={f.channel} onChange={(e) => setF({ ...f, channel: e.target.value })}><option value="email">Email</option><option value="whatsapp">WhatsApp (paid, when connected)</option></Select></Field>
            <Field label="Brand"><Select value={f.brand_id} onChange={(e) => setF({ ...f, brand_id: e.target.value })}><option value="">All brands</option>{settings.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</Select></Field>
            <Field label="Who"><Select value={f.bought} onChange={(e) => setF({ ...f, bought: e.target.value })}><option value="">Everyone who said yes</option><option value="true">Customers who bought</option><option value="false">Enquiries not bought yet</option></Select></Field>
            <Field label="City (optional)"><Input value={f.city} onChange={(e) => setF({ ...f, city: e.target.value })} /></Field>
            {f.channel === 'email' && <Field label="Subject"><Input value={f.subject} onChange={(e) => setF({ ...f, subject: e.target.value })} /></Field>}
          </div>
          <Field label="Message" hint="A stop link is added at the bottom of every message."><textarea className="mt-1 min-h-32 w-full rounded-md border border-ms-line bg-ms-surface p-2 text-sm" value={f.body} onChange={(e) => setF({ ...f, body: e.target.value })} /></Field>
          <div className="mt-3 flex gap-2"><Button onClick={save}>Save and count people</Button>{f.id && <Button variant="ghost" onClick={() => setF(blank)}>New instead</Button>}</div>
        </Card>
      )}
    </>
  );
}
