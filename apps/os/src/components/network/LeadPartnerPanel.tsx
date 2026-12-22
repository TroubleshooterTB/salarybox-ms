'use client';

// On a lead: pass it to the partner who holds the customer's pincode for this brand. The partner is told at once
// and must call within 24 hours.
import { useState } from 'react';
import { Button, Card, Notice } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';

export default function LeadPartnerPanel({ leadId, partnerName }: { leadId: string; partnerName?: string | null }) {
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad' | 'warn'; text: string } | null>(partnerName ? { tone: 'ok', text: `With ${partnerName}.` } : null);
  const [busy, setBusy] = useState(false);
  const pass = async () => {
    setBusy(true);
    const { error } = await supabase.rpc('os_lead_to_partner', { p_lead: leadId, p_partner: null });
    setBusy(false);
    setMsg(error ? { tone: rpcError(error).includes('No partner') ? 'warn' : 'bad', text: rpcError(error) } : { tone: 'ok', text: 'Passed to the partner for this pincode. They have been told.' });
  };
  return (
    <Card title="Partner territory">
      <p className="text-sm text-ms-muted">If a dealer or franchise holds this customer&apos;s pincode for the brand, pass the lead to them.</p>
      {msg && <div className="mt-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mt-3"><Button size="sm" variant="ghost" onClick={pass} disabled={busy}>Pass to the partner</Button></div>
    </Card>
  );
}
