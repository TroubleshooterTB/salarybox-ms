'use client';

// Upload one file to an order or design job (receipt, client PO, drawing, customer's approval) and hand back its id.

import { useRef, useState } from 'react';
import { Button } from '@ms/ui/components';
import { type Attachment, uploadAttachment } from '@/lib/files';
import { rpcError } from '@/lib/sales';

export default function FileButton({ orderId, entityType = 'order', label, file, onFile, accept = 'image/*,application/pdf', capture }: {
  orderId: string; entityType?: string; label: string; file: Attachment | null; onFile: (a: Attachment | null) => void;
  accept?: string; capture?: boolean;
}) {
  const input = useRef<HTMLInputElement>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  return (
    <div>
      <input ref={input} type="file" className="hidden" accept={accept} {...(capture ? { capture: 'environment' } : {})}
        onChange={async (e) => {
          const f = e.target.files?.[0];
          if (!f) return;
          setBusy(true); setError('');
          try { onFile(await uploadAttachment(entityType, orderId, f, { label })); } catch (err) { setError(rpcError(err as Error)); }
          setBusy(false);
          e.target.value = '';
        }} />
      {file ? (
        <div className="flex items-center gap-2 text-xs">
          <span className="truncate font-semibold text-ms-ok">✓ {file.filename}</span>
          <button className="text-ms-muted hover:text-ms-ink" onClick={() => onFile(null)}>Change</button>
        </div>
      ) : (
        <Button size="sm" variant="ghost" disabled={busy} onClick={() => input.current?.click()}>
          {busy ? 'Uploading…' : `Upload ${label.toLowerCase()}`}
        </Button>
      )}
      {error && <p className="mt-1 text-xs text-ms-bad">{error}</p>}
    </div>
  );
}
