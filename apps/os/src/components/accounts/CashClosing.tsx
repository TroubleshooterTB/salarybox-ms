'use client';

// Daily cash closing. The keeper of a cash point (showroom or factory desk) counts the cash at the end of the day;
// Accounts checks the bank deposit and sets up the cash points.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat, Table, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import Attachments from '@/components/os/Attachments';
import { ymdLocal, type CashClosing as Closing, type CashPoint } from '@/lib/accounts';

interface Day { opening: number; last_closed: string | null; receipts: number; payments: { order: string; customer: string; amount: number; status: string }[] }
interface Person { id: string; full_name: string; role_name: string | null }
const blank = { paid_out: '', paid_out_note: '', deposited: '', deposit_ref: '', counted: '', reason: '' };

export default function CashClosing({ forAccounts }: { forAccounts: boolean }) {
  const today = ymdLocal(new Date());
  const [points, setPoints] = useState<CashPoint[]>([]);
  const [point, setPoint] = useState('');
  const [day, setDay] = useState(today);
  const [info, setInfo] = useState<Day | null>(null);
  const [done, setDone] = useState<Closing | null>(null);
  const [f, setF] = useState(blank);
  const [recent, setRecent] = useState<Closing[]>([]);
  const [people, setPeople] = useState<Person[]>([]);
  const [edit, setEdit] = useState<{ id: string | null; name: string; place: string; keeper_ids: string[]; is_active: boolean } | null>(null);
  const [verifyNote, setVerifyNote] = useState<Record<string, string>>({});
  const [loaded, setLoaded] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const [a, b, c] = await Promise.all([
      supabase.from('cash_point_list').select('*').order('name'),
      supabase.from('cash_closing_list').select('*').order('day', { ascending: false }).limit(60),
      forAccounts ? supabase.from('cash_keeper_people').select('*').order('full_name') : Promise.resolve({ data: [] }),
    ]);
    const ps = ((a.data as CashPoint[]) || []).filter((p) => p.is_active || forAccounts);
    setPoints(ps); setRecent((b.data as Closing[]) || []); setPeople((c.data as Person[]) || []); setLoaded(true);
    setPoint((cur) => cur || (ps.find((p) => p.is_mine && p.is_active) || (forAccounts ? null : ps[0]))?.id || '');
  }, [forAccounts]);
  useEffect(() => { load(); }, [load]);

  const loadDay = useCallback(async () => {
    if (!point) { setInfo(null); setDone(null); return; }
    const [a, b] = await Promise.all([
      supabase.rpc('os_cash_day', { p_point: point, p_day: day }),
      supabase.from('cash_closing_list').select('*').eq('cash_point_id', point).eq('day', day).maybeSingle(),
    ]);
    setInfo((a.data as Day) || null);
    const c = b.data as Closing | null;
    setDone(c);
    setF(c ? { paid_out: String(c.paid_out || ''), paid_out_note: c.paid_out_note || '', deposited: String(c.deposited || ''),
      deposit_ref: c.deposit_ref || '', counted: String(c.counted), reason: c.reason || '' } : blank);
  }, [point, day]);
  useEffect(() => { loadDay(); }, [loadDay]);

  const run = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return false; }
    setMsg({ tone: 'ok', text: ok }); await load(); await loadDay();
    return true;
  };

  const expected = info ? info.opening + info.receipts - (Number(f.paid_out) || 0) - (Number(f.deposited) || 0) : 0;
  const diff = f.counted === '' ? 0 : Number(f.counted) - expected;
  const mine = points.filter((p) => p.is_mine && p.is_active);
  const selectable = forAccounts ? points : mine;
  const cp = points.find((p) => p.id === point);
  const toVerify = recent.filter((r) => r.status === 'submitted');
  const notClosed = points.filter((p) => p.is_active && (!p.last_closed || p.last_closed < ymdLocal(new Date(Date.now() - 864e5))));

  return (
    <>
      <PageHeader title="Cash closing" subtitle={forAccounts
        ? 'Every cash point counts its cash at the end of the day. Check the bank deposits here and set up who looks after each cash point.'
        : 'At the end of the day, count the cash in hand and enter what was paid out or put in the bank.'} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {forAccounts && (
        <div className="mb-6 grid grid-cols-2 gap-4 md:grid-cols-4">
          <Stat label="Cash points" value={String(points.filter((p) => p.is_active).length)} />
          <Stat label="Days to check" value={String(toVerify.length)} />
          <Stat label="Not closed since yesterday" value={String(notClosed.length)} />
          <Stat label="Cash in hand" value={money(points.reduce((a, p) => a + Number(p.cash_in_hand || 0), 0))} />
        </div>
      )}

      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : selectable.length === 0 && !forAccounts ? (
        <Notice tone="neutral">You do not look after a cash point. Accounts sets this up.</Notice>
      ) : (
        <div className="space-y-6">
          <Card title="Close a day">
            <div className="mb-4 grid gap-3 sm:grid-cols-3">
              <Field label="Cash point"><Select value={point} onChange={(e) => setPoint(e.target.value)}>
                {forAccounts && <option value="">Pick…</option>}
                {selectable.map((p) => <option key={p.id} value={p.id}>{p.name}{p.place ? ` · ${p.place}` : ''}</option>)}</Select></Field>
              <Field label="Day"><Input type="date" max={today} value={day} onChange={(e) => setDay(e.target.value)} /></Field>
              {cp && <div className="self-end pb-2 text-sm text-ms-muted">Last closed {cp.last_closed ? shortDate(cp.last_closed) : 'never'}</div>}
            </div>
            {!point || !info ? <p className="text-sm text-ms-muted">Pick a cash point.</p> : (
              <div className="grid gap-6 lg:grid-cols-2">
                <div>
                  <dl className="space-y-1.5 text-sm">
                    <div className="flex justify-between"><dt className="text-ms-muted">Cash at the start (last count{info.last_closed ? `, ${shortDate(info.last_closed)}` : ''})</dt><dd>{money(info.opening)}</dd></div>
                    <div className="flex justify-between"><dt className="text-ms-muted">Cash received from customers</dt><dd>+ {money(info.receipts)}</dd></div>
                    <div className="flex justify-between"><dt className="text-ms-muted">Paid out</dt><dd>− {money(Number(f.paid_out) || 0)}</dd></div>
                    <div className="flex justify-between"><dt className="text-ms-muted">Put in the bank</dt><dd>− {money(Number(f.deposited) || 0)}</dd></div>
                    <div className="flex justify-between border-t border-ms-line pt-1.5 font-semibold"><dt>Should be in hand</dt><dd>{money(expected)}</dd></div>
                  </dl>
                  <div className="mt-4">
                    <div className="mb-1 text-xs font-semibold uppercase tracking-wide text-ms-muted">Cash received that day</div>
                    {info.payments.length === 0 ? <p className="text-sm text-ms-muted">No cash payments recorded.</p> : (
                      <ul className="space-y-1 text-sm">{info.payments.map((p, i) => (
                        <li key={i} className="flex justify-between gap-2"><span>{p.customer} <span className="text-ms-muted">· {p.order}</span>{p.status === 'pending' && <span className="text-xs text-ms-warn"> · not checked yet</span>}</span><span>{money(p.amount)}</span></li>
                      ))}</ul>
                    )}
                  </div>
                </div>
                <div className="space-y-3">
                  {done?.status === 'verified' && <Notice tone="ok">Checked by {done.verified_by_name}. It cannot be changed.</Notice>}
                  <div className="grid grid-cols-2 gap-3">
                    <Field label="Paid out ₹"><Input inputMode="decimal" value={f.paid_out} onChange={(e) => setF({ ...f, paid_out: e.target.value })} /></Field>
                    <Field label="Paid out for"><Input value={f.paid_out_note} placeholder="e.g. tea, courier" onChange={(e) => setF({ ...f, paid_out_note: e.target.value })} /></Field>
                    <Field label="Put in the bank ₹"><Input inputMode="decimal" value={f.deposited} onChange={(e) => setF({ ...f, deposited: e.target.value })} /></Field>
                    <Field label="Bank slip number"><Input value={f.deposit_ref} onChange={(e) => setF({ ...f, deposit_ref: e.target.value })} /></Field>
                  </div>
                  <Field label="Cash counted in hand ₹"><Input inputMode="decimal" value={f.counted} onChange={(e) => setF({ ...f, counted: e.target.value })} /></Field>
                  {f.counted !== '' && Math.abs(diff) >= 0.01 && (
                    <>
                      <Notice tone="bad">The count is {money(Math.abs(diff))} {diff > 0 ? 'more' : 'less'} than it should be. Accounts and the GM will be told.</Notice>
                      <Field label="Reason for the difference"><Input value={f.reason} onChange={(e) => setF({ ...f, reason: e.target.value })} /></Field>
                    </>
                  )}
                  {done?.status !== 'verified' && (
                    <Button disabled={busy || f.counted === ''} onClick={() => run('os_cash_close', { p_point: point, p_day: day, p: {
                      paid_out: Number(f.paid_out) || 0, paid_out_note: f.paid_out_note, deposited: Number(f.deposited) || 0,
                      deposit_ref: f.deposit_ref, counted: Number(f.counted), reason: f.reason } }, 'Day closed. Thank you.')}>{done ? 'Update closing' : 'Close the day'}</Button>
                  )}
                  {done && <Attachments entityType="cash_closing" entityId={done.id} canAdd={done.status !== 'verified'} canRemove={done.status !== 'verified'}
                    title="Bank slip photo" emptyText="Add a photo of the bank deposit slip." />}
                </div>
              </div>
            )}
          </Card>

          <Card title={forAccounts ? 'Closed days' : 'My recent days'}>
            {recent.length === 0 ? <p className="text-sm text-ms-muted">No days closed yet.</p> : (
              <Table head={['Day', 'Cash point', 'Received', 'Paid out', 'To bank', 'Counted', 'Difference', '']}>
                {recent.map((r) => (
                  <tr key={r.id} className="border-t border-ms-line align-top">
                    <td className="py-2 pr-3 whitespace-nowrap">{shortDate(r.day)}<div className="text-xs text-ms-muted">{r.closed_by_name}</div></td>
                    <td className="py-2 pr-3">{r.cash_point_name}</td>
                    <td className="py-2 pr-3">{money(r.receipts)}</td>
                    <td className="py-2 pr-3">{r.paid_out ? money(r.paid_out) : '—'}{r.paid_out_note && <div className="text-xs text-ms-muted">{r.paid_out_note}</div>}</td>
                    <td className="py-2 pr-3">{r.deposited ? money(r.deposited) : '—'}{r.deposit_ref && <div className="text-xs text-ms-muted">slip {r.deposit_ref}</div>}</td>
                    <td className="py-2 pr-3">{money(r.counted)}</td>
                    <td className="py-2 pr-3">{Math.abs(r.difference) < 0.01 ? <span className="text-ms-ok">None</span>
                      : <span className="text-ms-bad">{r.difference > 0 ? '+' : '−'}{money(Math.abs(r.difference))}<div className="text-xs">{r.reason}</div></span>}</td>
                    <td className="py-2 text-right">
                      {r.status === 'verified' ? <Badge tone="ok">Checked</Badge> : forAccounts ? (
                        <div className="flex items-center justify-end gap-2">
                          <Input className="w-32" placeholder="Note" value={verifyNote[r.id] || ''} onChange={(e) => setVerifyNote({ ...verifyNote, [r.id]: e.target.value })} />
                          <Button size="sm" disabled={busy} onClick={() => run('os_cash_verify', { p_closing: r.id, p_note: verifyNote[r.id] || '' }, 'Marked as checked.')}>Mark checked</Button>
                        </div>
                      ) : <Badge tone="neutral">With Accounts</Badge>}
                    </td>
                  </tr>
                ))}
              </Table>
            )}
          </Card>

          {forAccounts && (
            <Card title="Cash points" actions={<Button size="sm" variant="ghost" onClick={() => setEdit({ id: null, name: '', place: '', keeper_ids: [], is_active: true })}>+ Add a cash point</Button>}>
              {edit && (
                <div className="mb-5 grid gap-3 border-b border-ms-line pb-5 sm:grid-cols-2">
                  <Field label="Name"><Input value={edit.name} placeholder="e.g. Baner showroom" onChange={(e) => setEdit({ ...edit, name: e.target.value })} /></Field>
                  <Field label="Where"><Input value={edit.place} onChange={(e) => setEdit({ ...edit, place: e.target.value })} /></Field>
                  <div className="sm:col-span-2">
                    <div className="mb-1 text-sm font-semibold">Who looks after the cash</div>
                    <div className="grid max-h-48 gap-1 overflow-y-auto rounded-ms border border-ms-line p-2 text-sm sm:grid-cols-2">
                      {people.map((p) => (
                        <label key={p.id} className="flex items-center gap-2">
                          <input type="checkbox" checked={edit.keeper_ids.includes(p.id)} onChange={(e) => setEdit({ ...edit,
                            keeper_ids: e.target.checked ? [...edit.keeper_ids, p.id] : edit.keeper_ids.filter((x) => x !== p.id) })} />
                          {p.full_name}<span className="text-xs text-ms-muted">{p.role_name}</span>
                        </label>
                      ))}
                    </div>
                  </div>
                  <Toggle checked={edit.is_active} onChange={(v) => setEdit({ ...edit, is_active: v })} label="In use" />
                  <div className="flex gap-2 sm:col-span-2">
                    <Button disabled={busy} onClick={async () => {
                      if (await run('os_cash_point_save', { p_id: edit.id, p: { name: edit.name, place: edit.place, keeper_ids: edit.keeper_ids, is_active: edit.is_active } }, 'Cash point saved.')) setEdit(null);
                    }}>Save</Button>
                    <Button variant="ghost" onClick={() => setEdit(null)}>Close</Button>
                  </div>
                </div>
              )}
              {points.length === 0 ? <p className="text-sm text-ms-muted">No cash points yet. Add one for each showroom or desk that takes cash.</p> : (
                <Table head={['Cash point', 'Looked after by', 'Last closed', 'Cash in hand', '']}>
                  {points.map((p) => (
                    <tr key={p.id} className="border-t border-ms-line">
                      <td className="py-2 pr-3 font-medium">{p.name}<div className="text-xs text-ms-muted">{p.place}</div></td>
                      <td className="py-2 pr-3">{p.keepers.map((k) => k.name).join(', ') || <span className="text-ms-warn">nobody yet</span>}</td>
                      <td className={`py-2 pr-3 ${notClosed.includes(p) ? 'text-ms-warn' : ''}`}>{p.last_closed ? shortDate(p.last_closed) : 'never'}</td>
                      <td className="py-2 pr-3">{p.cash_in_hand != null ? money(p.cash_in_hand) : '—'}</td>
                      <td className="py-2 text-right">{!p.is_active && <Badge tone="neutral">Not in use</Badge>}
                        <button className="ml-2 text-xs font-semibold hover:underline" onClick={() => setEdit({ id: p.id, name: p.name, place: p.place || '', keeper_ids: p.keeper_ids, is_active: p.is_active })}>Edit</button></td>
                    </tr>
                  ))}
                </Table>
              )}
            </Card>
          )}
        </div>
      )}
    </>
  );
}
