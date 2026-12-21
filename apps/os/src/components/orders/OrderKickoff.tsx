'use client';

// After release: each department's kickoff tasks, design progress (drawings waiting for the customer's answer),
// and change requests. Shown on the order page.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Card } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { type Attachment, openAttachment } from '@/lib/files';
import { when } from '@/lib/sales';
import { JOB_STATUS, JOB_TONE, OUTPUT_KIND, OUTPUT_STATUS, OUTPUT_TONE, type JobRow, type OutputRow, type TaskRow, dueLabel } from '@/lib/design';
import TaskItem from '@/components/design/TaskItem';
import CustomerAnswer from '@/components/design/CustomerAnswer';
import ChangeRequests from '@/components/design/ChangeRequests';

export const openOutput = (o: { bucket: string; path: string }) => openAttachment(o as unknown as Attachment);

export default function OrderKickoff({ orderId, lines, canRaise, canOpenDesign, onChanged }: {
  orderId: string; lines: { id: string; description: string | null; line_kind: string }[]; canRaise: boolean; canOpenDesign: boolean;
  onChanged: (msg?: string) => void;
}) {
  const [tasks, setTasks] = useState<TaskRow[]>([]);
  const [job, setJob] = useState<JobRow | null>(null);
  const [outputs, setOutputs] = useState<OutputRow[]>([]);
  const [msg, setMsg] = useState('');

  const load = useCallback(async () => {
    const [t, j] = await Promise.all([
      supabase.from('order_task_list').select('*').eq('order_id', orderId).order('due_at'),
      supabase.from('design_job_list').select('*').eq('order_id', orderId).maybeSingle(),
    ]);
    setTasks((t.data as TaskRow[]) || []);
    const jr = (j.data as JobRow) || null;
    setJob(jr);
    if (jr) {
      const { data } = await supabase.from('design_output_list').select('*').eq('job_id', jr.id).neq('status', 'superseded').order('created_at');
      setOutputs((data as OutputRow[]) || []);
    } else setOutputs([]);
  }, [orderId]);
  useEffect(() => { load(); }, [load]);

  const changed = async (m: string) => { setMsg(m); await load(); onChanged(); };
  const open = tasks.filter((t) => t.status === 'open');
  const sent = outputs.filter((o) => o.status === 'sent');
  const lineName = (id: string | null) => lines.find((l) => l.id === id)?.description || 'Whole order';

  return (
    <>
      <Card title={`Order start-up tasks${tasks.length ? ` · ${tasks.length - open.length} of ${tasks.length} done` : ''}`}>
        {tasks.length === 0 ? <p className="text-sm text-ms-muted">No start-up tasks on this order.</p> : (
          <ul className="space-y-2">{tasks.map((t) => <TaskItem key={t.id} t={t} onChanged={changed} />)}</ul>
        )}
        {msg && <p className="mt-2 text-xs text-ms-ok">{msg}</p>}
      </Card>

      {job && (
        <Card title="Design" actions={canOpenDesign && <Link href={`/design/jobs/${job.id}`} className="text-xs font-semibold text-ms-accent hover:underline">Open design job →</Link>}>
          <div className="flex flex-wrap items-center gap-2 text-sm">
            <Badge tone={JOB_TONE[job.status]}>{JOB_STATUS[job.status]}</Badge>
            <span>{job.designer_name || <span className="text-ms-warn">No designer yet</span>}</span>
            <span className={`text-xs ${job.overdue ? 'font-semibold text-ms-bad' : 'text-ms-muted'}`}>
              {job.status === 'frozen' ? `Frozen ${when(job.frozen_at)}${job.frozen_by_name ? ` by ${job.frozen_by_name}` : ''}` : dueLabel(job.due_at)}
            </span>
          </div>
          {job.status !== 'frozen' && job.freeze_missing.length > 0 && (
            <p className="mt-2 text-xs text-ms-muted">Before freeze: {job.freeze_missing.length} item{job.freeze_missing.length === 1 ? '' : 's'} left
              {' '}({job.freeze_missing.slice(0, 2).join('; ')}{job.freeze_missing.length > 2 ? '…' : ''})</p>
          )}
          {sent.length > 0 && (
            <div className="mt-3 space-y-3 border-t border-ms-line pt-3">
              <div className="text-xs font-bold uppercase tracking-wide text-ms-warn">Waiting for the customer&apos;s answer</div>
              {sent.map((o) => (
                <div key={o.id}>
                  <div className="flex flex-wrap items-center gap-2 text-sm">
                    <span className="font-semibold">{OUTPUT_KIND[o.kind]} v{o.version}</span>
                    <span className="text-xs text-ms-muted">{lineName(o.order_line_id)}</span>
                    <button className="text-xs font-semibold text-ms-accent hover:underline" onClick={() => openOutput(o)}>Open</button>
                  </div>
                  {o.note && <p className="text-xs text-ms-muted">{o.note}</p>}
                  {(job.is_sales_side || job.can_edit) && (
                    <CustomerAnswer outputId={o.id} entityType={job.is_sales_side ? 'order' : 'design_job'} entityId={job.is_sales_side ? orderId : job.id}
                      onDone={changed} />
                  )}
                </div>
              ))}
            </div>
          )}
          {outputs.some((o) => o.status !== 'sent' && o.status !== 'draft') && (
            <div className="mt-3 border-t border-ms-line pt-3">
              <div className="mb-1 text-xs font-bold uppercase tracking-wide text-ms-muted">Drawings</div>
              <ul className="space-y-1 text-sm">
                {outputs.filter((o) => o.status !== 'sent' && o.status !== 'draft').map((o) => (
                  <li key={o.id} className="flex flex-wrap items-center gap-2">
                    <button className="font-semibold hover:underline" onClick={() => openOutput(o)}>{OUTPUT_KIND[o.kind]} v{o.version}</button>
                    <span className="text-xs text-ms-muted">{lineName(o.order_line_id)}</span>
                    <Badge tone={OUTPUT_TONE[o.status]}>{OUTPUT_STATUS[o.status]}</Badge>
                  </li>
                ))}
              </ul>
            </div>
          )}
        </Card>
      )}

      <ChangeRequests orderId={orderId} lines={lines.filter((l) => l.line_kind === 'product')} canRaise={canRaise}
        frozen={job?.status === 'frozen'} onChanged={() => { load(); onChanged(); }} />
    </>
  );
}
