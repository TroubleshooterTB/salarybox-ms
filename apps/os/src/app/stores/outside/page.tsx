'use client';

// Stores, send for job work: pieces that must go to a vendor for coating, cushions, wood work and so on.
// The list fills itself when an order's materials list is locked. Tick what goes together and make a challan.

import Link from 'next/link';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { rpcError } from '@/lib/sales';
import { dueText, shortDate } from '@/lib/purchase';
import { CHALLAN_STATUS, CHALLAN_TONE, type Challan, type OutsideNeed, type VendorProcess } from '@/lib/outside';

interface WorkCentre { id: string; code: string; name: string; default_mode: string }

export default function SendOutside() {
  const [needs, setNeeds] = useState<OutsideNeed[]>([]);
  const [drafts, setDrafts] = useState<Challan[]>([]);
  const [procs, setProcs] = useState<VendorProcess[]>([]);
  const [centres, setCentres] = useState<WorkCentre[]>([]);
  const [picked, setPicked] = useState<Set<string>>(new Set());
  const [loaded, setLoaded] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [q, setQ] = useState('');
  const [adding, setAdding] = useState(false);

  const load = useCallback(async () => {
    const [n, c, p, w] = await Promise.all([
      allPages(() => supabase.from('job_work_need_list').select('*').eq('status', 'open').order('send_by', { ascending: true, nullsFirst: false }).order('id')),
      supabase.from('job_work_challan_list').select('*').in('status', ['draft', 'to_approve', 'approved']).order('created_at', { ascending: false }),
      allPages(() => supabase.from('vendor_process_list').select('*').order('vendor_name').order('id')),
      supabase.from('work_centre_list').select('*').order('sort'),
    ]);
    setNeeds((n.data as OutsideNeed[]) || []);
    setDrafts((c.data as Challan[]) || []);
    setProcs((p.data as VendorProcess[]) || []);
    setCentres(((w.data as WorkCentre[]) || []).filter((x) => x.default_mode === 'job_work'));
    setPicked(new Set());
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const s = q.trim().toLowerCase();
  const shown = needs.filter((n) => !s || [n.order_number, n.contact_name, n.description, n.vendor_name, n.work_centre_name, n.note]
    .some((x) => x?.toLowerCase().includes(s)));
  // Group by vendor and process; within a group, by shade or other note, so one colour goes in one batch.
  const groups = useMemo(() => {
    const m = new Map<string, { vendor: string | null; vendorId: string | null; process: string; rows: OutsideNeed[] }>();
    for (const n of shown) {
      const k = `${n.vendor_id || '-'}|${n.work_centre_id}`;
      if (!m.has(k)) m.set(k, { vendor: n.vendor_name, vendorId: n.vendor_id, process: n.work_centre_name, rows: [] });
      m.get(k)!.rows.push(n);
    }
    for (const g of m.values()) g.rows.sort((a, b) => (a.note || '~').localeCompare(b.note || '~') || (a.send_by || '').localeCompare(b.send_by || ''));
    return [...m.values()].sort((a, b) => (a.vendor ? 0 : 1) - (b.vendor ? 0 : 1) || (a.vendor || '').localeCompare(b.vendor || '') || a.process.localeCompare(b.process));
  }, [shown]);

  const today = new Date().toISOString().slice(0, 10);
  const dueNow = needs.filter((n) => n.send_by && n.send_by <= today).length;
  const toggle = (id: string) => setPicked((p) => { const x = new Set(p); if (x.has(id)) x.delete(id); else x.add(id); return x; });
  const pickGroup = (rows: OutsideNeed[]) => setPicked((p) => {
    const x = new Set(p); const all = rows.every((r) => x.has(r.id));
    rows.forEach((r) => (all ? x.delete(r.id) : x.add(r.id))); return x;
  });

  const setVendor = async (need: OutsideNeed, vendorId: string) => {
    setError('');
    const { error: e } = await supabase.rpc('os_jobwork_need_update', { p_need: need.id, p: { vendor_id: vendorId || null } });
    if (e) setError(rpcError(e)); else load();
  };

  const make = async () => {
    setBusy(true); setError('');
    const { data, error: e } = await supabase.rpc('os_jobwork_challan_make', { p_needs: [...picked] });
    setBusy(false);
    if (e) { setError(rpcError(e)); return; }
    const ids = (data as string[]) || [];
    if (ids.length === 1) window.location.href = `/stores/outside/${ids[0]}`; else load();
  };

  const pickedNoVendor = needs.some((n) => picked.has(n.id) && !n.vendor_id);

  return (
    <>
      <PageHeader title="Send for job work"
        subtitle="Pieces that go to a vendor for coating, cushions, wood work and similar work. They appear here when an order's materials list is locked. Tick what goes together and make a delivery challan."
        actions={<Button variant="ghost" onClick={() => setAdding(!adding)}>{adding ? 'Close' : 'Add job work by hand'}</Button>} />
      <div className="mb-4 grid grid-cols-3 gap-3">
        <Stat label="To send today or late" value={dueNow} />
        <Stat label="Waiting to go" value={needs.length} />
        <Stat label="Challans not sent" value={drafts.length} note={<Link href="/stores/outside/at-vendors" className="text-ms-accent">What is at vendors →</Link>} />
      </div>
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      {adding && <AddByHand centres={centres} onDone={() => { setAdding(false); load(); }} />}

      {drafts.length > 0 && (
        <Card title="Challans not sent yet" className="mb-4">
          <ul className="divide-y divide-ms-line">
            {drafts.map((c) => (
              <li key={c.id}>
                <Link href={`/stores/outside/${c.id}`} className="flex items-center justify-between gap-3 py-2 hover:text-ms-accent">
                  <span className="min-w-0">
                    <span className="font-semibold">{c.vendor_name}</span>
                    <span className="text-sm text-ms-muted"> · {c.work_centre_name} · {Number(c.pieces)} piece{Number(c.pieces) === 1 ? '' : 's'}{c.order_numbers ? ' · ' + c.order_numbers : ''}</span>
                  </span>
                  <Badge tone={CHALLAN_TONE[c.status]}>{CHALLAN_STATUS[c.status]}</Badge>
                </Link>
              </li>
            ))}
          </ul>
        </Card>
      )}

      <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search order, customer, vendor, process or shade" className="mb-3 w-full" />
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : groups.length === 0 ? <Notice>Nothing waiting to go out.</Notice> : (
        <div className="space-y-4 pb-24">
          {groups.map((g) => {
            const choices = procs.filter((p) => p.work_centre_id === g.rows[0].work_centre_id);
            return (
              <Card key={`${g.vendorId}|${g.process}`}
                title={<span className="flex flex-wrap items-center gap-2">{g.process}<span className="font-normal text-ms-muted">→ {g.vendor || 'no vendor picked'}</span></span>}
                actions={<Button variant="ghost" onClick={() => pickGroup(g.rows)}>{g.rows.every((r) => picked.has(r.id)) ? 'Untick all' : 'Tick all'}</Button>}>
                <ul className="divide-y divide-ms-line">
                  {g.rows.map((n) => (
                    <li key={n.id} className="flex items-start gap-3 py-2">
                      <input type="checkbox" className="mt-1 h-5 w-5 accent-[var(--ms-accent)]" checked={picked.has(n.id)} onChange={() => toggle(n.id)}
                        aria-label={`Send ${n.description}`} />
                      <div className="min-w-0 flex-1">
                        <div className="font-semibold">{Number(n.qty)} × {n.description}</div>
                        <div className="text-xs text-ms-muted">{[n.order_number ? n.order_number + (n.contact_name ? ' · ' + n.contact_name : '') : 'Not for an order',
                          n.note].filter(Boolean).join(' · ')}</div>
                        {!g.vendorId && (
                          <Select className="mt-1" value="" onChange={(e) => setVendor(n, e.target.value)}>
                            <option value="">Pick a vendor…</option>
                            {choices.map((p) => <option key={p.vendor_id} value={p.vendor_id}>{p.vendor_name}{p.preferred ? ' (usual)' : ''}</option>)}
                          </Select>
                        )}
                      </div>
                      <div className="shrink-0 text-right">
                        {n.send_by ? <Badge tone={n.late_to_send ? 'bad' : n.send_by === today ? 'warn' : 'neutral'}>
                          {n.send_by === today ? 'Send today' : n.late_to_send ? 'Send · ' + dueText(n.send_by) : 'Send by ' + shortDate(n.send_by)}</Badge> : null}
                        {n.due_back && <div className="mt-1 text-xs text-ms-muted">back by {shortDate(n.due_back)}</div>}
                      </div>
                    </li>
                  ))}
                </ul>
                {g.vendorId && choices.length > 1 && (
                  <p className="mt-2 text-xs text-ms-muted">Other vendors who do this: {choices.filter((c) => c.vendor_id !== g.vendorId).map((c) => c.vendor_name).join(', ')}. Purchase can move the work to them on the challan.</p>
                )}
              </Card>
            );
          })}
        </div>
      )}

      {picked.size > 0 && (
        <div className="fixed inset-x-0 bottom-0 z-20 md:left-56 border-t border-ms-line bg-ms-surface p-3 shadow-lg">
          <div className="mx-auto flex max-w-5xl items-center justify-between gap-3">
            <span className="text-sm">{picked.size} ticked{pickedNoVendor ? ' · pick a vendor for every line first' : ' · one challan per vendor and process'}</span>
            <Button onClick={make} disabled={busy || pickedNoVendor}>{busy ? 'Making…' : 'Make challan'}</Button>
          </div>
        </div>
      )}
    </>
  );
}

function AddByHand({ centres, onDone }: { centres: WorkCentre[]; onDone: () => void }) {
  const [f, setF] = useState({ work_centre_id: '', description: '', qty: '1', note: '', send_by: '', due_back: '' });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const save = async () => {
    setBusy(true); setError('');
    const { error: e } = await supabase.rpc('os_jobwork_need_add', { p: f });
    setBusy(false);
    if (e) setError(rpcError(e)); else onDone();
  };
  return (
    <Card title="Add job work by hand" className="mb-4">
      <p className="mb-3 text-sm text-ms-muted">For work that is not on an order&apos;s making steps, such as a repair or a display piece.</p>
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      <div className="grid gap-3 sm:grid-cols-3">
        <Field label="Process">
          <Select value={f.work_centre_id} onChange={(e) => setF({ ...f, work_centre_id: e.target.value })}>
            <option value="">Pick…</option>
            {centres.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
          </Select>
        </Field>
        <Field label="What goes out"><Input value={f.description} onChange={(e) => setF({ ...f, description: e.target.value })} placeholder="e.g. Swing frame for repaint" /></Field>
        <Field label="How many pieces"><Input type="number" min="1" value={f.qty} onChange={(e) => setF({ ...f, qty: e.target.value })} /></Field>
        <Field label="Shade or note"><Input value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} placeholder="e.g. Colour: Text Brown DK" /></Field>
        <Field label="Send by"><Input type="date" value={f.send_by} onChange={(e) => setF({ ...f, send_by: e.target.value })} /></Field>
        <Field label="Back by"><Input type="date" value={f.due_back} onChange={(e) => setF({ ...f, due_back: e.target.value })} /></Field>
      </div>
      <Button className="mt-3" onClick={save} disabled={busy}>{busy ? 'Saving…' : 'Add'}</Button>
    </Card>
  );
}
