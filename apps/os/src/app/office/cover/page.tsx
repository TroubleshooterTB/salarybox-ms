'use client';

// Approval cover: while someone is away, their deputy approves for them, for those dates only, and never with more
// rights than the person has. Approved leave in SalaryBox starts it automatically when a standing deputy is named.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { useStaff } from '@/lib/office';

interface Cover { id: string; user_id: string; person: string; deputy_id: string; deputy: string; starts_on: string; ends_on: string; reason: string | null; source: string; status: string; rights: number }
interface Deputy { deputy_id: string; deputy: string; auto_on_leave: boolean }

export default function CoverPage() {
  const access = useWorkspaceAccess();
  const admin = access.can('studio.users', 'edit') || access.can('office', 'approve');
  const staff = useStaff();
  const [me, setMe] = useState<string>('');
  const [covers, setCovers] = useState<Cover[]>([]);
  const [dep, setDep] = useState<Deputy | null>(null);
  const [pick, setPick] = useState('');
  const [auto, setAuto] = useState(true);
  const [f, setF] = useState<Record<string, string>>({ starts_on: new Date().toISOString().slice(0, 10) });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const { data: u } = await supabase.auth.getUser(); setMe(u.user?.id || '');
    const [c, d] = await Promise.all([
      supabase.from('approval_cover_list').select('*').order('starts_on', { ascending: false }).limit(100),
      supabase.from('my_deputy').select('*').maybeSingle(),
    ]);
    setCovers((c.data as Cover[]) || []); setDep(d.data as Deputy | null);
    if (d.data) { setPick((d.data as Deputy).deputy_id); setAuto((d.data as Deputy).auto_on_leave); }
  }, []);
  useEffect(() => { load(); }, [load]);
  const run = async (fn: () => PromiseLike<{ error: { message?: string } | null }>, ok: string) => {
    setMsg(null); const { error } = await fn();
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok }); load(); }
  };
  const active = covers.filter((c) => c.status === 'active');
  const mine = (c: Cover) => c.user_id === me;

  return (
    <>
      <PageHeader title="Approval cover" subtitle="While you are away, your deputy approves for you on those days only, never with more rights than you have. With a standing deputy, approved leave starts this by itself." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="grid gap-4 lg:grid-cols-2">
        <Card title="My standing deputy">
          <p className="mb-2 text-sm text-ms-muted">{dep ? `${dep.deputy} covers your approvals${dep.auto_on_leave ? ' whenever your leave is approved' : ' when you set cover'}.` : 'No deputy named yet.'}</p>
          <div className="grid items-end gap-2 sm:grid-cols-[1fr_auto]">
            <Field label="Deputy"><Select value={pick} onChange={(e) => setPick(e.target.value)}><option value="">None</option>{staff.filter((p) => p.id !== me).map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}</Select></Field>
            <Button onClick={() => run(() => supabase.rpc('os_deputy_set', { p_deputy: pick || null, p_auto: auto }), pick ? 'Deputy saved.' : 'Deputy removed.')}>Save</Button>
          </div>
          <div className="mt-2"><Toggle checked={auto} onChange={setAuto} label="Start cover automatically when my leave is approved" /></div>
        </Card>
        <Card title="Set cover for dates">
          <div className="grid items-end gap-2 sm:grid-cols-2">
            {admin && <Field label="Who is away"><Select value={f.user_id || ''} onChange={(e) => setF({ ...f, user_id: e.target.value })}><option value="">Me</option>{staff.map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}</Select></Field>}
            <Field label="Deputy"><Select value={f.deputy_id || ''} onChange={(e) => setF({ ...f, deputy_id: e.target.value })}><option value="">Choose</option>{staff.filter((p) => p.id !== (f.user_id || me)).map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}</Select></Field>
            <Field label="From"><Input type="date" value={f.starts_on || ''} onChange={(e) => setF({ ...f, starts_on: e.target.value })} /></Field>
            <Field label="Last day"><Input type="date" value={f.ends_on || ''} onChange={(e) => setF({ ...f, ends_on: e.target.value })} /></Field>
            <Field label="Reason"><Input value={f.reason || ''} placeholder="Travel to Dubai for the Index fair" onChange={(e) => setF({ ...f, reason: e.target.value })} /></Field>
            <Button onClick={() => run(() => supabase.rpc('os_cover_add', { p: f }), 'Cover set. The deputy has been told.')}>Set cover</Button>
          </div>
          <p className="mt-2 text-xs text-ms-muted">The MD's approvals are covered only by the GM, and the GM's only by the MD.</p>
        </Card>
      </div>
      <div className="mt-4">
        <Card title={`Running now (${active.length})`}>
          {active.length === 0 && <p className="text-sm text-ms-muted">No one is being covered.</p>}
          <div className="divide-y divide-ms-line">
            {active.map((c) => (
              <div key={c.id} className="flex flex-wrap items-center gap-2 py-2.5">
                <div className="min-w-0 flex-1">
                  <div className="text-sm font-semibold">{c.deputy} <span className="font-normal text-ms-muted">covers</span> {c.person}</div>
                  <div className="text-xs text-ms-muted">{shortDate(c.starts_on)} to {shortDate(c.ends_on)}{c.reason ? ` · ${c.reason}` : ''} · {c.rights} approval right{c.rights === 1 ? '' : 's'}</div>
                </div>
                <Badge tone={c.source === 'leave' ? 'accent' : 'neutral'}>{c.source === 'leave' ? 'From leave' : 'Set by hand'}</Badge>
                {(mine(c) || admin) && <Button size="sm" variant="ghost" onClick={() => run(() => supabase.rpc('os_cover_cancel', { p_id: c.id }), 'Cover stopped.')}>Stop</Button>}
              </div>
            ))}
          </div>
        </Card>
      </div>
      {covers.some((c) => c.status !== 'active') && (
        <div className="mt-4">
          <Card title="Earlier">
            <div className="divide-y divide-ms-line">
              {covers.filter((c) => c.status !== 'active').slice(0, 20).map((c) => (
                <div key={c.id} className="flex items-center gap-2 py-2 text-sm">
                  <div className="min-w-0 flex-1">{c.deputy} covered {c.person} · {shortDate(c.starts_on)} to {shortDate(c.ends_on)}</div>
                  <Badge>{c.status === 'ended' ? 'Ended' : 'Stopped'}</Badge>
                </div>
              ))}
            </div>
          </Card>
        </div>
      )}
    </>
  );
}
