'use client';

// Reviews: quarterly and yearly reviews. The person adds a note, the manager rates 1–5, and for yearly reviews
// the GM or MD approve the increment. HR then enters the new salary in SalaryBox and marks it done here.
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { REVIEW, inr } from '@/lib/hr';

interface Rev {
  id: string; profile_id: string; person: string; department: string | null; job_title: string | null; manager_name: string | null; kind: string; period: string;
  self_note: string | null; rating: number | null; strengths: string | null; improve: string | null; training: string | null; scorecard_avg: number | null;
  increment_from: number | null; increment_to: number | null; increment_pct: number | null; status: string; current_ctc: number | null; approved_by_name: string | null;
}

function fyNow() { const d = new Date(); const y = d.getMonth() >= 3 ? d.getFullYear() : d.getFullYear() - 1; return `FY ${y}-${String(y + 1).slice(2)}`; }
function qNow() { const d = new Date(); return `${d.getFullYear()}-Q${Math.floor(d.getMonth() / 3) + 1}`; }

export default function ReviewsPage() {
  const [rows, setRows] = useState<Rev[]>([]);
  const [hr, setHr] = useState(false);
  const [top, setTop] = useState(false);
  const [me, setMe] = useState<string | null>(null);
  const [period, setPeriod] = useState('');
  const [f, setF] = useState<Record<string, Record<string, string>>>({});
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const [r, h, t, u] = await Promise.all([
      supabase.from('hr_review_list').select('*').order('created_at', { ascending: false }),
      supabase.rpc('os_hr_staff', {}), supabase.rpc('os_is_top_exec', {}), supabase.auth.getUser(),
    ]);
    setRows((r.data as Rev[]) || []); setHr(!!h.data); setTop(!!t.data); setMe(u.data.user?.id || null);
  }, []);
  useEffect(() => { load(); }, [load]);
  const periods = useMemo(() => Array.from(new Set(rows.map((r) => r.period))), [rows]);
  const list = rows.filter((r) => !period || r.period === period);
  const set = (id: string, k: string, v: string) => setF({ ...f, [id]: { ...(f[id] || {}), [k]: v } });
  const run = async (fn: () => PromiseLike<{ error: { message?: string } | null }>, ok: string) => {
    setMsg(null); const { error } = await fn();
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok }); load(); }
  };

  return (
    <>
      <PageHeader title="Reviews" subtitle="Quarterly and yearly reviews. The person writes a note, the manager rates 1–5, and the GM or MD approve yearly increments. Salaries are then changed in SalaryBox." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {hr && (
        <Card title="Start a review round" className="mb-4">
          <div className="flex flex-wrap gap-2">
            <Button variant="ghost" onClick={() => run(() => supabase.rpc('os_review_open', { p_kind: 'quarter', p_period: qNow(), p_people: null }), `Quarterly reviews for ${qNow()} sent to everyone.`)}>Quarterly ({qNow()})</Button>
            <Button variant="ghost" onClick={() => run(() => supabase.rpc('os_review_open', { p_kind: 'year', p_period: fyNow(), p_people: null }), `Yearly reviews for ${fyNow()} sent to everyone.`)}>Yearly ({fyNow()})</Button>
          </div>
          <p className="mt-2 text-xs text-ms-muted">Each person gets a reminder to add their note; then their manager is asked to rate. The average of their approved monthly scorecards is shown beside it.</p>
        </Card>
      )}
      <Card title="Reviews" actions={<Select value={period} onChange={(e) => setPeriod(e.target.value)}><option value="">All periods</option>{periods.map((p) => <option key={p}>{p}</option>)}</Select>}>
        {list.length === 0 && <p className="text-sm text-ms-muted">No reviews yet.</p>}
        {list.map((r) => {
          const st = REVIEW[r.status]; const v = f[r.id] || {};
          const mine = r.profile_id === me;
          return (
            <div key={r.id} className="border-b border-ms-line py-3 last:border-0">
              <div className="flex flex-wrap items-center gap-2">
                <div className="min-w-56 flex-1">
                  <p className="font-medium">{r.person} <span className="text-xs text-ms-muted">{r.kind === 'year' ? 'Yearly' : 'Quarterly'} · {r.period}</span></p>
                  <p className="text-xs text-ms-muted">{[r.job_title, r.department, r.manager_name ? `manager ${r.manager_name}` : null, r.scorecard_avg != null ? `scorecards average ${r.scorecard_avg}` : null].filter(Boolean).join(' · ')}</p>
                </div>
                {r.rating != null && <Badge tone={r.rating >= 4 ? 'ok' : r.rating <= 2 ? 'bad' : 'neutral'}>{r.rating} / 5</Badge>}
                <Badge tone={st.tone}>{st.label}</Badge>
              </div>
              {r.self_note && <p className="mt-1 text-sm"><span className="text-ms-muted">Their note:</span> {r.self_note}</p>}
              {(r.strengths || r.improve || r.training) && <p className="mt-1 text-sm text-ms-muted">{[r.strengths && `Good at: ${r.strengths}`, r.improve && `To improve: ${r.improve}`, r.training && `Training: ${r.training}`].filter(Boolean).join(' · ')}</p>}
              {r.status === 'self' && (mine || hr) && (
                <div className="mt-2 flex flex-wrap items-end gap-2">
                  <Field label="Your note: what went well, what you want to learn"><Input value={v.self_note || ''} onChange={(e) => set(r.id, 'self_note', e.target.value)} /></Field>
                  <Button size="sm" onClick={() => run(() => supabase.rpc('os_review_save', { p_id: r.id, p: { self_note: v.self_note || '' } }), 'Sent to your manager.')}>Send</Button>
                </div>
              )}
              {r.status === 'manager' && !mine && (
                <div className="mt-2 grid items-end gap-2 sm:grid-cols-5">
                  <Field label="Rating"><Select value={v.rating || ''} onChange={(e) => set(r.id, 'rating', e.target.value)}><option value="">—</option>{[5, 4, 3, 2, 1].map((n) => <option key={n} value={n}>{n} — {['', 'Poor', 'Below what we need', 'Meets what we need', 'Very good', 'Outstanding'][n]}</option>)}</Select></Field>
                  <Field label="Good at"><Input value={v.strengths || ''} onChange={(e) => set(r.id, 'strengths', e.target.value)} /></Field>
                  <Field label="To improve"><Input value={v.improve || ''} onChange={(e) => set(r.id, 'improve', e.target.value)} /></Field>
                  <Field label="Training needed"><Input value={v.training || ''} onChange={(e) => set(r.id, 'training', e.target.value)} /></Field>
                  <Button size="sm" onClick={() => run(() => supabase.rpc('os_review_save', { p_id: r.id, p: v }), r.kind === 'year' ? 'Sent to the GM/MD for the increment.' : 'Review saved.')}>Save rating</Button>
                </div>
              )}
              {r.status === 'to_approve' && (
                <div className="mt-2 flex flex-wrap items-end gap-2 text-sm">
                  <span>Suggested increment {r.increment_from}–{r.increment_to}%{r.current_ctc ? ` on ${inr(r.current_ctc)} a year` : ''}</span>
                  {top && <>
                    <Field label="Increment %"><Input type="number" value={v.increment_pct || ''} onChange={(e) => set(r.id, 'increment_pct', e.target.value)} /></Field>
                    {v.increment_pct && r.current_ctc && <span className="text-ms-muted">New: {inr(Math.round(r.current_ctc * (1 + Number(v.increment_pct) / 100)))}</span>}
                    <Button size="sm" onClick={() => run(() => supabase.rpc('os_review_save', { p_id: r.id, p: { increment_pct: v.increment_pct || '' } }), 'Approved. The increment letter waits in Letters.')}>Approve increment</Button>
                  </>}
                </div>
              )}
              {r.status === 'approved' && r.kind === 'year' && (
                <div className="mt-2 flex flex-wrap items-center gap-2 text-sm">
                  <span>Approved {r.increment_pct}% by {r.approved_by_name}{r.current_ctc ? ` → ${inr(Math.round(r.current_ctc * (1 + Number(r.increment_pct) / 100)))} a year` : ''}.</span>
                  {hr && <Button size="sm" onClick={() => run(() => supabase.rpc('os_review_save', { p_id: r.id, p: {} }), 'Marked entered in SalaryBox.')}>Entered in SalaryBox</Button>}
                </div>
              )}
            </div>
          );
        })}
      </Card>
    </>
  );
}
