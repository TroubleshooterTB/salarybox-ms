'use client';

// One cutting plan: for each profile, the bars to take (new and offcuts) and the pieces to cut from each, drawn to
// scale. Print it for the cutting machine; mark it cut when done, which puts the long leftovers on the offcut rack.
import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Notice, PageHeader } from '@ms/ui/components';
import { Printer } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';

interface Piece { part: string; length_mm: number; order: string | null }
interface Bar { id: string; no: number; source: 'new' | 'offcut'; length_mm: number; used_mm: number; leftover_mm: number; keep: boolean; pieces: Piece[] | null }
interface Prof { material_id: string; name: string; kg_per_m: number | null; new_bars: number; offcuts_used: number; bar_mm: number; cut_mm: number; kept_mm: number; new_bar_length_mm: number; bars: Bar[] | null }
interface Plan {
  id: string; number: string; status: string; note: string | null; created_at: string; created_by: string | null; cut_at: string | null; can_run: boolean;
  settings: { kerf_mm: number; end_trim_mm: number; min_offcut_mm: number }; issues: { order: string | null; line: string; issue: string }[];
  orders: { id: string; number: string | null; client: string | null }[]; profiles: Prof[];
}
const COLORS = ['bg-sky-200', 'bg-amber-200', 'bg-emerald-200', 'bg-rose-200', 'bg-violet-200', 'bg-lime-200', 'bg-orange-200', 'bg-teal-200'];

export default function CutPlan() {
  const { id } = useParams<{ id: string }>();
  const [p, setP] = useState<Plan | null>(null);
  const [err, setErr] = useState('');
  const [msg, setMsg] = useState('');
  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('os_cut_plan_get', { p_plan: id });
    if (error) return setErr(rpcError(error));
    setP(data as Plan);
  }, [id]);
  useEffect(() => { load(); }, [load]);
  if (err && !p) return <Notice tone="bad">{err}</Notice>;
  if (!p) return <p className="text-sm text-ms-muted">Loading…</p>;

  const act = async (fn: string, ok: string) => {
    setErr(''); setMsg('');
    const { data, error } = await supabase.rpc(fn, { p_plan: p.id });
    if (error) return setErr(rpcError(error));
    setMsg(fn === 'os_cut_plan_done' ? `${ok} ${data} leftover piece${data === 1 ? '' : 's'} put on the offcut rack.` : ok); load();
  };
  const partColor = new Map<string, string>();
  const color = (part: string) => { if (!partColor.has(part)) partColor.set(part, COLORS[partColor.size % COLORS.length]); return partColor.get(part)!; };

  return (
    <>
      <div className="print:hidden"><Link href="/production/cutting" className="text-xs text-ms-accent hover:underline">← Cutting plans</Link></div>
      <PageHeader title={`Cutting plan ${p.number}`} subtitle={`${p.orders.map((o) => [o.number, o.client].filter(Boolean).join(' · ')).join(', ') || '—'} · made ${when(p.created_at)}${p.created_by ? ` by ${p.created_by}` : ''}. Saw cut ${p.settings.kerf_mm} mm, ${p.settings.end_trim_mm} mm trimmed off new bars.`}
        actions={<div className="flex gap-2 print:hidden">
          <Button size="sm" variant="ghost" onClick={() => window.print()}><Printer className="h-3.5 w-3.5" /> Print</Button>
          {p.can_run && p.status === 'draft' && <><Button size="sm" onClick={() => { if (confirm('Mark this plan as cut? Long leftovers go on the offcut rack.')) act('os_cut_plan_done', 'Marked as cut.'); }}>Cutting done</Button>
            <Button size="sm" variant="ghost" onClick={() => { if (confirm('Cancel this plan? Offcuts it was using become free again.')) act('os_cut_plan_cancel', 'Cancelled.'); }}>Cancel plan</Button></>}
        </div>} />
      <div className="mb-3 flex gap-2"><Badge tone={p.status === 'cut' ? 'ok' : p.status === 'draft' ? 'warn' : 'neutral'}>{p.status === 'cut' ? `Cut ${when(p.cut_at)}` : p.status === 'draft' ? 'To cut' : 'Cancelled'}</Badge></div>
      {msg && <div className="mb-3 print:hidden"><Notice tone="ok">{msg}</Notice></div>}
      {err && <div className="mb-3 print:hidden"><Notice tone="bad">{err}</Notice></div>}
      {p.issues.length > 0 && (
        <div className="mb-4 print:hidden"><Notice tone="warn"><b>{p.issues.length} item{p.issues.length === 1 ? '' : 's'} not in this plan:</b>
          <ul className="mt-1 list-disc pl-5 text-xs">{p.issues.slice(0, 12).map((i, k) => <li key={k}>{i.order ? `${i.order}: ` : ''}{i.line.split('\n')[0]} · {i.issue}</li>)}</ul>
          {p.issues.length > 12 && <div className="text-xs">…and {p.issues.length - 12} more.</div>}
          <Link href="/production/cut-lists" className="text-xs font-medium text-ms-accent hover:underline">Add cut lists</Link></Notice></div>
      )}

      <div className="space-y-5">
        {p.profiles.map((pr) => {
          const waste = pr.bar_mm - pr.kept_mm > 0 ? Math.round((1 - pr.cut_mm / (pr.bar_mm - pr.kept_mm)) * 1000) / 10 : 0;
          const kgNew = pr.kg_per_m ? Math.round(pr.new_bars * pr.new_bar_length_mm / 1000 * pr.kg_per_m * 10) / 10 : null;
          return (
            <Card key={pr.material_id} title={pr.name}
              subtitle={`${pr.new_bars} new bar${pr.new_bars === 1 ? '' : 's'} of ${pr.new_bar_length_mm} mm${pr.offcuts_used ? ` + ${pr.offcuts_used} offcut${pr.offcuts_used === 1 ? '' : 's'}` : ''}${kgNew !== null ? ` · issue about ${kgNew} kg` : ''} · waste ${waste}%${pr.kept_mm ? ` · ${Math.round(pr.kept_mm)} mm kept as offcuts` : ''}`}>
              {!pr.bars ? <p className="text-sm text-ms-muted">No piece of this profile fits on one bar. See the list above.</p> : (
                <ul className="space-y-2">
                  {pr.bars.map((b) => (
                    <li key={b.id} className="break-inside-avoid">
                      <div className="mb-0.5 flex justify-between text-xs"><span><b>Bar {b.no}</b> · {b.source === 'offcut' ? `offcut ${b.length_mm} mm` : `new ${b.length_mm} mm`}</span>
                        <span className={b.keep ? 'text-ms-ok' : 'text-ms-muted'}>left {Math.round(b.leftover_mm)} mm{b.keep ? ', keep' : ', scrap'}</span></div>
                      <div className="flex h-7 w-full overflow-hidden rounded border border-ms-line bg-ms-surface-2 text-[10px]">
                        {(b.pieces || []).map((pc, k) => (
                          <div key={k} className={`flex items-center justify-center overflow-hidden whitespace-nowrap border-r border-white px-0.5 ${color(pc.part)}`} style={{ width: `${(pc.length_mm / b.length_mm) * 100}%` }}
                            title={`${pc.part} ${pc.length_mm} mm${pc.order ? ` · ${pc.order}` : ''}`}>{pc.length_mm}</div>
                        ))}
                      </div>
                      <div className="mt-0.5 text-[11px] text-ms-muted">{(b.pieces || []).map((pc) => `${pc.part} ${pc.length_mm}`).join(' · ')}</div>
                    </li>
                  ))}
                </ul>
              )}
            </Card>
          );
        })}
      </div>
    </>
  );
}
