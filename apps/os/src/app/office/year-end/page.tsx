'use client';

// Year end: the March–April checklist (full stock count, balance confirmations, cut-off lists for the CA). When every
// item is ticked, the GM or MD closes the year so nothing dated in it can change; only the Super Admin reopens it.
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';

interface Item { id: string; fy: string; sort: number; item: string; done_at: string | null; done_by_name: string | null; note: string | null; locked_at: string | null; reopened_at: string | null; reopen_reason: string | null; locked_by_name: string | null }

function fyNow() { const d = new Date(); const y = d.getMonth() >= 3 ? d.getFullYear() : d.getFullYear() - 1; return `${y}-${String((y + 1) % 100).padStart(2, '0')}`; }

export default function YearEndPage() {
  const access = useWorkspaceAccess();
  const canTick = access.can('accounts', 'edit');
  const canLock = access.can('office', 'approve');
  const [rows, setRows] = useState<Item[]>([]);
  const [fy, setFy] = useState(fyNow());
  const [notes, setNotes] = useState<Record<string, string>>({});
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => { const { data } = await supabase.from('year_end_list').select('*').order('fy', { ascending: false }).order('sort'); setRows((data as Item[]) || []); }, []);
  useEffect(() => { load(); }, [load]);
  const years = useMemo(() => [...new Set([fyNow(), ...rows.map((r) => r.fy)])].sort().reverse(), [rows]);
  const items = rows.filter((r) => r.fy === fy);
  const locked = !!items[0]?.locked_at && !items[0]?.reopened_at;
  const left = items.filter((i) => !i.done_at).length;
  const run = async (fn: () => PromiseLike<{ error: { message?: string } | null }>, ok: string) => {
    setMsg(null); const { error } = await fn();
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok }); load(); }
  };

  return (
    <>
      <PageHeader title="Year end" subtitle="The closing checklist for the financial year. Once it is all ticked and the CA has signed off, the GM or MD closes the year so no invoice, bill or payment dated in it can change."
        actions={<Select value={fy} onChange={(e) => setFy(e.target.value)}>{years.map((y) => <option key={y} value={y}>FY {y}</option>)}</Select>} />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {locked && <div className="mb-3"><Notice tone="ok">FY {fy} is closed{items[0].locked_by_name ? ` by ${items[0].locked_by_name}` : ''} on {when(items[0].locked_at)}. Only the Super Admin can reopen it.</Notice></div>}
      {items[0]?.reopened_at && <div className="mb-3"><Notice tone="warn">FY {fy} was reopened on {when(items[0].reopened_at)}: {items[0].reopen_reason}</Notice></div>}
      <Card title={`FY ${fy} checklist`} actions={
        <div className="flex gap-2">
          {items.length === 0 && canTick && <Button size="sm" onClick={() => run(() => supabase.rpc('os_year_end_start', { p_fy: fy }), 'Checklist started.')}>Start the checklist</Button>}
          {items.length > 0 && !locked && canLock && <Button size="sm" disabled={left > 0} onClick={() => { if (window.confirm(`Close FY ${fy}? Nothing dated in it can be changed afterwards.`)) run(() => supabase.rpc('os_year_lock', { p_fy: fy, p_lock: true }), `FY ${fy} is closed.`); }}>{left > 0 ? `${left} item${left === 1 ? '' : 's'} left` : 'Close the year'}</Button>}
          {locked && access.isSuperAdmin && <Button size="sm" variant="ghost" onClick={() => { const r = window.prompt('Why reopen the year?'); if (r) run(() => supabase.rpc('os_year_lock', { p_fy: fy, p_lock: false, p_reason: r }), 'Year reopened.'); }}>Reopen</Button>}
        </div>
      }>
        {items.length === 0 && <p className="text-sm text-ms-muted">Not started. Start it in March, before the year's last stock count.</p>}
        <div className="divide-y divide-ms-line">
          {items.map((i) => (
            <div key={i.id} className="flex flex-wrap items-center gap-2 py-2.5">
              <input type="checkbox" className="h-4 w-4 accent-[var(--ms-accent)]" checked={!!i.done_at} disabled={!canTick || locked}
                onChange={(e) => run(() => supabase.rpc('os_year_end_tick', { p_id: i.id, p_done: e.target.checked, p_note: notes[i.id] || null }), e.target.checked ? 'Ticked.' : 'Unticked.')} />
              <div className="min-w-0 flex-1">
                <div className="text-sm font-semibold">{i.item}</div>
                {(i.done_at || i.note) && <div className="text-xs text-ms-muted">{i.done_at ? `Done ${when(i.done_at)} · ${i.done_by_name || ''}` : ''}{i.note ? ` · ${i.note}` : ''}</div>}
              </div>
              {!i.done_at && canTick && !locked && <div className="w-56"><Field label=""><Input value={notes[i.id] || ''} placeholder="Note (optional)" onChange={(e) => setNotes({ ...notes, [i.id]: e.target.value })} /></Field></div>}
              <Badge tone={i.done_at ? 'ok' : 'warn'}>{i.done_at ? 'Done' : 'To do'}</Badge>
            </div>
          ))}
        </div>
      </Card>
    </>
  );
}
