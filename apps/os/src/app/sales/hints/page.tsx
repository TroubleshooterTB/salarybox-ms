'use client';

// How the "Customers also took" hints on the quote builder are used: shown, taken, value added to quotes and how much
// of it reached orders; by product, by salesperson and by week. For the Sales Head, GM and MD.
import { useEffect, useState } from 'react';
import { Button, Card, EmptyState, Notice, PageHeader, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { errorText } from '@/lib/os';
import { useSignedUrls } from '@/lib/files';

interface Prod { id: string; name: string; code: string | null; image_path: string | null; shown: number; taken: number; value_added: number; won: number }
interface Person { name: string; shown: number; taken: number; value_added: number }
interface Week { week: string; shown: number; taken: number }
interface Report {
  totals: { shown: number; taken: number; quotes: number; value_added: number; value_won: number; taken_won: number };
  products: Prod[]; people: Person[]; weeks: Week[];
}
const rs = (v: number) => '₹' + Math.round(Number(v || 0)).toLocaleString('en-IN');
const pct = (a: number, b: number) => (b ? Math.round((a / b) * 100) : 0);

export default function HintStatsPage() {
  const [days, setDays] = useState(90);
  const [r, setR] = useState<Report | null>(null);
  const [err, setErr] = useState<string | null>(null);
  useEffect(() => {
    setR(null); setErr(null);
    supabase.rpc('os_quote_hint_report', { p_days: days }).then(({ data, error }) => {
      if (error) setErr(errorText(error)); else setR(data as Report);
    });
  }, [days]);
  const urls = useSignedUrls('os-catalogue', (r?.products || []).map((p) => p.image_path));

  if (err) return <Notice tone="bad">{err}</Notice>;
  const t = r?.totals;
  const maxWeek = Math.max(1, ...(r?.weeks || []).map((w) => w.shown));

  return (
    <>
      <PageHeader title="Quote hints: are they used?" subtitle="The “Customers also took” suggestions on the quote builder: how often salespeople add them, what they add to quotes, and how much of that became orders." />
      <div className="mb-4 flex flex-wrap gap-2">
        {[30, 90, 180, 365].map((d) => <Button key={d} size="sm" variant={days === d ? 'primary' : 'ghost'} onClick={() => setDays(d)}>Last {d} days</Button>)}
      </div>
      {!r || !t ? <p className="text-sm text-ms-muted">Loading…</p> : t.shown === 0 ? (
        <EmptyState title="No hints shown yet">Hints appear on the quote builder as salespeople add products. Results show here once they are used.</EmptyState>
      ) : (
        <>
          <div className="mb-4 grid grid-cols-2 gap-3 md:grid-cols-4">
            <Stat label="Hints shown" value={t.shown.toLocaleString('en-IN')} note={`on ${t.quotes} quotes`} />
            <Stat label="Added to the quote" value={t.taken.toLocaleString('en-IN')} note={`${pct(t.taken, t.shown)}% of those shown`} />
            <Stat label="Value added to quotes" value={rs(t.value_added)} />
            <Stat label="Became orders" value={rs(t.value_won)} note={`${t.taken_won} items on confirmed orders`} tone="ok" />
          </div>
          <div className="mb-4 grid gap-4 lg:grid-cols-[3fr_2fr]">
            <Card title="By product" subtitle="Most often suggested first. A product suggested often but rarely added may be a poor match.">
              <table className="w-full text-sm">
                <thead className="text-left text-xs text-ms-muted"><tr><th className="py-1">Product</th><th className="text-right">Shown</th><th className="text-right">Added</th><th className="text-right">Value added</th><th className="text-right">On orders</th></tr></thead>
                <tbody>{r.products.map((p) => (
                  <tr key={p.id} className="border-t border-ms-line/60">
                    <td className="py-1.5"><div className="flex items-center gap-2">
                      {p.image_path && urls[p.image_path] ? <img src={urls[p.image_path]} alt="" className="h-8 w-8 rounded-md object-cover" /> : <div className="h-8 w-8 rounded-md bg-ms-surface-2" />}
                      <span>{p.name}{p.code && <span className="block text-xs text-ms-muted">{p.code}</span>}</span>
                    </div></td>
                    <td className="text-right tabular-nums">{p.shown}</td>
                    <td className="text-right tabular-nums">{p.taken} <span className="text-xs text-ms-muted">({pct(p.taken, p.shown)}%)</span></td>
                    <td className="text-right tabular-nums">{rs(p.value_added)}</td>
                    <td className="text-right tabular-nums">{p.won}</td>
                  </tr>
                ))}</tbody>
              </table>
            </Card>
            <div className="space-y-4">
              <Card title="By salesperson">
                <table className="w-full text-sm">
                  <thead className="text-left text-xs text-ms-muted"><tr><th className="py-1">Salesperson</th><th className="text-right">Shown</th><th className="text-right">Added</th><th className="text-right">Value</th></tr></thead>
                  <tbody>{r.people.map((p) => (
                    <tr key={p.name} className="border-t border-ms-line/60"><td className="py-1.5">{p.name}</td><td className="text-right tabular-nums">{p.shown}</td>
                      <td className="text-right tabular-nums">{p.taken} <span className="text-xs text-ms-muted">({pct(p.taken, p.shown)}%)</span></td><td className="text-right tabular-nums">{rs(p.value_added)}</td></tr>
                  ))}</tbody>
                </table>
              </Card>
              <Card title="Week by week" subtitle="Whole bar: hints shown · red part: added to the quote">
                <div className="flex h-40 items-end gap-[2px] border-b border-ms-line" role="img" aria-label="Hints shown and added by week">
                  {r.weeks.map((w) => (
                    <div key={w.week} className="flex h-full flex-1 flex-col justify-end" title={`Week of ${new Date(w.week + 'T00:00:00').toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })}: ${w.shown} shown, ${w.taken} added`}>
                      <div className="flex flex-col justify-end overflow-hidden rounded-t-[4px] bg-ms-line" style={{ height: `${(w.shown / maxWeek) * 100}%` }}>
                        <div className="bg-ms-accent" style={{ height: `${pct(w.taken, w.shown)}%` }} />
                      </div>
                    </div>
                  ))}
                </div>
                <div className="mt-1 flex justify-between text-[10px] text-ms-muted">
                  <span>{r.weeks[0] && new Date(r.weeks[0].week + 'T00:00:00').toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })}</span>
                  <span>{r.weeks.length > 1 && new Date(r.weeks[r.weeks.length - 1].week + 'T00:00:00').toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })}</span>
                </div>
              </Card>
            </div>
          </div>
        </>
      )}
    </>
  );
}
