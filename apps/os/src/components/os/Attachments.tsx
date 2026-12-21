'use client';

// Files on a record (lead, quote, order, …): upload (photos are shrunk first), open, new version, remove.
// The database decides who may see and add files; this only shows what it allows.

import { useCallback, useEffect, useRef, useState } from 'react';
import { Button, Card, Notice } from '@ms/ui/components';
import { type Attachment, listAttachments, openAttachment, removeAttachment, uploadAttachment } from '@/lib/files';
import { rpcError } from '@/lib/sales';

const size = (n: number | null) => (n == null ? '' : n > 1e6 ? (n / 1e6).toFixed(1) + ' MB' : Math.max(1, Math.round(n / 1e3)) + ' KB');

export default function Attachments({ entityType, entityId, canAdd, canRemove, title = 'Files & photos', exclude, emptyText }:
  { entityType: string; entityId: string; canAdd: boolean; canRemove: boolean; title?: string; exclude?: string[]; emptyText?: string }) {
  const [rows, setRows] = useState<Attachment[]>([]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const input = useRef<HTMLInputElement>(null);
  const replacing = useRef<string | null>(null);

  const load = useCallback(async () => {
    try { setRows((await listAttachments(entityType, entityId)).filter((a) => !exclude?.includes(a.id))); } catch (e) { setError(rpcError(e as Error)); }
  }, [entityType, entityId, exclude?.join()]); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { load(); }, [load]);

  const onFiles = async (files: FileList | null) => {
    if (!files?.length) return;
    setBusy(true);
    setError('');
    try {
      for (const f of Array.from(files)) {
        await uploadAttachment(entityType, entityId, f, { supersedes: replacing.current || undefined });
        replacing.current = null;
      }
      await load();
    } catch (e) {
      setError(rpcError(e as Error));
    }
    setBusy(false);
    if (input.current) input.current.value = '';
  };

  return (
    <Card title={`${title} (${rows.length})`}
      actions={canAdd && (
        <Button size="sm" variant="ghost" disabled={busy} onClick={() => { replacing.current = null; input.current?.click(); }}>
          {busy ? 'Uploading…' : '+ Add'}
        </Button>
      )}>
      <input ref={input} type="file" multiple className="hidden" accept="image/*,application/pdf,.dwg,.xlsx,.xls,.docx,.doc"
        onChange={(e) => onFiles(e.target.files)} />
      {error && <div className="mb-2"><Notice tone="bad">{error}</Notice></div>}
      {rows.length === 0 ? <p className="text-sm text-ms-muted">{emptyText || 'No files yet. Add photos, drawings or the customer\u2019s purchase order.'}</p> : (
        <ul className="divide-y divide-ms-line">
          {rows.map((a) => (
            <li key={a.id} className="flex items-center justify-between gap-2 py-2">
              <button className="min-w-0 text-left" onClick={() => openAttachment(a)}>
                <div className="truncate text-sm font-semibold hover:underline">{a.filename}</div>
                <div className="text-xs text-ms-muted">
                  {a.version > 1 ? `Version ${a.version} · ` : ''}{size(a.size_bytes)} · {new Date(a.created_at).toLocaleDateString('en-IN')}
                </div>
              </button>
              <div className="flex shrink-0 gap-1">
                {canAdd && (
                  <Button size="sm" variant="ghost" disabled={busy}
                    onClick={() => { replacing.current = a.id; input.current?.click(); }}>New version</Button>
                )}
                {canRemove && (
                  <Button size="sm" variant="ghost" disabled={busy}
                    onClick={async () => {
                      if (!confirm(`Remove ${a.filename}?`)) return;
                      try { await removeAttachment(a.id); await load(); } catch (e) { setError(rpcError(e as Error)); }
                    }}>Remove</Button>
                )}
              </div>
            </li>
          ))}
        </ul>
      )}
    </Card>
  );
}
