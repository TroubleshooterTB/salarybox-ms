'use client';

// The salesperson's own forecast for an enquiry: how sure they are, and the month they expect it to close.

import { useState } from 'react';
import { Button, Card } from '@ms/ui/components';
import { Gauge } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';

export const CONFIDENCE_STEPS = [10, 25, 50, 75, 90];
export const confidenceTone = (n?: number | null) => (n == null ? 'text-ms-muted' : n >= 75 ? 'text-ms-ok' : n >= 50 ? 'text-ms-warn' : 'text-ms-muted');

export function nextMonths(n = 12): { value: string; label: string }[] {
  const out: { value: string; label: string }[] = [];
  const d = new Date(); d.setDate(1);
  for (let i = 0; i < n; i++) {
    const m = new Date(d.getFullYear(), d.getMonth() + i, 1);
    const value = `${m.getFullYear()}-${String(m.getMonth() + 1).padStart(2, '0')}-01`;
    out.push({ value, label: i === 0 ? `This month (${m.toLocaleString('en-IN', { month: 'short' })})` : i === 1 ? `Next month (${m.toLocaleString('en-IN', { month: 'short' })})` : m.toLocaleString('en-IN', { month: 'long', year: 'numeric' }) });
  }
  return out;
}
export const monthLabel = (d?: string | null) => (d ? new Date(d + (d.length === 10 ? 'T00:00:00' : '')).toLocaleString('en-IN', { month: 'short', year: 'numeric' }) : null);

export function ForecastPicker({ confidence, month, onConfidence, onMonth }: {
  confidence: number | null; month: string; onConfidence: (n: number | null) => void; onMonth: (m: string) => void;
}) {
  return (
    <div className="space-y-3">
      <div>
        <div className="mb-1.5 text-xs font-semibold text-ms-muted">How sure are you it will close?</div>
        <div className="flex flex-wrap gap-1.5">
          {CONFIDENCE_STEPS.map((n) => (
            <button key={n} type="button" onClick={() => onConfidence(confidence === n ? null : n)}
              className={`rounded-ms border px-3 py-1.5 text-xs font-bold ${confidence === n ? 'border-ms-ink bg-ms-primary text-ms-on-primary' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>
              {n}%
            </button>
          ))}
        </div>
      </div>
      <div>
        <div className="mb-1.5 text-xs font-semibold text-ms-muted">Expected closing month</div>
        <select value={month} onChange={(e) => onMonth(e.target.value)}
          className="h-9 w-full rounded-ms border border-ms-line bg-ms-surface px-2 text-sm">
          <option value="">Not sure yet</option>
          {nextMonths().map((m) => <option key={m.value} value={m.value}>{m.label}</option>)}
        </select>
      </div>
    </div>
  );
}

export default function LeadForecast({ leadId, confidence, deadline, expected, canEdit, onSaved }: {
  leadId: string; confidence: number | null | undefined; deadline: string | null; expected: number | null;
  canEdit: boolean; onSaved: () => void;
}) {
  const [editing, setEditing] = useState(false);
  const [c, setC] = useState<number | null>(confidence ?? null);
  const [m, setM] = useState(deadline ? deadline.slice(0, 7) + '-01' : '');
  const [err, setErr] = useState('');
  const late = deadline && new Date(deadline + 'T00:00:00') < new Date(new Date().getFullYear(), new Date().getMonth(), 1);
  const weighted = expected != null && confidence != null ? Math.round(expected * confidence / 100) : null;

  const save = async () => {
    setErr('');
    const { error } = await supabase.rpc('os_lead_forecast', { p_lead: leadId, p_confidence: c, p_close_month: m || null });
    if (error) return setErr(rpcError(error));
    setEditing(false); onSaved();
  };

  return (
    <Card title="Your forecast" icon={<Gauge className="h-4 w-4" />}
      actions={canEdit && !editing ? <Button size="sm" variant="ghost" onClick={() => setEditing(true)}>Change</Button> : undefined}>
      {!editing ? (
        <div className="grid grid-cols-2 gap-3 text-sm">
          <div><div className="text-xs text-ms-muted">Sure it will close</div>
            <div className={`text-xl font-bold ${confidenceTone(confidence)}`}>{confidence != null ? `${confidence}%` : '—'}</div></div>
          <div><div className="text-xs text-ms-muted">Closing in</div>
            <div className={`text-xl font-bold ${late ? 'text-ms-bad' : ''}`}>{monthLabel(deadline) || '—'}</div></div>
          {weighted != null && <div className="col-span-2 text-xs text-ms-muted">Counts as {money(weighted)} in your forecast ({confidence}% of {money(expected)})</div>}
          {late && <div className="col-span-2 text-xs font-semibold text-ms-bad">The closing month has passed. Set a new one.</div>}
          {confidence == null && canEdit && <div className="col-span-2 text-xs text-ms-muted">Set how sure you are and the month, so your manager can plan.</div>}
        </div>
      ) : (
        <>
          <ForecastPicker confidence={c} month={m} onConfidence={setC} onMonth={setM} />
          {err && <p className="mt-2 text-xs text-ms-bad">{err}</p>}
          <div className="mt-3 flex gap-2"><Button size="sm" onClick={save}>Save</Button>
            <Button size="sm" variant="ghost" onClick={() => setEditing(false)}>Cancel</Button></div>
        </>
      )}
    </Card>
  );
}
