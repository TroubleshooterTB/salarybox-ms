'use client';

import { useEffect, useState } from 'react';
import { Badge, Card, Notice, PageHeader, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { errorText } from '@/lib/os';

interface Run {
  id: string; source: string; label: string | null; masked: boolean; started_at: string; finished_at: string | null;
  status: 'running' | 'ok' | 'mismatch' | 'failed'; counts: Record<string, unknown>; notes: string | null;
}
const TONE = { ok: 'ok', mismatch: 'warn', failed: 'bad', running: 'neutral' } as const;
const LABEL: Record<string, string> = {
  product_categories: 'Product categories', finish_options: 'Finish options', products: 'Products', contacts: 'Contacts',
  leads: 'Leads', quotes: 'Quotes', quote_lines: 'Quote lines', quote_line_material_sets: 'Finish choices',
  quote_material_choices: 'Material choices',
};

export default function ImportsPage() {
  const [runs, setRuns] = useState<Run[]>([]);
  const [error, setError] = useState('');
  useEffect(() => {
    supabase.from('import_runs').select('*').order('started_at', { ascending: false }).limit(20)
      .then(({ data, error: e }) => { setRuns(data || []); setError(errorText(e)); });
  }, []);

  return (
    <>
      <PageHeader title="Data imports"
        subtitle="Every import from Odoo, Urban Jula, Tally or the cost sheet is recorded here with its reconciliation: rows read from the source against rows now in Minimal Stroke OS." />
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      {runs.length === 0 && !error && <Notice>No imports yet.</Notice>}
      <div className="space-y-3">
        {runs.map((r) => {
          const tables = Object.entries(r.counts || {}).filter(([, v]) => v && typeof v === 'object' && 'source' in (v as object)) as
            [string, { source: number; written: number }][];
          return (
            <Card key={r.id}
              title={<span className="flex flex-wrap items-center gap-2">{r.label || r.source}
                <Badge tone={TONE[r.status]}>{r.status === 'ok' ? 'All counts match' : r.status}</Badge>
                {r.masked && <Badge tone="accent">Customer details masked</Badge>}</span>}
              actions={<span className="text-xs text-ms-muted">{new Date(r.started_at).toLocaleString('en-IN')}</span>}>
              {r.notes && <p className="mb-3 text-sm text-ms-muted">{r.notes}</p>}
              {tables.length > 0 && (
                <Table head={['Data', 'In source', 'In Minimal Stroke OS', '']}>
                  {tables.map(([k, v]) => (
                    <tr key={k}>
                      <td>{LABEL[k] || k}</td>
                      <td className="text-right tabular-nums">{v.source?.toLocaleString('en-IN')}</td>
                      <td className="text-right tabular-nums">{v.written?.toLocaleString('en-IN')}</td>
                      <td>{v.source === v.written ? <Badge tone="ok">Match</Badge> : <Badge tone="bad">Check</Badge>}</td>
                    </tr>
                  ))}
                </Table>
              )}
            </Card>
          );
        })}
      </div>
    </>
  );
}
