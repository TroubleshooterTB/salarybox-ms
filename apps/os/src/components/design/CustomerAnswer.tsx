'use client';

// Record the customer's answer on a drawing or render that was sent to them: how they answered, the proof, a note.
// (Until the OTP approval link exists, the salesperson or designer records it with a screenshot or signed sheet.)

import { useState } from 'react';
import { Button, Field, Input, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import type { Attachment } from '@/lib/files';
import { rpcError } from '@/lib/sales';
import FileButton from '@/components/orders/FileButton';

export default function CustomerAnswer({ outputId, entityType, entityId, onDone }: {
  outputId: string; entityType: 'order' | 'design_job'; entityId: string; onDone: (msg: string) => void;
}) {
  const [method, setMethod] = useState('whatsapp');
  const [proof, setProof] = useState<Attachment | null>(null);
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  const save = async (approve: boolean) => {
    setBusy(true); setError('');
    const { error: e } = await supabase.rpc('os_design_output_decide', {
      p_output: outputId, p_approve: approve, p_method: method, p_proof: proof?.id || null, p_note: note.trim() || null,
    });
    setBusy(false);
    if (e) { setError(rpcError(e)); return; }
    onDone(approve ? 'Customer approval recorded.' : 'Changes sent back to the designer.');
  };

  return (
    <div className="mt-2 space-y-2 rounded-ms bg-ms-surface-2 p-3">
      <div className="grid gap-2 sm:grid-cols-2">
        <Field label="How the customer answered">
          <Select value={method} onChange={(e) => setMethod(e.target.value)}>
            <option value="whatsapp">WhatsApp message</option>
            <option value="email">Email</option>
            <option value="signed_sheet">Signed drawing</option>
            <option value="in_person">In person</option>
          </Select>
        </Field>
        <Field label="Proof" hint={method === 'in_person' ? 'Optional for in-person' : 'Screenshot, email or signed sheet'}>
          <FileButton orderId={entityId} entityType={entityType} label="Proof" file={proof} onFile={setProof} />
        </Field>
      </div>
      <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Note (needed when the customer asks for changes)" />
      <div className="flex flex-wrap gap-2">
        <Button size="sm" disabled={busy || (method !== 'in_person' && !proof)} onClick={() => save(true)}>Customer approved</Button>
        <Button size="sm" variant="ghost" disabled={busy || !note.trim()} onClick={() => save(false)}>Customer wants changes</Button>
      </div>
      {error && <p className="text-xs text-ms-bad">{error}</p>}
    </div>
  );
}
