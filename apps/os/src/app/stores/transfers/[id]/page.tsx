'use client';

// One transfer: pick what goes (only free stock; what is kept aside for orders stays), send it with the vehicle number,
// print the challan, and check it in at the other end. A shortage on arrival needs a reason.

import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { money, rpcError, when } from '@/lib/sales';
import Attachments from '@/components/os/Attachments';
import { PLACE_KIND, TRANSFER_STATUS, TRANSFER_TONE, qty, shadeText, type OnHand, type Transfer, type TransferLine } from '@/lib/purchase';

interface Draft { item_id: string; lot_id: string | null; qty: string; label: string; unit: string; have: number; held: number }

export default function TransferPage() {
  const { id } = useParams<{ id: string }>();
  const [t, setT] = useState<Transfer | null>(null);
  const [lines, setLines] = useState<TransferLine[]>([]);
  const [missing, setMissing] = useState(false);

  const load = useCallback(async () => {
    const [h, l] = await Promise.all([
      supabase.from('stock_transfer_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('stock_transfer_line_list').select('*').eq('transfer_id', id).order('sort'),
    ]);
    if (!h.data) { setMissing(true); return; }
    setT(h.data as Transfer);
    setLines((l.data as TransferLine[]) || []);
  }, [id]);
  useEffect(() => { load(); }, [load]);

  if (missing) return <Notice>This transfer does not exist or you cannot see it.</Notice>;
  if (!t) return <p className="text-sm text-ms-muted">Loading…</p>;
  const draft = t.status === 'draft';

  return (
    <>
      <div className="mb-2 text-sm"><Link href="/stores/transfers" className="text-ms-muted hover:text-ms-ink">← Transfers</Link></div>
      <PageHeader title={t.number || 'Draft transfer'} subtitle={`${t.from_name} → ${t.to_name}`}
        actions={<div className="flex items-center gap-2"><Badge tone={TRANSFER_TONE[t.status]}>{TRANSFER_STATUS[t.status]}</Badge>
          {t.status !== 'cancelled' && <Link href={`/stores/transfers/${t.id}/print`}><Button variant="ghost">{draft ? 'Preview challan' : 'Print challan'}</Button></Link>}</div>} />

      <div className="grid gap-4 lg:grid-cols-3">
        <div className="space-y-4 lg:col-span-2">
          {draft && t.can_edit ? <EditDraft t={t} lines={lines} onDone={load} /> : t.status === 'sent' && t.can_edit ? <Receive t={t} lines={lines} onDone={load} /> : <Lines t={t} lines={lines} />}
        </div>
        <div className="space-y-4">
          <Card title="Details">
            <dl className="space-y-2 text-sm">
              <Row k="From">{t.from_name} <span className="text-ms-muted">· {PLACE_KIND[t.from_kind] || t.from_kind}</span></Row>
              <Row k="To">{t.to_name} <span className="text-ms-muted">· {PLACE_KIND[t.to_kind] || t.to_kind}</span>{t.to_address && <div className="text-xs text-ms-muted">{t.to_address}</div>}</Row>
              {t.vehicle_no && <Row k="Vehicle">{t.vehicle_no}{t.transporter ? ` · ${t.transporter}` : ''}</Row>}
              {t.value != null && <Row k="Value">{money(Number(t.value))} <span className="text-xs text-ms-muted">at average buying price</span></Row>}
              {t.note && <Row k="Note">{t.note}</Row>}
              <Row k="Made">{when(t.created_at)}{t.created_by_name ? ` by ${t.created_by_name}` : ''}</Row>
              {t.sent_at && <Row k="Sent">{when(t.sent_at)}{t.sent_by_name ? ` by ${t.sent_by_name}` : ''}</Row>}
              {t.received_at && <Row k="Received">{when(t.received_at)}{t.received_by_name ? ` by ${t.received_by_name}` : ''}{t.receive_note ? ` · ${t.receive_note}` : ''}</Row>}
              {t.cancelled_at && <Row k="Cancelled">{when(t.cancelled_at)} · {t.cancel_reason}</Row>}
            </dl>
          </Card>
          <Card title="Files">
            <Attachments entityType="stock_transfer" entityId={t.id} canAdd={t.can_edit} canRemove={t.can_edit} title="Signed challan and photos" emptyText="Photos of the load or the signed challan." />
          </Card>
          {draft && t.can_edit && <CancelBox id={t.id} onDone={load} />}
        </div>
      </div>
    </>
  );
}

function Row({ k, children }: { k: string; children: React.ReactNode }) {
  return <div className="grid grid-cols-[5.5rem_1fr] gap-2"><dt className="text-ms-muted">{k}</dt><dd>{children}</dd></div>;
}

function lineLabel(l: { item_name: string; lot_no: string | null; shade_code: string | null; shade_name: string | null }) {
  return [shadeText(l.shade_code, l.shade_name), l.lot_no ? 'batch ' + l.lot_no : null].filter(Boolean).join(' · ');
}

function Lines({ t, lines }: { t: Transfer; lines: TransferLine[] }) {
  return (
    <Card title="What goes">
      {lines.length === 0 ? <p className="text-sm text-ms-muted">No items.</p> : (
        <ul className="divide-y divide-ms-line text-sm">
          {lines.map((l) => (
            <li key={l.id} className="flex items-start justify-between gap-3 py-2">
              <div className="min-w-0"><div className="font-semibold">{l.item_name}</div><div className="text-xs text-ms-muted">{lineLabel(l) || l.item_code}</div>
                {l.short_reason && <div className="text-xs text-ms-bad">Short: {l.short_reason}</div>}</div>
              <div className="shrink-0 text-right">
                <div className="font-semibold">{qty(l.qty, l.unit)}</div>
                {t.status === 'received' && <div className={`text-xs ${Number(l.received_qty) < Number(l.qty) ? 'text-ms-bad' : 'text-ms-muted'}`}>{qty(l.received_qty, l.unit)} arrived</div>}
              </div>
            </li>
          ))}
        </ul>
      )}
    </Card>
  );
}

function EditDraft({ t, lines, onDone }: { t: Transfer; lines: TransferLine[]; onDone: () => void }) {
  const [stock, setStock] = useState<OnHand[]>([]);
  const [rows, setRows] = useState<Draft[]>([]);
  const [head, setHead] = useState({ vehicle_no: t.vehicle_no || '', transporter: t.transporter || '', note: t.note || '' });
  const [q, setQ] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    (async () => {
      const { data } = await allPages(() => supabase.from('stock_on_hand').select('*').eq('location_id', t.from_location).gt('qty', 0).order('item_name').order('item_id').order('location_id').order('lot_id'));
      const s = (data as OnHand[]) || [];
      setStock(s);
      setRows(lines.map((l) => {
        const h = s.find((x) => x.item_id === l.item_id && x.lot_id === l.lot_id);
        return { item_id: l.item_id, lot_id: l.lot_id, qty: String(Number(l.qty)), label: [l.item_name, lineLabel(l)].filter(Boolean).join(' · '), unit: l.unit,
          have: Number(h?.qty || 0), held: Number(h?.reserved || 0) };
      }));
    })();
  }, [t.from_location, lines]);

  const s = q.trim().toLowerCase();
  const picks = useMemo(() => stock.filter((x) => !rows.some((r) => r.item_id === x.item_id && r.lot_id === x.lot_id)
    && (!s || [x.item_name, x.item_code, x.lot_no, x.shade_code, x.shade_name].some((v) => v?.toLowerCase().includes(s)))).slice(0, 30), [stock, rows, s]);

  const save = async (andSend: boolean) => {
    setBusy(true); setError('');
    const { error: e } = await supabase.rpc('os_transfer_save', { p_id: t.id, p: { ...head, lines: rows.map((r) => ({ item_id: r.item_id, lot_id: r.lot_id, qty: r.qty })) } });
    if (e) { setBusy(false); setError(rpcError(e)); return; }
    if (andSend) {
      const { error: e2 } = await supabase.rpc('os_transfer_send', { p_id: t.id });
      if (e2) { setBusy(false); setError(rpcError(e2)); onDone(); return; }
    }
    setBusy(false); onDone();
  };

  return (
    <>
      <Card title="What goes">
        {rows.length === 0 ? <p className="mb-3 text-sm text-ms-muted">Add items from what is in {t.from_name} below.</p> : (
          <ul className="mb-3 divide-y divide-ms-line text-sm">
            {rows.map((r, i) => {
              const free = r.have - (t.from_kind === 'store' ? r.held : 0);
              return (
                <li key={r.item_id + (r.lot_id || '')} className="flex flex-wrap items-center justify-between gap-2 py-2">
                  <div className="min-w-0"><div className="font-semibold">{r.label}</div>
                    <div className="text-xs text-ms-muted">{qty(r.have, r.unit)} here{r.held > 0 && t.from_kind === 'store' ? ` · ${qty(r.held, r.unit)} kept aside for orders · ${qty(Math.max(free, 0), r.unit)} free` : ''}</div></div>
                  <div className="flex items-center gap-2">
                    <Input type="number" inputMode="decimal" min="0" step="any" value={r.qty} onChange={(e) => setRows(rows.map((x, j) => (j === i ? { ...x, qty: e.target.value } : x)))} className="w-24" aria-label={`Quantity in ${r.unit}`} />
                    <span className="text-xs text-ms-muted">{r.unit}</span>
                    <button onClick={() => setRows(rows.filter((_, j) => j !== i))} className="text-xs text-ms-muted hover:text-ms-bad">Remove</button>
                  </div>
                  {Number(r.qty) > free && <div className="w-full text-xs text-ms-bad">More than is free to send.</div>}
                </li>
              );
            })}
          </ul>
        )}
        <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder={`Search what is in ${t.from_name}`} className="mb-2 w-full" />
        {picks.length > 0 && (
          <ul className="max-h-64 divide-y divide-ms-line overflow-y-auto rounded-ms border border-ms-line text-sm">
            {picks.map((x) => (
              <li key={x.item_id + (x.lot_id || '')}>
                <button className="flex w-full items-center justify-between gap-2 px-3 py-2 text-left hover:bg-ms-bg"
                  onClick={() => setRows([...rows, { item_id: x.item_id, lot_id: x.lot_id, qty: '', unit: x.unit, have: Number(x.qty), held: Number(x.reserved),
                    label: [x.item_name, shadeText(x.shade_code, x.shade_name), x.lot_no ? 'batch ' + x.lot_no : null].filter(Boolean).join(' · ') }])}>
                  <span className="min-w-0 truncate">{x.item_name}<span className="text-ms-muted">{[shadeText(x.shade_code, x.shade_name), x.lot_no ? 'batch ' + x.lot_no : null].filter(Boolean).map((v) => ' · ' + v).join('')}</span></span>
                  <span className="shrink-0 text-xs">{qty(x.qty, x.unit)}{Number(x.reserved) > 0 ? ` (${qty(x.reserved, x.unit)} kept aside)` : ''}</span>
                </button>
              </li>
            ))}
          </ul>
        )}
      </Card>
      <Card title="Vehicle">
        <div className="grid gap-3 sm:grid-cols-2">
          <Field label="Vehicle number"><Input value={head.vehicle_no} onChange={(e) => setHead({ ...head, vehicle_no: e.target.value })} placeholder="e.g. MH12 AB 1234" /></Field>
          <Field label="Transporter or driver"><Input value={head.transporter} onChange={(e) => setHead({ ...head, transporter: e.target.value })} placeholder="e.g. Porter · Ramesh 98…" /></Field>
        </div>
        <div className="mt-3"><Field label="Note"><Input value={head.note} onChange={(e) => setHead({ ...head, note: e.target.value })} placeholder="e.g. Display pieces for the new showroom" /></Field></div>
      </Card>
      {error && <Notice tone="bad">{error}</Notice>}
      <div className="flex flex-wrap gap-2">
        <Button onClick={() => save(true)} disabled={busy || rows.length === 0 || rows.some((r) => !(Number(r.qty) > 0))}>Send now</Button>
        <Button variant="ghost" onClick={() => save(false)} disabled={busy}>Save draft</Button>
      </div>
      <p className="text-xs text-ms-muted">Sending takes the stock out of {t.from_name}, gives the challan its number and tells {t.to_name}. It shows as “on the way” until it is checked in.</p>
    </>
  );
}

function Receive({ t, lines, onDone }: { t: Transfer; lines: TransferLine[]; onDone: () => void }) {
  const [got, setGot] = useState<Record<string, { n: string; why: string }>>(() => Object.fromEntries(lines.map((l) => [l.id, { n: String(Number(l.qty)), why: '' }])));
  const [note, setNote] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  useEffect(() => { setGot(Object.fromEntries(lines.map((l) => [l.id, { n: String(Number(l.qty)), why: '' }]))); }, [lines]);
  const short = lines.some((l) => Number(got[l.id]?.n) < Number(l.qty));
  const submit = async () => {
    setBusy(true); setError('');
    const { error: e } = await supabase.rpc('os_transfer_receive', { p_id: t.id, p: { note, lines: lines.map((l) => ({ id: l.id, received_qty: got[l.id]?.n, short_reason: got[l.id]?.why })) } });
    setBusy(false);
    if (e) setError(rpcError(e)); else onDone();
  };
  return (
    <Card title={`Check in at ${t.to_name}`}>
      <p className="mb-3 text-sm text-ms-muted">Count what arrived. If something is short or damaged, enter what did arrive and say why.</p>
      <ul className="divide-y divide-ms-line text-sm">
        {lines.map((l) => {
          const g = got[l.id] || { n: '', why: '' };
          const isShort = Number(g.n) < Number(l.qty);
          return (
            <li key={l.id} className="py-2">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <div className="min-w-0"><div className="font-semibold">{l.item_name}</div><div className="text-xs text-ms-muted">{[lineLabel(l), `${qty(l.qty, l.unit)} sent`].filter(Boolean).join(' · ')}</div></div>
                <div className="flex items-center gap-2">
                  <Input type="number" inputMode="decimal" min="0" step="any" value={g.n} onChange={(e) => setGot({ ...got, [l.id]: { ...g, n: e.target.value } })} className="w-24" aria-label={`Arrived in ${l.unit}`} />
                  <span className="text-xs text-ms-muted">{l.unit} arrived</span>
                </div>
              </div>
              {isShort && <div className="mt-2"><Input value={g.why} onChange={(e) => setGot({ ...got, [l.id]: { ...g, why: e.target.value } })} placeholder="Why is it short? e.g. Bag torn, 2 kg spilt" className="w-full" /></div>}
            </li>
          );
        })}
      </ul>
      <div className="mt-3"><Field label="Note (optional)"><Input value={note} onChange={(e) => setNote(e.target.value)} /></Field></div>
      {error && <div className="mt-3"><Notice tone="bad">{error}</Notice></div>}
      <div className="mt-3"><Button onClick={submit} disabled={busy}>{short ? 'Check in with shortage' : 'All arrived'}</Button></div>
    </Card>
  );
}

function CancelBox({ id, onDone }: { id: string; onDone: () => void }) {
  const [open, setOpen] = useState(false);
  const [why, setWhy] = useState('');
  const [error, setError] = useState('');
  const go = async () => {
    const { error: e } = await supabase.rpc('os_transfer_cancel', { p_id: id, p_reason: why });
    if (e) setError(rpcError(e)); else onDone();
  };
  if (!open) return <button onClick={() => setOpen(true)} className="text-sm text-ms-muted hover:text-ms-bad">Cancel this draft</button>;
  return (
    <Card title="Cancel this draft">
      <Input value={why} onChange={(e) => setWhy(e.target.value)} placeholder="Why?" className="mb-2 w-full" />
      {error && <div className="mb-2"><Notice tone="bad">{error}</Notice></div>}
      <div className="flex gap-2"><Button variant="ghost" onClick={go} disabled={!why.trim()}>Cancel transfer</Button><Button variant="ghost" onClick={() => setOpen(false)}>Back</Button></div>
    </Card>
  );
}
