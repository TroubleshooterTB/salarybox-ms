'use client';

// My page: everything HR needs from me. Announcements to read, my job description to sign (and ones waiting for my
// signature as a team leader, GM or MD), my review note, letters, company items to confirm, staff purchases, incentives.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { monthLabel } from '@/lib/salesTools';
import { ASSET_KIND, LETTER, STEP, inr } from '@/lib/hr';
import GoogleCalendarCard from '@/components/me/GoogleCalendarCard';
import MySalaryCard from '@/components/os/MySalaryCard';
import { MyPromotionCard } from '@/components/hr/PromotionChecks';

interface Ann { id: string; title: string; body: string; needs_agree: boolean; created_at: string; posted_by: string | null; my_read: { agreed: boolean } | null }
interface Sign { jd_id: string; title: string; version: string; body: string | null; profile_id: string; person: string; next_sig: string | null; next_step: string | null; complete: boolean; my_turn: boolean }
interface Rev { id: string; profile_id: string; kind: string; period: string; status: string; rating: number | null; increment_pct: number | null }
interface Letter { id: string; profile_id: string; kind: string; status: string; number: string | null; purpose: string | null; decision_note: string | null; created_at: string }
interface Asset { id: string; tag: string; kind: string; name: string; holder_id: string | null; last_issue: { id: string; acked_at: string | null } | null }
interface Sp { id: string; profile_id: string; description: string; staff_price: number; pay_by: string; instalments: number; status: string; decision_note: string | null }
interface Inc { id: string; profile_id: string; month: string; amount: number; status: string }

export default function MyPage() {
  const [me, setMe] = useState<{ id: string; name: string } | null>(null);
  const [ann, setAnn] = useState<Ann[]>([]);
  const [signs, setSigns] = useState<Sign[]>([]);
  const [revs, setRevs] = useState<Rev[]>([]);
  const [letters, setLetters] = useState<Letter[]>([]);
  const [assets, setAssets] = useState<Asset[]>([]);
  const [sp, setSp] = useState<Sp[]>([]);
  const [inc, setInc] = useState<Inc[]>([]);
  const [x, setX] = useState<Record<string, string>>({});
  const [open, setOpen] = useState<string | null>(null);
  const [found, setFound] = useState<{ id: string; name: string; code: string | null; mrp: number }[]>([]);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const u = (await supabase.auth.getUser()).data.user;
    if (!u) return;
    const [p, a, s, r, l, as, st, ic] = await Promise.all([
      supabase.from('profiles').select('full_name').eq('id', u.id).maybeSingle(),
      supabase.from('announcement_list').select('id, title, body, needs_agree, created_at, posted_by, my_read').order('created_at', { ascending: false }).limit(20),
      supabase.from('jd_signing_list').select('jd_id, title, version, body, profile_id, person, next_sig, next_step, complete, my_turn'),
      supabase.from('hr_review_list').select('id, profile_id, kind, period, status, rating, increment_pct').eq('profile_id', u.id).order('created_at', { ascending: false }),
      supabase.from('hr_letter_list').select('id, profile_id, kind, status, number, purpose, decision_note, created_at').eq('profile_id', u.id).order('created_at', { ascending: false }),
      supabase.from('company_asset_list').select('id, tag, kind, name, holder_id, last_issue').eq('holder_id', u.id),
      supabase.from('staff_purchase_list').select('id, profile_id, description, staff_price, pay_by, instalments, status, decision_note').eq('profile_id', u.id).order('created_at', { ascending: false }),
      supabase.from('hr_incentive_list').select('id, profile_id, month, amount, status').eq('profile_id', u.id).order('month', { ascending: false }).limit(12),
    ]);
    setMe({ id: u.id, name: (p.data as { full_name: string } | null)?.full_name || '' });
    setAnn((a.data as Ann[]) || []); setSigns((s.data as Sign[]) || []); setRevs((r.data as Rev[]) || []); setLetters((l.data as Letter[]) || []);
    setAssets((as.data as Asset[]) || []); setSp((st.data as Sp[]) || []); setInc((ic.data as Inc[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  const run = async (fn: () => PromiseLike<{ error: { message?: string } | null }>, ok: string) => {
    setMsg(null); const { error } = await fn();
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok }); load(); }
  };
  const search = async (q: string) => {
    setX({ ...x, sq: q });
    if (q.trim().length < 2) { setFound([]); return; }
    const { data } = await supabase.rpc('os_staff_product_search', { p_q: q });
    setFound((data as typeof found) || []);
  };

  const unread = ann.filter((a) => !a.my_read || (a.needs_agree && !a.my_read.agreed));
  const toSign = signs.filter((s) => !s.complete && s.next_sig && s.my_turn);
  const myJd = signs.filter((s) => s.profile_id === me?.id);
  const selfReview = revs.filter((r) => r.status === 'self');
  const toConfirm = assets.filter((a) => a.last_issue && !a.last_issue.acked_at);

  return (
    <>
      <PageHeader title={me?.name ? `Hello, ${me.name.split(' ')[0]}` : 'My page'} subtitle="Your payslips, leave, claims and letters, things HR needs from you and the company items you hold."
        actions={<Link href="/office/cover" className="text-sm font-semibold text-ms-accent hover:underline">Going away? Set who approves for you</Link>} />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <Link href="/me/role" className="mb-4 flex items-center justify-between rounded-ms border border-ms-line/70 bg-ms-surface px-5 py-4 shadow-ms hover:bg-ms-surface-2">
        <span><span className="block font-bold text-ms-ink">My role</span><span className="block text-sm text-ms-muted">Your job, your KRAs and KPIs, and your steps in the order journey</span></span>
        <span className="text-sm font-semibold text-ms-accent">Open</span>
      </Link>
      <MySalaryCard />
      <GoogleCalendarCard />

      {unread.map((a) => (
        <Card key={a.id} title={a.title} className="mb-3" actions={<span className="text-xs text-ms-muted">{a.posted_by} · {when(a.created_at)}</span>}>
          <p className="whitespace-pre-line text-sm">{a.body}</p>
          <div className="mt-3">
            {a.needs_agree
              ? <Button size="sm" onClick={() => run(() => supabase.rpc('os_announcement_read', { p_id: a.id, p_agree: true }), 'Thank you.')}>I have read and agree</Button>
              : <Button size="sm" variant="ghost" onClick={() => run(() => supabase.rpc('os_announcement_read', { p_id: a.id, p_agree: false }), 'Marked read.')}>Mark read</Button>}
          </div>
        </Card>
      ))}

      {toSign.length > 0 && (
        <Card title="To sign" className="mb-3">
          {toSign.map((s) => (
            <div key={s.next_sig!} className="border-b border-ms-line py-2 last:border-0">
              <div className="flex flex-wrap items-center gap-2">
                <div className="min-w-56 flex-1"><p className="font-medium">{s.title} v{s.version}</p><p className="text-xs text-ms-muted">{s.profile_id === me?.id ? 'Your job description' : `${s.person}'s job description — you sign as ${STEP[s.next_step!]}`}</p></div>
                <Button size="sm" variant="ghost" onClick={() => setOpen(open === s.next_sig ? null : s.next_sig)}>{open === s.next_sig ? 'Hide' : 'Read'}</Button>
              </div>
              {open === s.next_sig && <p className="mt-2 max-h-80 overflow-auto whitespace-pre-line rounded-md bg-ms-surface-2 p-3 text-sm">{s.body || 'Ask HR for the document.'}</p>}
              <div className="mt-2 flex flex-wrap items-end gap-2">
                <Field label="Type your full name to sign"><Input value={x['sg' + s.next_sig] || ''} onChange={(e) => setX({ ...x, ['sg' + s.next_sig]: e.target.value })} /></Field>
                <Button size="sm" onClick={() => run(() => supabase.rpc('os_jd_sign', { p_sig: s.next_sig, p_name: x['sg' + s.next_sig] || '' }), 'Signed. The next person is told.')}>Sign</Button>
              </div>
            </div>
          ))}
        </Card>
      )}

      {selfReview.map((r) => (
        <Card key={r.id} title={`Your ${r.kind === 'year' ? 'yearly' : 'quarterly'} review · ${r.period}`} className="mb-3">
          <Field label="What went well, what was hard, what you want to learn next">
            <textarea className="min-h-24 w-full rounded-md border border-ms-line bg-ms-surface p-2 text-sm" value={x['rv' + r.id] || ''} onChange={(e) => setX({ ...x, ['rv' + r.id]: e.target.value })} />
          </Field>
          <Button size="sm" className="mt-2" onClick={() => run(() => supabase.rpc('os_review_save', { p_id: r.id, p: { self_note: x['rv' + r.id] || '' } }), 'Sent to your manager.')}>Send to my manager</Button>
        </Card>
      ))}

      {toConfirm.length > 0 && (
        <Card title="Confirm you received" className="mb-3">
          {toConfirm.map((a) => (
            <div key={a.id} className="flex flex-wrap items-center gap-2 border-b border-ms-line py-2 last:border-0">
              <p className="flex-1">{a.name} <span className="text-xs text-ms-muted">{ASSET_KIND[a.kind]} · {a.tag}</span></p>
              <Button size="sm" onClick={() => run(() => supabase.rpc('os_company_asset_ack', { p_move: a.last_issue!.id }), 'Confirmed.')}>I have it</Button>
            </div>
          ))}
        </Card>
      )}

      <div className="grid gap-3 md:grid-cols-2">
        <Card title="Letters">
          <div className="mb-3 flex flex-wrap items-end gap-2">
            <Field label="Ask for"><Select value={x.lk || 'salary_certificate'} onChange={(e) => setX({ ...x, lk: e.target.value })}>{['salary_certificate', 'employment', 'address_proof', 'experience'].map((k) => <option key={k} value={k}>{LETTER[k]}</option>)}</Select></Field>
            <Field label="For (e.g. bank loan, visa)"><Input value={x.lp || ''} onChange={(e) => setX({ ...x, lp: e.target.value })} /></Field>
            <Button size="sm" onClick={() => run(() => supabase.rpc('os_letter_request', { p_kind: x.lk || 'salary_certificate', p_purpose: x.lp || '' }), 'Asked. HR will issue it.')}>Ask HR</Button>
          </div>
          {letters.length === 0 && <p className="text-sm text-ms-muted">No letters yet.</p>}
          {letters.map((l) => (
            <div key={l.id} className="flex items-center gap-2 border-b border-ms-line py-1.5 text-sm last:border-0">
              <span className="flex-1">{LETTER[l.kind]} <span className="text-xs text-ms-muted">{shortDate(l.created_at)}</span></span>
              {l.status === 'issued' ? <Link className="text-ms-accent" href={`/me/letters/${l.id}`}>Download</Link> : l.status === 'declined' ? <Badge tone="bad">Declined: {l.decision_note}</Badge> : <Badge tone="warn">With HR</Badge>}
            </div>
          ))}
        </Card>

        <Card title="Company items with me">
          {assets.length === 0 && <p className="text-sm text-ms-muted">None.</p>}
          {assets.map((a) => <p key={a.id} className="border-b border-ms-line py-1.5 text-sm last:border-0">{a.name} <span className="text-xs text-ms-muted">{ASSET_KIND[a.kind]} · {a.tag}</span></p>)}
        </Card>

        <Card title="Buy at the staff price">
          <div className="grid gap-2">
            <Input value={x.sq || ''} placeholder="Search the catalogue" onChange={(e) => search(e.target.value)} />
            {found.map((p) => (
              <button key={p.id} className={`rounded-md border px-2 py-1 text-left text-sm ${x.pid === p.id ? 'border-ms-accent' : 'border-ms-line'}`} onClick={() => setX({ ...x, pid: p.id, pname: p.name })}>
                {p.name} <span className="text-xs text-ms-muted">{p.code} · MRP {inr(p.mrp)}</span>
              </button>
            ))}
            {x.pid && (
              <div className="flex flex-wrap items-end gap-2">
                <Field label="Quantity"><Input type="number" value={x.qty || '1'} onChange={(e) => setX({ ...x, qty: e.target.value })} /></Field>
                <Field label="Pay by"><Select value={x.pay || 'link'} onChange={(e) => setX({ ...x, pay: e.target.value })}><option value="link">Payment link</option><option value="salary">From my salary</option></Select></Field>
                {x.pay === 'salary' && <Field label="Months"><Select value={x.inst || '1'} onChange={(e) => setX({ ...x, inst: e.target.value })}>{[1, 2, 3, 4, 5, 6, 9, 12].map((n) => <option key={n}>{n}</option>)}</Select></Field>}
                <Button size="sm" onClick={() => run(() => supabase.rpc('os_staff_purchase_ask', { p: { product_id: x.pid, qty: x.qty || '1', pay_by: x.pay || 'link', instalments: x.inst || '1' } }), `Asked for ${x.pname}. The GM approves it.`).then(() => { setX({}); setFound([]); })}>Ask</Button>
              </div>
            )}
          </div>
          {sp.map((s) => (
            <div key={s.id} className="mt-2 flex items-center gap-2 border-t border-ms-line pt-2 text-sm">
              <span className="flex-1">{s.description} · {inr(s.staff_price)}{s.pay_by === 'salary' ? ` over ${s.instalments} month${s.instalments === 1 ? '' : 's'}` : ''}</span>
              <Badge tone={s.status === 'declined' ? 'bad' : s.status === 'to_approve' ? 'warn' : 'ok'}>{{ to_approve: 'Waiting', approved: 'Approved', entered: 'Done', declined: 'Declined', cancelled: 'Cancelled' }[s.status]}</Badge>
              {s.status === 'to_approve' && <Button size="sm" variant="ghost" onClick={() => run(() => supabase.rpc('os_staff_purchase_decide', { p_id: s.id, p_step: 'cancelled', p_note: null }), 'Cancelled.')}>Cancel</Button>}
            </div>
          ))}
        </Card>

        <MyPromotionCard />

        <Card title="My job description, reviews and incentives">
          {myJd.map((s) => <p key={s.jd_id} className="py-1 text-sm">{s.title} v{s.version} — {s.complete ? <span className="text-ms-ok">fully signed</span> : `waiting for ${STEP[s.next_step || ''] || '—'}`}</p>)}
          {revs.filter((r) => r.status !== 'self').map((r) => <p key={r.id} className="py-1 text-sm">{r.kind === 'year' ? 'Yearly' : 'Quarterly'} review {r.period}: {r.rating ? `${r.rating}/5` : 'with your manager'}{r.increment_pct != null ? ` · increment ${r.increment_pct}%` : ''}</p>)}
          {inc.map((i) => <p key={i.id} className="py-1 text-sm">Incentive {monthLabel(i.month)}: <b>{inr(i.amount)}</b> {i.status === 'entered' ? <span className="text-xs text-ms-ok">in your salary</span> : <span className="text-xs text-ms-muted">coming in your salary</span>}</p>)}
          {myJd.length + revs.length + inc.length === 0 && <p className="text-sm text-ms-muted">Nothing yet.</p>}
        </Card>
      </div>
    </>
  );
}
