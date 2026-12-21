'use client';

// Machines: every machine with its work centre, when its next service is due and whether it is running.
// A machine that is down cuts that work centre's hours in today's plan.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Notice, PageHeader, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { when } from '@/lib/sales';
import { dueText, shortDate } from '@/lib/purchase';
import { MACHINE_STATUS, MACHINE_TONE, type Machine } from '@/lib/plan';
import { blankMachine, MachineForm, type MachineDraft } from './MachineForm';


export default function MachinesPage() {
  const [rows, setRows] = useState<Machine[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [draft, setDraft] = useState<MachineDraft | null>(null);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [canEdit, setCanEdit] = useState(false);

  const load = useCallback(async () => {
    const { data } = await supabase.from('machine_list').select('*').neq('status', 'retired').order('code');
    const list = (data as Machine[]) || [];
    setRows(list); setLoaded(true);
    if (list.length) setCanEdit(list[0].can_edit);
    else supabase.rpc('os_floor_approver').then(({ data: d }) => setCanEdit(!!d));
  }, []);
  useEffect(() => { load(); }, [load]);

  const down = rows.filter((m) => m.status === 'down');
  const due = rows.filter((m) => m.next_service && new Date(m.next_service) <= new Date(Date.now() + 7 * 86400000));

  return (
    <>
      <PageHeader title="Machines" subtitle="Every machine, its service plan and breakdowns. A machine that is down cuts its work centre's hours in today's plan."
        actions={canEdit && !draft && <Button size="sm" onClick={() => setDraft(blankMachine())}>Add machine</Button>} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {draft && <MachineForm draft={draft} setDraft={setDraft} onSaved={(id) => { setDraft(null); setMsg({ tone: 'ok', text: 'Machine saved.' }); load(); return id; }} onError={(t) => setMsg({ tone: 'bad', text: t })} />}
      {down.length > 0 && <div className="mb-3"><Notice tone="bad">Down now: {down.map((m) => `${m.name}${m.down_since ? ` (since ${when(m.down_since)})` : ''}`).join(', ')}</Notice></div>}
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? (
        <Card><p className="text-sm text-ms-muted">No machines yet. Add them so services are reminded and breakdowns can be reported from the tablet.</p></Card>
      ) : (
        <Table head={['Machine', 'Work centre', 'Status', 'Next service', 'Running hours', 'Breakdowns this year']}>
          {rows.map((m) => (
            <tr key={m.id} className="border-t border-ms-line">
              <td className="px-3 py-2"><Link href={`/production/machines/${m.id}`} className="font-medium underline">{m.name}</Link><div className="text-xs text-ms-muted">{m.code}{m.make ? ` · ${m.make}` : ''}</div></td>
              <td className="px-3 py-2">{m.work_centre_name || '—'}{m.plant_code ? <span className="text-xs text-ms-muted"> · Plant {m.plant_code}</span> : ''}</td>
              <td className="px-3 py-2"><Badge tone={MACHINE_TONE[m.status]}>{MACHINE_STATUS[m.status]}</Badge></td>
              <td className="px-3 py-2">{m.next_service ? <span className={due.includes(m) ? 'text-ms-warn' : ''}>{shortDate(m.next_service)} · {dueText(m.next_service)}</span> : '—'}</td>
              <td className="px-3 py-2">{Number(m.hours_run).toLocaleString('en-IN')}</td>
              <td className="px-3 py-2">{m.breakdowns_year}{m.down_hours_90 ? <span className="text-xs text-ms-muted"> · {m.down_hours_90} h down in 90 days</span> : ''}</td>
            </tr>
          ))}
        </Table>
      )}
    </>
  );
}
