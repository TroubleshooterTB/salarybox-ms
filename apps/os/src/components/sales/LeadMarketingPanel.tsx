'use client';

// Lead page → Marketing: which campaign or event brought it, who referred it (customer code), and whether the customer
// said yes to offers and news (needed before any message to customers reaches them).
import { useCallback, useEffect, useState } from 'react';
import { Button, Card, Input, Notice, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';

interface Info { campaign_id: string | null; campaign_name: string | null; referral_code: string | null; referrer: string | null; contact_id: string | null; opt_in: boolean; has_email: boolean; campaigns: { id: string; name: string }[] }

export default function LeadMarketingPanel({ leadId }: { leadId: string }) {
  const [info, setInfo] = useState<Info | null>(null);
  const [code, setCode] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const { data } = await supabase.rpc('os_lead_marketing', { p_lead: leadId });
    setInfo((data as Info) || null);
  }, [leadId]);
  useEffect(() => { load(); }, [load]);
  if (!info) return null;
  const run = async (fn: () => PromiseLike<{ data?: unknown; error: { message?: string } | null }>, ok: (d: unknown) => string) => {
    setMsg(null);
    const { data, error } = await fn();
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok(data) }); load(); }
  };
  const campaigns = info.campaign_id && !info.campaigns.some((c) => c.id === info.campaign_id)
    ? [{ id: info.campaign_id, name: info.campaign_name || 'Campaign' }, ...info.campaigns] : info.campaigns;

  return (
    <Card title="Marketing" className="mt-4">
      {msg && <div className="mb-2"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="grid gap-3 sm:grid-cols-3">
        <div>
          <p className="mb-1 text-xs text-ms-muted">Came from campaign or event</p>
          <Select value={info.campaign_id || ''} onChange={(e) => run(() => supabase.rpc('os_lead_set_campaign', { p_lead: leadId, p_campaign: e.target.value || null }), () => 'Campaign saved.')}>
            <option value="">— none —</option>
            {campaigns.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
          </Select>
        </div>
        <div>
          <p className="mb-1 text-xs text-ms-muted">Referred by a customer</p>
          {info.referral_code ? <p className="text-sm">{info.referrer} <span className="font-mono text-xs text-ms-muted">({info.referral_code})</span></p> : (
            <div className="flex gap-2">
              <Input value={code} placeholder="Their code" onChange={(e) => setCode(e.target.value.toUpperCase())} />
              <Button size="sm" variant="ghost" onClick={() => run(() => supabase.rpc('os_lead_referral', { p_lead: leadId, p_code: code }), (n) => `Referred by ${n}.`)}>Add</Button>
            </div>
          )}
        </div>
        <div>
          <p className="mb-1 text-xs text-ms-muted">Offers and news</p>
          {info.contact_id && <Toggle checked={info.opt_in} label="Customer said yes" onChange={(v) => run(() => supabase.rpc('os_contact_opt_in', { p_contact: info.contact_id, p_yes: v }), () => (v ? 'Saved: they will get offers.' : 'Saved: no offers.'))} />}
          {info.opt_in && !info.has_email && <p className="mt-1 text-xs text-ms-warn">No email on the customer yet.</p>}
        </div>
      </div>
    </Card>
  );
}
