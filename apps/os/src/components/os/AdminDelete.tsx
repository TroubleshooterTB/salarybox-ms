'use client';
// Super Admin only: delete a record when nothing else uses it. First shows what (if anything) still uses it;
// then asks why, and deletes. A full copy goes to the audit trail. Hidden for everyone else.
import { useState } from 'react';
import { useRouter } from 'next/navigation';
import { Trash2 } from 'lucide-react';
import { Button, Input, Notice } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';

type Check = { label: string; can_delete: boolean; blockers: { what: string; count: number }[] };

export default function AdminDelete({ kind, id, after }: { kind: string; id: string; after: string }) {
  const access = useWorkspaceAccess();
  const router = useRouter();
  const [check, setCheck] = useState<Check | null>(null);
  const [reason, setReason] = useState('');
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');
  if (!access.isSuperAdmin) return null;

  const open = async () => {
    setBusy(true); setErr('');
    const { data, error } = await supabase.rpc('os_admin_delete_check', { p_kind: kind, p_id: id });
    setBusy(false);
    if (error) return setErr(rpcError(error));
    setCheck(data as Check);
  };
  const remove = async () => {
    setBusy(true); setErr('');
    const { error } = await supabase.rpc('os_admin_delete', { p_kind: kind, p_id: id, p_reason: reason });
    setBusy(false);
    if (error) return setErr(rpcError(error));
    router.push(after);
  };

  if (!check) return (
    <>
      <Button variant="ghost" onClick={open} disabled={busy} title="Super Admin: delete"><Trash2 size={15} className="mr-1 inline" />Delete</Button>
      {err && <span className="text-xs text-ms-bad">{err}</span>}
    </>
  );
  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/30 p-4" onClick={() => setCheck(null)}>
      <div className="w-full max-w-md rounded-[14px] bg-ms-surface p-5 shadow-xl" onClick={(e) => e.stopPropagation()}>
        <p className="mb-1 text-base font-semibold">Delete this {check.label}?</p>
        {err && <div className="mb-2"><Notice tone="bad">{err}</Notice></div>}
        {!check.can_delete ? (
          <>
            <p className="mb-2 text-sm text-ms-muted">It cannot be deleted, because other records still use it:</p>
            <ul className="mb-3 list-disc pl-5 text-sm">{check.blockers.map((b) => <li key={b.what}>{b.count} {b.count === 1 ? b.what.replace(/ies$/, 'y').replace(/s$/, '') : b.what}</li>)}</ul>
            <p className="mb-3 text-xs text-ms-muted">Cancel or archive it instead, or remove those first.</p>
            <Button variant="ghost" onClick={() => setCheck(null)}>Close</Button>
          </>
        ) : (
          <>
            <p className="mb-3 text-sm text-ms-muted">Nothing else uses it. It is removed with its own parts (lines, notes, files). A copy stays in the audit trail.</p>
            <label className="mb-3 block text-sm">Why is it deleted?
              <Input value={reason} onChange={(e) => setReason(e.target.value)} placeholder="Duplicate, test record, made by mistake…" />
            </label>
            <div className="flex gap-2">
              <Button variant="danger" onClick={remove} disabled={busy || !reason.trim()}>Delete</Button>
              <Button variant="ghost" onClick={() => setCheck(null)}>Cancel</Button>
            </div>
          </>
        )}
      </div>
    </div>
  );
}
