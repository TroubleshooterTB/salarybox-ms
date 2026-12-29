'use client';

// Hiring: requests to hire, candidates from first call to joining, interviews, and offers (salary approved by the GM or MD).
import { Fragment, useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { Briefcase, MessagesSquare, Send, UserCheck } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { pushCalendar } from '@/lib/connect';
import { rpcError, waHref, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { copyText } from '@/lib/salesTools';
import { OFFER, SOURCE, STAGE, inr, usePeople } from '@/lib/hr';

interface Opening { id: string; title: string; department: string | null; branch: string | null; positions: number; budget_ctc: number | null; reason: string | null; status: string; raised_by_name: string | null; candidates: number; joined: number; decision_note: string | null; created_at: string }
interface Iv { id: string; round: number; at: string; mode: string; interviewer: string; interviewer_id: string; result: string; feedback: string | null }
interface Cand {
  id: string; opening_id: string | null; opening_title: string | null; name: string; phone: string | null; email: string | null; city: string | null; source: string; referred_by_name: string | null;
  current_ctc: number | null; expected_ctc: number | null; notice_days: number | null; stage: string; stage_note: string | null; created_at: string;
  interviews: Iv[] | null; offer: { id: string; title: string; ctc: number; joining_date: string; status: string; decision_note: string | null; answered_name: string | null } | null;
}

const OPEN_TONE: Record<string, 'ok' | 'warn' | 'bad' | 'neutral' | 'accent'> = { to_approve: 'warn', open: 'accent', declined: 'bad', filled: 'ok', closed: 'neutral' };
const OPEN_LABEL: Record<string, string> = { to_approve: 'Waiting for GM', open: 'Hiring', declined: 'Not approved', filled: 'Filled', closed: 'Closed' };

export default function HiringPage() {
  const people = usePeople();
  const [isTop, setTop] = useState(false);
  const [openings, setOpenings] = useState<Opening[]>([]);
  const [cands, setCands] = useState<Cand[]>([]);
  const [sel, setSel] = useState<string>('');
  const [open, setOpen] = useState<string | null>(null);
  const [f, setF] = useState<Record<string, string>>({});
  const [cf, setCf] = useState<Record<string, string>>({});
  const [x, setX] = useState<Record<string, string>>({});
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [showNew, setShowNew] = useState(false);

  const load = useCallback(async () => {
    const [o, c, t] = await Promise.all([
      supabase.from('job_opening_list').select('*').order('created_at', { ascending: false }),
      allPages(() => supabase.from('candidate_list').select('*').order('updated_at', { ascending: false }).order('id')),
      supabase.rpc('os_is_top_exec', {}),
    ]);
    setOpenings((o.data as Opening[]) || []); setCands((c.data as Cand[]) || []); setTop(!!t.data);
  }, []);
  useEffect(() => { load(); }, [load]);
  const run = async (fn: () => PromiseLike<{ error: { message?: string } | null; data?: unknown }>, ok: string) => {
    setMsg(null);
    const r = await fn();
    if (r.error) { setMsg({ tone: 'bad', text: rpcError(r.error) }); return null; }
    setMsg({ tone: 'ok', text: ok }); load(); return r.data ?? true;
  };

  const list = useMemo(() => cands.filter((c) => !sel || c.opening_id === sel), [cands, sel]);
  const byStage = (s: string[]) => list.filter((c) => s.includes(c.stage)).length;
  const myInterviews = cands.flatMap((c) => (c.interviews || []).filter((i) => i.result === 'pending').map((i) => ({ ...i, cand: c })));

  const sendOffer = async (c: Cand) => {
    const tok = await run(() => supabase.rpc('os_offer_send', { p_id: c.offer!.id }), 'Offer link made and copied. Send it to the candidate on WhatsApp or email.');
    if (typeof tok === 'string') {
      const url = `${window.location.origin}/o/${tok}`;
      await copyText(url);
      if (c.phone) window.open(waHref(c.phone, `Dear ${c.name}, please find your offer from Minimal Stroke Studio here: ${url}`), '_blank');
    }
  };

  return (
    <>
      <PageHeader title="Hiring" subtitle="Requests to hire, candidates from first call to joining, interviews and offers. Every offer's salary is approved by the GM or MD before it goes out." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-4 grid gap-3 sm:grid-cols-4">
        <Stat icon={<Briefcase />} label="Roles hiring" value={String(openings.filter((o) => o.status === 'open').length)} />
        <Stat icon={<MessagesSquare />} label="In interviews" value={String(byStage(['interview']))} />
        <Stat icon={<Send />} label="Offers out" value={String(byStage(['offer']))} />
        <Stat icon={<UserCheck />} tone="ok" label="Joined" value={String(byStage(['joined']))} />
      </div>

      {myInterviews.length > 0 && (
        <Card title="Interviews coming up" className="mb-4">
          {myInterviews.sort((a, b) => a.at.localeCompare(b.at)).map((i) => (
            <div key={i.id} className="flex flex-wrap items-center gap-2 border-b border-ms-line py-2 last:border-0">
              <div className="min-w-48 flex-1"><p className="font-medium">{i.cand.name}</p><p className="text-xs text-ms-muted">{i.cand.opening_title} · round {i.round} · {i.interviewer}</p></div>
              <Badge tone="accent">{when(i.at)}</Badge>
              <Input value={x['fb' + i.id] || ''} placeholder="Feedback" onChange={(e) => setX({ ...x, ['fb' + i.id]: e.target.value })} />
              {(['pass', 'hold', 'fail', 'no_show'] as const).map((r) => (
                <Button key={r} size="sm" variant={r === 'pass' ? 'primary' : 'ghost'} onClick={() => run(() => supabase.rpc('os_interview_save', { p: { id: i.id, result: r, feedback: x['fb' + i.id] || '' } }), 'Result saved.')}>
                  {{ pass: 'Pass', hold: 'Hold', fail: 'Not selected', no_show: 'Did not come' }[r]}
                </Button>
              ))}
            </div>
          ))}
        </Card>
      )}

      <Card title="Roles to fill" className="mb-4" actions={<Button size="sm" variant="ghost" onClick={() => setShowNew(!showNew)}>{showNew ? 'Close' : 'Ask to hire'}</Button>}>
        {showNew && (
          <div className="mb-3 grid items-end gap-2 sm:grid-cols-6">
            <Field label="Role"><Input value={f.title || ''} placeholder="e.g. Field Sales Executive" onChange={(e) => setF({ ...f, title: e.target.value })} /></Field>
            <Field label="Department"><Input value={f.department || ''} onChange={(e) => setF({ ...f, department: e.target.value })} /></Field>
            <Field label="Branch"><Input value={f.branch || ''} onChange={(e) => setF({ ...f, branch: e.target.value })} /></Field>
            <Field label="How many"><Input type="number" value={f.positions || '1'} onChange={(e) => setF({ ...f, positions: e.target.value })} /></Field>
            <Field label="Yearly salary up to (₹)"><Input type="number" value={f.budget_ctc || ''} onChange={(e) => setF({ ...f, budget_ctc: e.target.value })} /></Field>
            <Field label="Why"><Input value={f.reason || ''} placeholder="New showroom, replacement…" onChange={(e) => setF({ ...f, reason: e.target.value })} /></Field>
            <Button onClick={() => run(() => supabase.rpc('os_opening_save', { p: f }), 'Sent to the GM.').then((ok) => { if (ok) { setF({}); setShowNew(false); } })}>Send request</Button>
          </div>
        )}
        <div className="flex flex-wrap gap-2">
          <button className={`rounded-md border px-3 py-1.5 text-sm ${!sel ? 'border-ms-accent text-ms-accent' : 'border-ms-line'}`} onClick={() => setSel('')}>All candidates</button>
          {openings.map((o) => (
            <div key={o.id} className={`rounded-md border px-3 py-2 text-sm ${sel === o.id ? 'border-ms-accent' : 'border-ms-line'}`}>
              <button className="text-left" onClick={() => setSel(o.id)}>
                <p className="font-medium">{o.title} <span className="text-ms-muted">× {o.positions}</span></p>
                <p className="text-xs text-ms-muted">{[o.department, o.branch, o.budget_ctc ? `up to ${inr(o.budget_ctc)}` : null].filter(Boolean).join(' · ')}</p>
                <p className="mt-1 flex items-center gap-2 text-xs"><Badge tone={OPEN_TONE[o.status]}>{OPEN_LABEL[o.status]}</Badge>{o.candidates} candidate{o.candidates === 1 ? "" : "s"} · {o.joined} joined</p>
              </button>
              {o.status === 'to_approve' && isTop && (
                <div className="mt-2 flex gap-1">
                  <Button size="sm" onClick={() => run(() => supabase.rpc('os_opening_decide', { p_id: o.id, p_ok: true, p_note: null }), 'Approved.')}>Approve</Button>
                  <Button size="sm" variant="ghost" onClick={() => { const n = prompt('Why not?'); if (n) run(() => supabase.rpc('os_opening_decide', { p_id: o.id, p_ok: false, p_note: n }), 'Declined.'); }}>Decline</Button>
                </div>
              )}
            </div>
          ))}
        </div>
      </Card>

      <Card title="Candidates" actions={<Button size="sm" variant="ghost" onClick={() => setOpen(open === 'new' ? null : 'new')}>{open === 'new' ? 'Close' : 'Add candidate'}</Button>}>
        {open === 'new' && (
          <div className="mb-3 grid items-end gap-2 sm:grid-cols-4">
            <Field label="Name"><Input value={cf.name || ''} onChange={(e) => setCf({ ...cf, name: e.target.value })} /></Field>
            <Field label="Phone"><Input value={cf.phone || ''} onChange={(e) => setCf({ ...cf, phone: e.target.value })} /></Field>
            <Field label="Email"><Input value={cf.email || ''} onChange={(e) => setCf({ ...cf, email: e.target.value })} /></Field>
            <Field label="City"><Input value={cf.city || ''} onChange={(e) => setCf({ ...cf, city: e.target.value })} /></Field>
            <Field label="For the role"><Select value={cf.opening_id || sel} onChange={(e) => setCf({ ...cf, opening_id: e.target.value })}><option value="">—</option>{openings.filter((o) => o.status === 'open').map((o) => <option key={o.id} value={o.id}>{o.title}</option>)}</Select></Field>
            <Field label="Came from"><Select value={cf.source || 'portal'} onChange={(e) => setCf({ ...cf, source: e.target.value })}>{Object.entries(SOURCE).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</Select></Field>
            {cf.source === 'referral' && <Field label="Referred by"><Select value={cf.referred_by || ''} onChange={(e) => setCf({ ...cf, referred_by: e.target.value })}><option value="">—</option>{people.map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}</Select></Field>}
            <Field label="Expected yearly salary (₹)"><Input type="number" value={cf.expected_ctc || ''} onChange={(e) => setCf({ ...cf, expected_ctc: e.target.value })} /></Field>
            <Field label="Notice (days)"><Input type="number" value={cf.notice_days || ''} onChange={(e) => setCf({ ...cf, notice_days: e.target.value })} /></Field>
            <Button onClick={() => run(() => supabase.rpc('os_candidate_save', { p: { ...cf, opening_id: cf.opening_id ?? sel } }), 'Candidate added.').then((ok) => { if (ok) { setCf({}); setOpen(null); } })}>Add</Button>
          </div>
        )}
        {list.length === 0 && <p className="text-sm text-ms-muted">No candidates yet.</p>}
        {list.map((c) => {
          const st = STAGE[c.stage]; const of = c.offer;
          return (
            <Fragment key={c.id}>
              <div className="flex flex-wrap items-center gap-2 border-b border-ms-line py-2">
                <button className="min-w-56 flex-1 text-left" onClick={() => setOpen(open === c.id ? null : c.id)}>
                  <p className="font-medium">{c.name}</p>
                  <p className="text-xs text-ms-muted">{[c.opening_title, c.city, SOURCE[c.source] + (c.referred_by_name ? ` (${c.referred_by_name})` : ''), c.expected_ctc ? `expects ${inr(c.expected_ctc)}` : null, c.notice_days != null ? `${c.notice_days} days notice` : null].filter(Boolean).join(' · ')}</p>
                </button>
                <Badge tone={st.tone}>{st.label}</Badge>
                {of && <Badge tone={OFFER[of.status].tone}>{OFFER[of.status].label}</Badge>}
              </div>
              {open === c.id && (
                <div className="space-y-3 border-b border-ms-line bg-ms-surface-2 p-3 text-sm">
                  {c.stage_note && <p className="text-ms-muted">Note: {c.stage_note}</p>}
                  {(c.interviews || []).map((i) => (
                    <p key={i.id}>Round {i.round} · {when(i.at)} · {i.interviewer} — <b>{{ pending: 'waiting', pass: 'pass', fail: 'not selected', hold: 'on hold', no_show: 'did not come' }[i.result]}</b>{i.feedback ? `: ${i.feedback}` : ''}</p>
                  ))}
                  {!['joined', 'rejected', 'withdrew'].includes(c.stage) && (
                    <div className="grid items-end gap-2 sm:grid-cols-4">
                      <Field label="Interview on"><Input type="datetime-local" value={x['at' + c.id] || ''} onChange={(e) => setX({ ...x, ['at' + c.id]: e.target.value })} /></Field>
                      <Field label="Interviewer"><Select value={x['iv' + c.id] || ''} onChange={(e) => setX({ ...x, ['iv' + c.id]: e.target.value })}><option value="">—</option>{people.map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}</Select></Field>
                      <Field label="How"><Select value={x['md' + c.id] || 'in_person'} onChange={(e) => setX({ ...x, ['md' + c.id]: e.target.value })}><option value="in_person">In person</option><option value="phone">Phone</option><option value="video">Video call</option></Select></Field>
                      <Button variant="ghost" onClick={() => run(() => supabase.rpc('os_interview_save', { p: { candidate_id: c.id, at: x['at' + c.id] ? new Date(x['at' + c.id]).toISOString() : '', interviewer_id: x['iv' + c.id] || '', mode: x['md' + c.id] || 'in_person' } }), 'Interview booked; the interviewer is told.').then(pushCalendar)}>Book interview</Button>
                    </div>
                  )}
                  {['interview', 'offer', 'screening'].includes(c.stage) && (!of || ['declined_internal', 'withdrawn', 'declined'].includes(of.status)) && (
                    <div className="grid items-end gap-2 sm:grid-cols-4">
                      <Field label="Yearly salary (CTC ₹)"><Input type="number" value={x['ctc' + c.id] || ''} onChange={(e) => setX({ ...x, ['ctc' + c.id]: e.target.value })} /></Field>
                      <Field label="Joining date"><Input type="date" value={x['jd' + c.id] || ''} onChange={(e) => setX({ ...x, ['jd' + c.id]: e.target.value })} /></Field>
                      <Field label="Terms (optional)"><Input value={x['tm' + c.id] || ''} placeholder="Probation 6 months, notice 30 days…" onChange={(e) => setX({ ...x, ['tm' + c.id]: e.target.value })} /></Field>
                      <Button onClick={() => run(() => supabase.rpc('os_offer_make', { p: { candidate_id: c.id, ctc: x['ctc' + c.id] || '', joining_date: x['jd' + c.id] || '', terms: x['tm' + c.id] || '' } }), 'Offer sent to the GM/MD for the salary approval.')}>Make offer</Button>
                    </div>
                  )}
                  {of && (
                    <div className="flex flex-wrap items-center gap-2">
                      <span>Offer: {of.title} · {inr(of.ctc)} a year · joining {shortDate(of.joining_date)}</span>
                      {of.decision_note && <span className="text-ms-muted">({of.decision_note})</span>}
                      {of.status === 'to_approve' && isTop && <>
                        <Button size="sm" onClick={() => run(() => supabase.rpc('os_offer_decide', { p_id: of.id, p_ok: true, p_note: null }), 'Salary approved. HR can send the offer.')}>Approve salary</Button>
                        <Button size="sm" variant="ghost" onClick={() => { const n = prompt('Why not?'); if (n) run(() => supabase.rpc('os_offer_decide', { p_id: of.id, p_ok: false, p_note: n }), 'Declined.'); }}>Decline</Button>
                      </>}
                      {['approved', 'sent'].includes(of.status) && <Button size="sm" onClick={() => sendOffer(c)}>{of.status === 'sent' ? 'Make a new link' : 'Send offer link'}</Button>}
                      {of.status === 'accepted' && <span className="text-ms-ok">Accepted by &quot;{of.answered_name}&quot;. Add them in SalaryBox, then start joining from People.</span>}
                    </div>
                  )}
                  {!['joined', 'rejected', 'withdrew'].includes(c.stage) && (
                    <div className="flex flex-wrap gap-2">
                      {c.stage === 'new' && <Button size="sm" variant="ghost" onClick={() => run(() => supabase.rpc('os_candidate_stage', { p_id: c.id, p_stage: 'screening', p_note: null }), 'Moved to screening.')}>Screening call done</Button>}
                      <Button size="sm" variant="ghost" onClick={() => { const n = prompt('Why not selected?'); if (n) run(() => supabase.rpc('os_candidate_stage', { p_id: c.id, p_stage: 'rejected', p_note: n }), 'Marked not selected.'); }}>Not selected</Button>
                      <Button size="sm" variant="ghost" onClick={() => { const n = prompt('What happened?'); if (n) run(() => supabase.rpc('os_candidate_stage', { p_id: c.id, p_stage: 'withdrew', p_note: n }), 'Marked withdrew.'); }}>Withdrew</Button>
                      {of?.status === 'accepted' && (
                        <>
                          <Select value={x['pf' + c.id] || ''} onChange={(e) => setX({ ...x, ['pf' + c.id]: e.target.value })}><option value="">Their SalaryBox profile…</option>{people.map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}</Select>
                          <Button size="sm" onClick={() => run(() => supabase.rpc('os_hr_start_joining', { p_profile: x['pf' + c.id] || null, p_candidate: c.id }), 'Joined. Joining checklist, probation and job description started.')}>Mark joined</Button>
                        </>
                      )}
                    </div>
                  )}
                </div>
              )}
            </Fragment>
          );
        })}
      </Card>
    </>
  );
}
