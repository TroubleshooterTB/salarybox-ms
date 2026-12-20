'use client';

import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useStudioAccess } from '@/components/studio/StudioShell';
import { errorText } from '@/lib/os';

interface Ev { key: string; module_code: string | null; name: string; description: string | null; urgent: boolean; sort: number }
interface Rule {
  id: string; event_key: string; audience_type: Audience; audience_value: string | null; channels: Channel[];
  delay_minutes: number; is_active: boolean; note: string | null;
}
interface Outbox { id: number; event_key: string | null; user_id: string; channel: string; title: string; status: string; urgent: boolean; digest: boolean; scheduled_for: string; created_at: string }
type Audience = 'owner' | 'owner_manager' | 'role' | 'department' | 'user' | 'super_admin';
type Channel = 'in_app' | 'push' | 'email';

const AUDIENCE: Record<Audience, string> = {
  owner: 'Record owner', owner_manager: "Owner's manager", role: 'Everyone with a role', department: 'A department',
  user: 'One person', super_admin: 'Super Admin',
};
const CHANNELS: { key: Channel; label: string }[] = [
  { key: 'in_app', label: 'In-app' }, { key: 'push', label: 'Phone push' }, { key: 'email', label: 'Email' },
];
const STATUS_TONE: Record<string, 'ok' | 'warn' | 'bad' | 'neutral'> = { sent: 'ok', queued: 'warn', sending: 'warn', failed: 'bad', skipped: 'neutral' };

export default function NotificationsPage() {
  const access = useStudioAccess();
  const canEdit = access.can('studio.settings', 'edit');
  const [events, setEvents] = useState<Ev[]>([]);
  const [rules, setRules] = useState<Rule[]>([]);
  const [roles, setRoles] = useState<{ code: string; name: string }[]>([]);
  const [depts, setDepts] = useState<{ code: string; name: string }[]>([]);
  const [people, setPeople] = useState<{ id: string; full_name: string }[]>([]);
  const [outbox, setOutbox] = useState<Outbox[]>([]);
  const [quiet, setQuiet] = useState({ start: '20:00', end: '09:00', tz: 'Asia/Kolkata' });
  const [digest, setDigest] = useState('13:00, 18:00');
  const [error, setError] = useState('');
  const [info, setInfo] = useState('');

  const load = useCallback(async () => {
    const [e, r, ro, d, p, o, s] = await Promise.all([
      supabase.from('notification_events').select('*').order('sort'),
      supabase.from('notification_rules').select('*').order('created_at'),
      supabase.from('role_templates').select('code, name').eq('is_active', true).order('jd_no', { nullsFirst: false }),
      supabase.from('departments').select('code, name').order('sort'),
      supabase.from('profiles').select('id, full_name').order('full_name'),
      supabase.from('notification_outbox').select('id, event_key, user_id, channel, title, status, urgent, digest, scheduled_for, created_at')
        .order('created_at', { ascending: false }).limit(30),
      supabase.from('os_settings').select('key, value').in('key', ['notify.quiet_hours', 'notify.digest_times']),
    ]);
    setError(errorText(e.error || r.error));
    setEvents(e.data || []); setRules(r.data || []); setRoles(ro.data || []); setDepts(d.data || []);
    setPeople(p.data || []); setOutbox(o.data || []);
    for (const row of s.data || []) {
      if (row.key === 'notify.quiet_hours') setQuiet(row.value);
      if (row.key === 'notify.digest_times') setDigest((row.value as string[]).join(', '));
    }
  }, []);
  useEffect(() => { load(); }, [load]);

  const run = async (p: PromiseLike<{ error: unknown }>, ok?: string) => {
    setError(''); setInfo('');
    const { error: e } = await p;
    if (e) setError(errorText(e)); else { if (ok) setInfo(ok); load(); }
  };

  const saveTimes = () => {
    const times = digest.split(',').map((t) => t.trim()).filter(Boolean);
    if (!times.every((t) => /^([01]\d|2[0-3]):[0-5]\d$/.test(t)) || !/^\d\d:\d\d$/.test(quiet.start) || !/^\d\d:\d\d$/.test(quiet.end)) {
      setError('Use 24-hour times like 20:00.'); return;
    }
    run(supabase.from('os_settings').upsert([
      { key: 'notify.quiet_hours', value: quiet },
      { key: 'notify.digest_times', value: times },
    ]) as unknown as PromiseLike<{ error: unknown }>, 'Times saved.');
  };

  const nameOf = useMemo(() => {
    const m = new Map<string, string>();
    roles.forEach((r) => m.set(`role:${r.code}`, r.name));
    depts.forEach((d) => m.set(`department:${d.code}`, d.name));
    people.forEach((p) => m.set(`user:${p.id}`, p.full_name));
    return (t: string, v: string | null) => (v ? m.get(`${t}:${v}`) || v : '');
  }, [roles, depts, people]);
  const person = (id: string) => people.find((p) => p.id === id)?.full_name || '—';

  return (
    <>
      <PageHeader title="Notifications"
        subtitle="Decide who hears about what, and how. In-app alerts appear in the bell straight away; phone push and email follow quiet hours and each person's digest choice. Urgent alerts always go at once." />
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      {info && <div className="mb-4"><Notice tone="ok">{info}</Notice></div>}

      <Card title="Quiet hours and digests" className="mb-5"
        actions={canEdit && <Button size="sm" onClick={saveTimes}>Save times</Button>}>
        <div className="grid gap-4 sm:grid-cols-3">
          <Field label="Quiet from" hint="Non-urgent push and email wait until the end">
            <Input value={quiet.start} disabled={!canEdit} onChange={(e) => setQuiet({ ...quiet, start: e.target.value })} />
          </Field>
          <Field label="Quiet until" hint="India time">
            <Input value={quiet.end} disabled={!canEdit} onChange={(e) => setQuiet({ ...quiet, end: e.target.value })} />
          </Field>
          <Field label="Digest times" hint="For people who choose a digest">
            <Input value={digest} disabled={!canEdit} onChange={(e) => setDigest(e.target.value)} />
          </Field>
        </div>
      </Card>

      <div className="space-y-3">
        {events.map((ev) => (
          <Card key={ev.key}
            title={<span className="flex flex-wrap items-center gap-2">{ev.name}{ev.urgent ? <Badge tone="bad">Urgent</Badge> : null}
              <span className="font-mono text-[11px] font-normal text-ms-muted">{ev.key}</span></span>}
            actions={canEdit && (
              <Button size="sm" variant="ghost" onClick={() => run(supabase.from('notification_rules')
                .insert({ event_key: ev.key, audience_type: 'owner', channels: ['in_app'] }))}>+ Rule</Button>)}>
            {ev.description && <p className="mb-3 text-sm text-ms-muted">{ev.description}</p>}
            {rules.filter((r) => r.event_key === ev.key).length === 0
              ? <p className="text-xs text-ms-muted">No one is told. Add a rule.</p>
              : (
                <div className="space-y-2">
                  {rules.filter((r) => r.event_key === ev.key).map((r) => (
                    <RuleRow key={r.id} rule={r} canEdit={canEdit} roles={roles} depts={depts} people={people}
                      label={nameOf(r.audience_type, r.audience_value)}
                      onSave={(patch) => run(supabase.from('notification_rules').update(patch).eq('id', r.id))}
                      onDelete={() => run(supabase.from('notification_rules').delete().eq('id', r.id), 'Rule removed.')}
                      onTest={() => run(supabase.rpc('os_notify_test', { p_rule: r.id }), 'Test sent: check the bell (owner rules send it to you).')} />
                  ))}
                </div>
              )}
          </Card>
        ))}
      </div>

      <Card title="Recent alerts" className="mt-5">
        {outbox.length === 0 ? <p className="text-sm text-ms-muted">Nothing sent yet.</p> : (
          <Table head={['When', 'To', 'Alert', 'Channel', 'Status', 'Goes at']}>
            {outbox.map((o) => (
              <tr key={o.id}>
                <td className="whitespace-nowrap text-xs text-ms-muted">{new Date(o.created_at).toLocaleString('en-IN')}</td>
                <td>{person(o.user_id)}</td>
                <td>{o.title}{o.urgent && <> <Badge tone="bad">Urgent</Badge></>}</td>
                <td className="text-xs">{CHANNELS.find((c) => c.key === o.channel)?.label}{o.digest ? ' · digest' : ''}</td>
                <td><Badge tone={STATUS_TONE[o.status] || 'neutral'}>{o.status}</Badge></td>
                <td className="whitespace-nowrap text-xs text-ms-muted">{new Date(o.scheduled_for).toLocaleString('en-IN')}</td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
    </>
  );
}

function RuleRow({ rule, canEdit, roles, depts, people, label, onSave, onDelete, onTest }: {
  rule: Rule; canEdit: boolean; label: string;
  roles: { code: string; name: string }[]; depts: { code: string; name: string }[]; people: { id: string; full_name: string }[];
  onSave: (p: Partial<Rule>) => void; onDelete: () => void; onTest: () => void;
}) {
  const [aud, setAud] = useState<Audience>(rule.audience_type);
  const [val, setVal] = useState(rule.audience_value || '');
  const [delay, setDelay] = useState(String(rule.delay_minutes));
  useEffect(() => { setAud(rule.audience_type); setVal(rule.audience_value || ''); setDelay(String(rule.delay_minutes)); }, [rule]);
  const needsValue = aud === 'role' || aud === 'department' || aud === 'user';
  const options = aud === 'role' ? roles.map((r) => ({ v: r.code, l: r.name }))
    : aud === 'department' ? depts.map((d) => ({ v: d.code, l: d.name }))
      : aud === 'user' ? people.map((p) => ({ v: p.id, l: p.full_name })) : [];
  const dirty = aud !== rule.audience_type || (val || null) !== rule.audience_value || Number(delay) !== rule.delay_minutes;
  const toggleChannel = (c: Channel, on: boolean) => {
    const next = on ? [...rule.channels, c] : rule.channels.filter((x) => x !== c);
    if (next.length) onSave({ channels: next });
  };

  return (
    <div className="flex flex-wrap items-end gap-3 rounded-ms border border-ms-line p-3">
      <div className="w-44">
        <Field label="Who">
          <Select value={aud} disabled={!canEdit} onChange={(e) => { setAud(e.target.value as Audience); setVal(''); }}>
            {(Object.keys(AUDIENCE) as Audience[]).map((a) => <option key={a} value={a}>{AUDIENCE[a]}</option>)}
          </Select>
        </Field>
      </div>
      {needsValue && (
        <div className="w-56">
          <Field label={aud === 'role' ? 'Role' : aud === 'department' ? 'Department' : 'Person'}>
            <Select value={val} disabled={!canEdit} onChange={(e) => setVal(e.target.value)}>
              <option value="">{label || 'Choose…'}</option>
              {options.map((o) => <option key={o.v} value={o.v}>{o.l}</option>)}
            </Select>
          </Field>
        </div>
      )}
      <div className="w-24">
        <Field label="Delay (min)">
          <Input type="number" min={0} value={delay} disabled={!canEdit} onChange={(e) => setDelay(e.target.value)} />
        </Field>
      </div>
      <div className="flex items-center gap-4 pb-2">
        {CHANNELS.map((c) => (
          <label key={c.key} className="flex items-center gap-1.5 text-xs text-ms-muted">
            <Toggle checked={rule.channels.includes(c.key)} disabled={!canEdit} label={c.label}
              onChange={(on) => toggleChannel(c.key, on)} />{c.label}
          </label>
        ))}
        <label className="flex items-center gap-1.5 text-xs text-ms-muted">
          <Toggle checked={rule.is_active} disabled={!canEdit} label="Active" onChange={(on) => onSave({ is_active: on })} />Active
        </label>
      </div>
      {canEdit && (
        <div className="ml-auto flex gap-2 pb-0.5">
          {dirty && <Button size="sm" disabled={needsValue && !val}
            onClick={() => onSave({ audience_type: aud, audience_value: needsValue ? val : null, delay_minutes: Math.max(0, Number(delay) || 0) })}>Save</Button>}
          <Button size="sm" variant="ghost" onClick={onTest}>Send test</Button>
          <Button size="sm" variant="danger" onClick={onDelete}>Remove</Button>
        </div>
      )}
    </div>
  );
}
