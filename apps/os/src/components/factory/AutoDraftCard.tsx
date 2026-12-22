'use client';

// Drafting job work orders and purchase orders by themselves: once a day with the daily run, or now on the button.
// POs go to the Purchase Manager for approval; job work orders wait for Stores to send them.
import { useCallback, useEffect, useState } from 'react';
import { Button, Card, Notice } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';

interface Run { id: string; kind: string; ran_at: string; acted_as_name: string | null; result: { job_work_orders?: number; purchase_orders?: number; skipped?: string } }

export default function AutoDraftCard({ canRun, onDone }: { canRun: boolean; onDone?: () => void }) {
  const [runs, setRuns] = useState<Run[]>([]);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const { data } = await supabase.from('automation_run_list').select('*').order('ran_at', { ascending: false }).limit(5);
    setRuns((data as Run[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);

  const text = (r: Run['result']) => r.skipped ? r.skipped
    : `${r.job_work_orders || 0} job work order${r.job_work_orders === 1 ? '' : 's'}, ${r.purchase_orders || 0} purchase order${r.purchase_orders === 1 ? '' : 's'}`;

  return (
    <Card title="Orders drafted by themselves"
      actions={canRun ? <Button size="sm" variant="ghost" disabled={busy} onClick={async () => {
        setBusy(true); setMsg(null);
        const { data, error } = await supabase.rpc('os_factory_autodraft');
        setBusy(false);
        if (error) setMsg({ tone: 'bad', text: rpcError(error) });
        else { setMsg({ tone: 'ok', text: 'Drafted ' + text(data as Run['result']) + '.' }); load(); onDone?.(); }
      }}>{busy ? 'Drafting…' : 'Draft now'}</Button> : undefined}>
      <p className="text-xs text-ms-muted">Every morning the system groups job work due in the next few days into job work orders by vendor and work, and
        items to buy into purchase orders by vendor. Purchase orders come to you for approval; nothing goes to a vendor until it is approved and sent.</p>
      {msg && <div className="mt-2"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {runs.length > 0 && (
        <ul className="mt-3 space-y-1 text-sm">
          {runs.map((r) => <li key={r.id}><span className="text-ms-muted">{when(r.ran_at)}:</span> {text(r.result)}</li>)}
        </ul>
      )}
    </Card>
  );
}
