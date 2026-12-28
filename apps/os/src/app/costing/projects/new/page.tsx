'use client';

// New costing project: name it, drop the client's files (spec PDFs, drawings, finishes book, Excel lists), and the
// reader starts at once on the project page.
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useRef, useState } from 'react';
import { Button, Card, Field, Input, Notice, PageHeader } from '@ms/ui/components';
import { FileUp } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { uploadAttachment } from '@/lib/files';
import { rpcError } from '@/lib/sales';
import { useLang } from '@/lib/costingLang';

export default function NewProject() {
  const { t } = useLang();
  const router = useRouter();
  const [form, setForm] = useState({ name: '', client: '', due_on: '' });
  const [files, setFiles] = useState<File[]>([]);
  const [busy, setBusy] = useState('');
  const [error, setError] = useState('');
  const [over, setOver] = useState(false);
  const input = useRef<HTMLInputElement>(null);
  const addFiles = (l: FileList | null) => l && setFiles((f) => [...f, ...Array.from(l).filter((x) => !f.some((y) => y.name === x.name && y.size === x.size))]);
  if (!form.name && files.length) {
    // name from the first file until the person types one
  }
  const create = async () => {
    setError('');
    const name = form.name.trim() || files[0]?.name.replace(/\.[a-z0-9]+$/i, '').replace(/[_-]+/g, ' ') || '';
    if (!name) return setError('Give the project a name');
    setBusy('Creating…');
    const { data, error: e } = await supabase.rpc('os_cproj_save', { p_id: null, p: { name, client: form.client, due_on: form.due_on } });
    if (e) { setBusy(''); return setError(rpcError(e)); }
    const id = data as string;
    try {
      for (let k = 0; k < files.length; k++) {
        setBusy(`Uploading ${k + 1} of ${files.length}: ${files[k].name}`);
        await uploadAttachment('costing_project', id, files[k]);
      }
    } catch (x) { setBusy(''); setError(rpcError(x as Error)); return; }
    router.push(`/costing/projects/${id}${files.length ? '?read=1' : ''}`);
  };
  return (
    <>
      <div className="mb-2 text-xs text-ms-muted"><Link href="/costing/projects" className="hover:underline">{t('projects')}</Link></div>
      <PageHeader title={t('new_project')} subtitle="Drop everything the client sent. The AI reads every page and drawing and lists the items; you check and cost them." />
      <div className="grid gap-5 lg:grid-cols-[1fr_340px]">
        <Card title={t('files')}>
          <div onDragOver={(e) => { e.preventDefault(); setOver(true); }} onDragLeave={() => setOver(false)}
            onDrop={(e) => { e.preventDefault(); setOver(false); addFiles(e.dataTransfer.files); }}
            onClick={() => input.current?.click()}
            className={`flex cursor-pointer flex-col items-center justify-center rounded-ms border-2 border-dashed px-6 py-12 text-center ${over ? 'border-ms-accent bg-ms-accent/5' : 'border-ms-line'}`}>
            <FileUp className="mb-2 h-8 w-8 text-ms-muted" />
            <div className="font-semibold">Drop the spec PDFs, drawings, finishes book and Excel lists here</div>
            <div className="mt-1 text-xs text-ms-muted">or click to choose · PDF, photos, Excel · up to 30 MB each</div>
          </div>
          <input ref={input} type="file" multiple accept="application/pdf,image/*,.xlsx,.xls,.csv" className="hidden" onChange={(e) => addFiles(e.target.files)} />
          {files.length > 0 && (
            <ul className="mt-3 divide-y divide-ms-line rounded-ms border border-ms-line text-sm">
              {files.map((f, i) => (
                <li key={f.name + i} className="flex items-center justify-between gap-2 px-3 py-2">
                  <span className="truncate">{f.name}</span>
                  <span className="flex shrink-0 items-center gap-3 text-xs text-ms-muted">{(f.size / 1e6).toFixed(1)} MB
                    <button className="hover:text-ms-bad" onClick={() => setFiles(files.filter((_, j) => j !== i))}>✕</button></span>
                </li>
              ))}
            </ul>
          )}
        </Card>
        <Card title={t('project')}>
          <div className="space-y-3">
            <Field label="Name"><Input value={form.name} placeholder={files[0]?.name.replace(/\.[a-z0-9]+$/i, '') || 'e.g. Beach restaurant FF&E R1'} onChange={(e) => setForm({ ...form, name: e.target.value })} /></Field>
            <Field label="Client (optional)"><Input value={form.client} onChange={(e) => setForm({ ...form, client: e.target.value })} /></Field>
            <Field label={`${t('due')} (optional)`}><Input type="date" value={form.due_on} onChange={(e) => setForm({ ...form, due_on: e.target.value })} /></Field>
            {error && <Notice tone="bad">{error}</Notice>}
            {busy && <Notice>{busy}</Notice>}
            <Button variant="accent" className="w-full" disabled={!!busy} onClick={create}>{files.length ? `Create and read ${files.length} file${files.length > 1 ? 's' : ''}` : 'Create'}</Button>
          </div>
        </Card>
      </div>
    </>
  );
}
