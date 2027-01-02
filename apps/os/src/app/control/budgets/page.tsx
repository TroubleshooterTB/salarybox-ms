'use client';

// Monthly budgets by head. Within budget is green; up to 10% over is yellow and needs the GM; more is red and needs the MD.
// Spend counts approved purchase orders, approved bills for job work, installation and office costs, and marketing spend.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';
import { ZoneBadge } from '@/components/os/SignoffPanel';

type Head = { head_code: string; name: string; owner_role: string | null; note: string | null; budget: number | null; spent: number;
  left_amount: number | null; used_pct: number | null; zone: string; budget_note: string | null };

const monthStart = (d = new Date()) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-01`;
const monthName = (m: string) => new Date(m + 'T00:00:00').toLocaleDateString('en-IN', { month: 'long', year: 'numeric' });

export default function BudgetsPage() {
  const [month, setMonth] = useState(monthStart());
  const [rows, setRows] = useState<Head[] | null>(null);
  const [edit, setEdit] = useState<Record<string, { amount: string; note: string }>>({});
  const [canSet, setCanSet] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const [a, s] = await Promise.all([supabase.rpc('os_budget_month', { p_month: month }), supabase.rpc('os_control_settings')]);
    if (a.error) { setMsg({ tone: 'bad', text: rpcError(a.error) }); setRows([]); return; }
    const r = (a.data as Head[]) || [];
    setRows(r); setCanSet(!s.error);
    setEdit(Object.fromEntries(r.map((h) => [h.head_code, { amount: h.budget == null ? '' : String(Math.round(Number(h.budget))), note: h.budget_note || '' }])));
  }, [month]);
  useEffect(() => { load(); }, [load]);

  const save = async () => {
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc('os_budget_save', { p_month: month, p: Object.entries(edit).map(([head_code, v]) => ({ head_code, amount: v.amount.replace(/[,\s₹]/g, ''), note: v.note })) });
    setBusy(false);
    setMsg(error ? { tone: 'bad', text: rpcError(error) } : { tone: 'ok', text: `Budgets for ${monthName(month)} saved.` });
    if (!error) load();
  };
  const copy = async () => {
    setBusy(true); setMsg(null);
    const { data, error } = await supabase.rpc('os_budget_copy_last', { p_month: month });
    setBusy(false);
    setMsg(error ? { tone: 'bad', text: rpcError(error) } : { tone: 'ok', text: data ? `Copied ${data} budget${data === 1 ? '' : 's'} from last month.` : 'Nothing to copy: last month has no budgets, or this month is already set.' });
    if (!error) load();
  };
  const shift = (n: number) => { const d = new Date(month + 'T00:00:00'); d.setMonth(d.getMonth() + n); setMonth(monthStart(d)); };

  if (!rows) return <p className="text-sm text-ms-muted">Loading…</p>;
  const total = rows.reduce((t, r) => ({ budget: t.budget + Number(r.budget || 0), spent: t.spent + Number(r.spent || 0), left: t.left + Number(r.left_amount ?? 0) }), { budget: 0, spent: 0, left: 0 });

  return (
    <>
      <PageHeader title="Monthly budgets" subtitle="What each area may spend this month. Within budget is green. Up to 10% over needs the GM (yellow); more needs the MD (red)."
        actions={<div className="flex items-center gap-2">
          <Button size="sm" variant="ghost" onClick={() => shift(-1)}>←</Button>
          <span className="min-w-36 text-center text-sm font-semibold">{monthName(month)}</span>
          <Button size="sm" variant="ghost" onClick={() => shift(1)}>→</Button>
        </div>} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <Card>
        <Table head={['Head', 'Budget', 'Spent', 'Left', 'Used', '', ...(canSet ? ['Set budget (₹)', 'Note'] : [])]}>
          {rows.map((r) => (
            <tr key={r.head_code} className="border-t border-ms-line align-top">
              <td className="min-w-52 py-2 pr-3 font-semibold">{r.name}{r.note && <div className="text-xs font-normal text-ms-muted">{r.note}</div>}</td>
              <td className="py-2 pr-3 whitespace-nowrap">{r.budget == null ? '—' : money(r.budget)}</td>
              <td className="py-2 pr-3 whitespace-nowrap">{money(r.spent)}</td>
              <td className={`py-2 pr-3 whitespace-nowrap ${r.left_amount != null && r.left_amount < 0 ? 'text-ms-bad font-semibold' : ''}`}>{r.left_amount == null ? '—' : money(r.left_amount)}</td>
              <td className="py-2 pr-3 w-40">{r.used_pct != null && (
                <div className="flex items-center gap-2"><div className="h-2 w-24 overflow-hidden rounded-full bg-ms-line">
                  <div className={`h-full ${r.zone === 'red' ? 'bg-ms-bad' : r.zone === 'yellow' ? 'bg-ms-warn' : 'bg-ms-ok'}`} style={{ width: `${Math.min(100, Number(r.used_pct))}%` }} /></div>
                  <span className="text-xs">{Math.round(Number(r.used_pct))}%</span></div>)}</td>
              <td className="py-2 pr-3"><ZoneBadge zone={r.zone} /></td>
              {canSet && <>
                <td className="py-2 pr-3"><Input inputMode="numeric" className="w-32" value={edit[r.head_code]?.amount || ''} placeholder="No budget"
                  onChange={(e) => setEdit({ ...edit, [r.head_code]: { ...edit[r.head_code], amount: e.target.value } })} /></td>
                <td className="py-2"><Input className="w-44" value={edit[r.head_code]?.note || ''} onChange={(e) => setEdit({ ...edit, [r.head_code]: { ...edit[r.head_code], note: e.target.value } })} /></td>
              </>}
            </tr>
          ))}
          <tr className="border-t-2 border-ms-line font-bold">
            <td className="py-2 pr-3">All heads</td><td className="py-2 pr-3">{money(total.budget)}</td><td className="py-2 pr-3">{money(total.spent)}</td>
            <td className={`py-2 pr-3 ${total.left < 0 ? 'text-ms-bad' : ''}`}>{money(total.left)}<div className="text-xs font-normal text-ms-muted">heads with a budget</div></td><td colSpan={canSet ? 4 : 2} />
          </tr>
        </Table>
        {canSet && <div className="mt-4 flex flex-wrap gap-2"><Button disabled={busy} onClick={save}>Save budgets</Button>
          <Button variant="ghost" disabled={busy} onClick={copy}>Copy last month</Button></div>}
        {!canSet && <p className="mt-3 text-xs text-ms-muted">The GM or MD sets these. <Badge tone="neutral">View only</Badge></p>}
      </Card>
    </>
  );
}
