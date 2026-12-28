'use client';

// Today's count (phone first): each day the system picks a few items to count in the store. The counter writes what is
// on the shelf without seeing what the system expects. Small differences are corrected at once; big ones go to the
// Purchase Manager, who may ask for a count again.

import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { rpcError } from '@/lib/sales';
import { useSignedUrls } from '@/lib/files';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { COUNT_STATUS, COUNT_TONE, qty, shadeText, shortDate, type CountLine, type Location, type OnHand, type StockCount, type StockItem } from '@/lib/purchase';

export default function TodaysCount() {
  const access = useWorkspaceAccess();
  const canCount = access.can('inventory', 'edit');
  const [counts, setCounts] = useState<StockCount[]>([]);
  const [plants, setPlants] = useState<{ id: string; code: string }[]>([]);
  const [plant, setPlant] = useState('');
  const [openId, setOpenId] = useState<string | null>(null);
  const [loaded, setLoaded] = useState(false);
  const [error, setError] = useState('');

  const load = useCallback(async () => {
    const [c, l] = await Promise.all([
      supabase.from('stock_count_list').select('*').in('status', ['open', 'to_approve']).order('count_date', { ascending: false }),
      supabase.from('stock_location_list').select('plant_id, plant_code, kind').eq('kind', 'store').eq('is_active', true),
    ]);
    setCounts((c.data as StockCount[]) || []);
    const ps = new Map<string, string>();
    for (const x of (l.data as Location[]) || []) if (x.plant_id && x.plant_code) ps.set(x.plant_id, x.plant_code);
    const list = [...ps.entries()].map(([id, code]) => ({ id, code })).sort((a, b) => a.code.localeCompare(b.code));
    setPlants(list);
    setPlant((p) => p || list[0]?.id || '');
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const start = async () => {
    setError('');
    const { data, error: e } = await supabase.rpc('os_count_today', { p_plant: plant || null });
    if (e) { setError(rpcError(e)); return; }
    if (!data) { setError('Nothing is due for counting today.'); return; }
    await load();
    setOpenId(data as string);
  };

  const open = counts.find((c) => c.id === openId);
  if (open) return <CountSheet c={open} canCount={canCount} onBack={() => { setOpenId(null); load(); }} onChanged={load} />;

  return (
    <>
      <PageHeader title="Today's count" subtitle="Count a few items every day so the system matches the shelves. Write what you see; you are not shown what the system expects." />
      {error && <div className="mb-3"><Notice>{error}</Notice></div>}
      {canCount && (
        <Card title="Start counting" className="mb-4">
          <div className="flex flex-wrap items-center gap-2">
            {plants.length > 1 && (
              <Select value={plant} onChange={(e) => setPlant(e.target.value)} className="w-40" aria-label="Plant">
                {plants.map((p) => <option key={p.id} value={p.id}>Plant {p.code}</option>)}
              </Select>
            )}
            <Button onClick={start}>Open today's list</Button>
          </div>
        </Card>
      )}
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : counts.length === 0 ? <Notice>No count is open.</Notice> : (
        <ul className="space-y-2">
          {counts.map((c) => (
            <li key={c.id}>
              <button onClick={() => setOpenId(c.id)} className="flex w-full items-center justify-between gap-3 rounded-ms border border-ms-line bg-ms-surface p-4 text-left active:bg-ms-bg">
                <div className="min-w-0">
                  <div className="font-bold">{c.kind === 'full' ? 'Full count · ' : ''}{c.location_name}</div>
                  <div className="text-xs text-ms-muted">{[shortDate(c.count_date), `${c.line_count} line${c.line_count === 1 ? '' : 's'}`, c.to_count ? `${c.to_count} still to count` : 'all counted'].join(' · ')}</div>
                </div>
                <Badge tone={COUNT_TONE[c.status]}>{COUNT_STATUS[c.status]}</Badge>
              </button>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}

function CountSheet({ c, canCount, onBack, onChanged }: { c: StockCount; canCount: boolean; onBack: () => void; onChanged: () => void }) {
  const [lines, setLines] = useState<CountLine[]>([]);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const [adding, setAdding] = useState(false);

  const load = useCallback(async () => {
    const { data } = await supabase.from('stock_count_line_list').select('*').eq('count_id', c.id).order('sort');
    setLines((data as CountLine[]) || []);
  }, [c.id]);
  useEffect(() => { load(); }, [load]);
  const swatches = useSignedUrls('os-catalogue', lines.map((l) => l.shade_image));

  const open = lines.filter((l) => ['to_count', 'counted', 'recount'].includes(l.state));
  const done = lines.filter((l) => !['to_count', 'counted', 'recount'].includes(l.state));
  const left = open.filter((l) => l.state !== 'counted').length;

  const submit = async () => {
    setBusy(true); setMsg(null);
    const { data, error } = await supabase.rpc('os_count_submit', { p_count: c.id });
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    const r = data as { posted: number; to_approve: number };
    setMsg({ tone: 'ok', text: r.to_approve ? `Handed in. ${r.posted} line${r.posted === 1 ? '' : 's'} done; ${r.to_approve} sent to the Purchase Manager to check.` : 'Handed in. The stock is corrected.' });
    load(); onChanged();
  };

  return (
    <>
      <div className="mb-2 text-sm"><button onClick={onBack} className="text-ms-muted hover:text-ms-ink">← All counts</button></div>
      <PageHeader title={(c.kind === 'full' ? 'Full count · ' : "Today's count · ") + c.location_name}
        subtitle={left ? `${left} of ${open.length} still to count. Enter 0 if you find none.` : open.length ? 'Everything is counted. Hand it in.' : 'Nothing left to count.'} />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {open.length > 0 && (
        <ul className="space-y-2">
          {open.map((l) => <CountRow key={l.id} l={l} img={l.shade_image ? swatches[l.shade_image] : undefined} canCount={canCount} onSaved={load} />)}
        </ul>
      )}
      {canCount && (
        <div className="mt-4 flex flex-wrap gap-2">
          {open.length > 0 && <Button onClick={submit} disabled={busy || left > 0}>Hand in count</Button>}
          <Button variant="ghost" onClick={() => setAdding((a) => !a)}>{adding ? 'Close' : 'Found something not on the list'}</Button>
        </div>
      )}
      {adding && <AddFound count={c} onDone={() => { setAdding(false); load(); }} />}
      {done.length > 0 && (
        <Card title="Done" className="mt-4">
          <ul className="divide-y divide-ms-line text-sm">
            {done.map((l) => (
              <li key={l.id} className="flex items-center justify-between gap-2 py-2">
                <span className="min-w-0 truncate">{l.item_name}<span className="text-ms-muted">{[shadeText(l.shade_code, l.shade_name), l.lot_no ? 'batch ' + l.lot_no : null].filter(Boolean).map((x) => ' · ' + x).join('')}</span></span>
                <span className="shrink-0 text-xs">{qty(l.counted_qty, l.unit)} {l.state === 'to_approve' ? <Badge tone="warn">With the Purchase Manager</Badge> : <Badge tone="ok">Done</Badge>}</span>
              </li>
            ))}
          </ul>
        </Card>
      )}
    </>
  );
}

function CountRow({ l, img, canCount, onSaved }: { l: CountLine; img?: string; canCount: boolean; onSaved: () => void }) {
  const [n, setN] = useState(l.counted_qty != null ? String(Number(l.counted_qty)) : '');
  const [err, setErr] = useState('');
  useEffect(() => { setN(l.counted_qty != null ? String(Number(l.counted_qty)) : ''); }, [l.counted_qty]);
  const save = async () => {
    const v = n.trim() === '' ? null : Number(n);
    if (v === (l.counted_qty == null ? null : Number(l.counted_qty))) return;
    const { error } = await supabase.rpc('os_count_line_set', { p_line: l.id, p_counted: v, p_note: null });
    if (error) setErr(rpcError(error)); else { setErr(''); onSaved(); }
  };
  return (
    <li className={`rounded-ms border bg-ms-surface p-3 ${l.state === 'recount' ? 'border-ms-warn' : 'border-ms-line'}`}>
      <div className="flex items-center justify-between gap-3">
        <div className="flex min-w-0 items-center gap-2">
          {img && <img src={img} alt="" className="h-9 w-9 shrink-0 rounded-full border border-ms-line object-cover" />}
          <div className="min-w-0">
            <div className="font-semibold">{l.item_name}</div>
            <div className="text-xs text-ms-muted">{[l.item_code, shadeText(l.shade_code, l.shade_name), l.lot_no ? 'batch ' + l.lot_no : null].filter(Boolean).join(' · ')}</div>
          </div>
        </div>
        <div className="flex shrink-0 items-center gap-1">
          <Input type="number" inputMode="decimal" min="0" step="any" value={n} disabled={!canCount} onChange={(e) => setN(e.target.value)} onBlur={save}
            onKeyDown={(e) => { if (e.key === 'Enter') (e.target as HTMLInputElement).blur(); }} className="w-24 text-right text-lg" aria-label={`Counted, in ${l.unit}`} />
          <span className="w-8 text-xs text-ms-muted">{l.unit}</span>
        </div>
      </div>
      {l.state === 'recount' && <div className="mt-2 text-xs font-semibold text-ms-warn">Please count again{l.note ? `: ${l.note}` : ''}</div>}
      {l.state === 'counted' && <div className="mt-1 text-right text-xs text-ms-ok">Saved</div>}
      {err && <div className="mt-2"><Notice tone="bad">{err}</Notice></div>}
    </li>
  );
}

function AddFound({ count, onDone }: { count: StockCount; onDone: () => void }) {
  const [items, setItems] = useState<StockItem[]>([]);
  const [lots, setLots] = useState<OnHand[]>([]);
  const [q, setQ] = useState('');
  const [item, setItem] = useState<StockItem | null>(null);
  const [lot, setLot] = useState('');
  const [n, setN] = useState('');
  const [note, setNote] = useState('');
  const [error, setError] = useState('');
  useEffect(() => {
    allPages(() => supabase.from('stock_item_list').select('*').eq('is_stocked', true).eq('is_active', true).order('name').order('id'))
      .then(({ data }) => setItems((data as StockItem[]) || []));
  }, []);
  useEffect(() => {
    if (!item?.track_lots) { setLots([]); return; }
    supabase.from('stock_on_hand').select('*').eq('item_id', item.id).not('lot_id', 'is', null).then(({ data }) => {
      const m = new Map<string, OnHand>();
      for (const r of (data as OnHand[]) || []) if (r.lot_id && !m.has(r.lot_id)) m.set(r.lot_id, r);
      setLots([...m.values()]);
    });
  }, [item]);
  const s = q.trim().toLowerCase();
  const found = useMemo(() => (s ? items.filter((i) => [i.name, i.code].some((x) => x?.toLowerCase().includes(s))).slice(0, 12) : []), [items, s]);
  const add = async () => {
    setError('');
    const { error: e } = await supabase.rpc('os_count_line_add', { p_count: count.id, p_item: item!.id, p_lot: lot || null, p_counted: Number(n), p_note: note || null });
    if (e) setError(rpcError(e)); else onDone();
  };
  return (
    <Card title="Found something not on the list" className="mt-4">
      {!item ? (
        <>
          <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search item name or code" className="mb-2 w-full" />
          <ul className="divide-y divide-ms-line text-sm">
            {found.map((i) => <li key={i.id}><button className="w-full py-2 text-left hover:text-ms-accent" onClick={() => setItem(i)}>{i.name} <span className="text-ms-muted">· {i.code}</span></button></li>)}
          </ul>
        </>
      ) : (
        <div className="space-y-2">
          <div className="text-sm font-semibold">{item.name} <button className="ml-2 text-xs font-normal text-ms-muted" onClick={() => setItem(null)}>change</button></div>
          {item.track_lots && (
            <Select value={lot} onChange={(e) => setLot(e.target.value)} className="w-full" aria-label="Batch">
              <option value="">New or unknown batch</option>
              {lots.map((x) => <option key={x.lot_id!} value={x.lot_id!}>{[x.lot_no, shadeText(x.shade_code, x.shade_name)].filter(Boolean).join(' · ')}</option>)}
            </Select>
          )}
          <div className="flex items-center gap-2">
            <Input type="number" inputMode="decimal" min="0" step="any" value={n} onChange={(e) => setN(e.target.value)} className="w-28 text-lg" aria-label={`Found, in ${item.unit}`} />
            <span className="text-sm text-ms-muted">{item.unit} found</span>
          </div>
          <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Where was it? (optional)" className="w-full" />
          {error && <Notice tone="bad">{error}</Notice>}
          <Button onClick={add} disabled={n.trim() === ''}>Add to the count</Button>
        </div>
      )}
    </Card>
  );
}
