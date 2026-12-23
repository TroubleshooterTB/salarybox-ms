'use client';

// One manufacturing order: what to make (with the chosen materials), the two checks before the factory starts,
// the deliver-by date, splitting into parts, and the job work orders and purchase orders placed for it.
import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Steps } from '@ms/ui/components';
import { ArrowRight } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { signedUrls } from '@/lib/files';
import { MO_STATUS, MO_TONE, TRACKER_STEPS, WORK_STATUS, WORK_TONE, moProgress, type MoItem, type MoLine, type MoMaterial, type MoRow, dimsText, moOrderText, moTitle, plural, slotName } from '@/lib/factory';
import { CHALLAN_STATUS } from '@/lib/outside';
import ProductPhoto from '@/components/products/ProductPhoto';
import { PO_STATUS } from '@/lib/purchase';

interface Jwo { id: string; number: string | null; vendor_name: string; work_centre_name: string; status: string; due_back: string | null }
interface Po { po_id: string; order_id: string }
interface PoRow { id: string; number: string | null; vendor_name: string; status: string; due_date: string | null }

export default function MoPage() {
  const { id } = useParams<{ id: string }>();
  const [mo, setMo] = useState<MoRow | null>(null);
  const [lines, setLines] = useState<MoLine[]>([]);
  const [mats, setMats] = useState<MoMaterial[]>([]);
  const [items, setItems] = useState<MoItem[]>([]);
  const [jwos, setJwos] = useState<Jwo[]>([]);
  const [pos, setPos] = useState<PoRow[]>([]);
  const [imgs, setImgs] = useState<Record<string, string>>({});
  const [pick, setPick] = useState<string[]>([]);
  const [form, setForm] = useState({ deliver_by: '', notes: '' });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const { data } = await supabase.from('mo_list').select('*').eq('id', id).maybeSingle();
    const m = data as MoRow | null;
    setMo(m);
    if (!m) return;
    setForm({ deliver_by: m.deliver_by || '', notes: m.notes || '' });
    const [l, mt, it] = await Promise.all([
      supabase.from('mo_line_list').select('*').eq('mo_id', id).order('sort'),
      supabase.from('mo_material_list').select('*').eq('mo_id', id),
      supabase.from('mo_item_list').select('*').eq('mo_id', id).order('sort'),
    ]);
    setItems((it.data as MoItem[]) || []);
    const ls = (l.data as MoLine[]) || [];
    const ms = (mt.data as MoMaterial[]) || [];
    setLines(ls); setMats(ms);
    signedUrls('os-catalogue', [...ls.map((x) => x.image_path), ...ms.map((x) => x.image_path)].filter(Boolean) as string[]).then(setImgs);
    const orderNo = m.order_number || m.order_legacy_number;
    if (orderNo) {
      supabase.from('job_work_challan_list').select('id, number, vendor_name, work_centre_name, status, due_back')
        .ilike('order_numbers', `%${orderNo}%`).neq('status', 'cancelled').then(({ data: j }) => setJwos((j as Jwo[]) || []));
    }
    const { data: pl } = m.order_id ? await supabase.from('purchase_order_line_list').select('po_id, order_id').eq('order_id', m.order_id) : { data: [] };
    const ids = [...new Set(((pl as Po[]) || []).map((x) => x.po_id))];
    if (ids.length) {
      const { data: p } = await supabase.from('purchase_order_list').select('id, number, vendor_name, status, due_date').in('id', ids).neq('status', 'cancelled');
      setPos((p as PoRow[]) || []);
    } else setPos([]);
  }, [id]);
  useEffect(() => { load(); }, [load]);

  async function run(fn: () => PromiseLike<{ error: { message: string } | null }>, ok: string) {
    setMsg(null);
    const { error } = await fn();
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok }); load(); }
  }

  if (!mo) return <p className="text-sm text-ms-muted">Loading…</p>;
  const open = mo.status === 'open' && mo.can_edit;

  return (
    <>
      <PageHeader
        title={<span className="flex flex-wrap items-center gap-2">{moTitle(mo)} <Badge tone={MO_TONE[mo.status]}>{MO_STATUS[mo.status]}</Badge></span>}
        subtitle={`${moOrderText(mo)} · ${mo.customer_name || '—'}${mo.source === 'tracker' && mo.legacy_number ? ` · ${mo.legacy_number}` : ''}${mo.tracker_items ? ` · ${mo.tracker_ready} of ${plural(mo.tracker_items, 'item')} ready` : ''}${mo.line_count ? ` · ${plural(mo.line_count, 'item')}, ${plural(Number(mo.pieces), 'piece')}` : ''}`}
        actions={<div className="flex gap-2">
          <Link href={`/production/mo/${mo.id}/print`} target="_blank"><Button variant="ghost">Print for the factory</Button></Link>
          {mo.order_id && <Link href={`/orders/${mo.order_id}`}><Button variant="ghost">Open the order</Button></Link>}
        </div>}
      />
      {mo.status !== 'cancelled' && mo.source !== 'tracker' && (() => {
        const q = !!mo.queries_cleared_at, m = !!mo.materials_checked_at, cards = Number(mo.cards || 0), done = Number(mo.cards_done || 0);
        const at = mo.status === 'done' ? 5 : !q ? 0 : !m ? 1 : cards === 0 ? 2 : done < cards ? 3 : 4;
        const next = mo.status === 'done' ? 'Everything on this order is made.'
          : !q ? 'Clear the sizes, finishes and drawings with sales and design, then tick "Questions cleared".'
          : !m ? 'Check the materials list against stock, then tick "Materials checked".'
          : cards === 0 ? 'Lock the materials list so the job cards and vendor orders are made.'
          : done < cards ? `Being made: ${done} of ${cards} making steps done.`
          : 'All making steps are done. Mark this order done.';
        const pct = cards ? Math.round((done / cards) * 100) : 0;
        return (
          <div className="mb-5 rounded-ms border border-ms-line/70 bg-ms-surface px-5 pb-4 pt-5 shadow-ms">
            <Steps steps={['Questions cleared', 'Materials checked', 'Job cards made', 'Being made', 'Ready to mark done']} current={at} />
            <div className="mt-4 grid gap-3 sm:grid-cols-[1fr_auto] sm:items-center">
              <div className="flex items-center gap-3 rounded-[12px] bg-ms-accent-soft px-4 py-3">
                <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-ms-accent text-white"><ArrowRight className="h-4 w-4" /></span>
                <div className="text-sm"><span className="font-bold text-ms-accent">Next step: </span><span className="font-semibold text-ms-ink">{next}</span></div>
              </div>
              {cards > 0 && (
                <div className="min-w-[200px]">
                  <div className="flex justify-between text-xs text-ms-muted"><span>Making steps done</span><span className="font-bold text-ms-ink">{pct}%</span></div>
                  <div className="mt-1 h-2.5 overflow-hidden rounded-full bg-ms-surface-2"><div className="h-full rounded-full bg-ms-ok" style={{ width: `${pct}%` }} /></div>
                </div>
              )}
            </div>
          </div>
        );
      })()}
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {mo.source === 'tracker' && (
        <div className="mb-4"><Notice tone="neutral">
          From the factory&apos;s own trackers (Factory Work Update and Delivery Schedule, 23 Dec 2026).
          {mo.received_on ? ` Received ${when(mo.received_on, false)}.` : ''}{mo.material_ready_by ? ` Material ready by ${when(mo.material_ready_by, false)}.` : ''}
          {mo.site_location ? ` Location: ${mo.site_location}.` : ''}{mo.stage_note ? ` ${mo.stage_note}.` : ''}
        </Notice></div>
      )}
      <div className="grid gap-4 lg:grid-cols-[1fr_340px]">
        <div className="space-y-4">
          {items.length > 0 && (() => {
            const p = moProgress(items);
            return (
              <Card title="Where it is now" actions={mo.work_status ? <Badge tone={WORK_TONE[mo.work_status]}>{WORK_STATUS[mo.work_status]}</Badge> : undefined}>
                <div className="mb-3 grid gap-1 text-sm">
                  <div><b>{p.ready} of {plural(p.total, 'item')}</b> ready for delivery</div>
                  {p.moving.length > 0 && <div>In progress: <b>{p.moving.map((m) => `${m.name} (${m.n})`).join(', ')}</b></div>}
                  {p.held.length > 0 && <div className="text-ms-bad">Waiting / on hold: {p.held.map((m) => `${m.name} (${m.n})`).join(', ')}</div>}
                  {p.slowest && <div className="text-ms-muted">Slowest item: {p.slowest.name}{p.slowest.lastDone ? `, done up to ${p.slowest.lastDone}` : ', not started'}</div>}
                  {mo.work_status_note && <div className="text-ms-muted">{mo.work_status_note}</div>}
                </div>
                <div className="flex flex-wrap gap-1.5">
                  {p.perStep.map((x) => (
                    <div key={x.key} className={`rounded-ms border px-2 py-1 text-xs ${x.done === x.used ? 'border-ms-ok/40 bg-ms-ok/10' : x.done ? 'border-ms-warn/40 bg-ms-warn/10' : 'border-ms-line'}`}>
                      <div className="font-semibold">{x.label}</div><div className="tabular-nums text-ms-muted">{x.done} of {x.used}</div>
                    </div>
                  ))}
                </div>
                {mo.sheet_synced_at && <p className="mt-2 text-xs text-ms-muted">Factory status from the Factory Work Update sheet, {when(mo.sheet_synced_at, false)}.</p>}
              </Card>
            );
          })()}
          {items.length > 0 && (
            <Card title={`Items and making steps (${items.length})`}>
              <div className="overflow-x-auto">
                <table className="w-full text-xs">
                  <thead className="text-left text-ms-muted">
                    <tr><th className="py-1 pr-2">Item</th><th className="py-1 pr-2">Qty</th><th className="py-1 pr-2">Cushion · glass · stone</th>
                      {TRACKER_STEPS.filter(([k]) => items.some((i) => i.steps[k])).map(([k, label]) => <th key={k} className="px-1 py-1 text-center">{label}</th>)}</tr>
                  </thead>
                  <tbody>
                    {items.map((i) => (
                      <tr key={i.id} className="border-t border-ms-line">
                        <td className="py-1.5 pr-2 font-semibold"><div className="flex items-center gap-2.5"><ProductPhoto name={i.item_name} size="sm" />
                          <div>{i.item_name}{i.note && <div className="font-normal text-ms-muted">{i.note}</div>}</div></div></td>
                        <td className="py-1.5 pr-2">{i.qty ?? '—'}</td>
                        <td className="py-1.5 pr-2 text-ms-muted">{outsideText(i.outside)}</td>
                        {TRACKER_STEPS.filter(([k]) => items.some((x) => x.steps[k])).map(([k]) => <td key={k} className="px-1 py-1.5 text-center"><StepMark v={i.steps[k]} /></td>)}
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
              <p className="mt-2 text-xs text-ms-muted">✓ done · ◐ in progress · ○ not yet · ‖ on hold · – not needed</p>
            </Card>
          )}
          {(lines.length > 0 || items.length === 0) && <Card title="What to make">
            <ol className="space-y-4">
              {lines.map((l) => {
                const sets = new Map<string, MoMaterial[]>();
                for (const m of mats.filter((x) => x.order_line_id === l.order_line_id)) sets.set(m.set_id, [...(sets.get(m.set_id) || []), m]);
                return (
                  <li key={l.order_line_id} className="flex gap-3 border-b border-ms-line pb-4 last:border-0">
                    {open && lines.length > 1 && (
                      <input type="checkbox" className="mt-1" disabled={l.cards_started > 0} checked={pick.includes(l.order_line_id)}
                        onChange={(e) => setPick(e.target.checked ? [...pick, l.order_line_id] : pick.filter((x) => x !== l.order_line_id))} />
                    )}
                    {l.image_path && imgs[l.image_path] ? <img src={imgs[l.image_path]} alt="" className="h-20 w-20 rounded-ms object-cover" /> : <div className="h-20 w-20 rounded-ms bg-ms-surface-2" />}
                    <div className="min-w-0 flex-1 text-sm">
                      <div className="font-semibold">{l.product_name || l.description} <span className="font-normal text-ms-muted">× {Number(l.qty)}</span></div>
                      {l.product_code && <div className="text-xs text-ms-muted">{l.product_code}</div>}
                      {dimsText(l.dims) && <div className="text-xs">Size: {dimsText(l.dims)}</div>}
                      {l.customisation_note && <div className="mt-1 text-xs"><span className="font-semibold">Customer wants:</span> {l.customisation_note}</div>}
                      {[...sets.values()].map((ms, i) => (
                        <div key={i} className="mt-2 rounded-ms border border-ms-line p-2">
                          <div className="mb-1 text-xs font-semibold">Finish choice {i + 1} — {plural(Number(ms[0].set_qty), 'piece')}</div>
                          <div className="flex flex-wrap gap-2">
                            {ms.map((m) => (
                              <span key={m.slot_key} className="flex items-center gap-1.5 text-xs">
                                {m.image_path && imgs[m.image_path] && <img src={imgs[m.image_path]} alt="" className="h-6 w-6 rounded-full object-cover" />}
                                <span className="text-ms-muted">{slotName(m.slot_key)}:</span> {m.finish_code} {m.finish_name}
                              </span>
                            ))}
                          </div>
                        </div>
                      ))}
                      <div className="mt-1 text-xs text-ms-muted">{l.cards ? `${l.cards_done} of ${l.cards} making steps done` : 'Job cards come when the materials list is locked'}</div>
                    </div>
                  </li>
                );
              })}
            </ol>
            {open && lines.length > 1 && (
              <div className="mt-3 flex items-center gap-2 border-t border-ms-line pt-3">
                <Button variant="ghost" disabled={pick.length === 0}
                  onClick={() => run(() => supabase.rpc('os_mo_split', { p_mo: mo.id, p_lines: pick }), 'Moved to a new part')}>
                  Move ticked items to a new part
                </Button>
                <span className="text-xs text-ms-muted">Items already started can&apos;t move.</span>
              </div>
            )}
          </Card>}

          <Card title="Orders to vendors for this MO">
            {(mo.vendor_orders?.length ?? 0) > 0 && (
              <ul className="mb-3 space-y-1 text-sm">
                {mo.vendor_orders!.map((v, k) => <li key={k}><span className="font-semibold">{v.kind}</span> · {v.ref}</li>)}
                <li className="text-xs text-ms-muted">From the factory sheet (ALL PO MASTER TRACK).</li>
              </ul>
            )}
            {jwos.length === 0 && pos.length === 0 ? (mo.vendor_orders?.length ? null : <p className="text-sm text-ms-muted">None yet. They are drafted by themselves once the materials list is locked.</p>) : (
              <ul className="space-y-1.5 text-sm">
                {jwos.map((j) => (
                  <li key={j.id}><Link href={`/purchase/outside/${j.id}`} className="font-semibold hover:underline">Job work order {j.number || '(numbered when it goes)'}</Link>
                    {' · '}{j.work_centre_name} · {j.vendor_name} · {(CHALLAN_STATUS as Record<string, string>)[j.status] || j.status}{j.due_back ? ` · back by ${when(j.due_back, false)}` : ''}</li>
                ))}
                {pos.map((p) => (
                  <li key={p.id}><Link href={`/purchase/orders/${p.id}`} className="font-semibold hover:underline">Purchase order {p.number || '(draft)'}</Link>
                    {' · '}{p.vendor_name} · {(PO_STATUS as Record<string, string>)[p.status] || p.status}{p.due_date ? ` · due ${when(p.due_date, false)}` : ''}</li>
                ))}
              </ul>
            )}
          </Card>
        </div>

        <div className="space-y-4">
          {mo.source !== 'tracker' && <Card title="Before the factory starts">
            <Check label="Questions cleared" hint="Sizes, finishes and drawings clear with sales and design."
              at={mo.queries_cleared_at} by={mo.queries_cleared_by_name} note={mo.queries_note} disabled={mo.status !== 'open'}
              onSet={(done, note) => run(() => supabase.rpc('os_mo_check', { p_mo: mo.id, p_check: 'queries', p_done: done, p_note: note }), done ? 'Questions cleared' : 'Tick removed')} />
            <Check label="Materials checked" hint="The materials list is checked against stock; what is short is on order."
              at={mo.materials_checked_at} by={mo.materials_checked_by_name} note={mo.materials_note} disabled={mo.status !== 'open'}
              onSet={(done, note) => run(() => supabase.rpc('os_mo_check', { p_mo: mo.id, p_check: 'materials', p_done: done, p_note: note }), done ? 'Materials checked' : 'Tick removed')} />
          </Card>}
          <Card title="Dates and notes">
            <div className="space-y-3">
              <Field label="Deliver by"><Input type="date" value={form.deliver_by} disabled={!open} onChange={(e) => setForm({ ...form, deliver_by: e.target.value })} /></Field>
              {mo.promised_date && <p className="text-xs text-ms-muted">Promised to the customer: {when(mo.promised_date, false)}{mo.forecast_date ? ` · planned ready ${when(mo.forecast_date, false)}` : ''}</p>}
              <Field label="Notes for the factory"><textarea className="w-full rounded-ms border border-ms-line bg-ms-bg p-2 text-sm" rows={3} disabled={!open}
                value={form.notes} onChange={(e) => setForm({ ...form, notes: e.target.value })} /></Field>
              {open && <Button onClick={() => run(() => supabase.rpc('os_mo_save', { p_mo: mo.id, p: form }), 'Saved')}>Save</Button>}
            </div>
          </Card>
          {mo.can_edit && mo.status !== 'cancelled' && (
            <Card title="Finish">
              <Button variant="ghost" onClick={() => run(() => supabase.rpc('os_mo_close', { p_mo: mo.id, p_done: mo.status !== 'done' }), mo.status === 'done' ? 'Reopened' : 'Marked done')}>
                {mo.status === 'done' ? 'Reopen' : 'Mark done'}
              </Button>
              <p className="mt-2 text-xs text-ms-muted">{mo.cards ? `${mo.cards_done} of ${mo.cards} making steps done.` : ''}</p>
            </Card>
          )}
        </div>
      </div>
    </>
  );
}

function StepMark({ v }: { v?: string }) {
  if (!v) return <span className="text-ms-line">·</span>;
  const m: Record<string, [string, string]> = { done: ['✓', 'text-ms-ok'], in_progress: ['◐', 'text-ms-warn'], pending: ['○', 'text-ms-muted'], hold: ['‖', 'text-ms-bad'], na: ['–', 'text-ms-muted'] };
  const [c, cls] = m[v] || ['•', 'text-ms-ink'];
  return <span className={`font-bold ${cls}`} title={m[v] ? undefined : v}>{c}</span>;
}

function Check({ label, hint, at, by, note, disabled, onSet }: { label: string; hint: string; at: string | null; by: string | null;
  note: string | null; disabled: boolean; onSet: (done: boolean, note: string) => void }) {
  const [n, setN] = useState(note || '');
  return (
    <div className="mb-3 border-b border-ms-line pb-3 last:mb-0 last:border-0 last:pb-0">
      <div className="flex items-center justify-between gap-2">
        <span className="text-sm font-semibold">{at ? '✓' : '○'} {label}</span>
        {!disabled && <Button variant="ghost" onClick={() => onSet(!at, n)}>{at ? 'Undo' : 'Tick'}</Button>}
      </div>
      <p className="text-xs text-ms-muted">{at ? `${by || 'Someone'} · ${when(at)}` : hint}</p>
      {!disabled && !at && <Input className="mt-1" placeholder="Note (optional)" value={n} onChange={(e) => setN(e.target.value)} />}
      {at && note && <p className="mt-1 text-xs">{note}</p>}
    </div>
  );
}

function outsideText(o?: MoItem['outside']) {
  if (!o) return '—';
  const parts = [
    o.cushion_maker && `Cushion: ${o.cushion_maker}${o.cushion === 'done' ? ' ✓' : ''}`,
    o.fabric && `Fabric: ${o.fabric.toLowerCase()}`,
    o.glass === 'needed' && `Glass${o.glass_type ? ' ' + o.glass_type.toLowerCase() : ''}`,
    o.stone === 'needed' && `Stone${o.stone_type ? ' ' + o.stone_type.toLowerCase() : ''}`,
    o.remark,
  ].filter(Boolean);
  return parts.length ? parts.join(' · ') : '—';
}
