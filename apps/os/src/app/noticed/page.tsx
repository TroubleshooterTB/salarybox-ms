'use client';

// Things noticed: the MD's eye for detail, turned into calm follow-through. Something he notices (a washroom not
// kept, a customer not called back, a step skipped) is written down once, usually by Aditya, with a photo. It goes
// to the person who looks after that area with a time to fix it; the MD sees who has it, what was done and what
// changes so it does not come back. Repeats in one area show as a pattern, so the system gets fixed, not a person.
// People see only the notes that are with them.
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { AlertTriangle, Camera, Check, Clock, Loader2, Mic, RotateCcw, Send, Settings2, Square, X } from 'lucide-react';
import { Badge, Button, Card, EmptyState, Field, Input, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { compressImage, useSignedUrls } from '@/lib/files';
import VoiceButton from '@/components/os/VoiceButton';

interface Item {
  id: string; no: number; what: string; expected: string | null; kind: string; urgency: string; area_id: string | null; area_name: string | null;
  place: string | null; noticed_by: string; logged_by_name: string | null; owner_id: string | null; owner_name: string | null; due_at: string;
  photo_path: string | null; voice_path: string | null; status: 'open' | 'fixed' | 'closed'; fix_note: string | null; prevent_note: string | null; fix_photo_path: string | null;
  fixed_at: string | null; fixed_by_name: string | null; closed_at: string | null; reopened: number; created_at: string; late: boolean;
  earlier_same_60d: number; mine: boolean;
}
interface Area { id: string; name: string; owner_id: string | null; sort: number; active: boolean }
interface Person { id: string; full_name: string; department: string | null }
interface Ev { id: string; item_id: string; kind: string; note: string | null; at: string; by_name: string | null }

const KIND: Record<string, string> = { upkeep: 'Cleanliness and upkeep', communication: 'Communication gap', process: 'Process gap', quality: 'Quality', customer: 'Customer experience', other: 'Other' };
const URGENCY: Record<string, string> = { now: 'Now (2 hours)', today: 'Today', this_week: 'This week', when_possible: 'When possible' };
const EV: Record<string, string> = { noticed: 'Written down', fixed: 'Done', closed: 'Confirmed', reopened: 'Sent back', passed: 'Passed on' };
const when = (s: string) => new Date(s).toLocaleString('en-IN', { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' });
const dueText = (i: Item) => {
  const ms = new Date(i.due_at).getTime() - Date.now();
  if (i.status !== 'open') return null;
  if (ms < 0) return `Late by ${Math.max(1, Math.round(-ms / 3600000))} h`;
  return ms < 86400000 ? `Due in ${Math.max(1, Math.round(ms / 3600000))} h` : `Due ${new Date(i.due_at).toLocaleDateString('en-IN', { weekday: 'short', day: 'numeric', month: 'short' })}`;
};

async function upload(itemId: string, f: File, fix: boolean) {
  const file = f.type.startsWith('audio/') ? f : await compressImage(f, 1600);
  const path = `noticed/${itemId}/${crypto.randomUUID()}.${(file.name.split('.').pop() || 'jpg').toLowerCase().replace(/[^a-z0-9]/g, '') || 'jpg'}`;
  const { error } = await supabase.storage.from('os-files').upload(path, file, { contentType: file.type, upsert: false });
  if (error) throw new Error(error.message);
  const r = await supabase.rpc('os_noticed_photo', { p_id: itemId, p_path: path, p_fix: fix });
  if (r.error) throw new Error(rpcError(r.error));
}

export default function Noticed() {
  const [logger, setLogger] = useState<boolean | null>(null);
  const [items, setItems] = useState<Item[]>([]);
  const [areas, setAreas] = useState<Area[]>([]);
  const [people, setPeople] = useState<Person[]>([]);
  const [tab, setTab] = useState<'open' | 'fixed' | 'closed' | 'patterns' | 'areas'>('open');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [focus, setFocus] = useState<string | null>(null);

  const load = useCallback(async () => {
    const [{ data: l }, { data: it }, { data: ar }, { data: pp }] = await Promise.all([
      supabase.rpc('os_noticed_logger'),
      supabase.from('noticed_list').select('*').order('created_at', { ascending: false }).limit(500),
      supabase.from('noticed_areas').select('*').order('sort'),
      supabase.from('staff_directory').select('id, full_name, department').order('full_name'),
    ]);
    setLogger(!!l); setItems((it as Item[]) || []); setAreas((ar as Area[]) || []); setPeople((pp as Person[]) || []);
  }, []);
  useEffect(() => { load(); setFocus(new URLSearchParams(window.location.search).get('item')); }, [load]);
  useEffect(() => { if (focus) document.getElementById(`n-${focus}`)?.scrollIntoView({ behavior: 'smooth', block: 'center' }); }, [focus, items]);

  const say = (tone: 'ok' | 'bad', text: string) => { setMsg({ tone, text }); window.scrollTo({ top: 0, behavior: 'smooth' }); };
  const open = items.filter((i) => i.status === 'open').sort((a, b) => Number(b.late) - Number(a.late) || a.due_at.localeCompare(b.due_at));
  const fixed = items.filter((i) => i.status === 'fixed');
  const closed = items.filter((i) => i.status === 'closed');
  const mineOpen = open.filter((i) => i.mine);

  if (logger === null) return <PageHeader title="Things noticed" subtitle="Loading…" />;

  if (!logger) return (
    <>
      <PageHeader title="Things noticed" subtitle="Small things the MD noticed in your area. Fix it, say what you did and what changes so it does not happen again." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {!items.length ? <EmptyState title="Nothing for you">When something in your area is noticed, it shows here.</EmptyState> : (
        <div className="space-y-3">{[...open, ...fixed, ...closed].map((i) => <ItemCard key={i.id} i={i} logger={false} people={people} focus={focus === i.id} onDone={async (t) => { say('ok', t); await load(); }} onError={(t) => say('bad', t)} />)}</div>
      )}
    </>
  );

  const patterns = (() => {
    const since = Date.now() - 60 * 86400000;
    const m = new Map<string, { area: string; kind: string; n: number; open: number }>();
    for (const i of items) {
      if (new Date(i.created_at).getTime() < since) continue;
      const k = `${i.area_name || 'No area'}|${i.kind}`;
      const r = m.get(k) || { area: i.area_name || 'No area', kind: i.kind, n: 0, open: 0 };
      r.n += 1; if (i.status === 'open') r.open += 1; m.set(k, r);
    }
    return [...m.values()].filter((r) => r.n >= 2).sort((a, b) => b.n - a.n);
  })();

  return (
    <>
      <PageHeader title="Things noticed" subtitle="Write it down once; it goes to the person who looks after it, with a time to fix it. You see it being handled, what was done and what changes so it does not come back." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-4 grid grid-cols-2 gap-3 md:grid-cols-4">
        <Stat label="Being fixed" value={String(open.length)} />
        <Stat label="Late" value={String(open.filter((i) => i.late).length)} tone={open.some((i) => i.late) ? 'bad' : 'neutral'} />
        <Stat label="Done, to confirm" value={String(fixed.length)} tone={fixed.length ? 'warn' : 'neutral'} />
        <Stat label="Fixed in the last 30 days" value={String(closed.filter((i) => i.closed_at && Date.now() - new Date(i.closed_at).getTime() < 30 * 86400000).length)} tone="ok" />
      </div>

      <AddForm areas={areas.filter((a) => a.active)} people={people} onAdded={async (t) => { say('ok', t); await load(); }} onError={(t) => say('bad', t)} />

      <div className="mb-3 mt-6 flex flex-wrap gap-2">
        {([['open', `Being fixed (${open.length})`], ['fixed', `Done, to confirm (${fixed.length})`], ['closed', 'Confirmed'], ['patterns', `Patterns (${patterns.length})`], ['areas', 'Areas and who looks after them']] as const).map(([k, l]) => (
          <button key={k} onClick={() => setTab(k)} className={`rounded-full border px-3.5 py-1.5 text-sm font-semibold ${tab === k ? 'border-ms-primary bg-ms-primary text-ms-on-primary' : 'border-ms-line bg-ms-surface text-ms-muted hover:text-ms-ink'}`}>{l}</button>
        ))}
      </div>

      {tab === 'open' && (mineOpen.length > 0 && <p className="mb-2 text-sm text-ms-muted">{mineOpen.length} of these are with you.</p>)}
      {(tab === 'open' || tab === 'fixed' || tab === 'closed') && (() => {
        const list = tab === 'open' ? open : tab === 'fixed' ? fixed : closed;
        return list.length ? <div className="space-y-3">{list.map((i) => <ItemCard key={i.id} i={i} logger people={people} focus={focus === i.id} onDone={async (t) => { say('ok', t); await load(); }} onError={(t) => say('bad', t)} />)}</div>
          : <EmptyState title={tab === 'open' ? 'Nothing being fixed' : tab === 'fixed' ? 'Nothing waiting for you' : 'Nothing confirmed yet'}>{tab === 'open' ? 'Everything noticed has been handled.' : ''}</EmptyState>;
      })()}

      {tab === 'patterns' && (
        <Card title="Things that keep coming back (last 60 days)" subtitle="When the same kind of gap shows up again in one area, the fix is a better system there (a checklist, a reminder, a clear owner), not a louder reminder to a person.">
          {patterns.length ? (
            <ul className="space-y-2">{patterns.map((r) => (
              <li key={r.area + r.kind} className="flex items-center justify-between rounded-[10px] bg-ms-surface-2 px-3 py-2.5 text-sm">
                <span><b>{r.area}</b> · {KIND[r.kind] || r.kind}</span>
                <span className="flex items-center gap-2"><Badge tone={r.n >= 3 ? 'bad' : 'warn'}>{r.n} times</Badge>{r.open > 0 && <Badge>{r.open} open</Badge>}</span>
              </li>
            ))}</ul>
          ) : <p className="text-sm text-ms-muted">No repeats. Good sign.</p>}
        </Card>
      )}

      {tab === 'areas' && <Areas areas={areas} people={people} onSaved={async (t) => { say('ok', t); await load(); }} onError={(t) => say('bad', t)} />}
    </>
  );
}

function AddForm({ areas, people, onAdded, onError }: { areas: Area[]; people: Person[]; onAdded: (t: string) => Promise<void>; onError: (t: string) => void }) {
  const blank = { what: '', expected: '', area: '', kind: 'upkeep', urgency: 'today', place: '', by: 'MD', pick: '' };
  const [d, setD] = useState(blank);
  const [owners, setOwners] = useState<string[]>([]);
  const [photo, setPhoto] = useState<File | null>(null);
  const [voice, setVoice] = useState<File | null>(null);
  const [busy, setBusy] = useState(false);
  const cam = useRef<HTMLInputElement>(null);
  const area = areas.find((a) => a.id === d.area);
  const defaultOwner = people.find((p) => p.id === area?.owner_id);
  const targets = owners.length ? owners : defaultOwner ? [defaultOwner.id] : [];
  const name = (id: string) => people.find((p) => p.id === id)?.full_name || '';
  const add = async () => {
    setBusy(true);
    let sent = 0;
    for (const owner of targets) {
      const { data, error } = await supabase.rpc('os_noticed_add', { p: { what: d.what || (voice ? 'Voice note from the MD' : ''), expected: d.expected, area_id: d.area || null, owner_id: owner, kind: d.kind, urgency: d.urgency, place: d.place, noticed_by: d.by } });
      if (error) { onError(rpcError(error)); break; }
      try {
        if (photo) await upload(data as string, photo, false);
        if (voice) await upload(data as string, voice, false);
      } catch (e) { onError(`Sent, but a file did not upload: ${(e as Error).message}`); }
      sent += 1;
    }
    setBusy(false);
    if (!sent) return;
    const who = targets.slice(0, sent).map((id) => name(id).split(' ')[0]).join(', ');
    setD(blank); setOwners([]); setPhoto(null); setVoice(null);
    await onAdded(`Sent to ${who}. Each has their own copy to fix; you will be told as each is done.`);
  };
  return (
    <Card title="Write down something noticed" subtitle="Say it, type it or record it. It goes to the right people straight away, calmly, each with a time to fix it and a tracker you can follow.">
      <div className="grid gap-3 md:grid-cols-2">
        <Field label="What was noticed">
          <div className="flex items-start gap-2">
            <textarea value={d.what} onChange={(e) => setD({ ...d, what: e.target.value })} rows={3} placeholder="e.g. Tissues on the floor of the ground-floor washroom at 11 am"
              className="w-full rounded-[10px] border border-ms-line bg-ms-surface px-3 py-2 text-sm" />
            <VoiceButton onText={(t) => setD((o) => ({ ...o, what: (o.what ? o.what + ' ' : '') + t }))} title="Speak and it is typed" />
          </div>
        </Field>
        <Field label="How it should be (optional)">
          <textarea value={d.expected} onChange={(e) => setD({ ...d, expected: e.target.value })} rows={3} placeholder="e.g. Washrooms checked every 2 hours, bin always there"
            className="w-full rounded-[10px] border border-ms-line bg-ms-surface px-3 py-2 text-sm" />
        </Field>
        <Field label="Area">
          <Select value={d.area} onChange={(e) => setD({ ...d, area: e.target.value })}>
            <option value="">Pick the area…</option>
            {areas.map((a) => <option key={a.id} value={a.id}>{a.name}</option>)}
          </Select>
        </Field>
        <Field label="Send to" hint={owners.length ? 'Each person gets their own copy to fix and is tracked separately.' : defaultOwner ? `${defaultOwner.full_name} looks after this area. Add more people if needed.` : 'Pick one or more people.'}>
          <div className="space-y-2">
            <Select value="" onChange={(e) => { const v = e.target.value; if (v.startsWith('__dep:')) setOwners([...new Set([...owners, ...people.filter((p) => p.department === v.slice(6)).map((p) => p.id)])]); else if (v && !owners.includes(v)) setOwners([...owners, v]); }}>
              <option value="">{owners.length ? 'Add another person…' : defaultOwner ? `${defaultOwner.full_name} (this area) — add people…` : 'Pick a person…'}</option>
              {people.filter((p) => !owners.includes(p.id)).map((p) => <option key={p.id} value={p.id}>{p.full_name}{p.department ? ` · ${p.department}` : ''}</option>)}
              {[...new Set(people.map((p) => p.department).filter(Boolean))].length > 0 && <option disabled>──────────</option>}
              {[...new Set(people.map((p) => p.department).filter(Boolean) as string[])].sort().map((dep) => <option key={dep} value={`__dep:${dep}`} disabled={false}>Everyone in {dep}</option>)}
            </Select>
            {owners.length > 0 && <div className="flex flex-wrap gap-1.5">{owners.map((id) => (
              <span key={id} className="inline-flex items-center gap-1 rounded-full bg-ms-surface-2 px-2.5 py-1 text-xs font-semibold text-ms-ink ring-1 ring-ms-line">
                {name(id)}<button aria-label={`Remove ${name(id)}`} onClick={() => setOwners(owners.filter((o) => o !== id))}><X className="h-3 w-3" /></button></span>
            ))}</div>}
          </div>
        </Field>
        <Field label="What kind of gap">
          <div className="flex flex-wrap gap-1.5">{Object.entries(KIND).map(([k, l]) => (
            <button key={k} type="button" onClick={() => setD({ ...d, kind: k })} className={`rounded-full border px-3 py-1 text-xs font-semibold ${d.kind === k ? 'border-ms-primary bg-ms-primary text-ms-on-primary' : 'border-ms-line text-ms-muted'}`}>{l}</button>
          ))}</div>
        </Field>
        <Field label="How soon">
          <div className="flex flex-wrap gap-1.5">{Object.entries(URGENCY).map(([k, l]) => (
            <button key={k} type="button" onClick={() => setD({ ...d, urgency: k })} className={`rounded-full border px-3 py-1 text-xs font-semibold ${d.urgency === k ? 'border-ms-primary bg-ms-primary text-ms-on-primary' : 'border-ms-line text-ms-muted'}`}>{l}</button>
          ))}</div>
        </Field>
        <Field label="Where exactly (optional)"><Input value={d.place} onChange={(e) => setD({ ...d, place: e.target.value })} placeholder="e.g. Baner showroom, first floor" /></Field>
        <Field label="Noticed by"><Input value={d.by} onChange={(e) => setD({ ...d, by: e.target.value })} /></Field>
      </div>
      <div className="mt-4 flex flex-wrap items-center gap-2">
        <input ref={cam} type="file" accept="image/*" capture="environment" className="hidden" onChange={(e) => setPhoto(e.target.files?.[0] || null)} />
        <Button variant="ghost" onClick={() => cam.current?.click()}><Camera className="h-4 w-4" />{photo ? 'Photo added' : 'Add a photo'}</Button>
        <Recorder value={voice} onChange={setVoice} />
        <div className="flex-1" />
        <Button disabled={busy || (!d.what.trim() && !voice) || !targets.length} onClick={add}>{busy ? <Loader2 className="h-4 w-4 animate-spin" /> : <Send className="h-4 w-4" />}
          {targets.length > 1 ? `Send to ${targets.length} people` : `Send to ${name(targets[0] || '').split(' ')[0] || 'them'}`}</Button>
      </div>
    </Card>
  );
}

function ItemCard({ i, logger, people, focus, onDone, onError }: {
  i: Item; logger: boolean; people: Person[]; focus: boolean; onDone: (t: string) => Promise<void>; onError: (t: string) => void;
}) {
  const urls = useSignedUrls('os-files', [i.photo_path, i.fix_photo_path, i.voice_path]);
  const [x, setX] = useState<Record<string, string>>({});
  const [fixPhoto, setFixPhoto] = useState<File | null>(null);
  const [busy, setBusy] = useState(false);
  const [events, setEvents] = useState<Ev[] | null>(null);
  const cam = useRef<HTMLInputElement>(null);
  const needPrevent = i.kind === 'communication' || i.kind === 'process';
  const [selfFix, setSelfFix] = useState(false);
  const canFix = i.status === 'open' && (i.mine || selfFix);
  const run = async (fn: () => PromiseLike<{ error: { message: string } | null }>, ok: string) => {
    setBusy(true);
    const { error } = await fn();
    setBusy(false);
    if (error) onError(rpcError(error)); else await onDone(ok);
  };
  const fix = async () => {
    setBusy(true);
    try { if (fixPhoto) await upload(i.id, fixPhoto, true); } catch (e) { setBusy(false); onError((e as Error).message); return; }
    const { error } = await supabase.rpc('os_noticed_fix', { p_id: i.id, p_fix: x.fix || '', p_prevent: x.prevent || null });
    setBusy(false);
    if (error) onError(rpcError(error)); else await onDone('Thank you. Marked done; the MD side is told.');
  };
  const due = dueText(i);
  return (
    <Card className={`${focus ? 'ring-2 ring-ms-accent' : ''} ${i.late ? 'border-ms-bad/40' : ''}`}>
      <div id={`n-${i.id}`} className="flex flex-col gap-4 md:flex-row">
        {(urls[i.photo_path || ''] || urls[i.fix_photo_path || '']) && (
          <div className="flex shrink-0 gap-2 md:w-56 md:flex-col">
            {i.photo_path && urls[i.photo_path] && <figure><img src={urls[i.photo_path]} alt="" className="h-28 w-28 rounded-[10px] object-cover md:h-40 md:w-56" /><figcaption className="text-[11px] text-ms-muted">Seen</figcaption></figure>}
            {i.fix_photo_path && urls[i.fix_photo_path] && <figure><img src={urls[i.fix_photo_path]} alt="" className="h-28 w-28 rounded-[10px] object-cover md:h-40 md:w-56" /><figcaption className="text-[11px] text-ms-muted">After</figcaption></figure>}
          </div>
        )}
        <div className="min-w-0 flex-1">
          <div className="mb-1 flex flex-wrap items-center gap-1.5">
            <span className="font-mono text-xs text-ms-muted">#{i.no}</span>
            <Badge>{KIND[i.kind] || i.kind}</Badge>
            {i.area_name && <Badge>{i.area_name}</Badge>}
            {i.status === 'open' && (i.late ? <Badge tone="bad"><AlertTriangle className="h-3 w-3" />{due}</Badge> : <Badge tone="warn"><Clock className="h-3 w-3" />{due}</Badge>)}
            {i.status === 'fixed' && <Badge tone="warn">Done, to confirm</Badge>}
            {i.status === 'closed' && <Badge tone="ok">Confirmed</Badge>}
            {i.reopened > 0 && <Badge tone="bad">Sent back {i.reopened}×</Badge>}
            {logger && i.earlier_same_60d >= 1 && <Badge tone="bad">{i.earlier_same_60d + 1}{['', '', 'nd', 'rd'][i.earlier_same_60d + 1] || 'th'} time here in 60 days</Badge>}
          </div>
          <p className="text-[15px] font-semibold text-ms-ink">{i.what}</p>
          {i.expected && <p className="mt-0.5 text-sm text-ms-muted">Should be: {i.expected}</p>}
          {i.voice_path && urls[i.voice_path] && <div className="mt-2 flex items-center gap-2"><Mic className="h-4 w-4 text-ms-accent" /><audio controls src={urls[i.voice_path]} className="h-9 max-w-full" /></div>}
          <p className="mt-1 text-xs text-ms-muted">
            Noticed by {i.noticed_by}{i.logged_by_name ? ` · written by ${i.logged_by_name}` : ''} · {when(i.created_at)}{i.place ? ` · ${i.place}` : ''} · with <b className="text-ms-ink">{i.owner_name || 'nobody'}</b>
          </p>
          {i.fix_note && (
            <div className="mt-2 rounded-[10px] bg-ms-ok-soft p-2.5 text-sm">
              <p><b>Done:</b> {i.fix_note}</p>
              {i.prevent_note && <p className="mt-1"><b>So it does not happen again:</b> {i.prevent_note}</p>}
              <p className="mt-1 text-xs text-ms-muted">{i.fixed_by_name} · {i.fixed_at && when(i.fixed_at)}</p>
            </div>
          )}

          {canFix && (
            <div className="mt-3 space-y-2 rounded-[10px] border border-ms-line p-3">
              <Field label="What was done"><Input value={x.fix || ''} onChange={(e) => setX({ ...x, fix: e.target.value })} placeholder="e.g. Cleaned; housekeeping now checks every 2 hours" /></Field>
              <Field label={needPrevent ? 'What changes so it does not happen again' : 'What changes so it does not happen again (optional)'}>
                <Input value={x.prevent || ''} onChange={(e) => setX({ ...x, prevent: e.target.value })} placeholder="e.g. Call-back reminder set for every enquiry" />
              </Field>
              <div className="flex flex-wrap items-center gap-2">
                <input ref={cam} type="file" accept="image/*" capture="environment" className="hidden" onChange={(e) => setFixPhoto(e.target.files?.[0] || null)} />
                <Button size="sm" variant="ghost" onClick={() => cam.current?.click()}><Camera className="h-4 w-4" />{fixPhoto ? 'After photo added' : 'After photo'}</Button>
                <Button size="sm" disabled={busy || !x.fix?.trim() || (needPrevent && !x.prevent?.trim())} onClick={fix}><Check className="h-4 w-4" />Mark done</Button>
                <div className="flex-1" />
                <Select className="w-48" value={x.passTo || ''} onChange={(e) => setX({ ...x, passTo: e.target.value })}>
                  <option value="">Not mine? Pass to…</option>
                  {people.filter((p) => p.id !== i.owner_id).map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}
                </Select>
                {x.passTo && <>
                  <Input className="w-48" placeholder="Why them?" value={x.why || ''} onChange={(e) => setX({ ...x, why: e.target.value })} />
                  <Button size="sm" variant="ghost" disabled={busy || !x.why?.trim()} onClick={() => run(() => supabase.rpc('os_noticed_pass', { p_id: i.id, p_owner: x.passTo, p_note: x.why }), 'Passed on.')}>Pass</Button>
                </>}
              </div>
            </div>
          )}

          {logger && !i.mine && !selfFix && i.status === 'open' && (
            <button className="mt-2 text-xs font-semibold text-ms-muted hover:text-ms-ink" onClick={() => setSelfFix(true)}>Mark done or pass on for them…</button>
          )}
          {logger && i.status === 'fixed' && (
            <div className="mt-3 flex flex-wrap items-end gap-2">
              <Button size="sm" disabled={busy} onClick={() => run(() => supabase.rpc('os_noticed_close', { p_id: i.id, p_ok: true, p_note: null }), 'Confirmed. Thank you to the team.')}><Check className="h-4 w-4" />Confirm it is fine</Button>
              <div className="min-w-[14rem] flex-1"><Input placeholder="Not right yet? Say what is still missing" value={x.back || ''} onChange={(e) => setX({ ...x, back: e.target.value })} /></div>
              <Button size="sm" variant="ghost" disabled={busy || !x.back?.trim()} onClick={() => run(() => supabase.rpc('os_noticed_close', { p_id: i.id, p_ok: false, p_note: x.back }), 'Sent back with your note.')}><RotateCcw className="h-4 w-4" />Send back</Button>
            </div>
          )}

          <div className="mt-2">
            {events === null
              ? <button className="text-xs font-semibold text-ms-muted hover:text-ms-ink" onClick={() => supabase.from('noticed_event_list').select('*').eq('item_id', i.id).order('at').then(({ data }) => setEvents((data as Ev[]) || []))}>Show what happened</button>
              : <ul className="space-y-0.5 text-xs text-ms-muted">{events.map((e) => <li key={e.id}>{when(e.at)} · {EV[e.kind] || e.kind}{e.by_name ? ` by ${e.by_name}` : ''}{e.note ? `: ${e.note}` : ''}</li>)}</ul>}
          </div>
        </div>
      </div>
    </Card>
  );
}

function Areas({ areas, people, onSaved, onError }: { areas: Area[]; people: Person[]; onSaved: (t: string) => Promise<void>; onError: (t: string) => void }) {
  const [edit, setEdit] = useState<Record<string, string>>({});
  const [name, setName] = useState('');
  const save = async (p: Record<string, unknown>, ok: string) => {
    const { error } = await supabase.rpc('os_noticed_area_save', { p });
    if (error) onError(rpcError(error)); else await onSaved(ok);
  };
  const sorted = useMemo(() => [...areas].sort((a, b) => a.sort - b.sort), [areas]);
  return (
    <Card title="Areas and who looks after them" subtitle="New notes for an area go to its person unless you pick someone else.">
      <ul className="divide-y divide-ms-line/70">
        {sorted.map((a) => (
          <li key={a.id} className="flex flex-wrap items-center gap-2 py-2.5">
            <span className={`min-w-[14rem] flex-1 text-sm font-semibold ${a.active ? 'text-ms-ink' : 'text-ms-muted line-through'}`}>{a.name}</span>
            <Select className="w-64" value={edit[a.id] ?? a.owner_id ?? ''} onChange={(e) => setEdit({ ...edit, [a.id]: e.target.value })}>
              <option value="">No one yet</option>
              {people.map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}
            </Select>
            <Button size="sm" variant="ghost" disabled={edit[a.id] === undefined || edit[a.id] === (a.owner_id ?? '')}
              onClick={() => save({ id: a.id, name: a.name, owner_id: edit[a.id] || null }, `${a.name}: saved.`)}>Save</Button>
            <Button size="sm" variant="ghost" onClick={() => save({ id: a.id, name: a.name, owner_id: a.owner_id, active: !a.active }, a.active ? 'Area hidden.' : 'Area back.')}>{a.active ? 'Hide' : 'Show'}</Button>
          </li>
        ))}
      </ul>
      <div className="mt-3 flex gap-2"><Input placeholder="A new area, e.g. Kolhapur showroom" value={name} onChange={(e) => setName(e.target.value)} />
        <Button variant="ghost" disabled={!name.trim()} onClick={() => save({ name }, 'Area added.').then(() => setName(''))}><Settings2 className="h-4 w-4" />Add</Button></div>
    </Card>
  );
}

/** Record a voice note in the browser (phone or laptop). Gives back an audio file; nothing is sent until Send. */
function Recorder({ value, onChange }: { value: File | null; onChange: (f: File | null) => void }) {
  const [rec, setRec] = useState<MediaRecorder | null>(null);
  const [secs, setSecs] = useState(0);
  const [err, setErr] = useState('');
  const url = useMemo(() => (value ? URL.createObjectURL(value) : null), [value]);
  useEffect(() => { if (!rec) return; const t = setInterval(() => setSecs((x) => x + 1), 1000); return () => clearInterval(t); }, [rec]);
  const start = async () => {
    setErr('');
    try {
      const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
      const type = ['audio/webm', 'audio/mp4', 'audio/ogg'].find((t) => MediaRecorder.isTypeSupported(t)) || '';
      const r = new MediaRecorder(stream, type ? { mimeType: type } : undefined);
      const chunks: Blob[] = [];
      r.ondataavailable = (e) => { if (e.data.size) chunks.push(e.data); };
      r.onstop = () => {
        stream.getTracks().forEach((t) => t.stop());
        const mime = r.mimeType || type || 'audio/webm';
        const ext = mime.includes('mp4') ? 'm4a' : mime.includes('ogg') ? 'ogg' : 'webm';
        onChange(new File([new Blob(chunks, { type: mime })], `voice.${ext}`, { type: mime.split(';')[0] }));
        setRec(null);
      };
      r.start(); setSecs(0); setRec(r);
    } catch { setErr('The microphone is not allowed on this device. Allow it in the browser settings.'); }
  };
  if (rec) return <Button variant="danger" onClick={() => rec.stop()}><Square className="h-4 w-4" />Stop · {Math.floor(secs / 60)}:{String(secs % 60).padStart(2, '0')}</Button>;
  if (value && url) return (
    <span className="flex items-center gap-2"><audio controls src={url} className="h-9 max-w-[16rem]" />
      <Button size="sm" variant="ghost" onClick={() => onChange(null)} aria-label="Remove the voice note"><X className="h-4 w-4" /></Button></span>
  );
  return <span className="flex items-center gap-2"><Button variant="ghost" onClick={start}><Mic className="h-4 w-4" />Record a voice note</Button>{err && <span className="text-xs text-ms-bad">{err}</span>}</span>;
}
