'use client';

// Quality check of goods delivered: pass what is right, reject the rest with a reason. Passed goods move to the
// store and are kept aside for waiting orders; rejected goods go back to the vendor and Purchase is told.

import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { useSignedUrls } from '@/lib/files';
import Attachments from '@/components/os/Attachments';
import { qty, shadeText, type ReceiptLine } from '@/lib/purchase';

export default function QualityCheck() {
  const [rows, setRows] = useState<ReceiptLine[]>([]);
  const [done, setDone] = useState<ReceiptLine[]>([]);
  const [loaded, setLoaded] = useState(false);

  const load = useCallback(async () => {
    const [p, d] = await Promise.all([
      supabase.from('goods_receipt_line_list').select('*').eq('qc_status', 'pending').order('received_at'),
      supabase.from('goods_receipt_line_list').select('*').eq('qc_status', 'done').order('qc_at', { ascending: false }).limit(20),
    ]);
    setRows((p.data as ReceiptLine[]) || []);
    setDone((d.data as ReceiptLine[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);
  const swatches = useSignedUrls('os-catalogue', rows.map((r) => r.shade_image));

  const groups = rows.reduce<Record<string, ReceiptLine[]>>((m, r) => { (m[r.grn_id] ||= []).push(r); return m; }, {});

  return (
    <>
      <PageHeader title="Quality check" subtitle="Check each delivered item against the purchase order: quantity, size, finish and shade. Only what passes can be used." />
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? <Notice tone="ok">Nothing is waiting for a quality check.</Notice> : (
        <div className="space-y-4">
          {Object.values(groups).map((g) => (
            <Card key={g[0].grn_id} title={`${g[0].vendor_name} · ${g[0].grn_number}`}>
              <p className="mb-3 text-xs text-ms-muted">Delivered {when(g[0].received_at)}{g[0].received_by_name ? ' · received by ' + g[0].received_by_name : ''}{g[0].challan_ref ? ' · vendor challan ' + g[0].challan_ref : ''}{g[0].grn_note ? ' · ' + g[0].grn_note : ''}</p>
              <ul className="space-y-3">
                {g.map((r) => <QcLine key={r.id} r={r} swatch={r.shade_image ? swatches[r.shade_image] : undefined} onDone={load} />)}
              </ul>
              <div className="mt-3"><Attachments entityType="goods_receipt" entityId={g[0].grn_id} canAdd canRemove={false} title="Challan and goods photos" emptyText="No photos yet. Photograph the challan and the goods." /></div>
            </Card>
          ))}
        </div>
      )}
      {done.length > 0 && (
        <Card title="Checked recently" className="mt-6">
          <ul className="divide-y divide-ms-line text-sm">
            {done.map((r) => (
              <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 py-2">
                <div className="min-w-0"><div className="font-semibold">{r.description}</div>
                  <div className="text-xs text-ms-muted">{r.vendor_name} · {r.grn_number} · {when(r.qc_at)}{r.qc_by_name ? ' · ' + r.qc_by_name : ''}</div></div>
                <div className="text-right text-xs">{qty(r.passed_qty, r.unit)} passed
                  {Number(r.rejected_qty) > 0 && <div className="text-ms-bad">{qty(r.rejected_qty, r.unit)} rejected: {r.qc_note}</div>}</div>
              </li>
            ))}
          </ul>
        </Card>
      )}
    </>
  );
}

function QcLine({ r, swatch, onDone }: { r: ReceiptLine; swatch?: string; onDone: () => void }) {
  const [pass, setPass] = useState(String(Number(r.qty)));
  const [why, setWhy] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const reject = Math.max(0, Math.round((Number(r.qty) - Number(pass || 0)) * 1000) / 1000);
  const save = async () => {
    setBusy(true); setError('');
    const { error: e } = await supabase.rpc('os_grn_qc', { p_line: r.id, p_pass: Number(pass || 0), p_reject: reject, p_note: why || null });
    setBusy(false);
    if (e) setError(rpcError(e)); else onDone();
  };
  return (
    <li className="rounded-ms border border-ms-line p-3">
      <div className="flex items-start gap-3">
        {swatch && <img src={swatch} alt="" className="h-12 w-12 shrink-0 rounded-full border border-ms-line object-cover" />}
        <div className="min-w-0 flex-1">
          <div className="font-semibold">{r.description}</div>
          <div className="text-xs text-ms-muted">{[shadeText(r.shade_code, r.shade_name) ? 'shade ' + shadeText(r.shade_code, r.shade_name) : null, r.lot_no ? 'batch ' + r.lot_no : null,
            r.order_number ? 'for ' + r.order_number : null].filter(Boolean).join(' · ')}</div>
        </div>
        <Badge>{qty(r.qty, r.unit)} delivered</Badge>
      </div>
      <div className="mt-3 grid grid-cols-2 gap-2">
        <Field label={`Passed (${r.unit})`}><Input type="number" inputMode="decimal" min="0" max={Number(r.qty)} step="any" value={pass} onChange={(e) => setPass(e.target.value)} className="text-lg" /></Field>
        <Field label="Rejected"><div className="py-2 text-lg font-semibold">{qty(reject, r.unit)}</div></Field>
      </div>
      {reject > 0 && <Field label="Why rejected"><Input value={why} onChange={(e) => setWhy(e.target.value)} placeholder="e.g. wrong shade, torn, short length" /></Field>}
      {error && <div className="mt-2"><Notice tone="bad">{error}</Notice></div>}
      <div className="mt-3 flex gap-2">
        <Button onClick={save} disabled={busy || (reject > 0 && !why.trim()) || Number(pass) > Number(r.qty) || Number(pass) < 0}>
          {busy ? 'Saving…' : reject > 0 ? `Pass ${qty(Number(pass || 0), r.unit)}, reject ${qty(reject, r.unit)}` : 'All passed'}
        </Button>
        {reject === 0 && <Button variant="ghost" onClick={() => setPass('0')}>Reject all</Button>}
      </div>
    </li>
  );
}
