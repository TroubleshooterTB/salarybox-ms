'use client';

// Tablets and badges: each work-centre tablet opens with its own secret link; each worker scans their own badge.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { Qr } from '@/components/os/Qr';
import { LANG, type FloorWorker, type Kiosk } from '@/lib/floor';

type Centre = { id: string; name: string; default_mode: string; plant_id: string | null };
type Plant = { id: string; code: string; name: string };
type Draft = { id?: string; name: string; plant_id: string; work_centre_ids: string[]; lang: string; is_active: boolean };

export default function TabletsPage() {
  const [kiosks, setKiosks] = useState<Kiosk[]>([]);
  const [centres, setCentres] = useState<Centre[]>([]);
  const [plants, setPlants] = useState<Plant[]>([]);
  const [draft, setDraft] = useState<Draft | null>(null);
  const [link, setLink] = useState<{ name: string; url: string } | null>(null);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [canEdit, setCanEdit] = useState(false);

  const load = useCallback(async () => {
    const { data } = await supabase.from('production_kiosk_list').select('*').order('name');
    setKiosks((data as Kiosk[]) || []);
    const { data: a } = await supabase.rpc('os_floor_approver'); setCanEdit(!!a);
  }, []);
  useEffect(() => {
    load();
    supabase.from('work_centre_list').select('id, name, default_mode, plant_id').order('sort').then(({ data }) => setCentres(((data as Centre[]) || []).filter((c) => c.default_mode === 'in_house')));
    supabase.from('plants').select('id, code, name').order('code').then(({ data }) => setPlants((data as Plant[]) || []));
  }, [load]);

  const save = async () => {
    if (!draft) return;
    const { error } = await supabase.rpc('os_kiosk_save', { p: draft });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) });
    else { setMsg({ tone: 'ok', text: 'Tablet saved.' }); setDraft(null); load(); }
  };
  const makeLink = async (k: Kiosk) => {
    if (k.has_link && !window.confirm(`Make a new link for ${k.name}? The old link stops working.`)) return;
    const { data, error } = await supabase.rpc('os_kiosk_link', { p_id: k.id });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) });
    else { setLink({ name: k.name, url: `${window.location.origin}/k/${data}` }); load(); }
  };

  return (
    <>
      <PageHeader title="Tablets and badges" subtitle="Set up the shared tablet at each work centre, and give every worker a badge to scan." />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {link && (
        <Card title={`Link for ${link.name}`} className="mb-4" actions={<Button size="sm" variant="ghost" onClick={() => setLink(null)}>Done</Button>}>
          <div className="flex flex-wrap items-center gap-6">
            <Qr value={link.url} size={150} />
            <div className="min-w-0 flex-1 space-y-2">
              <p className="text-sm">Open this link on the tablet (scan the code with its camera), then add it to the home screen. <b>It is shown only once.</b></p>
              <code className="block break-all rounded-ms bg-ms-bg p-2 text-xs">{link.url}</code>
              <Button size="sm" onClick={() => navigator.clipboard?.writeText(link.url)}>Copy link</Button>
            </div>
          </div>
        </Card>
      )}
      <div className="grid gap-4 lg:grid-cols-2">
        <Card title="Tablets" actions={canEdit && !draft ? <Button size="sm" onClick={() => setDraft({ name: '', plant_id: plants[0]?.id || '', work_centre_ids: [], lang: 'hi', is_active: true })}>Add tablet</Button> : undefined}>
          {draft && (
            <div className="mb-4 space-y-3 rounded-ms border border-ms-line p-3">
              <div className="grid gap-3 sm:grid-cols-3">
                <Field label="Name"><Input value={draft.name} onChange={(e) => setDraft({ ...draft, name: e.target.value })} placeholder="e.g. Welding bay tablet" /></Field>
                <Field label="Plant"><Select value={draft.plant_id} onChange={(e) => setDraft({ ...draft, plant_id: e.target.value })}>
                  {plants.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}</Select></Field>
                <Field label="Language"><Select value={draft.lang} onChange={(e) => setDraft({ ...draft, lang: e.target.value })}>
                  {Object.entries(LANG).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</Select></Field>
              </div>
              <Field label="Work centres it shows">
                <div className="flex flex-wrap gap-1">
                  {centres.map((c) => {
                    const on = draft.work_centre_ids.includes(c.id);
                    return <Button key={c.id} size="sm" variant={on ? 'primary' : 'ghost'} onClick={() => setDraft({ ...draft, work_centre_ids: on ? draft.work_centre_ids.filter((x) => x !== c.id) : [...draft.work_centre_ids, c.id] })}>{c.name}</Button>;
                  })}
                </div>
              </Field>
              {draft.id && <label className="flex items-center gap-2 text-sm"><Toggle checked={draft.is_active} onChange={(v: boolean) => setDraft({ ...draft, is_active: v })} /> In use</label>}
              <div className="flex gap-2"><Button size="sm" onClick={save}>Save</Button><Button size="sm" variant="ghost" onClick={() => setDraft(null)}>Cancel</Button></div>
            </div>
          )}
          {kiosks.length === 0 ? <p className="text-sm text-ms-muted">No tablets yet.</p> : (
            <ul className="divide-y divide-ms-line">
              {kiosks.map((k) => (
                <li key={k.id} className="py-3">
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <div className="min-w-0">
                      <div className="font-semibold">{k.name} {!k.is_active && <Badge>Not in use</Badge>}</div>
                      <div className="text-xs text-ms-muted">{k.plant_name || '—'} · {k.work_centre_names || '—'} · {LANG[k.lang]}</div>
                      <div className="text-xs text-ms-muted">{k.has_link ? (k.last_seen_at ? `Last used ${when(k.last_seen_at)}` : 'Link made, not opened yet') : 'No link yet'}</div>
                    </div>
                    {canEdit && <div className="flex gap-1">
                      <Button size="sm" variant="ghost" onClick={() => setDraft({ id: k.id, name: k.name, plant_id: k.plant_id || '', work_centre_ids: k.work_centre_ids, lang: k.lang, is_active: k.is_active })}>Change</Button>
                      {k.is_active && <Button size="sm" onClick={() => makeLink(k)}>{k.has_link ? 'New link' : 'Make link'}</Button>}
                    </div>}
                  </div>
                </li>
              ))}
            </ul>
          )}
        </Card>
        <Badges onMsg={setMsg} />
      </div>
    </>
  );
}

function Badges({ onMsg }: { onMsg: (m: { tone: 'ok' | 'bad'; text: string }) => void }) {
  const [q, setQ] = useState('');
  const [people, setPeople] = useState<FloorWorker[]>([]);
  const [pick, setPick] = useState<string[]>([]);
  const load = useCallback(async (s: string) => {
    const { data } = await supabase.rpc('os_floor_workers', { p_q: s });
    setPeople((data as FloorWorker[]) || []);
  }, []);
  useEffect(() => { const t = setTimeout(() => load(q), 250); return () => clearTimeout(t); }, [q, load]);

  const issue = async (w: FloorWorker) => {
    if (w.has_badge && !window.confirm(`Give ${w.full_name} a new badge? The old badge stops working.`)) return;
    const { error } = await supabase.rpc('os_badge_issue', { p_worker: w.id });
    if (error) onMsg({ tone: 'bad', text: rpcError(error) }); else { onMsg({ tone: 'ok', text: `Badge ready for ${w.full_name}. Print it below.` }); setPick((p) => [...new Set([...p, w.id])]); load(q); }
  };
  const stop = async (w: FloorWorker) => {
    if (!window.confirm(`Stop ${w.full_name}'s badge?`)) return;
    const { error } = await supabase.rpc('os_badge_stop', { p_worker: w.id });
    if (error) onMsg({ tone: 'bad', text: rpcError(error) }); else load(q);
  };
  const withBadge = people.filter((p) => p.has_badge);
  return (
    <Card title="Badges" actions={pick.length > 0 ? <Link href={`/production/tablets/badges?ids=${pick.join(',')}`}><Button size="sm">Print {pick.length} badge(s)</Button></Link> : undefined}>
      <div className="space-y-3">
        <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search by name, employee number or department" />
        <p className="text-xs text-ms-muted">{withBadge.length} of {people.length} people shown have a badge. Tick people to print their badges on A4 sticker sheets.</p>
        <ul className="max-h-[32rem] divide-y divide-ms-line overflow-auto">
          {people.map((w) => (
            <li key={w.id} className="flex items-center justify-between gap-2 py-2">
              <label className="flex min-w-0 items-center gap-2">
                <input type="checkbox" disabled={!w.has_badge} checked={pick.includes(w.id)} onChange={(e) => setPick(e.target.checked ? [...pick, w.id] : pick.filter((x) => x !== w.id))} />
                <span className="min-w-0">
                  <span className="block truncate font-semibold">{w.full_name}</span>
                  <span className="block truncate text-xs text-ms-muted">{[w.employee_id, w.job_title || w.department, w.branch].filter(Boolean).join(' · ')}</span>
                </span>
              </label>
              <div className="flex shrink-0 items-center gap-1">
                {w.has_badge ? <Badge tone="ok">Has badge</Badge> : null}
                <Button size="sm" variant="ghost" onClick={() => issue(w)}>{w.has_badge ? 'New badge' : 'Give badge'}</Button>
                {w.has_badge && <Button size="sm" variant="ghost" onClick={() => stop(w)}>Stop</Button>}
              </div>
            </li>
          ))}
        </ul>
      </div>
    </Card>
  );
}
