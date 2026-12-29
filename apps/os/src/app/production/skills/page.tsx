'use client';

// Skills: which work centres each worker can work in, and how well. Supervisors suggest a level; HR or the GM approve it.
// Each worker has one home work centre, where they are counted in the daily plan. Also the standard minutes per piece.
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { rpcError, when } from '@/lib/sales';
import { LEVEL, LEVEL_TONE, type CentreTime, type Level, type Skill } from '@/lib/plan';

type Centre = { id: string; name: string; mode: string; sort: number };
type Worker = { id: string; full_name: string; department: string | null };
type Category = { id: string; name: string };

export default function SkillsPage() {
  const [skills, setSkills] = useState<Skill[]>([]);
  const [centres, setCentres] = useState<Centre[]>([]);
  const [workers, setWorkers] = useState<Worker[]>([]);
  const [tab, setTab] = useState<'people' | 'approve' | 'times'>('people');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [form, setForm] = useState({ worker: '', centre: '', level: 'skilled' as Level | 'none', home: false, note: '' });

  const load = useCallback(async () => {
    const { data } = await allPages(() => supabase.from('worker_skill_list').select('*').order('full_name').order('id'));
    setSkills((data as Skill[]) || []);
  }, []);
  useEffect(() => {
    load();
    supabase.from('work_centre_list').select('id, name, mode:default_mode, sort').order('sort')
      .then(({ data }) => setCentres(((data as Centre[]) || []).filter((c) => c.mode === 'in_house')));
    supabase.rpc('os_floor_workers', { p_q: '' }).then(({ data }) => setWorkers((data as Worker[]) || []));
  }, [load]);

  const canApprove = skills[0]?.can_approve ?? false;
  const pending = skills.filter((s) => s.proposed_level);
  const people = useMemo(() => {
    const m = new Map<string, { id: string; name: string; dept: string | null; rows: Skill[] }>();
    for (const s of skills) {
      if (!s.level) continue;
      const p = m.get(s.profile_id) || { id: s.profile_id, name: s.full_name, dept: s.department, rows: [] };
      p.rows.push(s); m.set(s.profile_id, p);
    }
    return [...m.values()];
  }, [skills]);

  const propose = async () => {
    const { error } = await supabase.rpc('os_skill_propose', { p_worker: form.worker, p_centre: form.centre, p_level: form.level, p_home: form.home, p_note: form.note });
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: canApprove ? 'Saved.' : 'Sent to HR to approve.' });
    setForm({ ...form, note: '' }); load();
  };
  const decide = async (id: string, approve: boolean) => {
    const note = approve ? null : window.prompt('Why not?') || '';
    const { error } = await supabase.rpc('os_skill_decide', { p_id: id, p_approve: approve, p_note: note });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: approve ? 'Approved.' : 'Declined.' }); load(); }
  };

  return (
    <>
      <PageHeader title="Skills" subtitle="Who can work in which work centre, and how well. The daily plan counts people in their home work centre; learners count as half." />
      <div className="mb-4 flex flex-wrap gap-1">
        <Button size="sm" variant={tab === 'people' ? 'primary' : 'ghost'} onClick={() => setTab('people')}>People</Button>
        <Button size="sm" variant={tab === 'approve' ? 'primary' : 'ghost'} onClick={() => setTab('approve')}>Waiting for approval{pending.length ? ` (${pending.length})` : ''}</Button>
        <Button size="sm" variant={tab === 'times' ? 'primary' : 'ghost'} onClick={() => setTab('times')}>Minutes per piece</Button>
      </div>
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}

      {tab === 'people' && (
        <div className="grid gap-4 lg:grid-cols-[1fr_320px]">
          <div>
            {people.length === 0 ? <Card><p className="text-sm text-ms-muted">No skills recorded yet. Add the first one on the right.</p></Card> : (
              <Table head={['Person', ...centres.map((c) => c.name)]}>
                {people.map((p) => (
                  <tr key={p.id} className="border-t border-ms-line">
                    <td className="px-3 py-2"><div className="font-medium">{p.name}</div><div className="text-xs text-ms-muted">{p.dept || ''}</div></td>
                    {centres.map((c) => {
                      const s = p.rows.find((r) => r.work_centre_id === c.id);
                      return (
                        <td key={c.id} className="px-3 py-2">
                          {s?.level ? <span className="flex items-center gap-1"><Badge tone={LEVEL_TONE[s.level]}>{LEVEL[s.level]}</Badge>{s.is_home && <span title="Home work centre">🏠</span>}</span> : <span className="text-ms-muted">—</span>}
                        </td>
                      );
                    })}
                  </tr>
                ))}
              </Table>
            )}
            <p className="mt-2 text-xs text-ms-muted">🏠 = home work centre (counted there in the daily plan). The tablet warns when someone starts work where they have no skill.</p>
          </div>
          <Card title={canApprove ? 'Set a skill' : 'Suggest a skill'}>
            <div className="space-y-3">
              <Field label="Person"><Select value={form.worker} onChange={(e) => setForm({ ...form, worker: e.target.value })}>
                <option value="">Pick…</option>{workers.map((w) => <option key={w.id} value={w.id}>{w.full_name}{w.department ? ` · ${w.department}` : ''}</option>)}</Select></Field>
              <Field label="Work centre"><Select value={form.centre} onChange={(e) => setForm({ ...form, centre: e.target.value })}>
                <option value="">Pick…</option>{centres.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</Select></Field>
              <Field label="Level"><Select value={form.level} onChange={(e) => setForm({ ...form, level: e.target.value as Level | 'none' })}>
                {(['trainee', 'skilled', 'expert', 'none'] as const).map((l) => <option key={l} value={l}>{LEVEL[l]}</option>)}</Select></Field>
              <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={form.home} onChange={(e) => setForm({ ...form, home: e.target.checked })} /> This is their home work centre</label>
              <Field label="Note (optional)"><Input value={form.note} onChange={(e) => setForm({ ...form, note: e.target.value })} placeholder="e.g. Welds frames without help now" /></Field>
              <Button size="sm" disabled={!form.worker || !form.centre} onClick={propose}>{canApprove ? 'Save' : 'Send to HR'}</Button>
            </div>
          </Card>
        </div>
      )}

      {tab === 'approve' && (
        pending.length === 0 ? <Card><p className="text-sm text-ms-muted">Nothing waiting.</p></Card> : (
          <div className="space-y-3">
            {pending.map((s) => (
              <Card key={s.id}>
                <div className="flex flex-wrap items-start justify-between gap-3">
                  <div>
                    <div className="font-semibold">{s.full_name} · {s.work_centre_name}</div>
                    <div className="text-sm">
                      {s.level ? `${LEVEL[s.level]} → ` : ''}<b>{LEVEL[s.proposed_level!]}</b>{s.proposed_home ? ' · home work centre' : ''}
                    </div>
                    <div className="text-xs text-ms-muted">Suggested by {s.proposed_by_name || '—'} · {s.proposed_at ? when(s.proposed_at) : ''}{s.proposal_note ? ` · ${s.proposal_note}` : ''}</div>
                  </div>
                  {s.can_approve && (
                    <div className="flex gap-1">
                      <Button size="sm" onClick={() => decide(s.id, true)}>Approve</Button>
                      <Button size="sm" variant="ghost" onClick={() => decide(s.id, false)}>Decline</Button>
                    </div>
                  )}
                </div>
              </Card>
            ))}
          </div>
        )
      )}

      {tab === 'times' && <Times onMsg={setMsg} />}
    </>
  );
}

function Times({ onMsg }: { onMsg: (m: { tone: 'ok' | 'bad'; text: string }) => void }) {
  const [rows, setRows] = useState<CentreTime[]>([]);
  const [cats, setCats] = useState<Category[]>([]);
  const [add, setAdd] = useState({ centre: '', category: '', minutes: '' });
  const load = useCallback(async () => {
    const { data } = await supabase.from('work_centre_time_list').select('*').order('sort');
    setRows((data as CentreTime[]) || []);
  }, []);
  useEffect(() => { load(); supabase.from('product_categories').select('id,name').order('name').then(({ data }) => setCats((data as Category[]) || [])); }, [load]);
  const canEdit = rows[0]?.can_edit ?? false;
  const centres = [...new Map(rows.map((r) => [r.work_centre_id, r.work_centre_name])).entries()];

  const save = async (centre: string, category: string | null, minutes: string) => {
    const { error } = await supabase.rpc('os_centre_time_save', { p_centre: centre, p_category: category || null, p_minutes: minutes === '' ? null : Number(minutes), p_note: null });
    if (error) onMsg({ tone: 'bad', text: rpcError(error) }); else { onMsg({ tone: 'ok', text: 'Saved. The next plan uses it.' }); load(); }
  };

  return (
    <>
      <Card>
        <p className="mb-3 text-sm text-ms-muted">How long one piece takes in each work centre. The plan uses, in order: the time for that product type, the time for the work centre, the average from the last 90 days of work, or 2 hours.</p>
        <Table head={['Work centre', 'Product type', 'Minutes per piece', 'Last 90 days', '']}>
          {rows.map((r) => (
            <tr key={`${r.work_centre_id}-${r.id ?? 'none'}`} className="border-t border-ms-line">
              <td className="px-3 py-2">{r.work_centre_name}</td>
              <td className="px-3 py-2">{r.id ? (r.category_name || 'All') : <span className="text-ms-muted">Not set</span>}</td>
              <td className="px-3 py-2">{r.minutes_per_piece ?? '—'}</td>
              <td className="px-3 py-2 text-ms-muted">{r.actual_minutes != null ? `${r.actual_minutes} min` : '—'}</td>
              <td className="px-3 py-2 text-right">{canEdit && r.id && <Button size="sm" variant="ghost" onClick={() => save(r.work_centre_id, r.category_id, '')}>Remove</Button>}</td>
            </tr>
          ))}
        </Table>
      </Card>
      {canEdit && (
        <Card title="Set a time" className="mt-4">
          <div className="grid gap-3 sm:grid-cols-4">
            <Field label="Work centre"><Select value={add.centre} onChange={(e) => setAdd({ ...add, centre: e.target.value })}>
              <option value="">Pick…</option>{centres.map(([id, name]) => <option key={id} value={id}>{name}</option>)}</Select></Field>
            <Field label="Product type" hint="Empty = all"><Select value={add.category} onChange={(e) => setAdd({ ...add, category: e.target.value })}>
              <option value="">All</option>{cats.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</Select></Field>
            <Field label="Minutes per piece"><Input type="number" min="1" value={add.minutes} onChange={(e) => setAdd({ ...add, minutes: e.target.value })} /></Field>
            <div className="flex items-end"><Button size="sm" disabled={!add.centre || !add.minutes} onClick={() => save(add.centre, add.category, add.minutes)}>Save</Button></div>
          </div>
        </Card>
      )}
    </>
  );
}
