'use client';

// Which collaborator (architect, interior designer, PMC, builder…) brought this enquiry. Linking it carries to its quotes and orders.

import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Select } from '@ms/ui/components';
import { Handshake } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { COLLAB_KINDS, COLLAB_LABEL, SALUTATIONS, collabName } from '@/lib/collab';

interface Hit { id: string; name: string; salutation: string | null; kind: string; city: string | null }

export function CollaboratorSearch({ onPick, placeholder = 'Search architects, IDs, PMCs, builders…' }: { onPick: (c: Hit) => void; placeholder?: string }) {
  const [q, setQ] = useState('');
  const [hits, setHits] = useState<Hit[]>([]);
  const [adding, setAdding] = useState(false);
  const [f, setF] = useState({ kind: 'architect', salutation: 'Ar.', name: '', phone: '', city: '' });
  const [err, setErr] = useState('');
  useEffect(() => {
    const t = q.trim();
    if (t.length < 2) { setHits([]); return; }
    const h = setTimeout(async () => {
      const { data } = await supabase.from('collaborator_list').select('id, name, salutation, kind, city').ilike('name', `%${t}%`).order('name').limit(8);
      setHits((data as Hit[]) || []);
    }, 250);
    return () => clearTimeout(h);
  }, [q]);
  const create = async () => {
    setErr('');
    const { data, error } = await supabase.rpc('os_collaborator_save', { p: f });
    if (error) return setErr(rpcError(error));
    onPick({ id: data as string, name: f.name, salutation: f.salutation, kind: f.kind, city: f.city || null });
    setAdding(false);
  };
  if (adding) return (
    <div className="space-y-2">
      <div className="grid grid-cols-2 gap-2">
        <Select value={f.kind} onChange={(e) => setF({ ...f, kind: e.target.value, salutation: e.target.value === 'architect' ? 'Ar.' : e.target.value === 'interior_designer' ? 'ID' : 'Mr.' })}>
          {COLLAB_KINDS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}
        </Select>
        <Select value={f.salutation} onChange={(e) => setF({ ...f, salutation: e.target.value })}>
          {SALUTATIONS.map((s) => <option key={s} value={s}>{s}</option>)}
        </Select>
      </div>
      <Input placeholder="Name or firm" value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} />
      <div className="grid grid-cols-2 gap-2">
        <Input placeholder="Mobile" inputMode="tel" value={f.phone} onChange={(e) => setF({ ...f, phone: e.target.value })} />
        <Input placeholder="City" value={f.city} onChange={(e) => setF({ ...f, city: e.target.value })} />
      </div>
      {err && <p className="text-xs text-ms-bad">{err}</p>}
      <div className="flex gap-2"><Button size="sm" onClick={create}>Add and link</Button><Button size="sm" variant="ghost" onClick={() => setAdding(false)}>Cancel</Button></div>
    </div>
  );
  return (
    <div className="relative">
      <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder={placeholder} />
      {q.trim().length >= 2 && (
        <div className="absolute z-20 mt-1 w-full overflow-hidden rounded-ms border border-ms-line bg-ms-surface shadow-ms">
          {hits.map((h) => (
            <button key={h.id} type="button" onClick={() => { onPick(h); setQ(''); }} className="flex w-full items-center justify-between gap-2 px-3 py-2 text-left text-sm hover:bg-ms-surface-2">
              <span className="truncate">{collabName(h)}{h.city ? <span className="text-ms-muted"> · {h.city}</span> : null}</span>
              <span className="shrink-0 text-xs text-ms-muted">{COLLAB_LABEL[h.kind]}</span>
            </button>
          ))}
          <button type="button" onClick={() => { setAdding(true); setF({ ...f, name: q.trim() }); }} className="w-full px-3 py-2 text-left text-sm font-semibold text-ms-accent hover:bg-ms-surface-2">
            + Add “{q.trim()}” as a new collaborator
          </button>
        </div>
      )}
    </div>
  );
}

export default function CollaboratorLink({ leadId, collaboratorId, name, kind, canEdit, onSaved }: {
  leadId: string; collaboratorId: string | null; name: string | null; kind: string | null | undefined; canEdit: boolean; onSaved: () => void;
}) {
  const [changing, setChanging] = useState(false);
  const [err, setErr] = useState('');
  const link = async (id: string | null) => {
    setErr('');
    const { error } = await supabase.rpc('os_lead_save', { p_id: leadId, p: { architect_contact_id: id || '' } });
    if (error) return setErr(rpcError(error));
    setChanging(false); onSaved();
  };
  return (
    <Card title="Brought by" subtitle="Architect, interior designer, PMC or builder" icon={<Handshake className="h-4 w-4" />}>
      {collaboratorId && !changing ? (
        <div className="flex items-center justify-between gap-2">
          <Link href={`/sales/collaborators/${collaboratorId}`} className="min-w-0 hover:underline">
            <div className="truncate text-sm font-semibold">{name}</div>
            {kind && <Badge>{COLLAB_LABEL[kind] || kind}</Badge>}
          </Link>
          {canEdit && <Button size="sm" variant="ghost" onClick={() => setChanging(true)}>Change</Button>}
        </div>
      ) : canEdit ? (
        <>
          <CollaboratorSearch onPick={(c) => link(c.id)} />
          <div className="mt-2 flex gap-3 text-xs">
            {collaboratorId && <button className="text-ms-muted hover:text-ms-bad" onClick={() => link(null)}>Remove the link</button>}
            {changing && <button className="text-ms-muted" onClick={() => setChanging(false)}>Cancel</button>}
          </div>
        </>
      ) : <p className="text-sm text-ms-muted">Direct client</p>}
      {err && <p className="mt-2 text-xs text-ms-bad">{err}</p>}
    </Card>
  );
}
