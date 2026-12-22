'use client';

// One design job: each custom line with its size, note and the customer's materials; drawings by version,
// sent to the customer or the Design Lead; the freeze checklist; change requests; other files.

import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Steps, Toggle } from '@ms/ui/components';
import { ArrowRight, MoreHorizontal } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { type Attachment, useSignedUrls } from '@/lib/files';
import { rpcError, when } from '@/lib/sales';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import Attachments from '@/components/os/Attachments';
import FileButton from '@/components/orders/FileButton';
import { openOutput } from '@/components/orders/OrderKickoff';
import CustomerAnswer from '@/components/design/CustomerAnswer';
import ChangeRequests from '@/components/design/ChangeRequests';
import {
  DECISION_METHOD, JOB_STATUS, JOB_TONE, OUTPUT_KIND, OUTPUT_STATUS, OUTPUT_TONE,
  type JobLine, type JobRow, type OutputKind, type OutputRow, dimsText, dueLabel,
} from '@/lib/design';

export default function DesignJobPage() {
  const { id } = useParams<{ id: string }>();
  const access = useWorkspaceAccess();
  const [job, setJob] = useState<JobRow | null>(null);
  const [lines, setLines] = useState<JobLine[]>([]);
  const [outputs, setOutputs] = useState<OutputRow[]>([]);
  const [orderLines, setOrderLines] = useState<{ id: string; description: string | null }[]>([]);
  const [notFound, setNotFound] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [info, setInfo] = useState('');

  const load = useCallback(async () => {
    const { data } = await supabase.from('design_job_list').select('*').eq('id', id).maybeSingle();
    if (!data) { setNotFound(true); return; }
    const j = data as JobRow;
    setJob(j);
    const [l, o] = await Promise.all([
      supabase.from('design_job_line_list').select('*').eq('job_id', id).order('sort'),
      supabase.from('design_output_list').select('*').eq('job_id', id).order('version', { ascending: false }),
    ]);
    setLines((l.data as JobLine[]) || []);
    setOutputs((o.data as OutputRow[]) || []);
    if (j.is_lead) {
      const { data: ol } = await supabase.from('order_lines').select('id, description').eq('order_id', j.order_id).eq('line_kind', 'product').order('sort');
      setOrderLines((ol as { id: string; description: string | null }[]) || []);
    }
  }, [id]);
  useEffect(() => { load(); }, [load]);

  const rpc = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setError(''); setInfo('');
    const { error: e } = await supabase.rpc(fn, args);
    setBusy(false);
    if (e) { setError(rpcError(e)); return false; }
    setInfo(ok);
    await load();
    return true;
  };

  const swatches = useSignedUrls('os-catalogue', lines.flatMap((l) => l.material_sets.flatMap((s) => s.choices.map((c) => c.image))));

  if (notFound) return <Notice>This design job doesn&apos;t exist or you can&apos;t see it.</Notice>;
  if (!job) return <p className="text-sm text-ms-muted">Loading…</p>;
  const frozen = job.status === 'frozen';
  const notInJob = orderLines.filter((ol) => !lines.some((l) => l.order_line_id === ol.id));

  return (
    <>
      <div className="mb-2 text-xs text-ms-muted"><Link href="/design" className="hover:underline">Design jobs</Link></div>
      <PageHeader
        title={<span className="flex flex-wrap items-center gap-2">{job.order_ref}
          <Badge tone={JOB_TONE[job.status]}>{JOB_STATUS[job.status]}</Badge>
          {job.brand_code && <Badge>{job.brand_code}</Badge>}
          {job.reopened_count > 0 && <Badge tone="warn">Reopened ×{job.reopened_count}</Badge>}</span>}
        subtitle={[job.contact_name, job.site_city, job.salesperson_name && `Sales: ${job.salesperson_name}`,
          `Designer: ${job.designer_name || 'none'}`, frozen ? `Signed off ${when(job.frozen_at)}` : dueLabel(job.due_at)].filter(Boolean).join(' · ')}
        actions={access.can('sales.orders', 'view') && <Link href={`/orders/${job.order_id}`}><Button variant="ghost">Open order</Button></Link>} />
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {info && <div className="mb-3"><Notice tone="ok">{info}</Notice></div>}
      {job.overdue && !frozen && <div className="mb-3"><Notice tone="warn">This job is past its due date. The Design Lead can move the date on the Team board.</Notice></div>}
      {job.brief && <div className="mb-3"><Notice>Brief: {job.brief}</Notice></div>}

      {(() => {
        const live = outputs.filter((o) => o.status !== 'superseded');
        const has = (lineId: string, kinds: OutputKind[], ok?: boolean) => live.some((o) => o.order_line_id === lineId && kinds.includes(o.kind) && (!ok || o.status === 'approved'));
        const CUST: OutputKind[] = ['customer_drawing', 'render'];
        const TECH: OutputKind[] = ['technical_drawing'];
        const noDrawing = lines.filter((l) => (l.needs_customer_drawing && !has(l.order_line_id, CUST)) || (l.needs_technical_drawing && !has(l.order_line_id, TECH)));
        const noCust = lines.filter((l) => l.needs_customer_drawing && !has(l.order_line_id, CUST, true));
        const noTech = lines.filter((l) => l.needs_technical_drawing && !has(l.order_line_id, TECH, true));
        const names = (ls: JobLine[]) => ls.map((l) => l.description).join(', ');
        const at = frozen ? 4 : noDrawing.length ? 0 : noCust.length ? 1 : noTech.length ? 2 : 3;
        const next = frozen ? 'Signed off. The factory works from these drawings; any change now needs a change request.'
          : noDrawing.length ? `Add the drawings for: ${names(noDrawing)}.`
          : noCust.length ? `Send the customer drawing and record their answer for: ${names(noCust)}.`
          : noTech.length ? (job.is_lead ? `Approve the technical drawing for: ${names(noTech)}.` : `The Design Lead approves the technical drawing for: ${names(noTech)}.`)
          : job.freeze_missing.length ? `Before sign-off: ${job.freeze_missing[0].replace(/^[^:]*: /, '')} (${job.freeze_missing[0].split(':')[0]}).`
          : job.is_lead ? 'Everything is approved. Sign off the final design on the right.' : 'Everything is approved. Waiting for the Design Lead to sign off.';
        return (
          <div className="mb-5 rounded-ms border border-ms-line/70 bg-ms-surface px-5 pb-4 pt-5 shadow-ms">
            <Steps steps={['Drawings made', 'Customer approved', 'Technical approved', 'Final sign-off']} current={at} />
            <div className="mt-4 flex items-center gap-3 rounded-[12px] bg-ms-accent-soft px-4 py-3">
              <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-ms-accent text-white"><ArrowRight className="h-4 w-4" /></span>
              <div className="text-sm"><span className="font-bold text-ms-accent">Next step: </span><span className="font-semibold text-ms-ink">{next}</span></div>
            </div>
          </div>
        );
      })()}
      <div className="grid gap-5 xl:grid-cols-[1fr_340px]">
        <div className="space-y-4">
          {lines.map((l) => (
            <LineCard key={l.id} job={job} line={l} swatches={swatches} busy={busy}
              outputs={outputs.filter((o) => o.order_line_id === l.order_line_id)} onRpc={rpc} onReload={load} setInfo={setInfo} />
          ))}
          <Attachments entityType="design_job" entityId={job.id} canAdd={job.can_edit} canRemove={job.is_lead} title="Other files (site photos, references, sketches)"
            exclude={outputs.flatMap((o) => [o.attachment_id, o.proof_id || ''])} />
        </div>

        <div className="space-y-4">
          <Card title="Final design sign-off">
            {frozen ? (
              <p className="text-sm text-ms-ok">Signed off {when(job.frozen_at)}{job.frozen_by_name ? ` by ${job.frozen_by_name}` : ''}. The factory works from the approved technical drawings. Any change now needs a change request.</p>
            ) : (
              <>
                {job.freeze_missing.length === 0 ? <p className="text-sm text-ms-ok">Everything is approved. Ready to freeze.</p> : (
                  <ul className="space-y-1 text-sm">
                    {job.freeze_missing.map((m) => <li key={m} className="flex gap-2"><span className="text-ms-muted">○</span><span>{m}</span></li>)}
                  </ul>
                )}
                {job.is_lead ? (
                  <Button className="mt-3 w-full" variant="accent" disabled={busy || job.freeze_missing.length > 0}
                    onClick={() => confirm('Sign off the final design? The order moves to production planning and drawings are locked.')
                      && rpc('os_design_freeze', { p_job: job.id }, 'Design frozen. Production planning has been told.')}>
                    Sign off final design
                  </Button>
                ) : <p className="mt-3 text-xs text-ms-muted">The Design Lead signs off the final design once everything is approved.</p>}
              </>
            )}
          </Card>

          {job.is_lead && !frozen && notInJob.length > 0 && <AddLine lines={notInJob} busy={busy}
            onAdd={(lineId) => rpc('os_design_line_add', { p_job: job.id, p_line: lineId }, 'Line added to the design job.')} />}

          <ChangeRequests orderId={job.order_id} lines={lines.map((l) => ({ id: l.order_line_id, description: l.description }))}
            canRaise frozen={frozen} onChanged={load} />
        </div>
      </div>
    </>
  );
}

function LineCard({ job, line: l, outputs, swatches, busy, onRpc, onReload, setInfo }: {
  job: JobRow; line: JobLine; outputs: OutputRow[]; swatches: Record<string, string>; busy: boolean;
  onRpc: (fn: string, a: Record<string, unknown>, ok: string) => Promise<boolean>; onReload: () => void; setInfo: (s: string) => void;
}) {
  const [history, setHistory] = useState(false);
  const current = outputs.filter((o) => o.status !== 'superseded');
  const old = outputs.filter((o) => o.status === 'superseded');
  const approved = (kinds: OutputKind[]) => current.some((o) => kinds.includes(o.kind) && o.status === 'approved');
  const custOk = !l.needs_customer_drawing || approved(['customer_drawing', 'render']);
  const techOk = !l.needs_technical_drawing || approved(['technical_drawing']);

  return (
    <Card title={<span>{Number(l.qty)} × {l.description}</span>}
      actions={<span className="flex gap-1.5">
        <Badge tone={custOk ? 'ok' : 'neutral'}>{l.needs_customer_drawing ? `Customer drawing${custOk ? ' ✓' : ''}` : 'No customer drawing'}</Badge>
        <Badge tone={techOk ? 'ok' : 'neutral'}>{l.needs_technical_drawing ? `Technical${techOk ? ' ✓' : ''}` : 'No technical'}</Badge>
      </span>}>
      <div className="space-y-1 text-sm">
        {(l.product_name || l.product_code) && <div className="text-xs text-ms-muted">Based on {l.product_name}{l.product_code ? ` (${l.product_code})` : ''}{l.line_brand_code ? ` · ${l.line_brand_code}` : ''}</div>}
        {dimsText(l.dims) && <div><span className="text-ms-muted">Size: </span>{dimsText(l.dims)}</div>}
        {l.placement && <div><span className="text-ms-muted">Placement: </span>{l.placement}</div>}
        {l.customisation_note && <div className="rounded-ms bg-ms-surface-2 px-2 py-1"><span className="text-ms-muted">Customer asked: </span>{l.customisation_note}</div>}
        {l.note && <div className="text-xs"><span className="text-ms-muted">Design Lead: </span>{l.note}</div>}
      </div>

      {l.material_sets.length > 0 && (
        <div className="mt-3 space-y-2">
          {l.material_sets.map((s, i) => (
            <div key={i}>
              <div className="text-[11px] font-bold uppercase tracking-wide text-ms-muted">{l.material_sets.length > 1 ? `Finish choice ${i + 1} — ${Number(s.qty)} piece${Number(s.qty) === 1 ? '' : 's'}` : 'Materials'}</div>
              <div className="mt-1 flex flex-wrap gap-2">
                {s.choices.map((c) => (
                  <div key={c.slot} className="flex items-center gap-1.5 rounded-ms border border-ms-line px-1.5 py-1 text-xs">
                    {c.image && swatches[c.image]
                      ? <img src={swatches[c.image]} alt="" className="h-6 w-6 rounded-full object-cover" />
                      : <span className="h-6 w-6 rounded-full bg-ms-surface-2" />}
                    <span><span className="text-ms-muted">{c.slot}: </span>{c.option}{c.code ? ` (${c.code})` : ''}</span>
                  </div>
                ))}
                {s.choices.length === 0 && <span className="text-xs text-ms-muted">No choices recorded</span>}
              </div>
            </div>
          ))}
        </div>
      )}

      <div className="mt-4 border-t border-ms-line pt-3">
        <div className="mb-2 text-[11px] font-bold uppercase tracking-wide text-ms-muted">Drawings</div>
        {current.length === 0 ? <p className="text-sm text-ms-muted">None yet.</p> : (
          <ul className="space-y-3">
            {current.map((o) => <OutputItem key={o.id} o={o} job={job} busy={busy} onRpc={onRpc} onDone={(m) => { setInfo(m); onReload(); }} />)}
          </ul>
        )}
        {old.length > 0 && (
          <button className="mt-2 text-xs font-semibold text-ms-muted hover:text-ms-ink" onClick={() => setHistory(!history)}>
            {history ? 'Hide' : 'Show'} {old.length} older version{old.length === 1 ? '' : 's'}
          </button>
        )}
        {history && (
          <ul className="mt-1 space-y-1 text-xs text-ms-muted">
            {old.map((o) => (
              <li key={o.id}><button className="hover:underline" onClick={() => openOutput(o)}>{OUTPUT_KIND[o.kind]} v{o.version}</button>
                {' · '}{o.created_by_name} · {when(o.created_at)}</li>
            ))}
          </ul>
        )}
        {job.can_edit && <AddDrawing job={job} lineId={l.order_line_id} busy={busy} onRpc={onRpc} />}
      </div>

      {job.is_lead && job.status !== 'frozen' && (
        <div className="mt-3 flex flex-wrap gap-4 border-t border-ms-line pt-3 text-sm">
          <label className="flex items-center gap-2 text-sm"><Toggle checked={l.needs_customer_drawing} disabled={busy} label="Needs customer drawing"
            onChange={(v) => onRpc('os_design_line_set', { p_job: job.id, p_line: l.order_line_id, p_customer: v, p_technical: l.needs_technical_drawing, p_note: l.note }, 'Saved.')} /> Needs customer drawing</label>
          <label className="flex items-center gap-2 text-sm"><Toggle checked={l.needs_technical_drawing} disabled={busy} label="Needs technical drawing"
            onChange={(v) => onRpc('os_design_line_set', { p_job: job.id, p_line: l.order_line_id, p_customer: l.needs_customer_drawing, p_technical: v, p_note: l.note }, 'Saved.')} /> Needs technical drawing</label>
        </div>
      )}
    </Card>
  );
}

function OutputItem({ o, job, busy, onRpc, onDone }: {
  o: OutputRow; job: JobRow; busy: boolean; onRpc: (fn: string, a: Record<string, unknown>, ok: string) => Promise<boolean>; onDone: (m: string) => void;
}) {
  const [note, setNote] = useState('');
  const live = job.status !== 'frozen' && job.status !== 'cancelled';
  return (
    <li className="text-sm">
      <div className="flex flex-wrap items-center gap-2">
        <button className="font-semibold hover:underline" onClick={() => openOutput(o)}>{OUTPUT_KIND[o.kind]} v{o.version}</button>
        <Badge tone={OUTPUT_TONE[o.status]}>{o.kind === 'technical_drawing' && o.status === 'draft' ? 'Waiting for Design Lead' : OUTPUT_STATUS[o.status]}</Badge>
        <span className="text-xs text-ms-muted">{o.filename} · {o.created_by_name} · {when(o.created_at)}</span>
      </div>
      {o.note && <p className="text-xs text-ms-muted">{o.note}</p>}
      {o.decided_at && (
        <p className="text-xs">
          {o.status === 'approved' ? 'Approved' : 'Changes asked'} {when(o.decided_at)} · {o.decided_by_name}
          {o.decision_method ? ` · ${DECISION_METHOD[o.decision_method]}` : ''}{o.decision_note ? ` · “${o.decision_note}”` : ''}
          {o.proof_path && <> · <button className="font-semibold text-ms-accent hover:underline" onClick={() => openOutput({ bucket: o.proof_bucket!, path: o.proof_path! })}>proof</button></>}
        </p>
      )}
      {live && job.can_edit && o.status === 'draft' && o.kind !== 'technical_drawing' && o.kind !== 'other' && (
        <Button size="sm" className="mt-1" disabled={busy} onClick={() => onRpc('os_design_output_send', { p_output: o.id }, 'Sent. The salesperson shares it with the customer and records the answer.')}>
          Send to customer
        </Button>
      )}
      {live && o.status === 'sent' && (job.can_edit || job.is_sales_side) && (
        <CustomerAnswer outputId={o.id} entityType="design_job" entityId={job.id} onDone={onDone} />
      )}
      {live && job.is_lead && o.kind === 'technical_drawing' && o.status === 'draft' && (
        <div className="mt-1 flex flex-col gap-2 sm:flex-row">
          <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Note (needed to send back)" className="h-8" />
          <Button size="sm" disabled={busy} onClick={() => onRpc('os_design_output_decide', { p_output: o.id, p_approve: true, p_note: note || null }, 'Technical drawing approved.')}>Approve</Button>
          <Button size="sm" variant="ghost" disabled={busy || !note.trim()} onClick={() => onRpc('os_design_output_decide', { p_output: o.id, p_approve: false, p_note: note }, 'Sent back to the designer.')}>Send back</Button>
        </div>
      )}
    </li>
  );
}

function AddDrawing({ job, lineId, busy, onRpc }: { job: JobRow; lineId: string; busy: boolean; onRpc: (fn: string, a: Record<string, unknown>, ok: string) => Promise<boolean> }) {
  const [open, setOpen] = useState(false);
  const [kind, setKind] = useState<OutputKind>('customer_drawing');
  const [file, setFile] = useState<Attachment | null>(null);
  const [note, setNote] = useState('');
  if (!open) return <div className="mt-3"><Button size="sm" variant="ghost" onClick={() => setOpen(true)}>Add a drawing</Button></div>;
  return (
    <div className="mt-3 space-y-2 rounded-ms bg-ms-surface-2 p-3">
      <div className="grid gap-2 sm:grid-cols-2">
        <Field label="Kind">
          <Select value={kind} onChange={(e) => setKind(e.target.value as OutputKind)}>
            {(Object.keys(OUTPUT_KIND) as OutputKind[]).map((k) => <option key={k} value={k}>{OUTPUT_KIND[k]}</option>)}
          </Select>
        </Field>
        <Field label="File" hint="A new file replaces the earlier version of this kind">
          <FileButton orderId={job.id} entityType="design_job" label="Drawing" file={file} onFile={setFile} accept="image/*,application/pdf,.dwg,.dxf,.skp" />
        </Field>
      </div>
      <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="What changed in this version (optional)" />
      <div className="flex gap-2">
        <Button size="sm" disabled={busy || !file}
          onClick={async () => {
            if (await onRpc('os_design_output_add', { p_job: job.id, p_line: lineId, p_kind: kind, p_attachment: file!.id, p_note: note || null },
              kind === 'technical_drawing' ? 'Added. The Design Lead was asked to approve it.' : 'Added. Send it to the customer when ready.')) {
              setOpen(false); setFile(null); setNote('');
            }
          }}>Add</Button>
        <Button size="sm" variant="ghost" onClick={() => setOpen(false)}>Cancel</Button>
      </div>
    </div>
  );
}

function AddLine({ lines, busy, onAdd }: { lines: { id: string; description: string | null }[]; busy: boolean; onAdd: (id: string) => void }) {
  const [v, setV] = useState('');
  return (
    <details className="rounded-ms border border-ms-line/70 bg-ms-surface px-5 py-4 shadow-ms">
      <summary className="flex cursor-pointer items-center gap-2 font-bold"><MoreHorizontal className="h-4 w-4 text-ms-muted" />Add a line to this job</summary>
      <p className="mb-2 mt-3 text-xs text-ms-muted">For a catalogue item that needs a drawing after all.</p>
      <div className="flex gap-2">
        <Select value={v} onChange={(e) => setV(e.target.value)}>
          <option value="">Choose a line</option>
          {lines.map((l) => <option key={l.id} value={l.id}>{l.description}</option>)}
        </Select>
        <Button size="sm" variant="ghost" disabled={busy || !v} onClick={() => { onAdd(v); setV(''); }}>Add</Button>
      </div>
    </details>
  );
}
