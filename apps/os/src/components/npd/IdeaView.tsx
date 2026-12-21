'use client';

// One new product idea, from submission to the published catalogue product. The proposer sees the same page
// (at /ideas/…) with only what they may do; the Design Lead and the idea's owner move it through the stage gates.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { listAttachments, type Attachment } from '@/lib/files';
import { ago, money, rpcError, when } from '@/lib/sales';
import Attachments from '@/components/os/Attachments';
import useStore from '@/store';
import {
  BOM_STATUS, NPD_EVENT, NPD_STAGE, NPD_STAGES, NPD_STATUS, NPD_TONE, type NpdEvent, type NpdIdea, type NpdSignoff, type NpdStage,
} from '@/lib/production';

interface Opt { id: string; code?: string; name: string }
interface SheetOpt { id: string; name: string; type_label: string | null; size_label: string | null; status: string; approved_mrp: number | null; brand_code: string | null }
interface Slot { key: string; name: string; family_code: string }

const ta = 'w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2 text-sm outline-none focus:border-ms-ink';

export default function IdeaView({ id, backHref, backLabel }: { id: string; backHref: string; backLabel: string }) {
  const me = useStore().session?.user?.id;
  const [idea, setIdea] = useState<NpdIdea | null>(null);
  const [events, setEvents] = useState<NpdEvent[]>([]);
  const [signoffs, setSignoffs] = useState<NpdSignoff[]>([]);
  const [files, setFiles] = useState<Attachment[]>([]);
  const [brands, setBrands] = useState<Opt[]>([]);
  const [cats, setCats] = useState<Opt[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [comment, setComment] = useState('');
  const [editing, setEditing] = useState(false);
  const [form, setForm] = useState<Record<string, string>>({});
  const [filesTick, setFilesTick] = useState(0);

  const load = useCallback(async () => {
    const [i, e, s, b, c] = await Promise.all([
      supabase.from('npd_idea_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('npd_event_list').select('*').eq('idea_id', id).order('created_at', { ascending: false }),
      supabase.from('npd_signoff_list').select('*').eq('idea_id', id).order('signed_at', { ascending: false }),
      supabase.from('brands').select('id,code,name').order('code'),
      supabase.from('product_categories').select('id,name').order('name'),
    ]);
    setIdea((i.data as NpdIdea) || null);
    setEvents((e.data as NpdEvent[]) || []);
    setSignoffs((s.data as NpdSignoff[]) || []);
    setBrands((b.data as Opt[]) || []);
    setCats((c.data as Opt[]) || []);
    try { setFiles(await listAttachments('npd_idea', id)); } catch { setFiles([]); }
    setLoaded(true);
  }, [id]);
  useEffect(() => { load(); }, [load, filesTick]);

  const run = async (fn: () => PromiseLike<{ error: { message?: string } | null }>, ok: string) => {
    setBusy(true);
    setMsg(null);
    const { error } = await fn();
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return false; }
    setMsg({ tone: 'ok', text: ok });
    await load();
    return true;
  };

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!idea) return <Notice tone="bad">This idea does not exist, or you cannot see it.</Notice>;

  const leadOrOwner = idea.can_lead || idea.is_owner;
  const developing = idea.status === 'in_development';
  const canEditDetails = (idea.status === 'submitted' && (idea.proposed_by === me || leadOrOwner)) || (developing && leadOrOwner);
  const stageIdx = NPD_STAGES.indexOf(idea.stage);
  const round = signoffs.filter((s) => s.round === idea.signoff_round);

  const startEdit = () => {
    setForm({
      title: idea.title, description: idea.description || '', brand_id: idea.brand_id || '', category_id: idea.category_id || '',
      target_mrp: idea.target_mrp != null ? String(idea.target_mrp) : '', expected_per_month: idea.expected_per_month != null ? String(idea.expected_per_month) : '',
      packing_notes: idea.packing_notes || '', qc_notes: idea.qc_notes || '',
    });
    setEditing(true);
  };
  const saveEdit = async () => {
    if (await run(() => supabase.rpc('os_npd_update', { p_idea: id, p: form }), 'Saved.')) setEditing(false);
  };

  return (
    <>
      <div className="mb-2 text-sm"><Link href={backHref} className="text-ms-muted hover:text-ms-ink">← {backLabel}</Link></div>
      <PageHeader
        title={<>{idea.title} <span className="text-ms-muted">· {idea.number}</span></>}
        subtitle={[idea.brand_name, idea.category_name, idea.proposed_by_name && 'proposed by ' + idea.proposed_by_name, ago(idea.created_at),
          idea.owner_name && 'owner ' + idea.owner_name].filter(Boolean).join(' · ')}
        actions={<Badge tone={NPD_TONE[idea.status]}>{NPD_STATUS[idea.status]}</Badge>}
      />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}

      {(developing || idea.status === 'published') && (
        <ol className="mb-5 grid grid-cols-3 gap-1 sm:grid-cols-6">
          {NPD_STAGES.map((s, i) => {
            const done = idea.status === 'published' || i < stageIdx;
            const now = developing && i === stageIdx;
            return (
              <li key={s} className={`rounded-ms border px-2 py-1.5 text-center text-xs font-semibold ${now ? 'border-ms-ink bg-ms-ink text-ms-bg' : done ? 'border-ms-line text-ms-ok' : 'border-ms-line text-ms-muted'}`}>
                {done ? '✓ ' : ''}{NPD_STAGE[s]}
              </li>
            );
          })}
        </ol>
      )}

      <div className="grid gap-5 lg:grid-cols-[1fr_360px]">
        <div className="space-y-5">
          <Card title="The idea" actions={!editing && canEditDetails
            ? <Button size="sm" variant="ghost" onClick={startEdit}>Edit</Button> : undefined}>
            {editing ? (
              <div className="grid gap-3 sm:grid-cols-2">
                <div className="sm:col-span-2"><Field label="Name"><Input value={form.title} onChange={(e) => setForm({ ...form, title: e.target.value })} /></Field></div>
                <div className="sm:col-span-2"><Field label="Brief"><textarea className={ta} rows={4} value={form.description} onChange={(e) => setForm({ ...form, description: e.target.value })} /></Field></div>
                <Field label="Brand"><Select value={form.brand_id} onChange={(e) => setForm({ ...form, brand_id: e.target.value })}>
                  <option value="">—</option>{brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</Select></Field>
                <Field label="Category"><Select value={form.category_id} onChange={(e) => setForm({ ...form, category_id: e.target.value })}>
                  <option value="">—</option>{cats.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</Select></Field>
                <Field label="Target MRP (₹)"><Input type="number" value={form.target_mrp} onChange={(e) => setForm({ ...form, target_mrp: e.target.value })} /></Field>
                <Field label="Expected sales per month"><Input type="number" value={form.expected_per_month} onChange={(e) => setForm({ ...form, expected_per_month: e.target.value })} /></Field>
                {leadOrOwner && <>
                  <Field label="Packing notes"><Input value={form.packing_notes} onChange={(e) => setForm({ ...form, packing_notes: e.target.value })} /></Field>
                  <Field label="QC notes"><Input value={form.qc_notes} onChange={(e) => setForm({ ...form, qc_notes: e.target.value })} /></Field>
                </>}
                <div className="flex gap-2 sm:col-span-2">
                  <Button onClick={saveEdit} disabled={busy}>Save</Button>
                  <Button variant="ghost" onClick={() => setEditing(false)}>Cancel</Button>
                </div>
              </div>
            ) : (
              <>
                <p className="whitespace-pre-wrap text-sm">{idea.description || <span className="text-ms-muted">No brief yet.</span>}</p>
                <dl className="mt-3 grid grid-cols-2 gap-2 text-sm">
                  <div><dt className="text-xs text-ms-muted">Target MRP</dt><dd>{idea.target_mrp ? money(idea.target_mrp) : '—'}</dd></div>
                  <div><dt className="text-xs text-ms-muted">Expected per month</dt><dd>{idea.expected_per_month ?? '—'}</dd></div>
                  {idea.packing_notes && <div><dt className="text-xs text-ms-muted">Packing</dt><dd>{idea.packing_notes}</dd></div>}
                  {idea.qc_notes && <div><dt className="text-xs text-ms-muted">QC</dt><dd>{idea.qc_notes}</dd></div>}
                </dl>
                {idea.decision_note && <div className="mt-3"><Notice tone={idea.status === 'rejected' || idea.status === 'dropped' ? 'bad' : 'neutral'}>{idea.decision_note}</Notice></div>}
                {idea.status === 'published' && idea.product_code && (
                  <div className="mt-3"><Notice tone="ok">In the catalogue as {idea.product_code} · {idea.product_name}</Notice></div>
                )}
              </>
            )}
          </Card>

          {idea.status === 'submitted' && idea.can_lead && <Shortlist busy={busy} onDecide={(approve, note) =>
            run(() => supabase.rpc('os_npd_shortlist', { p_idea: id, p_approve: approve, p_note: note || null }), approve ? 'Shortlisted. You own it now.' : 'Marked as not taken up.')} />}

          {developing && idea.stage === 'drawing' && (
            <Card title="Technical drawing">
              {files.length === 0 ? <p className="text-sm text-ms-muted">Upload the drawing in Files first.</p> : (
                <ul className="space-y-1 text-sm">
                  {files.map((f) => (
                    <li key={f.id} className="flex items-center justify-between gap-2">
                      <span className="truncate">{f.filename}{f.id === idea.drawing_attachment_id && <Badge tone="ok">Approved</Badge>}</span>
                      {idea.can_lead && f.id !== idea.drawing_attachment_id && (
                        <Button size="sm" variant="ghost" disabled={busy}
                          onClick={() => run(() => supabase.rpc('os_npd_set_drawing', { p_idea: id, p_attachment: f.id }), 'Drawing approved.')}>Approve as the drawing</Button>
                      )}
                    </li>
                  ))}
                </ul>
              )}
              {!idea.can_lead && <p className="mt-2 text-xs text-ms-muted">The Design Lead approves the drawing.</p>}
            </Card>
          )}

          {developing && idea.stage === 'prototype' && (
            <Prototype idea={idea} busy={busy} canAct={leadOrOwner}
              onCreate={(q, note) => run(() => supabase.rpc('os_npd_prototype_create', { p_idea: id, p_qty: q, p_note: note || null }), 'Prototype order created. Production checks its materials list and route.')} />
          )}

          {developing && idea.stage === 'costing' && (
            <Costing idea={idea} busy={busy}
              onLink={(sheet) => run(() => supabase.rpc('os_npd_link_sheet', { p_idea: id, p_sheet: sheet }), 'Cost sheet linked.')} />
          )}

          {developing && idea.stage === 'signoff' && (
            <Card title={`Sign-off${idea.signoff_round > 1 ? ' · round ' + idea.signoff_round : ''}`}>
              {round.length === 0 ? <p className="text-sm text-ms-muted">No sign-offs yet. The Factory Manager and Production Engineer sign first, then the MD.</p> : (
                <ul className="mb-3 space-y-1 text-sm">
                  {round.map((s) => (
                    <li key={s.id}><Badge tone={s.approved ? 'ok' : 'bad'}>{s.approved ? 'Signed' : 'Changes asked'}</Badge> {s.role_name || s.role_code} · {s.signed_by_name} <span className="text-xs text-ms-muted">{ago(s.signed_at)}</span>
                      {s.note && <div className="pl-2 text-xs text-ms-muted">{s.note}</div>}</li>
                  ))}
                </ul>
              )}
              {idea.my_signer_role && <SignOff busy={busy} onSign={(approve, note) =>
                run(() => supabase.rpc('os_npd_signoff', { p_idea: id, p_approve: approve, p_note: note || null }), approve ? 'Signed off.' : 'Changes asked.')} />}
            </Card>
          )}

          {developing && idea.stage === 'publish' && idea.can_lead && (
            <Publish idea={idea} brands={brands} cats={cats} busy={busy}
              onPublish={(p) => run(() => supabase.rpc('os_npd_publish', { p_idea: id, p }), 'Published to the catalogue. Sales and the proposer are told.')} />
          )}

          <Attachments key={filesTick} entityType="npd_idea" entityId={id} title="Photos, sketches and drawings"
            canAdd={idea.status === 'submitted' || developing} canRemove={idea.can_lead} />
          <div className="-mt-3 text-right"><button className="text-xs text-ms-muted hover:text-ms-ink" onClick={() => setFilesTick((t) => t + 1)}>Refresh the checklist after adding files</button></div>
        </div>

        <div className="space-y-5">
          {developing && (
            <Card title={`To leave ${NPD_STAGE[idea.stage]}`}>
              {idea.gate_missing.length === 0 ? <p className="text-sm text-ms-ok">Ready for the next stage.</p> : (
                <ul className="space-y-1 text-sm">{idea.gate_missing.map((m) => <li key={m} className="text-ms-warn">○ {m}</li>)}</ul>
              )}
              {leadOrOwner && <StageActions idea={idea} busy={busy}
                onAdvance={(note) => run(() => supabase.rpc('os_npd_advance', { p_idea: id, p_note: note || null }), 'Moved on.')}
                onBack={(stage, note) => run(() => supabase.rpc('os_npd_back', { p_idea: id, p_stage: stage, p_note: note }), 'Sent back.')}
                onDrop={(reason) => run(() => supabase.rpc('os_npd_drop', { p_idea: id, p_reason: reason }), 'Dropped.')} />}
            </Card>
          )}
          {(idea.prototype_number || idea.cost_sheet_status) && (
            <Card title="Links">
              <ul className="space-y-1 text-sm">
                {idea.prototype_number && <li>Prototype <Link className="font-semibold underline" href={`/production/orders/${idea.prototype_order_id}`}>{idea.prototype_number}</Link> · BOM {BOM_STATUS[idea.prototype_bom_status || 'none']}</li>}
                {idea.cost_sheet_status && <li>Cost sheet {idea.cost_sheet_name ? <Link className="font-semibold underline" href={`/costing/sheets/${idea.cost_sheet_id}`}>{idea.cost_sheet_name}</Link> : ''} · {idea.cost_sheet_status}{idea.sheet_mrp ? ' · MRP ' + money(idea.sheet_mrp) : ''}</li>}
              </ul>
            </Card>
          )}
          <Card title="Timeline">
            <div className="mb-3 flex gap-2">
              <Input value={comment} onChange={(e) => setComment(e.target.value)} placeholder="Add a comment" />
              <Button size="sm" disabled={busy || !comment.trim()} onClick={async () => {
                if (await run(() => supabase.rpc('os_npd_comment', { p_idea: id, p_body: comment }), 'Comment added.')) setComment('');
              }}>Add</Button>
            </div>
            <ul className="space-y-2 text-sm">
              {events.map((e) => (
                <li key={e.id}>
                  <div className="text-xs text-ms-muted">{NPD_EVENT[e.kind] || e.kind} · {e.created_by_name || 'System'} · {when(e.created_at)}</div>
                  {e.body && <div>{e.body}</div>}
                </li>
              ))}
            </ul>
          </Card>
        </div>
      </div>
    </>
  );
}

function Shortlist({ busy, onDecide }: { busy: boolean; onDecide: (approve: boolean, note: string) => void }) {
  const [note, setNote] = useState('');
  return (
    <Card title="Decide">
      <Field label="Note (needed to turn it down)"><Input value={note} onChange={(e) => setNote(e.target.value)} /></Field>
      <div className="mt-3 flex gap-2">
        <Button onClick={() => onDecide(true, note)} disabled={busy}>Shortlist and own it</Button>
        <Button variant="danger" onClick={() => onDecide(false, note)} disabled={busy || !note.trim()}>Not taken up</Button>
      </div>
    </Card>
  );
}

function StageActions({ idea, busy, onAdvance, onBack, onDrop }:
  { idea: NpdIdea; busy: boolean; onAdvance: (note: string) => void; onBack: (stage: NpdStage, note: string) => void; onDrop: (reason: string) => void }) {
  const [note, setNote] = useState('');
  const [back, setBack] = useState<NpdStage | ''>('');
  const earlier = NPD_STAGES.slice(0, NPD_STAGES.indexOf(idea.stage));
  return (
    <div className="mt-3 space-y-2 border-t border-ms-line pt-3">
      <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Note (needed to send back or drop)" />
      {idea.stage !== 'publish' && <Button className="w-full" disabled={busy || idea.gate_missing.length > 0} onClick={() => onAdvance(note)}>
        Move to {NPD_STAGE[NPD_STAGES[NPD_STAGES.indexOf(idea.stage) + 1]]}</Button>}
      {earlier.length > 0 && (
        <div className="flex gap-2">
          <Select value={back} onChange={(e) => setBack(e.target.value as NpdStage | '')}>
            <option value="">Send back to…</option>
            {earlier.map((s) => <option key={s} value={s}>{NPD_STAGE[s]}</option>)}
          </Select>
          <Button variant="ghost" disabled={busy || !back || !note.trim()} onClick={() => back && onBack(back, note)}>Send back</Button>
        </div>
      )}
      <Button variant="danger" size="sm" disabled={busy || !note.trim()} onClick={() => confirm('Drop this idea?') && onDrop(note)}>Drop the idea</Button>
    </div>
  );
}

function Prototype({ idea, busy, canAct, onCreate }: { idea: NpdIdea; busy: boolean; canAct: boolean; onCreate: (qty: number, note: string) => void }) {
  const [q, setQ] = useState('1');
  const [note, setNote] = useState('');
  return (
    <Card title="Prototype">
      {idea.prototype_order_id ? (
        <p className="text-sm">Prototype order <Link className="font-semibold underline" href={`/production/orders/${idea.prototype_order_id}`}>{idea.prototype_number}</Link> ·
          Materials list: {BOM_STATUS[idea.prototype_bom_status || 'none']}. Production checks and locks its materials list and making steps; the cost is tracked like any order.</p>
      ) : canAct ? (
        <div className="grid gap-3 sm:grid-cols-[100px_1fr_auto] sm:items-end">
          <Field label="Pieces"><Input type="number" min={1} value={q} onChange={(e) => setQ(e.target.value)} /></Field>
          <Field label="Note for production"><Input value={note} onChange={(e) => setNote(e.target.value)} /></Field>
          <Button disabled={busy} onClick={() => onCreate(Number(q) || 1, note)}>Create prototype order</Button>
        </div>
      ) : <p className="text-sm text-ms-muted">The Design Lead creates the prototype order.</p>}
    </Card>
  );
}

function Costing({ idea, busy, onLink }: { idea: NpdIdea; busy: boolean; onLink: (sheet: string | null) => void }) {
  const [q, setQ] = useState('');
  const [opts, setOpts] = useState<SheetOpt[]>([]);
  const canLink = idea.can_link_sheet || idea.can_lead;
  useEffect(() => {
    if (!idea.can_link_sheet || q.trim().length < 2) { setOpts([]); return; }
    const t = setTimeout(async () => {
      const { data } = await supabase.from('cost_sheet_list').select('id,name,type_label,size_label,status,approved_mrp,brand_code')
        .eq('kind', 'standard').ilike('name', `%${q.trim()}%`).neq('status', 'superseded').limit(10);
      setOpts((data as SheetOpt[]) || []);
    }, 250);
    return () => clearTimeout(t);
  }, [q, idea.can_link_sheet]);
  return (
    <Card title="Costing">
      {idea.cost_sheet_status ? (
        <p className="mb-3 text-sm">Linked sheet: {idea.cost_sheet_name || 'cost sheet'} · {idea.cost_sheet_status}{idea.sheet_mrp ? ' · suggested MRP ' + money(idea.sheet_mrp) : ''}.
          {idea.cost_sheet_status !== 'approved' && ' The GM or MD approves it in Costing.'}</p>
      ) : <p className="mb-3 text-sm text-ms-muted">The Cost Accountant makes a standard cost sheet from the prototype's materials list, then links it here.</p>}
      {idea.can_link_sheet ? (
        <>
          <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search standard cost sheets by name" />
          <ul className="mt-2 space-y-1 text-sm">
            {opts.map((o) => (
              <li key={o.id} className="flex items-center justify-between gap-2">
                <span className="truncate">{o.name} <span className="text-xs text-ms-muted">{[o.brand_code, o.type_label, o.size_label, o.status].filter(Boolean).join(' · ')}</span></span>
                <Button size="sm" variant="ghost" disabled={busy} onClick={() => onLink(o.id)}>Link</Button>
              </li>
            ))}
          </ul>
        </>
      ) : !canLink ? null : <p className="text-xs text-ms-muted">Costing links the sheet.</p>}
    </Card>
  );
}

function SignOff({ busy, onSign }: { busy: boolean; onSign: (approve: boolean, note: string) => void }) {
  const [note, setNote] = useState('');
  return (
    <div className="space-y-2 border-t border-ms-line pt-3">
      <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Note (needed to ask for changes)" />
      <div className="flex gap-2">
        <Button disabled={busy} onClick={() => onSign(true, note)}>Sign off</Button>
        <Button variant="danger" disabled={busy || !note.trim()} onClick={() => onSign(false, note)}>Ask for changes</Button>
      </div>
    </div>
  );
}

function Publish({ idea, brands, cats, busy, onPublish }:
  { idea: NpdIdea; brands: Opt[]; cats: Opt[]; busy: boolean; onPublish: (p: Record<string, unknown>) => void }) {
  const [f, setF] = useState({
    name: idea.title, mrp: idea.sheet_mrp ? String(idea.sheet_mrp) : '', code: '', brand_id: idea.brand_id || '',
    category_id: idea.category_id || '', description: idea.description || '',
  });
  const [codeTouched, setCodeTouched] = useState(false);
  const [slots, setSlots] = useState<Slot[]>([]);
  const [picked, setPicked] = useState<string[]>([]);
  useEffect(() => {
    supabase.from('material_slots').select('key,name,family_code').order('sort').then(({ data }) => setSlots((data as Slot[]) || []));
  }, []);
  useEffect(() => {
    if (codeTouched || !f.brand_id || !f.name.trim()) return;
    const t = setTimeout(async () => {
      const { data } = await supabase.rpc('os_product_code_suggest', { p_brand: f.brand_id, p_name: f.name });
      if (typeof data === 'string') setF((x) => ({ ...x, code: data }));
    }, 300);
    return () => clearTimeout(t);
  }, [f.brand_id, f.name, codeTouched]);
  return (
    <Card title="Publish to the catalogue">
      <div className="grid gap-3 sm:grid-cols-2">
        <Field label="Product name"><Input value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} /></Field>
        <Field label="Code" hint="Suggested from brand and name"><Input value={f.code} onChange={(e) => { setCodeTouched(true); setF({ ...f, code: e.target.value.toUpperCase() }); }} /></Field>
        <Field label="Brand"><Select value={f.brand_id} onChange={(e) => setF({ ...f, brand_id: e.target.value })}>
          {brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</Select></Field>
        <Field label="Category"><Select value={f.category_id} onChange={(e) => setF({ ...f, category_id: e.target.value })}>
          <option value="">—</option>{cats.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</Select></Field>
        <Field label="MRP (₹)" hint={idea.sheet_mrp ? 'From the approved cost sheet' : undefined}><Input type="number" value={f.mrp} onChange={(e) => setF({ ...f, mrp: e.target.value })} /></Field>
        <div className="sm:col-span-2"><Field label="Description"><textarea className={ta} rows={3} value={f.description} onChange={(e) => setF({ ...f, description: e.target.value })} /></Field></div>
      </div>
      <div className="mt-3 text-[11px] font-semibold uppercase tracking-wider text-ms-muted">Material choices the customer makes</div>
      <div className="mt-1 flex flex-wrap gap-x-4 gap-y-1 text-sm">
        {slots.map((s) => (
          <label key={s.key} className="flex items-center gap-1.5">
            <input type="checkbox" checked={picked.includes(s.key)} onChange={() => setPicked((p) => (p.includes(s.key) ? p.filter((x) => x !== s.key) : [...p, s.key]))} />
            {s.name}
          </label>
        ))}
      </div>
      <Button className="mt-4" disabled={busy} onClick={() => onPublish({ ...f, slots: picked })}>Publish</Button>
    </Card>
  );
}
