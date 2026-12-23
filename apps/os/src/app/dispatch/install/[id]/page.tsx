'use client';

// One installation job. Logistics checks the site, picks a team and a date, tells the customer and shares a job link with
// contractors; the team at site marks arrival, ticks the checklist, takes photos and gets the customer's signature.
import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Steps } from '@ms/ui/components';
import { ArrowRight, MoreHorizontal } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { ProductList } from '@/components/orders/ProductStrip';
import { useLinePhotos } from '@/components/orders/useLinePhotos';
import { rpcError, waHref, when } from '@/lib/sales';
import { listAttachments, uploadAttachment, type Attachment } from '@/lib/files';
import Attachments from '@/components/os/Attachments';
import InstallWork, { PHOTO_LABEL } from '@/components/dispatch/InstallWork';
import { INSTALL_STATUS, SITE_CHECK, SLOT, dayLabel, installMessage, ymd, type Installation, type Slot, type Team } from '@/lib/install';

export default function InstallJob() {
  const { id } = useParams<{ id: string }>();
  const [j, setJ] = useState<Installation | null>(null);
  const photos = useLinePhotos('orders', [j?.order_id]);
  const [teams, setTeams] = useState<Team[]>([]);
  const [files, setFiles] = useState<Attachment[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const [plan, setPlan] = useState({ team: '', date: '', slot: 'morning' as Slot, note: '' });
  const [checkNote, setCheckNote] = useState('');
  const [reason, setReason] = useState('');
  const [jobLink, setJobLink] = useState('');
  const [fileKey, setFileKey] = useState(0);

  const load = useCallback(async () => {
    const [a, b] = await Promise.all([
      supabase.from('installation_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('install_team_list').select('*').eq('is_active', true).order('name'),
    ]);
    const row = a.data as Installation | null;
    setJ(row); setTeams((b.data as Team[]) || []);
    if (row) {
      setPlan((p) => ({ team: p.team || row.team_id || '', date: p.date || row.scheduled_on || '', slot: (row.slot || p.slot) as Slot, note: p.note || row.plan_note || '' }));
      try { setFiles(await listAttachments('installation', row.id)); } catch { setFiles([]); }
    }
    setFileKey((k) => k + 1);
    setLoaded(true);
  }, [id]);
  useEffect(() => { load(); }, [load]);

  const rpc = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setMsg(null);
    const { data, error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return null; }
    setMsg({ tone: 'ok', text: ok }); load();
    return data ?? true;
  };

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!j) return <p className="text-sm text-ms-muted">Installation not found.</p>;
  const team = teams.find((t) => t.id === j.team_id);
  const open = j.status === 'to_plan' || j.status === 'planned';
  const phone = j.site_contact_phone;

  return (
    <>
      <PageHeader title={`${j.order_number} · installation`}
        subtitle={`${j.contact_name || ''} · ${j.site_city || ''} · ${j.salesperson_name || ''}`}
        actions={<div className="flex items-center gap-2">
          <Badge tone={INSTALL_STATUS[j.status].tone}>{INSTALL_STATUS[j.status].label}</Badge>
          <Link href="/dispatch/install"><Button variant="ghost" size="sm">All installations</Button></Link>
        </div>} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {j.open_issues > 0 && <div className="mb-4"><Notice tone="bad">
        {j.open_issues === 1 ? 'One problem' : `${j.open_issues} problems`} reported on this job and not handled yet.{' '}
        <Link className="underline" href="/dispatch/reports">See problems and ratings</Link></Notice></div>}

      {j.status !== 'cancelled' && (() => {
        const check = j.site_check !== 'not_needed';
        const items: [string, boolean, string][] = [
          ...(check ? [['Site OK', j.site_check === 'ok', 'Visit the site and check the ceiling can hold the swing, then mark it Ready.'] as [string, boolean, string]] : []),
          ['Planned', j.status !== 'to_plan' && !!j.scheduled_on, 'Pick a team, a date and a time, then save the plan.'],
          ['Told', !!j.customer_told_at || j.status === 'on_site' || j.status === 'done',
            j.can_plan ? 'Send the date to the customer on WhatsApp, or mark them as told.' : 'The office tells the customer the date.'],
          ['At site', !!j.arrived_at || j.status === 'done', `On ${j.scheduled_on ? dayLabel(j.scheduled_on) : 'the day'}, press "Arrived" when the team reaches the site.`],
          ['Signed', j.status === 'done', 'Take the before photos, tick the checklist, take the after photos and get the customer to sign.'],
        ];
        const at = items.findIndex((x) => !x[1]);
        const cur = at === -1 ? items.length : at;
        return (
          <div className="mb-5 rounded-ms border border-ms-line/70 bg-ms-surface px-5 pb-4 pt-5 shadow-ms">
            <Steps steps={items.map((x) => x[0])} current={cur} />
            <div className="mt-4 flex items-center gap-3 rounded-[12px] bg-ms-accent-soft px-4 py-3">
              <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-ms-accent text-white"><ArrowRight className="h-4 w-4" /></span>
              <div className="text-sm"><span className="font-bold text-ms-accent">Next step: </span>
                <span className="font-semibold text-ms-ink">{at === -1 ? 'Installed and signed. Nothing more to do.' : items[at][2]}</span></div>
            </div>
          </div>
        );
      })()}
      <div className="grid gap-4 lg:grid-cols-[1fr_360px]">
        <div className="space-y-4">
          {j.status !== 'to_plan' && (
            <Card title={j.scheduled_on ? `${dayLabel(j.scheduled_on)}${j.slot ? ' · ' + SLOT[j.slot] : ''} · ${j.team_name}` : 'Not planned'}>
              <div className="space-y-1 text-sm">
                {j.plan_note && <div>Note: {j.plan_note}</div>}
                {j.arrived_at && <div>At site since {when(j.arrived_at)}{j.arrived_lat != null && (
                  <> · <a className="underline" target="_blank" rel="noopener noreferrer" href={`https://maps.google.com/?q=${j.arrived_lat},${j.arrived_lng}`}>location</a></>)}</div>}
                {j.status === 'done' && <div>Finished {when(j.done_at)} by {j.done_by_name} · signed by <b>{j.signed_by_name}</b>
                  {j.photo_consent ? ' · photos may be used' : ' · photos not to be used publicly'}</div>}
                {j.status === 'cancelled' && <div>Cancelled: {j.cancel_reason}</div>}
              </div>
            </Card>
          )}

          <Card title={`What to install · ${j.boxes} boxes`}>
            {photos[j.order_id] && <div className="mb-3"><ProductList lines={photos[j.order_id]} /></div>}
            <ul className="space-y-1 text-sm">
              {j.items.map((i, k) => <li key={k}>{Number(i.qty)} × {i.name}{i.note && <span className="text-ms-muted"> · {i.note}</span>}</li>)}
            </ul>
          </Card>
          {j.can_act && (j.status === 'planned' || j.status === 'on_site') && (
            <InstallWork job={{ ...j, files }} onChange={load} api={{
              act: async (action, p) => {
                const { error } = await supabase.rpc('os_install_act', { p_inst: j.id, p_action: action, p });
                return error ? { error: rpcError(error) } : {};
              },
              upload: async (kind, file) => {
                try { await uploadAttachment('installation', j.id, file, { label: PHOTO_LABEL[kind] }); return null; }
                catch (e) { return rpcError(e as Error); }
              },
            }} />
          )}


          <Attachments key={fileKey} entityType="installation" entityId={j.id} canAdd={j.can_act} canRemove={j.can_plan}
            title="Photos and signature" emptyText="Before and after photos and the customer's signature appear here." />
        </div>

        <div className="space-y-4">
          <Card title="Site">
            <div className="space-y-1 text-sm">
              <div>{j.site_address}</div>
              <div>{[j.site_city, j.site_pincode].filter(Boolean).join(' ')}</div>
              {j.site_contact_name && <div className="pt-1">{j.site_contact_name}</div>}
              {phone && <div className="flex gap-3"><a className="underline" href={'tel:' + phone.replace(/[^\d+]/g, '')}>{phone}</a>
                {!phone.includes('•') && <a className="underline" href={waHref(phone)} target="_blank" rel="noopener noreferrer">WhatsApp</a>}</div>}
              {j.site_access && <div className="pt-1 text-ms-muted">Access: {j.site_access}</div>}
              {j.site_notes && <div className="text-ms-muted">{j.site_notes}</div>}
              {j.swing_hanging && j.swing_hanging !== 'none' && <div className="text-ms-muted">Swing hangs from: {j.swing_hanging}</div>}
              <div className="pt-1"><Link className="underline" href={`/orders/${j.order_id}`}>Order page</Link></div>
            </div>
          </Card>

          {j.site_check !== 'not_needed' && (
            <Card title="Site check" actions={<Badge tone={j.site_check === 'ok' ? 'ok' : j.site_check === 'failed' ? 'bad' : 'warn'}>{SITE_CHECK[j.site_check]}</Badge>}>
              {j.site_check_note && <p className="mb-2 text-sm">{j.site_check_note}</p>}
              {open && j.can_act && (
                <div className="space-y-2">
                  <p className="text-xs text-ms-muted">Visit the site and check the ceiling can hold the swing before a date is given.</p>
                  <Input value={checkNote} onChange={(e) => setCheckNote(e.target.value)} placeholder="What you found" />
                  <div className="flex gap-2">
                    <Button size="sm" disabled={busy} onClick={() => rpc('os_install_site_check', { p_inst: j.id, p_ok: true, p_note: checkNote }, 'Site marked ready.')}>Ready</Button>
                    <Button size="sm" variant="ghost" disabled={busy || !checkNote.trim()} onClick={() => rpc('os_install_site_check', { p_inst: j.id, p_ok: false, p_note: checkNote }, 'Site marked not ready; the salesperson is told.')}>Not ready</Button>
                  </div>
                </div>
              )}
            </Card>
          )}

          {j.can_plan && open && (
            <Card title={j.status === 'planned' ? 'Change the plan' : 'Plan'}>
              {j.site_check === 'needed' || j.site_check === 'failed' ? <p className="text-sm text-ms-muted">Check the site first.</p> : (
                <div className="space-y-3">
                  <Field label="Team"><Select value={plan.team} onChange={(e) => setPlan({ ...plan, team: e.target.value })}>
                    <option value="">Pick a team</option>
                    {teams.map((t) => <option key={t.id} value={t.id}>{t.name}{t.kind === 'contractor' ? ' (contractor)' : ''}{t.area ? ` · ${t.area}` : ''}</option>)}
                  </Select></Field>
                  <div className="grid grid-cols-2 gap-2">
                    <Field label="Date"><Input type="date" min={ymd(new Date())} value={plan.date} onChange={(e) => setPlan({ ...plan, date: e.target.value })} /></Field>
                    <Field label="Time"><Select value={plan.slot} onChange={(e) => setPlan({ ...plan, slot: e.target.value as Slot })}>
                      {(Object.keys(SLOT) as Slot[]).map((s) => <option key={s} value={s}>{SLOT[s]}</option>)}
                    </Select></Field>
                  </div>
                  <Field label="Note for the team (optional)"><Input value={plan.note} onChange={(e) => setPlan({ ...plan, note: e.target.value })} placeholder="e.g. bring the tall ladder" /></Field>
                  <Button disabled={busy || !plan.team || !plan.date} onClick={() => rpc('os_install_plan',
                    { p_inst: j.id, p_team: plan.team, p_date: plan.date, p_slot: plan.slot, p_note: plan.note }, 'Planned. The team and the salesperson are told.')}>
                    Save plan</Button>
                </div>
              )}
            </Card>
          )}

          {j.can_plan && j.status === 'planned' && (
            <Card title="Tell the customer">
              {j.customer_told_at ? <p className="text-sm text-ms-ok">Told {when(j.customer_told_at)}.</p> : (
                <div className="space-y-2">
                  <p className="text-sm text-ms-muted">{installMessage(j)}</p>
                  <div className="flex flex-wrap gap-2">
                    {phone && !phone.includes('•') && <a href={waHref(phone, installMessage(j))} target="_blank" rel="noopener noreferrer"><Button size="sm">Send on WhatsApp</Button></a>}
                    <Button size="sm" variant="ghost" disabled={busy} onClick={() => rpc('os_install_told', { p_inst: j.id }, 'Marked as told.')}>Mark as told</Button>
                  </div>
                </div>
              )}
            </Card>
          )}

          {j.can_plan && (j.status === 'planned' || j.status === 'on_site') && team?.kind === 'contractor' && (
            <Card title="Job link for the contractor">
              <p className="mb-2 text-sm text-ms-muted">The contractor opens it on their phone with no login and records arrival, checklist, photos and the signature.</p>
              {jobLink ? (
                <div className="space-y-2">
                  <Input readOnly value={jobLink} onFocus={(e) => e.target.select()} />
                  <div className="flex gap-2">
                    {team.phone && <a href={waHref(team.phone, `Installation job ${j.order_number}, ${dayLabel(j.scheduled_on)}: ${jobLink}`)} target="_blank" rel="noopener noreferrer">
                      <Button size="sm">Send on WhatsApp</Button></a>}
                    <Button size="sm" variant="ghost" onClick={() => navigator.clipboard?.writeText(jobLink)}>Copy</Button>
                  </div>
                </div>
              ) : (
                <Button size="sm" disabled={busy} onClick={async () => {
                  const t = await rpc('os_link_create', { p_kind: 'install_job', p_ref: j.id }, 'Link made. Any older link for this job stops working.');
                  if (typeof t === 'string') setJobLink(`${window.location.origin}/j/${t}`);
                }}>Make the job link</Button>
              )}
            </Card>
          )}

          {j.can_plan && j.status !== 'done' && j.status !== 'cancelled' && (
            <details className="rounded-ms border border-ms-line/70 bg-ms-surface px-5 py-4 shadow-ms">
              <summary className="flex cursor-pointer items-center gap-2 font-bold"><MoreHorizontal className="h-4 w-4 text-ms-muted" />More for this job</summary>
              <div className="mt-3 space-y-2">
                <p className="text-sm font-semibold">Cancel this job</p>
                <Input value={reason} onChange={(e) => setReason(e.target.value)} placeholder="Why (e.g. customer will install themselves)" />
                <Button size="sm" variant="ghost" disabled={busy || !reason.trim()} onClick={() => rpc('os_install_cancel', { p_inst: j.id, p_reason: reason }, 'Job cancelled.')}>Cancel job</Button>
              </div>
            </details>
          )}
        </div>
      </div>
    </>
  );
}
