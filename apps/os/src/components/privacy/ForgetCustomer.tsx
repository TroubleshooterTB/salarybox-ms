'use client';

// "Forget this customer": asks the GM to wipe a customer's personal details on their request. Shown in "More for
// this enquiry". GST invoices are kept as the law requires.
import { useEffect, useState } from 'react';
import { Button, Field, Input, Notice } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { errorText } from '@/lib/os';

interface Preview { name: string; forgotten: boolean; blocked: string | null; leads: number; quotes: number; orders: number; invoices: number; pending: { reason: string; requested_at: string } | null }

export default function ForgetCustomer({ contactId }: { contactId: string }) {
  const [p, setP] = useState<Preview | null>(null);
  const [open, setOpen] = useState(false);
  const [reason, setReason] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = () => supabase.rpc('os_forget_preview', { p_contact: contactId }).then(({ data }) => setP(data as Preview));
  useEffect(() => { load(); }, [contactId]); // eslint-disable-line react-hooks/exhaustive-deps
  if (!p || p.forgotten) return null;
  if (p.pending) return <p className="text-xs text-ms-muted">The customer asked to be forgotten. Waiting for the GM to approve.</p>;
  if (!open) return <button className="text-xs text-ms-muted hover:text-ms-bad" onClick={() => setOpen(true)}>The customer asks us to forget them…</button>;
  return (
    <div className="rounded-[12px] border border-ms-line bg-ms-surface-2 p-3 text-sm">
      <p className="font-semibold">Forget {p.name}</p>
      <p className="mt-1 text-xs text-ms-muted">
        After the GM approves, their name, phone, email, address and notes are wiped from {p.leads} enquiry(ies), {p.quotes} quote(s) and {p.orders} order(s).
        Sales figures stay. {p.invoices > 0 ? `${p.invoices} GST invoice(s) keep the bill-to details: the law needs them for 8 years.` : ''} This cannot be undone.
      </p>
      {p.blocked ? <div className="mt-2"><Notice tone="warn">{p.blocked}</Notice></div> : (
        <>
          <Field label="How and when did they ask?"><Input value={reason} onChange={(e) => setReason(e.target.value)} placeholder="e.g. Phoned on 24 Dec and asked us to delete their details" /></Field>
          <div className="mt-2 flex gap-2">
            <Button size="sm" variant="danger" disabled={reason.trim().length < 5} onClick={async () => {
              const { error } = await supabase.rpc('os_forget_request', { p_contact: contactId, p_reason: reason });
              if (error) setMsg({ tone: 'bad', text: errorText(error) }); else { setMsg({ tone: 'ok', text: 'Sent to the GM.' }); load(); }
            }}>Ask the GM</Button>
            <Button size="sm" variant="ghost" onClick={() => setOpen(false)}>Cancel</Button>
          </div>
        </>
      )}
      {msg && <div className="mt-2"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
    </div>
  );
}
