'use client';

// Reconnect: every quiet contact on my list (and, for the Sales Head, GM and MD, the whole team's), this month's score,
// and the settings: how long before a contact counts as quiet, how many a day, and the win-back bonus.

import { Fragment, useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, EmptyState, Field, Input, Notice, PageHeader, Table } from '@ms/ui/components';
import { CheckCircle2, HeartHandshake, Settings, Users } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { money, moneyShort, rpcError } from '@/lib/sales';
import { type ReconnectRow, type ReconnectScore, STATUS_LABEL } from '@/lib/reconnect';
import { ReconnectItem, ScoreLine, useBooks, useMyFirstName } from '@/components/sales/Reconnect';

interface Person extends ReconnectScore { user_id: string; full_name: string; job_title: string | null }
interface Board {
  people: Person[]; waiting_unassigned: number; total_open: number;
  settings: { dormant_days: number; per_day: number; snooze_days: number; bonus: number; bonus_min_order: number };
}

export default function ReconnectPage() {
  const { session } = useStore();
  const me = session?.user?.id;
  const books = useBooks();
  const myName = useMyFirstName();
  const [who, setWho] = useState<string>('');
  const [rows, setRows] = useState<ReconnectRow[] | null>(null);
  const [score, setScore] = useState<ReconnectScore | null>(null);
  const [board, setBoard] = useState<Board | null>(null);
  const [isManager, setIsManager] = useState(false);
  const [filter, setFilter] = useState('open');
  const [s, setS] = useState<Board['settings'] | null>(null);
  const [msg, setMsg] = useState('');
  const [error, setError] = useState('');

  const person = who || me || '';
  const load = useCallback(async () => {
    if (!person) return;
    setError('');
    const [r, sc, mg] = await Promise.all([
      supabase.rpc('os_reconnect_rows', { p_user: person, p_today_only: false }),
      supabase.rpc('os_reconnect_score', { p_user: person }),
      supabase.rpc('os_reconnect_manager'),
    ]);
    if (r.error) { setError(rpcError(r.error)); setRows([]); } else setRows((r.data as { rows: ReconnectRow[] }).rows);
    if (!sc.error) setScore(sc.data as ReconnectScore);
    const manager = !!mg.data;
    setIsManager(manager);
    if (manager) {
      const b = await supabase.rpc('os_reconnect_board');
      if (!b.error) { setBoard(b.data as Board); setS((x) => x || (b.data as Board).settings); }
    }
  }, [person]);
  useEffect(() => { load(); }, [load]);

  const act = async (p: PromiseLike<{ error: { message: string } | null }>, ok: string) => {
    setMsg(''); setError('');
    const { error: e } = await p;
    if (e) return setError(rpcError(e));
    setMsg(ok); load();
  };

  const today = new Date().toISOString().slice(0, 10);
  const shown = (rows || []).filter((r) => filter === 'open' ? r.status !== 'enquiry'
    : filter === 'due' ? (!r.next_on || r.next_on <= today) && r.status !== 'resting' && r.status !== 'enquiry'
    : filter === 'talking' ? r.status === 'talking' : filter === 'enquiry' ? r.status === 'enquiry' : r.status === 'resting');
  const viewing = board?.people.find((p) => p.user_id === person);

  return (
    <>
      <PageHeader title="Reconnect"
        subtitle="Architects, designers, PMCs, builders and past buyers we have not spoken to for a while. A few each day, most valuable first. An enquiry from one that becomes an order earns the win-back bonus." />
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      {msg && <div className="mb-4"><Notice tone="ok">{msg}</Notice></div>}

      <div className="grid items-start gap-5 xl:grid-cols-[1.4fr_1fr]">
        <Card title={who && viewing ? `${viewing.full_name}'s list` : 'My list'} icon={<HeartHandshake />}
          subtitle={rows ? `${rows.length} contacts open` : undefined}
          actions={
            <div className="flex gap-1">
              {[['due', 'Due now'], ['open', 'All'], ['talking', 'Talking'], ['resting', 'Resting'], ['enquiry', 'Enquiry made']].map(([k, l]) => (
                <button key={k} onClick={() => setFilter(k)}
                  className={`rounded-ms border px-2 py-0.5 text-xs font-semibold ${filter === k ? 'border-ms-ink bg-ms-primary text-ms-on-primary' : 'border-ms-line text-ms-muted'}`}>{l}</button>
              ))}
            </div>
          }>
          {score && <div className="mb-2"><ScoreLine s={score} /></div>}
          {rows === null ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? (
            <EmptyState icon={<CheckCircle2 />} title="Nothing here">No contacts in this view.</EmptyState>
          ) : (
            <ul className="divide-y divide-ms-line/70">
              {shown.map((r) => (
                <Fragment key={r.id}>
                  {r.status === 'enquiry' ? (
                    <li className="flex items-center justify-between gap-2 py-3">
                      <span className="text-sm font-bold">{r.name}</span>
                      <a href={`/sales/leads/${r.lead_id}`} className="text-xs font-semibold text-ms-accent hover:underline">Open the enquiry</a>
                    </li>
                  ) : <ReconnectItem r={r} books={books} me={myName} onDone={load} />}
                  {isManager && board && (
                    <li className="-mt-1 mb-2 flex list-none items-center gap-2 text-xs text-ms-muted">
                      <Badge>{STATUS_LABEL[r.status] || r.status}</Badge>
                      {r.assigned_why === 'their_contact' ? 'Their own contact' : r.assigned_why === 'by_hand' ? 'Moved by hand' : 'Shared out'}
                      <select defaultValue="" onChange={(e) => e.target.value && act(supabase.rpc('os_reconnect_assign', { p_target: r.id, p_user: e.target.value }), 'Moved.')}
                        className="ml-auto rounded-ms border border-ms-line bg-ms-surface px-1.5 py-0.5 text-xs">
                        <option value="">Move to…</option>
                        {board.people.filter((p) => p.user_id !== r.assigned_to).map((p) => <option key={p.user_id} value={p.user_id}>{p.full_name}</option>)}
                      </select>
                    </li>
                  )}
                </Fragment>
              ))}
            </ul>
          )}
        </Card>

        <div className="space-y-5">
          {isManager && board && (
            <Card title="The team this month" icon={<Users />}
              subtitle={`${board.total_open} contacts on lists${board.waiting_unassigned ? ` · ${board.waiting_unassigned} not given to anyone yet` : ''}`}
              actions={<Button size="sm" variant="ghost" onClick={() => act(supabase.rpc('os_reconnect_refresh'), 'Looked again for quiet contacts.')}>Look again now</Button>}>
              <Table head={['Person', 'On list', 'Contacted', 'Enquiries', 'Won back', 'Bonus']}>
                {board.people.map((p) => (
                  <tr key={p.user_id} onClick={() => setWho(p.user_id === me ? '' : p.user_id)}
                    className={`cursor-pointer ${p.user_id === person ? 'bg-ms-surface-2' : ''}`}>
                    <td className="font-semibold">{p.full_name}</td><td>{p.on_list}</td><td>{p.contacted}</td><td>{p.enquiries}</td>
                    <td>{p.wins}{p.win_value ? ` · ${moneyShort(p.win_value)}` : ''}</td><td>{money(p.bonus)}</td>
                  </tr>
                ))}
              </Table>
              <p className="mt-2 text-xs text-ms-muted">Tap a person to see their list and move contacts.</p>
            </Card>
          )}
          {isManager && s && (
            <Card title="Reconnect settings" icon={<Settings />} subtitle="The win-back bonus is changed only by the GM or MD">
              <div className="grid grid-cols-2 gap-3">
                <Field label="Quiet after (days)"><Input type="number" value={s.dormant_days} onChange={(e) => setS({ ...s, dormant_days: Number(e.target.value) })} /></Field>
                <Field label="New names per person per day"><Input type="number" value={s.per_day} onChange={(e) => setS({ ...s, per_day: Number(e.target.value) })} /></Field>
                <Field label="Rest after 'not now' (days)"><Input type="number" value={s.snooze_days} onChange={(e) => setS({ ...s, snooze_days: Number(e.target.value) })} /></Field>
                <Field label="Win-back bonus (₹)"><Input type="number" value={s.bonus} onChange={(e) => setS({ ...s, bonus: Number(e.target.value) })} /></Field>
                <Field label="Smallest order for the bonus (₹, before GST)"><Input type="number" value={s.bonus_min_order} onChange={(e) => setS({ ...s, bonus_min_order: Number(e.target.value) })} /></Field>
              </div>
              <div className="mt-3">
                <Button size="sm" onClick={() => {
                  const p: Record<string, number> = { dormant_days: s.dormant_days, per_day: s.per_day, snooze_days: s.snooze_days };
                  if (board && (s.bonus !== board.settings.bonus || s.bonus_min_order !== board.settings.bonus_min_order)) { p.bonus = s.bonus; p.bonus_min_order = s.bonus_min_order; }
                  act(supabase.rpc('os_reconnect_settings_save', { p }), 'Saved.');
                }}>Save</Button>
              </div>
            </Card>
          )}
          <Card title="How it works">
            <ul className="list-disc space-y-1.5 pl-5 text-sm text-ms-muted">
              <li>Each morning you get a few quiet contacts, biggest past business first. Promised call-backs always come back on their date.</li>
              <li>A contact who was yours (or whose last order was yours) stays with you. The rest are shared across the team.</li>
              <li>Call, WhatsApp or email. Send the latest catalogue in one tap. Then tap what happened.</li>
              <li>When they have a requirement, make the enquiry from here. It goes to your pipeline as a normal enquiry.</li>
              <li>If it becomes an order of {board ? moneyShort(board.settings.bonus_min_order) : '₹1 lakh'} or more before GST, you earn {board ? money(board.settings.bonus) : '₹1,000'} on top of your regular incentive.</li>
              <li>Four calls with no answer, or &quot;not now&quot;: the contact rests for a while and comes back later.</li>
            </ul>
          </Card>
          {score && !isManager && score.on_list === 0 && <Notice>No contacts on your list yet. New ones are added every morning.</Notice>}
        </div>
      </div>
    </>
  );
}
