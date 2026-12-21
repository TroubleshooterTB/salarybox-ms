'use client';

// The installer's steps at site, big and phone-first: we are here → checklist → photos → customer signs.
// Used by staff in the app and by contractors on their job link; the caller passes how to save and upload.
import { useState } from 'react';
import { Button, Card, Field, Input, Notice } from '@ms/ui/components';
import SignaturePad from '@/components/dispatch/SignaturePad';
import { type CheckItem } from '@/lib/install';

export type PhotoKind = 'before' | 'after' | 'signature' | 'site' | 'issue';
export const PHOTO_LABEL: Record<PhotoKind, string> = {
  before: 'Before photo', after: 'After photo', signature: 'Customer signature', site: 'Site photo', issue: 'Problem photo',
};

export interface WorkJob {
  status: string; checklist: CheckItem[]; arrived_at: string | null; signed_by_name?: string | null; done_at?: string | null;
  files: { label: string | null }[];
}
export interface WorkApi {
  act: (action: string, p: Record<string, unknown>) => Promise<{ error?: string; report_id?: string }>;
  upload: (kind: PhotoKind, file: File) => Promise<string | null>; // error text or null
}

export default function InstallWork({ job, api, onChange }: { job: WorkJob; api: WorkApi; onChange: () => void }) {
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [problem, setProblem] = useState('');
  const [problemFile, setProblemFile] = useState<File | null>(null);
  const [signer, setSigner] = useState('');
  const [consent, setConsent] = useState(false);
  const n = (label: string) => job.files.filter((f) => f.label === label).length;
  const signed = n(PHOTO_LABEL.signature) > 0;

  const run = async (fn: () => Promise<string | null | undefined>, ok?: string) => {
    setBusy(true); setMsg(null);
    const err = await fn();
    setBusy(false);
    if (err) setMsg({ tone: 'bad', text: err }); else { if (ok) setMsg({ tone: 'ok', text: ok }); onChange(); }
  };
  const act = (action: string, p: Record<string, unknown> = {}, ok?: string) => run(async () => (await api.act(action, p)).error, ok);
  const upload = (kind: PhotoKind, files: FileList | null, ok?: string) => run(async () => {
    for (const f of Array.from(files || [])) { const e = await api.upload(kind, f); if (e) return e; }
    return null;
  }, ok);

  const arrive = () => {
    const go = (p: Record<string, unknown>) => act('arrive', p, 'Marked: at the site.');
    if (typeof navigator !== 'undefined' && navigator.geolocation) {
      navigator.geolocation.getCurrentPosition((g) => go({ lat: g.coords.latitude.toFixed(6), lng: g.coords.longitude.toFixed(6) }),
        () => go({}), { timeout: 8000, maximumAge: 60000 });
    } else go({});
  };
  const tick = (i: number) => act('checklist', { checklist: job.checklist.map((c, k) => (k === i ? { ...c, done: !c.done } : c)) });

  if (job.status === 'done') {
    return <Notice tone="ok">Installed and signed by <b>{job.signed_by_name}</b>. Thank you.</Notice>;
  }
  if (job.status === 'cancelled') return <Notice tone="warn">This job was cancelled.</Notice>;

  const PhotoButton = ({ kind, text }: { kind: PhotoKind; text: string }) => (
    <label className={`inline-flex cursor-pointer items-center gap-2 rounded-ms border border-ms-line px-3 py-2 text-sm font-semibold ${busy ? 'opacity-50' : 'hover:bg-ms-surface-2'}`}>
      <input type="file" accept="image/*" capture="environment" multiple className="hidden" disabled={busy}
        onChange={(e) => { upload(kind, e.target.files, 'Photo saved.'); e.target.value = ''; }} />
      {text}{n(PHOTO_LABEL[kind]) > 0 && <span className="text-ms-ok">· {n(PHOTO_LABEL[kind])} saved</span>}
    </label>
  );

  return (
    <div className="space-y-4">
      {msg && <Notice tone={msg.tone === 'ok' ? 'ok' : 'bad'}>{msg.text}</Notice>}

      {job.status === 'planned' && (
        <Card title="1 · At the site">
          <p className="mb-3 text-sm text-ms-muted">Press this when you reach the customer&apos;s place. Your location is saved with it.</p>
          <Button className="w-full py-3 text-base" disabled={busy} onClick={arrive}>We are at the site</Button>
        </Card>
      )}

      {job.status === 'on_site' && (
        <>
          <Card title="1 · Photos before you start">
            <p className="mb-3 text-sm text-ms-muted">The space before fitting, and any damage you see on the boxes or pieces.</p>
            <PhotoButton kind="before" text="Take before photos" />
          </Card>

          <Card title={`2 · Checklist (${job.checklist.filter((c) => c.done).length} of ${job.checklist.length})`}>
            <ul className="space-y-1">
              {job.checklist.map((c, i) => (
                <li key={c.item}>
                  <label className="flex cursor-pointer items-center gap-3 rounded-ms px-2 py-2 hover:bg-ms-surface-2">
                    <input type="checkbox" className="h-5 w-5 accent-[var(--ms-accent)]" checked={c.done} disabled={busy} onChange={() => tick(i)} />
                    <span className={c.done ? 'text-ms-muted line-through' : ''}>{c.item}</span>
                  </label>
                </li>
              ))}
            </ul>
          </Card>

          <Card title="3 · Photos of the installed pieces">
            <p className="mb-3 text-sm text-ms-muted">At least one clear photo of everything in place.</p>
            <PhotoButton kind="after" text="Take after photos" />
          </Card>

          <Card title="4 · Customer signs">
            <div className="space-y-3">
              <Field label="Name of the person signing"><Input value={signer} onChange={(e) => setSigner(e.target.value)} placeholder="e.g. Mr Kulkarni" /></Field>
              {signed ? <p className="text-sm text-ms-ok">Signature saved.</p>
                : <Field label="Signature"><SignaturePad busy={busy} onSave={(f) => run(() => api.upload('signature', f), 'Signature saved.')} /></Field>}
              <label className="flex items-start gap-2 text-sm">
                <input type="checkbox" className="mt-1 h-4 w-4" checked={consent} onChange={(e) => setConsent(e.target.checked)} />
                <span>The customer agrees that we may use photos of the installed pieces in our catalogue and social media.</span>
              </label>
              <Button className="w-full py-3 text-base" disabled={busy || !signer.trim()}
                onClick={() => act('done', { signed_by: signer, photo_consent: consent }, 'Installation finished.')}>Finish installation</Button>
            </div>
          </Card>
        </>
      )}

      <Card title="Report a problem">
        <p className="mb-2 text-sm text-ms-muted">Damage, a missing part, a site problem: logistics and the salesperson are told at once.</p>
        <textarea className="w-full rounded-ms border border-ms-line bg-ms-bg p-2 text-sm" rows={3} value={problem}
          onChange={(e) => setProblem(e.target.value)} placeholder="What is wrong?" />
        <div className="mt-2 flex flex-wrap items-center gap-2">
          <label className="cursor-pointer text-sm underline">
            <input type="file" accept="image/*" capture="environment" className="hidden" onChange={(e) => setProblemFile(e.target.files?.[0] || null)} />
            {problemFile ? `Photo: ${problemFile.name}` : 'Add a photo'}
          </label>
          <Button size="sm" variant="ghost" disabled={busy || !problem.trim()} onClick={() => run(async () => {
            const r = await api.act('issue', { note: problem });
            if (r.error) return r.error;
            if (problemFile) { const e = await api.upload('issue', problemFile); if (e) return e; }
            setProblem(''); setProblemFile(null);
            return null;
          }, 'Problem reported.')}>Send</Button>
        </div>
      </Card>
    </div>
  );
}
