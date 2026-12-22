'use client';

// Company documents: leases, licences, registrations, agreements, service contracts, trademarks. Each has an owner
// and an expiry date; the owner is reminded 30, 15 and 7 days before. Management-only documents are seen by the GM and MD.
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { DOC_KIND, dueText, openStored, uploadOfficeFile, useStaff } from '@/lib/office';

interface Doc { id: string; title: string; kind: string; party: string | null; number: string | null; starts_on: string | null; expires_on: string | null; owner_id: string | null; owner_name: string | null; access: string; file_path: string | null; note: string | null; archived: boolean; days_left: number | null }

export default function DocumentsPage() {
  const access = useWorkspaceAccess();
  const canEdit = access.can('office', 'edit');
  const staff = useStaff();
  const [rows, setRows] = useState<Doc[]>([]);
  const [q, setQ] = useState('');
  const [kind, setKind] = useState('');
  const [showOld, setShowOld] = useState(false);
  const [f, setF] = useState<Record<string, string> | null>(null);
  const [file, setFile] = useState<File | null>(null);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => { const { data } = await supabase.from('vault_document_list').select('*').order('expires_on', { nullsFirst: false }); setRows((data as Doc[]) || []); }, []);
  useEffect(() => { load(); }, [load]);
  const list = useMemo(() => rows.filter((d) => (showOld || !d.archived) && (!kind || d.kind === kind)
    && (!q.trim() || `${d.title} ${d.party || ''} ${d.number || ''}`.toLowerCase().includes(q.trim().toLowerCase()))), [rows, q, kind, showOld]);
  const soon = rows.filter((d) => !d.archived && d.days_left != null && d.days_left <= 30);

  const save = async () => {
    if (!f) return;
    setMsg(null);
    try {
      const path = file ? await uploadOfficeFile('documents', file) : null;
      const { error } = await supabase.rpc('os_vault_save', { p: { ...f, file_path: path } });
      if (error) throw error;
      setMsg({ tone: 'ok', text: 'Saved.' }); setF(null); setFile(null); load();
    } catch (e) { setMsg({ tone: 'bad', text: rpcError(e as { message?: string }) }); }
  };

  return (
    <>
      <PageHeader title="Documents" subtitle="Leases, licences, agreements and service contracts in one place, with renewal reminders 30, 15 and 7 days before they expire." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {soon.length > 0 && <div className="mb-3"><Notice tone="warn">{soon.length} document{soon.length === 1 ? '' : 's'} expire{soon.length === 1 ? 's' : ''} within 30 days: {soon.map((d) => d.title).join(', ')}.</Notice></div>}
      <Card title="Documents" actions={
        <div className="flex flex-wrap items-center gap-2">
          <Input value={q} placeholder="Search" onChange={(e) => setQ(e.target.value)} />
          <Select value={kind} onChange={(e) => setKind(e.target.value)}><option value="">All kinds</option>{Object.entries(DOC_KIND).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</Select>
          <Toggle checked={showOld} onChange={setShowOld} label="Show archived" />
          {canEdit && <Button size="sm" variant="ghost" onClick={() => { setF(f ? null : { kind: 'agreement', access: 'office' }); setFile(null); }}>{f && !f.id ? 'Close' : 'Add document'}</Button>}
        </div>
      }>
        {f && (
          <div className="mb-3 grid items-end gap-2 rounded-ms border border-ms-line p-3 sm:grid-cols-4">
            <Field label="Name"><Input value={f.title || ''} placeholder="Baner showroom lease" onChange={(e) => setF({ ...f, title: e.target.value })} /></Field>
            <Field label="Kind"><Select value={f.kind || 'other'} onChange={(e) => setF({ ...f, kind: e.target.value })}>{Object.entries(DOC_KIND).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</Select></Field>
            <Field label="Other party"><Input value={f.party || ''} placeholder="Landlord, authority or vendor" onChange={(e) => setF({ ...f, party: e.target.value })} /></Field>
            <Field label="Number"><Input value={f.number || ''} onChange={(e) => setF({ ...f, number: e.target.value })} /></Field>
            <Field label="From"><Input type="date" value={f.starts_on || ''} onChange={(e) => setF({ ...f, starts_on: e.target.value })} /></Field>
            <Field label="Expires"><Input type="date" value={f.expires_on || ''} onChange={(e) => setF({ ...f, expires_on: e.target.value })} /></Field>
            <Field label="Owner"><Select value={f.owner_id || ''} onChange={(e) => setF({ ...f, owner_id: e.target.value })}><option value="">Me</option>{staff.map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}</Select></Field>
            <Field label="Who can see it"><Select value={f.access || 'office'} disabled={!!f.id} onChange={(e) => setF({ ...f, access: e.target.value })}><option value="office">Office staff</option>{access.can('office', 'approve') && <option value="management">GM and MD only</option>}</Select></Field>
            <Field label="File"><Input type="file" accept="image/*,application/pdf" onChange={(e) => setFile(e.target.files?.[0] || null)} /></Field>
            <div className="sm:col-span-2"><Field label="Note"><Input value={f.note || ''} onChange={(e) => setF({ ...f, note: e.target.value })} /></Field></div>
            <div className="flex gap-2"><Button onClick={save}>Save</Button>{f.id && <Button variant="ghost" onClick={() => setF(null)}>Cancel</Button>}</div>
          </div>
        )}
        {list.length === 0 && <p className="text-sm text-ms-muted">No documents.</p>}
        <div className="divide-y divide-ms-line">
          {list.map((d) => (
            <div key={d.id} className="flex flex-wrap items-center gap-2 py-2.5">
              <div className="min-w-0 flex-1">
                <div className="text-sm font-semibold">{d.title}{d.access === 'management' && <span className="ml-1.5"><Badge tone="accent">GM and MD</Badge></span>}</div>
                <div className="text-xs text-ms-muted">{DOC_KIND[d.kind]}{d.party ? ` · ${d.party}` : ''}{d.number ? ` · ${d.number}` : ''} · {d.owner_name || 'No owner'}</div>
              </div>
              {d.expires_on
                ? <Badge tone={d.days_left! < 0 ? 'bad' : d.days_left! <= 30 ? 'warn' : 'neutral'}>{d.days_left! < 0 ? 'Expired ' : 'Expires '}{shortDate(d.expires_on)}{d.days_left! >= 0 && d.days_left! <= 30 ? ` · ${dueText(d.days_left)}` : ''}</Badge>
                : <Badge>No expiry</Badge>}
              {d.archived && <Badge>Archived</Badge>}
              {d.file_path && <Button size="sm" variant="ghost" onClick={() => openStored(d.file_path!)}>Open</Button>}
              {canEdit && <Button size="sm" variant="ghost" onClick={() => { setF(Object.fromEntries(Object.entries(d).filter(([, v]) => v != null && typeof v !== 'object').map(([k, v]) => [k, String(v)]))); setFile(null); }}>Change</Button>}
              {canEdit && !d.archived && <Button size="sm" variant="ghost" onClick={async () => { const { error } = await supabase.rpc('os_vault_save', { p: { ...d, archived: true } }); if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else load(); }}>Archive</Button>}
            </div>
          ))}
        </div>
      </Card>
    </>
  );
}
