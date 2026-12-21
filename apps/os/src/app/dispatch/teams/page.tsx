'use client';

// Installation teams: our own fitters and outside contractors. Logistics keeps the list; jobs are planned on these teams.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import type { Team } from '@/lib/install';

interface Person { id: string; full_name: string; role_name: string }
interface Draft { id: string | null; name: string; kind: 'own' | 'contractor'; lead_id: string; member_ids: string[]; phone: string; area: string; is_active: boolean }
const blank: Draft = { id: null, name: '', kind: 'own', lead_id: '', member_ids: [], phone: '', area: '', is_active: true };

export default function Teams() {
  const [teams, setTeams] = useState<Team[]>([]);
  const [people, setPeople] = useState<Person[]>([]);
  const [d, setD] = useState<Draft | null>(null);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const [loaded, setLoaded] = useState(false);

  const load = useCallback(async () => {
    const [a, b] = await Promise.all([
      supabase.from('install_team_list').select('*').order('is_active', { ascending: false }).order('name'),
      supabase.from('install_people_list').select('*').order('full_name'),
    ]);
    setTeams((a.data as Team[]) || []); setPeople((b.data as Person[]) || []); setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const canEdit = teams.some((t) => t.can_edit) || people.length > 0;
  const edit = (t: Team) => setD({ id: t.id, name: t.name, kind: t.kind, lead_id: t.lead_id || '', member_ids: t.member_ids || [],
    phone: t.phone || '', area: t.area || '', is_active: t.is_active });

  const save = async () => {
    if (!d) return;
    setBusy(true); setMsg(null);
    const { id, ...p } = d;
    const { error } = await supabase.rpc('os_install_team_save', { p_id: id, p });
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: 'Team saved.' }); setD(null); load();
  };
  // People who can be picked, plus anyone already on the team who is not in that list (so saving never drops them).
  const team = d?.id ? teams.find((t) => t.id === d.id) : null;
  const choices = [...people, ...(team?.members || []).filter((m) => !people.some((p) => p.id === m.id))
    .map((m) => ({ id: m.id, full_name: m.name, role_name: '' }))];
  const toggle = (pid: string) => d && setD({ ...d, member_ids: d.member_ids.includes(pid) ? d.member_ids.filter((x) => x !== pid) : [...d.member_ids, pid] });

  return (
    <>
      <PageHeader title="Installation teams" subtitle="Our own fitters and outside contractors who install at customer sites."
        actions={canEdit && !d ? <Button size="sm" onClick={() => setD({ ...blank })}>Add a team</Button> : undefined} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}

      {d && (
        <Card title={d.id ? 'Edit team' : 'New team'} className="mb-4">
          <div className="grid gap-3 md:grid-cols-2">
            <Field label="Team name"><Input value={d.name} onChange={(e) => setD({ ...d, name: e.target.value })} placeholder="e.g. Team Ravi" /></Field>
            <Field label="Kind"><Select value={d.kind} onChange={(e) => setD({ ...d, kind: e.target.value as Draft['kind'] })}>
              <option value="own">Our own team</option><option value="contractor">Outside contractor</option>
            </Select></Field>
            <Field label={d.kind === 'contractor' ? "Contractor's phone (for the job link)" : 'Phone (optional)'}>
              <Input value={d.phone} onChange={(e) => setD({ ...d, phone: e.target.value })} placeholder="+91 …" /></Field>
            <Field label="Area they cover (optional)"><Input value={d.area} onChange={(e) => setD({ ...d, area: e.target.value })} placeholder="e.g. Pune west, Goa" /></Field>
            {d.kind === 'own' && (
              <Field label="Team lead"><Select value={d.lead_id} onChange={(e) => setD({ ...d, lead_id: e.target.value })}>
                <option value="">No lead</option>
                {people.map((p) => <option key={p.id} value={p.id}>{p.full_name} · {p.role_name}</option>)}
              </Select></Field>
            )}
            <Field label="Active"><Select value={d.is_active ? 'yes' : 'no'} onChange={(e) => setD({ ...d, is_active: e.target.value === 'yes' })}>
              <option value="yes">Active: can be given jobs</option><option value="no">Not active</option>
            </Select></Field>
          </div>
          {d.kind === 'own' && (
            <div className="mt-3">
              <div className="mb-1 text-sm font-medium">Members (they see this team's jobs on their phone)</div>
              <div className="flex flex-wrap gap-2">
                {choices.map((p) => (
                  <label key={p.id} className={`flex cursor-pointer items-center gap-2 rounded border px-2 py-1 text-sm ${d.member_ids.includes(p.id) ? 'border-[var(--ms-accent)]' : 'border-ms-line'}`}>
                    <input type="checkbox" checked={d.member_ids.includes(p.id)} onChange={() => toggle(p.id)} />{p.full_name}
                  </label>
                ))}
                {people.length === 0 && <span className="text-sm text-ms-muted">No installers found. Give people the installer role first.</span>}
              </div>
            </div>
          )}
          <div className="mt-4 flex gap-2">
            <Button disabled={busy || !d.name.trim()} onClick={save}>Save team</Button>
            <Button variant="ghost" onClick={() => setD(null)}>Close</Button>
          </div>
        </Card>
      )}

      <Card>
        {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : teams.length === 0 ? (
          <p className="text-sm text-ms-muted">No teams yet. Add your own fitters and any contractors you use.</p>
        ) : (
          <Table head={['Team', 'Kind', 'Lead and members', 'Phone', 'Area', '']}>
            {teams.map((t) => (
              <tr key={t.id} className={t.is_active ? '' : 'opacity-60'}>
                <td className="font-medium">{t.name}{!t.is_active && <span className="ml-2"><Badge tone="neutral">Not active</Badge></span>}</td>
                <td>{t.kind === 'own' ? 'Our team' : <Badge tone="accent">Contractor</Badge>}</td>
                <td className="text-sm">{t.lead_name && <div>Lead: {t.lead_name}</div>}
                  <div className="text-ms-muted">{t.members.map((m) => m.name).join(', ') || (t.kind === 'own' ? 'No members' : '')}</div></td>
                <td className="text-sm">{t.phone || '—'}</td>
                <td className="text-sm">{t.area || '—'}</td>
                <td>{t.can_edit && <Button size="sm" variant="ghost" onClick={() => edit(t)}>Edit</Button>}</td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
    </>
  );
}
