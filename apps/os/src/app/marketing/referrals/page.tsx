'use client';

// Referrals: every customer gets a code once their order is delivered. A new customer who gives the code is tagged as
// referred; once that order is paid in full the referrer's reward is due and Accounts marks it given.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Stat, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';

interface Code { id: string; code: string; customer: string; city: string | null; from_order: string | null; created_at: string; referred_leads: number; referred_orders: number; reward_due: number; reward_given: number }
interface Reward { id: string; code: string; referrer: string; referred_order: string; referred_customer: string | null; amount: number; status: string; given_note: string | null; created_at: string }

export default function ReferralsPage() {
  const access = useWorkspaceAccess();
  const [codes, setCodes] = useState<Code[]>([]);
  const [rewards, setRewards] = useState<Reward[]>([]);
  const [q, setQ] = useState('');
  const [note, setNote] = useState<Record<string, string>>({});
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const accounts = access.can('accounts', 'approve');

  const load = useCallback(async () => {
    const [c, r] = await Promise.all([
      supabase.from('referral_list').select('*').order('referred_leads', { ascending: false }).order('created_at', { ascending: false }).limit(300),
      supabase.from('referral_reward_list').select('*').order('created_at', { ascending: false }).limit(100),
    ]);
    setCodes((c.data as Code[]) || []); setRewards((r.data as Reward[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  const give = async (id: string) => {
    const { error } = await supabase.rpc('os_referral_give', { p_reward: id, p_note: note[id] || '' });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: 'Marked given.' }); load(); }
  };
  const list = codes.filter((c) => !q.trim() || `${c.code} ${c.customer} ${c.city || ''}`.toLowerCase().includes(q.trim().toLowerCase()));
  const due = rewards.filter((r) => r.status === 'due');

  return (
    <>
      <PageHeader title="Referrals" subtitle="Each customer gets a code once their order is delivered. When someone they send buys and pays in full, they earn a reward." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-4 grid gap-3 sm:grid-cols-4">
        <Stat label="Customers with a code" value={String(codes.length)} />
        <Stat label="People referred" value={String(codes.reduce((a, c) => a + Number(c.referred_leads), 0))} />
        <Stat label="Orders from referrals" value={String(codes.reduce((a, c) => a + Number(c.referred_orders), 0))} />
        <Stat label="Rewards due" value={money(due.reduce((a, r) => a + Number(r.amount), 0))} note={`${due.length} to give`} />
      </div>

      {rewards.length > 0 && (
        <Card title="Rewards" className="mb-4">
          <Table head={['Customer who referred', 'Their friend\u2019s order', 'Reward', 'Status', '']}>
            {rewards.map((r) => (
              <tr key={r.id}>
                <td>{r.referrer} <span className="text-xs text-ms-muted">({r.code})</span></td>
                <td>{r.referred_order}{r.referred_customer ? ` · ${r.referred_customer}` : ''}</td>
                <td>{money(r.amount)}</td>
                <td>{r.status === 'due' ? <Badge tone="warn">Due</Badge> : <Badge tone="ok">Given</Badge>}{r.given_note && <p className="text-xs text-ms-muted">{r.given_note}</p>}</td>
                <td className="whitespace-nowrap">{accounts && r.status === 'due' && <span className="flex gap-2"><Input value={note[r.id] || ''} placeholder="Credit note no. or voucher" onChange={(e) => setNote({ ...note, [r.id]: e.target.value })} /><Button size="sm" onClick={() => give(r.id)}>Mark given</Button></span>}</td>
              </tr>
            ))}
          </Table>
        </Card>
      )}

      <Card title="Codes" actions={<Input value={q} placeholder="Search code or name" onChange={(e) => setQ(e.target.value)} />}>
        {list.length === 0 ? <p className="text-sm text-ms-muted">Codes appear as orders are delivered.</p> : (
          <Table head={['Code', 'Customer', 'Since', 'Referred', 'Orders', 'Rewards']}>
            {list.map((c) => (
              <tr key={c.id}>
                <td className="font-mono font-semibold">{c.code}</td>
                <td>{c.customer}{c.city ? <span className="text-xs text-ms-muted"> · {c.city}</span> : null}{c.from_order ? <p className="text-xs text-ms-muted">{c.from_order}</p> : null}</td>
                <td>{shortDate(c.created_at)}</td>
                <td>{c.referred_leads}</td>
                <td>{c.referred_orders}</td>
                <td>{Number(c.reward_due) > 0 && <Badge tone="warn">{money(c.reward_due)} due</Badge>} {Number(c.reward_given) > 0 && <span className="text-xs text-ms-muted">{money(c.reward_given)} given</span>}</td>
              </tr>
            ))}
          </Table>
        )}
        <p className="mt-2 text-xs text-ms-muted">Sales enter the code on the new lead (Lead page → Marketing). The reward amount and the friend&apos;s welcome discount are in Admin Studio settings.</p>
      </Card>
    </>
  );
}
