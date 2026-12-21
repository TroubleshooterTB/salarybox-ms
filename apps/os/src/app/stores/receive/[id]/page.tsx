'use client';

// Receive a delivery against a purchase order: count what came in, note the vendor's batch for shade items, then
// photograph the challan and the goods. Everything goes to quality check before it can be used.

import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import Attachments from '@/components/os/Attachments';
import { PO_STATUS, qty, shadeText, shortDate, type PoLine, type PoRow } from '@/lib/purchase';

export default function ReceiveDelivery() {
  const { id } = useParams<{ id: string }>();
  const [po, setPo] = useState<PoRow | null>(null);
  const [lines, setLines] = useState<PoLine[]>([]);
  const [counts, setCounts] = useState<Record<string, string>>({});
  const [batches, setBatches] = useState<Record<string, string>>({});
  const [challan, setChallan] = useState('');
  const [note, setNote] = useState('');
  const [loaded, setLoaded] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [grn, setGrn] = useState<{ id: string; number: string } | null>(null);

  const load = useCallback(async () => {
    const [p, l] = await Promise.all([
      supabase.from('purchase_order_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('purchase_order_line_list').select('*').eq('po_id', id).order('sort'),
    ]);
    setPo(p.data as PoRow | null);
    const ls = (l.data as PoLine[]) || [];
    setLines(ls);
    setCounts(Object.fromEntries(ls.filter((x) => Number(x.to_receive) > 0).map((x) => [x.id, String(Number(x.to_receive))])));
    setLoaded(true);
  }, [id]);
  useEffect(() => { load(); }, [load]);

  const save = async () => {
    setBusy(true); setError('');
    const payload = { challan_ref: challan, note, lines: Object.entries(counts).filter(([, v]) => Number(v) > 0)
      .map(([k, v]) => ({ po_line_id: k, qty: v, vendor_batch: batches[k] || null })) };
    const { data, error: e } = await supabase.rpc('os_grn_create', { p_po: id, p: payload });
    setBusy(false);
    if (e) { setError(rpcError(e)); return; }
    const { data: g } = await supabase.from('goods_receipt_line_list').select('grn_id, grn_number').eq('grn_id', data as string).limit(1).maybeSingle();
    setGrn({ id: data as string, number: (g as { grn_number: string } | null)?.grn_number || '' });
  };

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!po) return <Notice>This purchase order was not found, or you cannot see it.</Notice>;

  if (grn) return (
    <>
      <PageHeader title="Delivery recorded" subtitle={`${grn.number} · ${po.vendor_name}. The goods now wait for a quality check.`} />
      <Card title="Add photos">
        <p className="mb-3 text-sm text-ms-muted">Take a photo of the vendor&apos;s challan or invoice, and of the goods as they arrived.</p>
        <Attachments entityType="goods_receipt" entityId={grn.id} canAdd canRemove title="Challan and goods photos" emptyText="No photos yet. Photograph the challan and the goods." />
      </Card>
      <div className="mt-4 flex flex-wrap gap-2">
        <Link href="/stores/qc"><Button>Go to quality check</Button></Link>
        <Link href="/stores"><Button variant="ghost">Back to deliveries</Button></Link>
      </div>
    </>
  );

  const open = lines.filter((l) => Number(l.to_receive) > 0);
  const canReceive = po.can_receive && ['approved', 'sent', 'partial'].includes(po.status);

  return (
    <>
      <div className="mb-2 text-sm"><Link href="/stores" className="text-ms-muted hover:text-ms-ink">← Deliveries due</Link></div>
      <PageHeader title={po.vendor_name} subtitle={`${po.number} · ${PO_STATUS[po.status]}${po.due_date ? ' · due ' + shortDate(po.due_date) : ''}`} />
      {!canReceive && <div className="mb-4"><Notice tone="warn">This purchase order is not open for deliveries.</Notice></div>}
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      <p className="mb-3 text-sm text-ms-muted">Count what came in. The numbers start at what is still to come; change them to what you counted, or 0 for items that did not come.</p>
      <ul className="space-y-2">
        {open.map((l) => (
          <li key={l.id} className="rounded-ms border border-ms-line bg-ms-surface p-3">
            <div className="flex items-start justify-between gap-2">
              <div className="min-w-0">
                <div className="font-semibold">{l.description}</div>
                <div className="text-xs text-ms-muted">{[l.vendor_code ? 'vendor code ' + l.vendor_code : null, l.shade_code && !l.description?.includes(l.shade_code) ? shadeText(l.shade_code, l.shade_name) : null,
                  l.order_number ? 'for ' + l.order_number : null].filter(Boolean).join(' · ')}</div>
              </div>
              <Badge>{qty(l.to_receive, l.unit)} to come</Badge>
            </div>
            <div className="mt-2 grid grid-cols-2 gap-2">
              <Field label={`Received (${l.unit})`}>
                <Input type="number" inputMode="decimal" min="0" step="any" value={counts[l.id] ?? ''} disabled={!canReceive}
                  onChange={(e) => setCounts({ ...counts, [l.id]: e.target.value })} className="text-lg" />
              </Field>
              {l.track_lots && <Field label="Vendor's batch number" hint="From the label on the roll or bag">
                <Input value={batches[l.id] || ''} disabled={!canReceive} onChange={(e) => setBatches({ ...batches, [l.id]: e.target.value })} />
              </Field>}
            </div>
          </li>
        ))}
        {open.length === 0 && <Notice>Everything on this order has been delivered.</Notice>}
      </ul>
      {open.length > 0 && canReceive && (
        <Card title="Delivery details" className="mt-4">
          <div className="grid gap-3 sm:grid-cols-2">
            <Field label="Vendor's challan or invoice number"><Input value={challan} onChange={(e) => setChallan(e.target.value)} /></Field>
            <Field label="Note"><Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="e.g. 1 box damaged on arrival" /></Field>
          </div>
          <Button className="mt-3 w-full sm:w-auto" onClick={save} disabled={busy || !Object.values(counts).some((v) => Number(v) > 0)}>
            {busy ? 'Saving…' : 'Record delivery'}
          </Button>
        </Card>
      )}
    </>
  );
}
