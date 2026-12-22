'use client';

// Devices: every phone, tablet and computer people have signed in from. With "approved devices only" switched on,
// a new device waits here until the Super Admin approves it; a lost one can be blocked at once.
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { errorText } from '@/lib/os';
import { when } from '@/lib/sales';
import { useStudioAccess } from '@/components/studio/StudioShell';

interface Device { id: string; user_id: string; person: string; label: string | null; user_agent: string | null; status: string; first_seen: string; last_seen: string; decided_by_name: string | null }
const TONE: Record<string, 'ok' | 'warn' | 'bad'> = { approved: 'ok', pending: 'warn', blocked: 'bad' };
const LABEL: Record<string, string> = { approved: 'Approved', pending: 'Waiting', blocked: 'Blocked' };

export default function DevicesPage() {
  const access = useStudioAccess();
  const canEdit = access.can('studio.users', 'edit');
  const [rows, setRows] = useState<Device[]>([]);
  const [required, setRequired] = useState(false);
  const [q, setQ] = useState('');
  const [st, setSt] = useState('');
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const [d, s] = await Promise.all([
      supabase.from('os_device_list').select('*').order('last_seen', { ascending: false }),
      supabase.from('os_settings').select('value').eq('key', 'devices.required').maybeSingle(),
    ]);
    setErr(errorText(d.error)); setRows((d.data as Device[]) || []); setRequired(s.data?.value === true || s.data?.value === 'true');
  }, []);
  useEffect(() => { load(); }, [load]);
  const list = useMemo(() => rows.filter((d) => (!st || d.status === st) && (!q.trim() || `${d.person} ${d.label || ''}`.toLowerCase().includes(q.trim().toLowerCase()))), [rows, q, st]);
  const decide = async (id: string, status: string) => {
    const { error } = await supabase.rpc('os_device_decide', { p_id: id, p_status: status });
    if (error) setErr(errorText(error)); else load();
  };
  const setReq = async (v: boolean) => {
    const { error } = await supabase.from('os_settings').update({ value: v, updated_at: new Date().toISOString() }).eq('key', 'devices.required');
    if (error) setErr(errorText(error)); else setRequired(v);
  };

  return (
    <>
      <PageHeader title="Devices" subtitle="Phones, tablets and computers people use the ERP on. Switch on approved devices only to make a new device wait for your approval; block a lost phone here." />
      {err && <div className="mb-3"><Notice tone="bad">{err}</Notice></div>}
      <Card title="Rule">
        <Toggle checked={required} disabled={!canEdit} onChange={setReq} label="Approved devices only (a person's first device is approved by itself)" />
      </Card>
      <div className="mt-4">
        <Card title={`Devices (${rows.length})`} actions={
          <div className="flex gap-2">
            <Input value={q} placeholder="Search person" onChange={(e) => setQ(e.target.value)} />
            <Select value={st} onChange={(e) => setSt(e.target.value)}><option value="">All</option><option value="pending">Waiting</option><option value="approved">Approved</option><option value="blocked">Blocked</option></Select>
          </div>
        }>
          {list.length === 0 && <p className="text-sm text-ms-muted">No devices yet.</p>}
          <div className="divide-y divide-ms-line">
            {list.map((d) => (
              <div key={d.id} className="flex flex-wrap items-center gap-2 py-2.5">
                <div className="min-w-0 flex-1">
                  <div className="text-sm font-semibold">{d.person} <span className="font-normal text-ms-muted">· {d.label || 'Device'}</span></div>
                  <div className="text-xs text-ms-muted">First {when(d.first_seen)} · last used {when(d.last_seen)}{d.decided_by_name ? ` · decided by ${d.decided_by_name}` : ''}</div>
                </div>
                <Badge tone={TONE[d.status]}>{LABEL[d.status]}</Badge>
                {canEdit && d.status !== 'approved' && <Button size="sm" onClick={() => decide(d.id, 'approved')}>Approve</Button>}
                {canEdit && d.status !== 'blocked' && <Button size="sm" variant="ghost" onClick={() => decide(d.id, 'blocked')}>Block</Button>}
              </div>
            ))}
          </div>
        </Card>
      </div>
    </>
  );
}
