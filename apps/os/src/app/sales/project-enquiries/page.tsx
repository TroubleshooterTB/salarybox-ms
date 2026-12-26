'use client';

// Project enquiries: hotels, cafés and architects who send a BOQ and a specification book. Add the files, let the AI read
// every item, check the list and make the quote.

import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Badge, Button, Card, EmptyState, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { Plus } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { moneyShort, rpcError, when } from '@/lib/sales';
import { CollaboratorSearch } from '@/components/sales/CollaboratorLink';
import { PENQ_STATUS } from '@/lib/projectEnquiry';

interface Row { id: string; title: string; client_name: string | null; city: string | null; status: string; owner_name: string | null; items: number;
  pieces: number; priced: number; value: number; quote_number: string | null; quote_id: string | null; created_at: string; collaborator_name: string | null }

export default function ProjectEnquiries() {
  const router = useRouter();
  const [rows, setRows] = useState<Row[] | null>(null);
  const [f, setF] = useState<{ title: string; client_name: string; city: string; segment_code: string; collaborator_id: string; collab: string } | null>(null);
  const [err, setErr] = useState('');
  useEffect(() => {
    supabase.from('project_enquiry_list').select('*').neq('status', 'cancelled').order('created_at', { ascending: false }).limit(200)
      .then(({ data, error }) => { if (error) setErr(rpcError(error)); setRows((data as Row[]) || []); });
  }, []);
  const create = async () => {
    if (!f) return;
    setErr('');
    const { collab: _c, ...p } = f; void _c;
    const { data, error } = await supabase.rpc('os_penq_save', { p });
    if (error) return setErr(rpcError(error));
    router.push(`/sales/project-enquiries/${data}`);
  };
  return (
    <>
      <PageHeader title="Project enquiries" subtitle="A BOQ and specification from a hotel, café or architect: the AI reads every item, prices it at its size, and you make one quote."
        actions={!f && <Button onClick={() => setF({ title: '', client_name: '', city: '', segment_code: 'hospitality', collaborator_id: '', collab: '' })}><Plus className="h-4 w-4" /> New project enquiry</Button>} />
      {err && <div className="mb-3"><Notice tone="bad">{err}</Notice></div>}
      {f && (
        <Card title="New project enquiry" className="mb-5">
          <div className="grid gap-3 sm:grid-cols-2">
            <Field label="Project *"><Input value={f.title} onChange={(e) => setF({ ...f, title: e.target.value })} placeholder="e.g. Marjan Café, Mumbai" /></Field>
            <Field label="Client"><Input value={f.client_name} onChange={(e) => setF({ ...f, client_name: e.target.value })} placeholder="Company or person" /></Field>
            <Field label="City"><Input value={f.city} onChange={(e) => setF({ ...f, city: e.target.value })} /></Field>
            <Field label="Segment"><Select value={f.segment_code} onChange={(e) => setF({ ...f, segment_code: e.target.value })}>
              <option value="hospitality">Hospitality</option><option value="b2b">B2B</option><option value="institutional">Institutional</option>
              <option value="pmc">PMC</option><option value="architect_id">Architect / ID</option></Select></Field>
            <div className="sm:col-span-2"><Field label="Architect or designer (if they brought it)">
              {f.collaborator_id ? <div className="text-sm">{f.collab} <button className="text-xs text-ms-muted hover:text-ms-bad" onClick={() => setF({ ...f, collaborator_id: '', collab: '' })}>Remove</button></div>
                : <CollaboratorSearch onPick={(c) => setF({ ...f, collaborator_id: c.id, collab: [c.salutation, c.name].filter(Boolean).join(' ') })} />}
            </Field></div>
          </div>
          <div className="mt-3 flex gap-2"><Button onClick={create}>Create and add files</Button><Button variant="ghost" onClick={() => setF(null)}>Cancel</Button></div>
        </Card>
      )}
      {!rows ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? <EmptyState title="No project enquiries yet">When a client sends a BOQ or a specification book, make one here.</EmptyState> : (
        <Table head={['Project', 'Status', 'Items', 'Priced', 'Value (MRP)', 'Owner', 'Made']}>
          {rows.map((r) => (
            <tr key={r.id}>
              <td><Link className="font-semibold hover:underline" href={`/sales/project-enquiries/${r.id}`}>{r.title}</Link>
                <div className="text-xs text-ms-muted">{[r.client_name, r.city, r.collaborator_name].filter(Boolean).join(' · ')}</div></td>
              <td><Badge tone={PENQ_STATUS[r.status]?.[1]}>{PENQ_STATUS[r.status]?.[0]}</Badge>{r.quote_number && <div className="text-xs"><Link className="hover:underline" href={`/sales/quotes/${r.quote_id}`}>{r.quote_number}</Link></div>}</td>
              <td className="text-xs">{r.items} ({r.pieces} pcs)</td>
              <td className="text-xs">{r.priced} of {r.items}</td>
              <td className="text-xs">{r.value ? moneyShort(r.value) : '—'}</td>
              <td className="text-xs">{r.owner_name || '—'}</td>
              <td className="whitespace-nowrap text-xs text-ms-muted">{when(r.created_at, false)}</td>
            </tr>
          ))}
        </Table>
      )}
    </>
  );
}
