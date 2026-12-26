'use client';

// Collaborators: architects, interior designers, PMCs, builders, purchase managers and developers who bring us clients.
// Each has an owner who meets them regularly; the list shows who is due, and what each has brought.

import Link from 'next/link';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, EmptyState, Field, Input, Notice, PageHeader, Select, Stat, Table } from '@ms/ui/components';
import { CalendarClock, Handshake, Plus, Trophy, Users } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { money, moneyShort, rpcError, when } from '@/lib/sales';
import { TierBadge } from '@/components/sales/Loyalty';
import { type CollaboratorRow, COLLAB_KINDS, COLLAB_LABEL, SALUTATIONS, collabName, daysTo, meetText } from '@/lib/collab';

export default function Collaborators() {
  const { session } = useStore();
  const me = session?.user?.id;
  const [rows, setRows] = useState<CollaboratorRow[] | null>(null);
  const [tiers, setTiers] = useState<Record<string, { tier_code: string | null; tier_name: string | null; points: number }>>({});
  useEffect(() => { supabase.from('collaborator_loyalty_list').select('id, tier_code, tier_name, points').then(({ data }) => {
    const m: Record<string, { tier_code: string | null; tier_name: string | null; points: number }> = {};
    for (const r of (data as { id: string; tier_code: string | null; tier_name: string | null; points: number }[]) || []) m[r.id] = r;
    setTiers(m); }); }, []);
  const [who, setWho] = useState<'mine' | 'all'>('mine');
  const [kind, setKind] = useState('');
  const [show, setShow] = useState<'due' | 'all' | 'top'>('due');
  const [q, setQ] = useState('');
  const [adding, setAdding] = useState(false);
  const [f, setF] = useState({ kind: 'architect', salutation: 'Ar.', name: '', phone: '', email: '', city: '', meet_every_days: '30', notes: '' });
  const [err, setErr] = useState('');

  const load = useCallback(async () => {
    let query = supabase.from('collaborator_list').select('*');
    if (who === 'mine' && me) query = query.eq('owner_id', me);
    if (kind) query = query.eq('kind', kind);
    if (q.trim()) query = query.ilike('name', `%${q.trim()}%`);
    query = show === 'top' ? query.order('order_value', { ascending: false }) : query.order('next_meet_on', { ascending: true, nullsFirst: false });
    const { data, error } = await query.limit(300);
    if (error) setErr(error.message);
    setRows((data as CollaboratorRow[]) || []);
  }, [who, me, kind, q, show]);
  useEffect(() => { const t = setTimeout(load, 200); return () => clearTimeout(t); }, [load]);

  const list = useMemo(() => (rows || []).filter((r) => show !== 'due' || (daysTo(r.next_meet_on) ?? 999) <= 7), [rows, show]);
  const all = rows || [];
  const late = all.filter((r) => (daysTo(r.next_meet_on) ?? 1) < 0).length;
  const today = all.filter((r) => daysTo(r.next_meet_on) === 0).length;

  const save = async () => {
    setErr('');
    const { data, error } = await supabase.rpc('os_collaborator_save', { p: f });
    if (error) return setErr(rpcError(error));
    setAdding(false); window.location.href = `/sales/collaborators/${data}`;
  };

  return (
    <>
      <PageHeader title="Collaborators" subtitle="Architects, interior designers, PMCs and builders who bring us clients. Meet them regularly; every client they bring is linked to them."
        actions={<Button variant="accent" onClick={() => setAdding(!adding)}><Plus className="mr-1 h-4 w-4" />Add collaborator</Button>} />
      {err && <div className="mb-3"><Notice tone="bad">{err}</Notice></div>}
      {adding && (
        <Card title="New collaborator" className="mb-5">
          <div className="grid gap-3 sm:grid-cols-3">
            <Field label="Type"><Select value={f.kind} onChange={(e) => setF({ ...f, kind: e.target.value, salutation: e.target.value === 'architect' ? 'Ar.' : e.target.value === 'interior_designer' ? 'ID' : 'Mr.' })}>
              {COLLAB_KINDS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}</Select></Field>
            <Field label="Title"><Select value={f.salutation} onChange={(e) => setF({ ...f, salutation: e.target.value })}>
              {SALUTATIONS.map((s) => <option key={s} value={s}>{s}</option>)}</Select></Field>
            <Field label="Name or firm *"><Input value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} /></Field>
            <Field label="Mobile *"><Input inputMode="tel" value={f.phone} onChange={(e) => setF({ ...f, phone: e.target.value })} /></Field>
            <Field label="Email"><Input value={f.email} onChange={(e) => setF({ ...f, email: e.target.value })} /></Field>
            <Field label="City"><Input value={f.city} onChange={(e) => setF({ ...f, city: e.target.value })} /></Field>
            <Field label="Meet every" hint="Days between meetings">
              <Select value={f.meet_every_days} onChange={(e) => setF({ ...f, meet_every_days: e.target.value })}>
                {[14, 21, 30, 45, 60, 90].map((n) => <option key={n} value={n}>{n} days</option>)}</Select></Field>
            <div className="sm:col-span-2"><Field label="Note"><Input value={f.notes} onChange={(e) => setF({ ...f, notes: e.target.value })} placeholder="e.g. Does villas in Baner; likes Suave range" /></Field></div>
          </div>
          <div className="mt-3 flex gap-2"><Button onClick={save}>Save</Button><Button variant="ghost" onClick={() => setAdding(false)}>Cancel</Button></div>
        </Card>
      )}
      <div className="mb-5 grid grid-cols-2 gap-3 lg:grid-cols-4">
        <Stat icon={<Users />} label={who === 'mine' ? 'Your collaborators' : 'Collaborators'} value={all.length} />
        <Stat icon={<CalendarClock />} tone={late ? 'bad' : today ? 'warn' : 'ok'} label="To meet today or late" value={late + today} note={late ? `${late} late` : 'None late'} />
        <Stat icon={<Handshake />} label="Open enquiries from them" value={all.reduce((a, r) => a + r.open_enquiries, 0)} />
        <Stat icon={<Trophy />} tone="ok" label="Orders this year" value={moneyShort(all.reduce((a, r) => a + Number(r.order_value_fy), 0))} />
      </div>
      <div className="mb-3 flex flex-wrap items-center gap-2">
        <div className="inline-flex rounded-ms border border-ms-line bg-ms-surface p-0.5">
          {([['due', 'To meet (7 days)'], ['all', 'All'], ['top', 'Most business']] as const).map(([k, l]) => (
            <button key={k} onClick={() => setShow(k)} className={`rounded-ms px-3 py-1.5 text-sm font-semibold ${show === k ? 'bg-ms-primary text-ms-on-primary' : 'text-ms-muted hover:text-ms-ink'}`}>{l}</button>
          ))}
        </div>
        <Select className="w-auto" value={who} onChange={(e) => setWho(e.target.value as 'mine' | 'all')}>
          <option value="mine">Mine</option><option value="all">Everyone&apos;s</option></Select>
        <Select className="w-auto" value={kind} onChange={(e) => setKind(e.target.value)}>
          <option value="">All types</option>{COLLAB_KINDS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}</Select>
        <Input className="w-full sm:w-60" placeholder="Search a name" value={q} onChange={(e) => setQ(e.target.value)} />
      </div>
      {!rows ? <p className="text-sm text-ms-muted">Loading…</p> : list.length === 0 ? (
        <Card><EmptyState icon={<Handshake />} title={show === 'due' ? 'Nobody to meet this week' : 'No collaborators yet'}>
          {show === 'due' ? 'All your collaborators are met on time. See "All" for the full list.' : 'Add the architects and designers you work with, or link one on an enquiry.'}</EmptyState></Card>
      ) : (
        <Table head={['Name', 'Type', 'Tier', 'Owner', 'Next meeting', 'Enquiries', 'Orders', 'Last met']}>
          {list.map((r) => { const m = meetText(r); return (
            <tr key={r.id}>
              <td><Link href={`/sales/collaborators/${r.id}`} className="font-semibold hover:underline">{collabName(r)}</Link>
                <div className="text-xs text-ms-muted">{[r.city, r.collaborator_name].filter(Boolean).join(' · ')}</div></td>
              <td><Badge>{COLLAB_LABEL[r.kind]}</Badge></td>
              <td className="whitespace-nowrap"><TierBadge code={tiers[r.id]?.tier_code} name={tiers[r.id]?.tier_name} />{tiers[r.id]?.points ? <span className="ml-1 text-[11px] text-ms-muted">{tiers[r.id].points} pts</span> : null}</td>
              <td className="text-xs">{r.owner_name || '—'}</td>
              <td className={`whitespace-nowrap text-xs ${m.tone}`}>{m.text}</td>
              <td className="text-xs">{r.enquiries}{r.open_enquiries ? <span className="text-ms-muted"> ({r.open_enquiries} open)</span> : ''}</td>
              <td className="whitespace-nowrap text-xs">{r.orders ? `${r.orders} · ${money(r.order_value)}` : '—'}</td>
              <td className="whitespace-nowrap text-xs text-ms-muted">{r.last_touch_at ? when(r.last_touch_at, false) : 'Never'}</td>
            </tr>); })}
        </Table>
      )}
    </>
  );
}
