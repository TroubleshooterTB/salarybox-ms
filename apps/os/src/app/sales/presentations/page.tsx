'use client';

// Project presentations: for a villa, building or landscape project, the drawings with each area marked, two or
// three furniture options per area, played on a TV, sent to the client by link and turned into quotations.
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Presentation } from 'lucide-react';
import { Badge, Button, Card, EmptyState, Notice, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { LeadPicker } from '@/components/sales/Pickers';
import { TEMPLATES, type TemplateKey } from '@/lib/presentation';

interface Row { id: string; title: string; subtitle: string | null; template: TemplateKey; customer: string | null; lead_id: string; updated_at: string;
  owner: string | null; areas: number; views: number | null; picked: boolean; quote: string | null }

export default function PresentationsPage() {
  const router = useRouter();
  const [rows, setRows] = useState<Row[] | null>(null);
  const [err, setErr] = useState('');
  const [adding, setAdding] = useState(false);
  useEffect(() => {
    supabase.rpc('os_pres_list', { p_lead: null }).then(({ data, error }) => (error ? setErr(rpcError(error)) : setRows((data as Row[]) || [])));
  }, []);
  const make = async (lead: string) => {
    const { data, error } = await supabase.rpc('os_pres_create', { p_lead: lead, p_title: null });
    if (error) { setErr(rpcError(error)); return; }
    router.push(`/sales/presentations/${data}`);
  };
  return (
    <div className="space-y-5">
      <PageHeader title="Project presentations"
        subtitle="For villa, building and landscape projects: mark the areas on the architect's drawing, give two or three options for each, show it on the TV, then turn it into a quotation."
        actions={<Button onClick={() => setAdding((v) => !v)}>New presentation</Button>} />
      {adding && (
        <Card title="Which enquiry is this for?" subtitle="The client, city and brand come in from the enquiry.">
          <LeadPicker onPick={(l) => make(l.id)} placeholder="Search the client or project" />
        </Card>
      )}
      {err && <Notice tone="bad">{err}</Notice>}
      {rows && !rows.length && <EmptyState icon={<Presentation />} title="No presentations yet">Start one from an enquiry. You can upload the drawing as a PDF or a picture.</EmptyState>}
      {rows && rows.length > 0 && (
        <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-3">
          {rows.map((r) => (
            <Link key={r.id} href={`/sales/presentations/${r.id}`} className="block rounded-ms border border-ms-line bg-ms-surface p-4 hover:border-ms-accent">
              <div className="mb-3 h-2 rounded-full" style={{ background: TEMPLATES[r.template]?.accent || '#e8452c' }} />
              <p className="font-semibold">{r.title}</p>
              <p className="text-sm text-ms-muted">{[r.customer, r.subtitle].filter(Boolean).join(' · ')}</p>
              <div className="mt-3 flex flex-wrap gap-1.5 text-xs">
                <Badge>{r.areas} {r.areas === 1 ? 'area' : 'areas'}</Badge>
                <Badge>{TEMPLATES[r.template]?.name}</Badge>
                {r.views ? <Badge tone="accent">Client opened {r.views}×</Badge> : null}
                {r.picked && <Badge tone="ok">Client picked</Badge>}
                {r.quote && <Badge tone="ok">Quote {r.quote}</Badge>}
              </div>
              <p className="mt-2 text-xs text-ms-muted">{r.owner ? `${r.owner} · ` : ''}changed {new Date(r.updated_at).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })}</p>
            </Link>
          ))}
        </div>
      )}
    </div>
  );
}
