'use client';

// The presentations made for one enquiry, with a button to start a new one.
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Badge, Button, Card } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';

interface Row { id: string; title: string; areas: number; views: number | null; picked: boolean; quote: string | null; updated_at: string }

export default function LeadPresentations({ leadId, canAdd }: { leadId: string; canAdd: boolean }) {
  const router = useRouter();
  const [rows, setRows] = useState<Row[]>([]);
  const [err, setErr] = useState('');
  useEffect(() => { supabase.rpc('os_pres_list', { p_lead: leadId }).then(({ data }) => setRows((data as Row[]) || [])); }, [leadId]);
  if (!rows.length && !canAdd) return null;
  return (
    <Card title="Project presentations" subtitle="Drawings with areas marked and options for each, to show on a TV."
      actions={canAdd ? <Button size="sm" variant="ghost" onClick={async () => {
        const { data, error } = await supabase.rpc('os_pres_create', { p_lead: leadId, p_title: null });
        if (error) setErr(rpcError(error)); else router.push(`/sales/presentations/${data}`);
      }}>+ New</Button> : undefined}>
      {err && <p className="text-sm text-ms-bad">{err}</p>}
      {!rows.length ? <p className="text-sm text-ms-muted">None yet. Useful for villa, building and landscape projects.</p> : (
        <ul className="divide-y divide-ms-line/70">
          {rows.map((r) => (
            <li key={r.id}>
              <Link href={`/sales/presentations/${r.id}`} className="flex items-center justify-between gap-2 py-2 text-sm">
                <span className="truncate font-medium">{r.title}</span>
                <span className="flex flex-none gap-1">
                  <Badge>{r.areas} areas</Badge>
                  {r.picked && <Badge tone="ok">Picked</Badge>}
                  {r.quote && <Badge tone="ok">{r.quote}</Badge>}
                </span>
              </Link>
            </li>
          ))}
        </ul>
      )}
    </Card>
  );
}
