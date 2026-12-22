'use client';

// On a job work order: which manufacturing order it is for, and "vendor makes it" (nothing is sent from our side,
// e.g. wood bases the carpenter makes from his own wood).
import { useCallback, useEffect, useState } from 'react';
import { Card, Notice, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';

interface Extra { vendor_makes: boolean; mo_numbers: string | null; can_set_makes: boolean }

export default function JobWorkExtra({ challanId, onChange }: { challanId: string; onChange?: () => void }) {
  const [x, setX] = useState<Extra | null>(null);
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const { data } = await supabase.from('job_work_order_extra').select('vendor_makes, mo_numbers, can_set_makes').eq('challan_id', challanId).maybeSingle();
    setX(data as Extra | null);
  }, [challanId]);
  useEffect(() => { load(); }, [load]);
  if (!x) return null;
  return (
    <Card title="Job work order">
      <p className="text-sm">{x.mo_numbers ? <>For manufacturing order <b>{x.mo_numbers}</b></> : <span className="text-ms-muted">Not linked to a manufacturing order.</span>}</p>
      <div className="mt-3">
        <div className="flex items-center gap-2"><Toggle checked={x.vendor_makes} disabled={!x.can_set_makes} label="Vendor makes it"
          onChange={async (v: boolean) => {
            setErr('');
            const { error } = await supabase.rpc('os_jobwork_set_makes', { p_challan: challanId, p_makes: v });
            if (error) setErr(rpcError(error)); else { load(); onChange?.(); }
          }} /><span className="text-sm font-semibold">Vendor makes it</span></div>
        <p className="mt-1 text-xs text-ms-muted">On when the vendor makes the item from their own material and nothing is sent from us. The printout then reads “Job work order” instead of a delivery challan.</p>
      </div>
      {err && <div className="mt-2"><Notice tone="bad">{err}</Notice></div>}
    </Card>
  );
}
