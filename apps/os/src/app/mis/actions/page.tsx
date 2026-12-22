'use client';

// Action points from the weekly review meeting: what was agreed, who does it and by when. They carry into next
// Monday's weekly pack until done. Each owner sees their own and ticks them off.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';

type Action = { id: string; title: string; owner_id: string | null; owner_name: string | null; due_on: string | null; status: 'open' | 'done' | 'dropped';
  note: string | null; created_at: string; done_at: string | null; created_by_name: string | null; late: boolean };

export default function ActionsPage() {
  const [rows, setRows] = useState<Action[] | null>(null);
  const [people, setPeople] = useState<{ id: string; full_name: string; role_name: string | null }[]>([]);
  const [canAdd, setCanAdd] = useState(false);
  const [tab, setTab] = useState<'open' | 'done'>('open');
  const [f, setF] = useState({ title: '', owner_id: '', due_on: '' });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const [a, p, v] = await Promise.all([
      supabase.from('mis_action_list').select('*').order('due_on', { ascending: true, nullsFirst: false }),
      supabase.from('mis_people').select('id,full_name,role_name').order('full_name'),
      supabase.rpc('os_mis_viewer'),
    ]);
    setRows((a.data as Action[]) || []);
    setPeople(p.data || []);
    setCanAdd(!!v.data);
  }, []);
  useEffect(() => { load(); }, [load]);

  const save = async (p: Record<string, unknown>, ok: string) => {
    setMsg(null);
    const { error } = await supabase.rpc('os_mis_action_save', { p });
    setMsg(error ? { tone: 'bad', text: rpcError(error) } : { tone: 'ok', text: ok });
    if (!error) load();
    return !error;
  };
  if (!rows) return <p className="text-sm text-ms-muted">Loading…</p>;
  const shown = rows.filter((r) => (tab === 'open' ? r.status === 'open' : r.status !== 'open'));

  return (
    <>
      <PageHeader title="Action points" subtitle="What the review meeting agreed, who does it and by when. Open points show in next Monday's weekly pack." />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {canAdd && (
        <div className="mb-4"><Card title="Add an action point">
          <div className="grid gap-2 sm:grid-cols-[2fr_1fr_1fr_auto] sm:items-end">
            <Field label="What needs doing"><Input value={f.title} onChange={(e) => setF({ ...f, title: e.target.value })} placeholder="e.g. Chase Sai Powder Coaters for the black batch" /></Field>
            <Field label="Who"><Select value={f.owner_id} onChange={(e) => setF({ ...f, owner_id: e.target.value })}>
              <option value="">Choose</option>{people.map((p) => <option key={p.id} value={p.id}>{p.full_name}{p.role_name && ` · ${p.role_name}`}</option>)}</Select></Field>
            <Field label="By"><Input type="date" value={f.due_on} onChange={(e) => setF({ ...f, due_on: e.target.value })} /></Field>
            <Button disabled={!f.title.trim()} onClick={async () => { if (await save(f, 'Action point added.')) setF({ title: '', owner_id: '', due_on: '' }); }}>Add</Button>
          </div>
        </Card></div>
      )}
      <div className="mb-4 flex gap-2">
        <Button size="sm" variant={tab === 'open' ? 'primary' : 'ghost'} onClick={() => setTab('open')}>Open ({rows.filter((r) => r.status === 'open').length})</Button>
        <Button size="sm" variant={tab === 'done' ? 'primary' : 'ghost'} onClick={() => setTab('done')}>Done or dropped</Button>
      </div>
      <Card>
        {shown.length === 0 ? <p className="text-sm text-ms-muted">{tab === 'open' ? 'Nothing open.' : 'Nothing closed yet.'}</p> : (
          <Table head={['Action', 'Who', 'By', 'Status', '']}>
            {shown.map((r) => (
              <tr key={r.id} className="border-t border-ms-line align-top">
                <td className="py-2 pr-3">{r.title}<div className="text-xs text-ms-muted">Added by {r.created_by_name || '—'} on {shortDate(r.created_at.slice(0, 10))}</div></td>
                <td className="py-2 pr-3">{r.owner_name || '—'}</td>
                <td className={`py-2 pr-3 whitespace-nowrap ${r.late ? 'text-ms-bad' : ''}`}>{shortDate(r.due_on)}</td>
                <td className="py-2 pr-3"><Badge tone={r.status === 'done' ? 'ok' : r.status === 'dropped' ? 'neutral' : r.late ? 'bad' : 'warn'}>
                  {r.status === 'done' ? 'Done' : r.status === 'dropped' ? 'Dropped' : r.late ? 'Late' : 'Open'}</Badge></td>
                <td className="py-2 whitespace-nowrap">
                  {r.status === 'open' ? <>
                    <Button size="sm" onClick={() => save({ id: r.id, status: 'done' }, 'Marked done.')}>Done</Button>{' '}
                    {canAdd && <Button size="sm" variant="ghost" onClick={() => save({ id: r.id, status: 'dropped' }, 'Dropped.')}>Drop</Button>}
                  </> : <Button size="sm" variant="ghost" onClick={() => save({ id: r.id, status: 'open' }, 'Opened again.')}>Open again</Button>}
                </td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
    </>
  );
}
