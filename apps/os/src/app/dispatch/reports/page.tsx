'use client';

// Problems and ratings from customers and installers: damage after delivery, problems at installation, and star ratings.
// Someone handles each one and writes what was done.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import Attachments from '@/components/os/Attachments';
import { REPORT_KIND, type CustomerReport } from '@/lib/install';

const stars = (n: number | null) => (n ? '★'.repeat(n) + '☆'.repeat(5 - n) : '');

export default function Reports() {
  const [rows, setRows] = useState<CustomerReport[]>([]);
  const [status, setStatus] = useState<'open' | 'handled'>('open');
  const [kind, setKind] = useState<'' | CustomerReport['kind']>('');
  const [open, setOpen] = useState<string | null>(null);
  const [note, setNote] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [loaded, setLoaded] = useState(false);

  const load = useCallback(async () => {
    let q = supabase.from('customer_report_list').select('*').eq('status', status).order('created_at', { ascending: false }).limit(200);
    if (kind) q = q.eq('kind', kind);
    const { data } = await q;
    setRows((data as CustomerReport[]) || []); setLoaded(true);
  }, [status, kind]);
  useEffect(() => { load(); }, [load]);

  const handle = async (id: string) => {
    setMsg(null);
    const { error } = await supabase.rpc('os_customer_report_handle', { p_id: id, p_note: note });
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: 'Marked as handled.' }); setOpen(null); setNote(''); load();
  };
  const tone = (r: CustomerReport) => r.kind === 'feedback' ? (r.rating && r.rating <= 3 ? 'warn' : 'ok') : 'bad';

  return (
    <>
      <PageHeader title="Problems and ratings" subtitle="Damage reported by customers, problems found at installation, and customer ratings. Handle each and note what was done." />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-4 grid max-w-lg grid-cols-2 gap-2">
        <Select value={status} onChange={(e) => setStatus(e.target.value as 'open' | 'handled')}>
          <option value="open">Still open</option><option value="handled">Handled</option>
        </Select>
        <Select value={kind} onChange={(e) => setKind(e.target.value as typeof kind)}>
          <option value="">All kinds</option>
          {(Object.keys(REPORT_KIND) as CustomerReport['kind'][]).map((k) => <option key={k} value={k}>{REPORT_KIND[k]}</option>)}
        </Select>
      </div>

      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? (
        <Card><p className="text-sm text-ms-muted">{status === 'open' ? 'Nothing open. All reports are handled.' : 'Nothing handled yet.'}</p></Card>
      ) : (
        <div className="space-y-3">
          {rows.map((r) => (
            <Card key={r.id}>
              <div className="flex flex-wrap items-start justify-between gap-2">
                <div className="space-y-1">
                  <div className="flex flex-wrap items-center gap-2">
                    <Badge tone={tone(r)}>{REPORT_KIND[r.kind]}</Badge>
                    {r.rating != null && <span className="text-[var(--ms-warn)]" aria-label={`${r.rating} of 5`}>{stars(r.rating)}</span>}
                    <Link className="font-medium underline" href={`/orders/${r.order_id}`}>{r.order_number}</Link>
                    <span className="text-sm text-ms-muted">{r.contact_name}{r.site_city ? ` · ${r.site_city}` : ''}</span>
                  </div>
                  {r.body && <p className="text-sm">{r.body}</p>}
                  <p className="text-xs text-ms-muted">{when(r.created_at)} · from {r.reporter_name || (r.source === 'customer' ? 'the customer' : r.source)}
                    {r.salesperson_name ? ` · salesperson ${r.salesperson_name}` : ''}{r.files ? ` · ${r.files} photo${r.files === 1 ? '' : 's'}` : ''}</p>
                  {r.status === 'handled' && <p className="text-sm text-ms-ok">Handled by {r.handled_by_name} {when(r.handled_at)}: {r.handled_note}</p>}
                </div>
                <div className="flex gap-2">
                  {r.installation_id && <Link href={`/dispatch/install/${r.installation_id}`}><Button size="sm" variant="ghost">Installation</Button></Link>}
                  <Button size="sm" variant="ghost" onClick={() => { setOpen(open === r.id ? null : r.id); setNote(''); }}>{open === r.id ? 'Close' : r.status === 'open' ? 'Handle' : 'Photos'}</Button>
                </div>
              </div>
              {open === r.id && (
                <div className="mt-3 space-y-3">
                  {r.kind === 'install_issue' && r.installation_id
                    ? <Attachments entityType="installation" entityId={r.installation_id} canAdd={false} canRemove={false} title="Photos from the installation" emptyText="No photos." />
                    : <Attachments entityType="customer_report" entityId={r.id} canAdd={false} canRemove={false} title="Photos and videos from the customer" emptyText="No photos." />}
                  {r.status === 'open' && (
                    <div className="flex flex-wrap gap-2">
                      <Input className="min-w-[280px] flex-1" value={note} onChange={(e) => setNote(e.target.value)} placeholder="What was done (e.g. called the customer, new cushion cover sent)" />
                      <Button disabled={!note.trim()} onClick={() => handle(r.id)}>Mark handled</Button>
                    </div>
                  )}
                </div>
              )}
            </Card>
          ))}
        </div>
      )}
    </>
  );
}
