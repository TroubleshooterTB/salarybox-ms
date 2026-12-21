'use client';

// Coating by colour: frames waiting for powder coating, grouped by colour so each colour goes to the coater in one batch.
// Shows how many pieces are ready from the step before and when they must go. Tick a colour and make one challan.
import Link from 'next/link';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Notice, PageHeader, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { dueText, qty, shortDate } from '@/lib/purchase';
import type { CoatingNeed } from '@/lib/plan';

export default function CoatingByColour() {
  const [rows, setRows] = useState<CoatingNeed[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [picked, setPicked] = useState<Set<string>>(new Set());
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const { data } = await supabase.from('coating_batch_list').select('*').order('send_by', { ascending: true, nullsFirst: false });
    setRows((data as CoatingNeed[]) || []); setPicked(new Set()); setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const groups = useMemo(() => {
    const m = new Map<string, CoatingNeed[]>();
    for (const r of rows) { const k = r.shade; m.set(k, [...(m.get(k) || []), r]); }
    return [...m.entries()].map(([shade, list]) => ({
      shade, list,
      pieces: list.reduce((a, r) => a + Number(r.qty), 0),
      ready: list.reduce((a, r) => a + Math.min(Number(r.ready_qty), Number(r.qty)), 0),
      first: list.map((r) => r.send_by).filter(Boolean).sort()[0] || null,
      late: list.some((r) => r.late_to_send),
    })).sort((a, b) => (a.first || '9').localeCompare(b.first || '9'));
  }, [rows]);

  const toggle = (id: string) => setPicked((p) => { const x = new Set(p); if (x.has(id)) x.delete(id); else x.add(id); return x; });
  const pickReady = (list: CoatingNeed[]) => setPicked((p) => {
    const x = new Set(p); const ready = list.filter((r) => Number(r.ready_qty) > 0);
    const all = ready.length > 0 && ready.every((r) => x.has(r.id));
    ready.forEach((r) => (all ? x.delete(r.id) : x.add(r.id))); return x;
  });
  const make = async () => {
    setBusy(true); setMsg(null);
    const { data, error } = await supabase.rpc('os_jobwork_challan_make', { p_needs: [...picked] });
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    const ids = (data as string[]) || [];
    if (ids.length === 1) window.location.href = `/stores/outside/${ids[0]}`;
    else { setMsg({ tone: 'ok', text: `${ids.length} challans made (one per coater).` }); load(); }
  };

  return (
    <>
      <PageHeader title="Coating by colour" subtitle="Frames waiting for powder coating, grouped by colour so each colour goes to the coater in one batch."
        actions={picked.size > 0 && <Button size="sm" disabled={busy} onClick={make}>Make challan ({picked.size})</Button>} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? (
        <Card><p className="text-sm text-ms-muted">Nothing waiting for coating.</p></Card>
      ) : (
        <>
          <div className="mb-4 grid gap-3 sm:grid-cols-3">
            <Stat label="Colours waiting" value={groups.length} />
            <Stat label="Pieces waiting" value={qty(groups.reduce((a, g) => a + g.pieces, 0))} />
            <Stat label="Pieces ready to go" value={qty(groups.reduce((a, g) => a + g.ready, 0))} note="Finished at the step before" />
          </div>
          <div className="space-y-3">
            {groups.map((g) => (
              <Card key={g.shade}>
                <div className="flex flex-wrap items-start justify-between gap-2">
                  <div>
                    <div className="font-semibold">{g.shade.replace(/^Colour:\s*/i, '')}</div>
                    <div className="text-xs text-ms-muted">{qty(g.ready)} of {qty(g.pieces)} piece(s) ready · {g.list.length} order line(s){g.first ? ` · first must go ${shortDate(g.first)} (${dueText(g.first)})` : ''}</div>
                  </div>
                  <div className="flex items-center gap-2">
                    {g.late && <Badge tone="bad">Late to send</Badge>}
                    <Button size="sm" variant="ghost" disabled={g.ready === 0} onClick={() => pickReady(g.list)}>Tick the ready ones</Button>
                  </div>
                </div>
                <ul className="mt-3 divide-y divide-ms-line border-t border-ms-line text-sm">
                  {g.list.map((r) => (
                    <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 py-1.5">
                      <label className="flex min-w-0 items-center gap-2">
                        <input type="checkbox" checked={picked.has(r.id)} onChange={() => toggle(r.id)} />
                        <span className="min-w-0">
                          {r.order_id ? <Link href={`/orders/${r.order_id}`} className="underline">{r.order_number}</Link> : '—'}
                          <span className="text-ms-muted"> · {r.contact_name || ''} · {r.description}</span>
                        </span>
                      </label>
                      <span className="flex items-center gap-2 text-xs">
                        {r.order_priority === 'high' && <Badge tone="accent">Priority</Badge>}
                        <span className={Number(r.ready_qty) >= Number(r.qty) ? 'text-ms-ok' : Number(r.ready_qty) > 0 ? 'text-ms-warn' : 'text-ms-muted'}>
                          {qty(Math.min(Number(r.ready_qty), Number(r.qty)))}/{qty(r.qty)} ready
                        </span>
                        <span className="text-ms-muted">{r.vendor_name || 'No coater picked'}{r.send_by ? ` · send ${shortDate(r.send_by)}` : ''}</span>
                      </span>
                    </li>
                  ))}
                </ul>
              </Card>
            ))}
          </div>
          <p className="mt-3 text-xs text-ms-muted">Pick the coater on <Link href="/stores/outside" className="underline">Send for outside work</Link> if a line has none.</p>
        </>
      )}
    </>
  );
}
