'use client';

// One kickoff task: what, for which order, due when; mark done, or (Operations) skip with a reason or give to someone else.

import Link from 'next/link';
import { useState } from 'react';
import { Badge, Button, Input, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { DEPARTMENT, TASK_STATUS, type TaskRow, dimsText, dueLabel } from '@/lib/design';
import { showToast } from '@/components/os/Toast';

export default function TaskItem({ t, showOrder, onChanged }: { t: TaskRow; showOrder?: boolean; onChanged: (msg: string) => void }) {
  const [mode, setMode] = useState<'' | 'done' | 'skip' | 'assign'>('');
  const [text, setText] = useState('');
  const [people, setPeople] = useState<{ id: string; full_name: string; role_name: string; same_role: boolean }[]>([]);
  const [who, setWho] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [open, setOpen] = useState(false);
  const closed = t.status !== 'open';

  const run = async (fn: string, args: Record<string, unknown>, msg: string) => {
    setBusy(true); setError('');
    const { error: e } = await supabase.rpc(fn, args);
    setBusy(false);
    if (e) { setError(rpcError(e)); return; }
    setMode(''); setText('');
    onChanged(msg);
    // Done or not needed by mistake: take it back for 10 seconds
    if (fn === 'os_task_done' || fn === 'os_task_skip') {
      showToast(msg, async () => {
        const { error: u } = await supabase.rpc('os_task_undo', { p_task: t.id });
        if (u) throw new Error(rpcError(u));
        onChanged(`Reopened: ${t.title}`);
      });
    }
  };
  const startAssign = async () => {
    setMode('assign');
    const { data } = await supabase.rpc('os_task_people', { p_task: t.id });
    setPeople((data as typeof people) || []);
  };

  return (
    <li className="rounded-ms border border-ms-line bg-ms-surface p-3">
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div className="min-w-0">
          <div className="flex flex-wrap items-center gap-2">
            <span className={`text-sm font-bold ${closed ? 'text-ms-muted line-through' : ''}`}>{t.title}</span>
            <Badge>{DEPARTMENT[t.department_code] || t.department_code}</Badge>
            {closed && <Badge tone={t.status === 'done' ? 'ok' : 'neutral'}>{TASK_STATUS[t.status]}</Badge>}
          </div>
          {showOrder && (
            <div className="mt-0.5 text-xs text-ms-muted">
              <span className="font-semibold text-ms-ink">{t.order_ref}</span>
              {[t.contact_name, t.site_city, t.brand_code].filter(Boolean).map((x) => ` · ${x}`)}
            </div>
          )}
          <div className="mt-0.5 text-xs text-ms-muted">
            {t.assigned_name || <span className="text-ms-warn">Nobody in this role yet</span>}
            {' · '}
            {closed ? `${TASK_STATUS[t.status]} ${when(t.done_at)}${t.done_by_name ? ` by ${t.done_by_name}` : ''}`
              : <span className={t.overdue ? 'font-semibold text-ms-bad' : ''}>{dueLabel(t.due_at)}</span>}
          </div>
          {t.note && <div className="mt-1 text-xs">“{t.note}”</div>}
        </div>
        {!closed && (
          <div className="flex flex-wrap gap-1.5">
            {t.can_close && <Button size="sm" disabled={busy} onClick={() => setMode(mode === 'done' ? '' : 'done')}>Done</Button>}
            {t.can_manage && <Button size="sm" variant="ghost" disabled={busy} onClick={() => setMode(mode === 'skip' ? '' : 'skip')}>Not needed</Button>}
            {(t.can_manage || t.can_close) && <Button size="sm" variant="ghost" disabled={busy} onClick={() => mode === 'assign' ? setMode('') : startAssign()}>Give to…</Button>}
          </div>
        )}
      </div>

      {showOrder && (t.description || t.lines.length > 0) && (
        <button className="mt-2 text-xs font-semibold text-ms-accent hover:underline" onClick={() => setOpen(!open)}>
          {open ? 'Hide details' : `Details · ${t.lines.length} item${t.lines.length === 1 ? '' : 's'}`}
        </button>
      )}
      {open && (
        <div className="mt-2 space-y-1 border-t border-ms-line pt-2 text-xs">
          {t.description && <p className="text-ms-muted">{t.description}</p>}
          {t.lines.map((l, i) => (
            <div key={i}><span className="font-semibold">{Number(l.qty)} × {l.description}</span>
              {[l.placement, dimsText(l.dims), l.note].filter(Boolean).map((x) => ` · ${x}`)}</div>
          ))}
          {(t.site_ready_date || t.swing_hanging) && (
            <p className="text-ms-muted">{t.site_ready_date && `Site ready ${when(t.site_ready_date, false)}`}
              {t.installation_needed ? ' · installation by us' : ''}{t.swing_hanging && t.swing_hanging !== 'none' ? ` · swing: ${t.swing_hanging}` : ''}</p>
          )}
          {t.can_manage && <Link href={`/orders/${t.order_id}`} className="font-semibold text-ms-accent hover:underline">Open order →</Link>}
        </div>
      )}

      {mode === 'done' && (
        <div className="mt-2 flex flex-col gap-2 sm:flex-row">
          <Input value={text} onChange={(e) => setText(e.target.value)} placeholder="What was done (optional), e.g. PR-104 raised" />
          <Button size="sm" disabled={busy} className="shrink-0"
            onClick={() => run('os_task_done', { p_task: t.id, p_note: text.trim() || null }, `Done: ${t.title}`)}>Mark done</Button>
        </div>
      )}
      {mode === 'skip' && (
        <div className="mt-2 flex flex-col gap-2 sm:flex-row">
          <Input value={text} onChange={(e) => setText(e.target.value)} placeholder="Why it isn't needed (required)" />
          <Button size="sm" variant="ghost" disabled={busy || !text.trim()} className="shrink-0"
            onClick={() => run('os_task_skip', { p_task: t.id, p_reason: text.trim() }, `Marked not needed: ${t.title}`)}>Confirm</Button>
        </div>
      )}
      {mode === 'assign' && (
        <div className="mt-2 flex flex-col gap-2 sm:flex-row">
          <Select value={who} onChange={(e) => setWho(e.target.value)}>
            <option value="">Choose a person</option>
            {people.filter((p) => p.id !== t.assigned_to).map((p) => (
              <option key={p.id} value={p.id}>{p.full_name} · {p.role_name}{p.same_role ? '' : ' (other team)'}</option>
            ))}
          </Select>
          <Button size="sm" disabled={busy || !who} className="shrink-0"
            onClick={() => run('os_task_assign', { p_task: t.id, p_user: who }, 'Task handed over.')}>Hand over</Button>
        </div>
      )}
      {error && <p className="mt-2 text-xs text-ms-bad">{error}</p>}
    </li>
  );
}
