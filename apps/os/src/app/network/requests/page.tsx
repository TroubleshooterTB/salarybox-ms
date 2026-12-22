'use client';

// Partner requests: what partners and our showrooms ask for (training, marketing kit, display pieces, account questions,
// complaints). Answer within the reply time; display pieces need the Sales Head, and approving drafts the partner's order.
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { REQUEST_KIND, REQUEST_STATUS, type PartnerRequest } from '@/lib/partners';

export default function NetworkRequests() {
  const [rows, setRows] = useState<PartnerRequest[]>([]);
  const [tab, setTab] = useState<'open' | 'closed'>('open');
  const [ans, setAns] = useState<Record<string, string>>({});
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const { data } = await supabase.from('partner_request_list').select('*').order('due_at').limit(500);
    setRows((data as PartnerRequest[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  const shown = useMemo(() => rows.filter((r) => (tab === 'open') === ['open', 'in_progress'].includes(r.status)), [rows, tab]);
  const act = async (r: PartnerRequest, status: string) => {
    setMsg(null);
    const { error } = await supabase.rpc('os_partner_request_answer', { p_id: r.id, p: { status, answer: ans[r.id] || null } });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) });
    else { setMsg({ tone: 'ok', text: status === 'approved' ? 'Approved. The display order is drafted for the partner.' : 'Saved.' }); load(); }
  };
  return (
    <>
      <PageHeader title="Partner requests" subtitle="What partners and our showrooms ask for. Answer within the reply time; display pieces are approved by the Sales Head, which drafts the partner's order." />
      <div className="mb-3 flex gap-2">
        <Button variant={tab === 'open' ? 'primary' : 'ghost'} onClick={() => setTab('open')}>To answer ({rows.filter((r) => ['open', 'in_progress'].includes(r.status)).length})</Button>
        <Button variant={tab === 'closed' ? 'primary' : 'ghost'} onClick={() => setTab('closed')}>Answered</Button>
      </div>
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {shown.length === 0 ? <Card><p className="text-sm text-ms-muted">{tab === 'open' ? 'Nothing waiting.' : 'Nothing answered yet.'}</p></Card> : (
        <Table head={['Request', 'From', 'For', 'Reply by', tab === 'open' ? 'Answer' : 'Answer given']}>
          {shown.map((r) => (
            <tr key={r.id} className="border-t border-ms-line align-top">
              <td className="py-2 pr-3"><span className="font-medium">{r.subject}</span>
                <div className="text-xs text-ms-muted">{r.number} · {REQUEST_KIND[r.kind]}</div>
                {r.body && <div className="text-xs">{r.body}</div>}
                {r.item_list.length > 0 && <div className="text-xs">{r.item_list.map((i) => `${i.qty} × ${i.name}`).join(', ')}</div>}</td>
              <td className="py-2 pr-3 text-xs">{r.partner_name || r.showroom_name}<div className="text-ms-muted">{r.created_by_name}</div></td>
              <td className="py-2 pr-3 text-xs">{r.owner_name || r.owner_role}</td>
              <td className="py-2 pr-3 text-xs">{tab === 'open' ? (r.late ? <Badge tone="bad">Late · {when(r.due_at, true)}</Badge> : when(r.due_at, true))
                : <Badge tone={REQUEST_STATUS[r.status]?.tone}>{REQUEST_STATUS[r.status]?.label}</Badge>}</td>
              <td className="py-2 pr-3 text-xs">
                {tab === 'open' && r.can_answer ? (
                  <div className="flex min-w-64 flex-col gap-2">
                    <Input value={ans[r.id] || ''} placeholder="Your answer" onChange={(e) => setAns({ ...ans, [r.id]: e.target.value })} />
                    <div className="flex flex-wrap gap-1">
                      {r.status === 'open' && <Button size="sm" variant="ghost" onClick={() => act(r, 'in_progress')}>Working on it</Button>}
                      {r.kind === 'display' && r.can_approve && r.partner_id && <Button size="sm" onClick={() => act(r, 'approved')}>Approve</Button>}
                      <Button size="sm" onClick={() => act(r, 'done')} disabled={!ans[r.id]?.trim()}>Answer</Button>
                      <Button size="sm" variant="ghost" onClick={() => act(r, 'declined')} disabled={!ans[r.id]?.trim()}>Decline</Button>
                    </div>
                  </div>
                ) : (<>{r.answer || '—'}{r.partner_order_number && <div>Order {r.partner_order_number}</div>}{r.answered_by_name && <div className="text-ms-muted">{r.answered_by_name}</div>}</>)}
              </td>
            </tr>
          ))}
        </Table>
      )}
    </>
  );
}
