'use client';

// Team (owners only): your staff logins and the most discount each may give customers on your quotes.
// Staff see MRP only. New logins are added by your Minimal Stroke contact.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { usePartner } from '../PartnerShell';

interface Member { user_id: string; name: string | null; type: string; active: boolean; max_discount_pct: number | null; me: boolean }

export default function TeamPage() {
  const { home } = usePartner();
  const [rows, setRows] = useState<Member[]>([]);
  const [lim, setLim] = useState<Record<string, string>>({});
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('os_partner_team');
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else setRows((data as Member[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  const saveOne = async (m: Member, active = m.active) => {
    const { error } = await supabase.rpc('os_partner_user', { p_user: m.user_id, p_partner: home.partner.id, p_type: 'partner_staff',
      p_max_discount: Number(lim[m.user_id] ?? m.max_discount_pct ?? 0), p_active: active });
    setMsg(error ? { tone: 'bad', text: rpcError(error) } : { tone: 'ok', text: 'Saved.' }); if (!error) load();
  };
  const top = Math.max(0, ...home.brands.map((b) => b.discount_pct || 0));
  return (
    <>
      <PageHeader title="Team" subtitle={`Your staff see MRP only. Set the most discount each may give your customers (up to ${top}%). Your Minimal Stroke contact adds new logins.`} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <Card>
        <Table head={['Person', 'Role', 'Can give up to', '']}>
          {rows.map((m) => (
            <tr key={m.user_id} className="border-t border-ms-line">
              <td className="py-2 pr-3">{m.name || '—'}{m.me && <span className="text-xs text-ms-muted"> (you)</span>}{!m.active && <Badge tone="neutral">switched off</Badge>}</td>
              <td className="py-2 pr-3">{m.type === 'partner_owner' ? 'Owner' : 'Staff'}</td>
              <td className="py-2 pr-3">{m.type === 'partner_staff'
                ? <Input className="w-20" value={lim[m.user_id] ?? String(m.max_discount_pct ?? 0)} onChange={(e) => setLim({ ...lim, [m.user_id]: e.target.value })} />
                : 'your own discount'}</td>
              <td className="py-2 pr-3">{m.type === 'partner_staff' && <div className="flex gap-2">
                <Button size="sm" onClick={() => saveOne(m)}>Save</Button>
                <Button size="sm" variant="ghost" onClick={() => saveOne(m, !m.active)}>{m.active ? 'Switch off' : 'Switch on'}</Button>
              </div>}</td>
            </tr>
          ))}
        </Table>
      </Card>
    </>
  );
}
