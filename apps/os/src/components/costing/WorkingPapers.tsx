'use client';

// Photos of the paper the Cost Accountant worked a costing out on (or any file), kept with that costing for good.
// "Take photo" opens the phone camera; files are kept with the label "working" so the file reader never mistakes them
// for the client's documents. Older photos stay; nothing here deletes.

import { useCallback, useEffect, useRef, useState } from 'react';
import { Card, Notice } from '@ms/ui/components';
import { Camera, FileUp, Ruler, ScanText } from 'lucide-react';
import { type Attachment, listAttachments, openAttachment, uploadAttachment, useSignedUrls } from '@/lib/files';
import { rpcError, when } from '@/lib/sales';
import { useLang } from '@/lib/costingLang';

export default function WorkingPapers({ entityType, entityId, canAdd, onRead, reading, onWeigh, weighing }:
  { entityType: string; entityId: string; canAdd: boolean; onRead?: (a: Attachment) => void; reading?: string | null;
    onWeigh?: (a: Attachment) => void; weighing?: string | null }) {
  const { t } = useLang();
  const [rows, setRows] = useState<Attachment[]>([]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const cam = useRef<HTMLInputElement>(null);
  const file = useRef<HTMLInputElement>(null);
  const load = useCallback(async () => {
    try { setRows((await listAttachments(entityType, entityId)).filter((a) => a.label === 'working')); } catch (e) { setError(rpcError(e as Error)); }
  }, [entityType, entityId]);
  useEffect(() => { load(); }, [load]);
  const urls = useSignedUrls(rows[0]?.bucket || 'os-files', rows.filter((r) => (r.mime_type || '').startsWith('image/')).map((r) => r.path));

  const add = async (files: FileList | null) => {
    if (!files?.length) return;
    setBusy(true); setError('');
    try { for (const f of Array.from(files)) await uploadAttachment(entityType, entityId, f, { label: 'working' }); await load(); }
    catch (e) { setError(rpcError(e as Error)); }
    setBusy(false);
    if (cam.current) cam.current.value = '';
    if (file.current) file.current.value = '';
  };

  return (
    <Card title={t('working_papers')} actions={canAdd && (
      <div className="flex gap-2 text-xs font-semibold">
        <button disabled={busy} className="flex items-center gap-1 text-ms-muted hover:text-ms-accent" onClick={() => cam.current?.click()}><Camera className="h-3.5 w-3.5" />{t('take_photo')}</button>
        <button disabled={busy} className="flex items-center gap-1 text-ms-muted hover:text-ms-accent" onClick={() => file.current?.click()}><FileUp className="h-3.5 w-3.5" />{t('add_file')}</button>
      </div>
    )}>
      <input ref={cam} type="file" accept="image/*" capture="environment" className="hidden" onChange={(e) => add(e.target.files)} />
      <input ref={file} type="file" accept="image/*,application/pdf,.xlsx,.xls" multiple className="hidden" onChange={(e) => add(e.target.files)} />
      {error && <Notice tone="bad">{error}</Notice>}
      {busy && <p className="text-xs text-ms-muted">…</p>}
      {rows.length === 0 ? <p className="text-xs text-ms-muted">—</p> : (
        <div className="grid grid-cols-3 gap-2">
          {rows.map((r) => (
            <div key={r.id} className="overflow-hidden rounded-ms border border-ms-line">
            <button onClick={() => openAttachment(r)} className="group block w-full text-left" title={`${r.filename} · ${when(r.created_at)}`}>
              {urls[r.path]
                // eslint-disable-next-line @next/next/no-img-element
                ? <img src={urls[r.path]} alt={r.filename} className="h-20 w-full object-cover group-hover:opacity-80" />
                : <div className="flex h-20 items-center justify-center bg-ms-surface-2 px-1 text-center text-[10px] text-ms-muted">{r.filename}</div>}
              <div className="truncate px-1 py-0.5 text-[10px] text-ms-muted">{when(r.created_at)}</div>
            </button>
            {onRead && (r.mime_type || '').startsWith('image/') && (
              <button disabled={!!reading} onClick={() => onRead(r)}
                className="flex w-full items-center justify-center gap-1 border-t border-ms-line py-1 text-[11px] font-semibold text-ms-accent hover:bg-ms-accent/10 disabled:opacity-50">
                <ScanText className="h-3 w-3" />{reading === r.id ? t('paper_reading') : t('paper_read')}
              </button>
            )}
            {onWeigh && (r.mime_type || '').startsWith('image/') && (
              <button disabled={!!weighing} onClick={() => onWeigh(r)} title={t('dw_btn')}
                className="flex w-full items-center justify-center gap-1 border-t border-ms-line py-1 text-[11px] font-semibold text-ms-accent hover:bg-ms-accent/10 disabled:opacity-50">
                <Ruler className="h-3 w-3" />{weighing === r.id ? t('dw_reading') : t('dw_photo')}
              </button>
            )}
            </div>
          ))}
        </div>
      )}
    </Card>
  );
}
