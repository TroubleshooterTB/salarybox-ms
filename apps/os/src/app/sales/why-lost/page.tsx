'use client';

// Why we lose: each week's lost enquiries and their reasons, quotes that lapsed without an answer, and the discount on
// won against lost quotes. Sent every Monday to the Sales Head, GM and MD; this week so far can be seen any day.
import Link from 'next/link';
import { useSearchParams } from 'next/navigation';
import { Suspense, useEffect, useState } from 'react';
import { Card, EmptyState, Notice, PageHeader, Select } from '@ms/ui/components';
import { TrendingDown } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';

interface Row { n: number; value: number }
interface Note {
  from: string; to: string; week_start: string; weeks: string[]; lines: string[];
  lost: { n: number; value: number; reasons: (Row & { reason: string })[]; segments: (Row & { segment: string })[]; people: (Row & { name: string })[];
    biggest: { id: string; title: string; value: number; reason: string; note: string | null; owner: string }[] };
  lapsed: { n: number; value: number; opened: number; list: { id: string; number: string; customer: string; amount: number; salesperson: string; views: number | null }[] };
  won: { n: number; value: number };
  discount: { won_mid: number | null; lost_mid: number | null; won_n: number; lost_n: number };
  products?: { product_id: string; name: string; lost: number; won: number; lost_value: number; lost_disc: number | null; won_disc: number | null }[];
  bands?: { band: string; won: number; lost: number }[];
}
const day = (d: string) => new Date(d).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' });

export default function Page() { return <Suspense><WhyLost /></Suspense>; }

function Bars<T extends Row>({ rows, label }: { rows: T[]; label: keyof T }) {
  const max = Math.max(1, ...rows.map((r) => r.n));
  return (
    <ul className="space-y-2">
      {rows.map((r, i) => (
        <li key={i} className="text-sm">
          <div className="flex justify-between gap-2"><span>{String(r[label])}</span><span className="text-ms-muted">{r.n} · {money(r.value)}</span></div>
          <div className="mt-1 h-2 rounded-full bg-ms-surface-2"><div className="h-2 rounded-full bg-ms-accent" style={{ width: `${(r.n / max) * 100}%` }} /></div>
        </li>
      ))}
    </ul>
  );
}

function WhyLost() {
  const sp = useSearchParams();
  const [week, setWeek] = useState(sp.get('week') || '');
  const [v, setV] = useState<Note | null>(null);
  const [err, setErr] = useState('');
  useEffect(() => {
    supabase.rpc('os_why_lost', { p_week: week || null }).then(({ data, error }) => { if (error) setErr(rpcError(error)); else setV(data as Note); });
  }, [week]);
  const thisWeek = v && !v.weeks.includes(v.week_start);
  return (
    <>
      <PageHeader title="Why we lose" subtitle="Each week: enquiries we lost and why, quotes that lapsed without an answer, and the discount on won against lost quotes. Sent every Monday to the Sales Head, GM and MD."
        actions={v && (
          <Select className="w-auto" value={week || v.week_start} onChange={(e) => setWeek(e.target.value)}>
            {thisWeek && <option value={v.week_start}>This week so far</option>}
            {v.weeks.map((w) => <option key={w} value={w}>Week of {day(w)}</option>)}
          </Select>
        )} />
      {err && <Notice tone="bad">{err}</Notice>}
      {!v ? !err && <p className="text-sm text-ms-muted">Loading…</p> : (
        <div className="grid gap-5 lg:grid-cols-2">
          <Card title={`${thisWeek ? 'This week so far' : 'Week of ' + day(v.from)} · ${day(v.from)} to ${day(v.to)}`} className="lg:col-span-2">
            <ul className="list-disc space-y-1 pl-5 text-sm">{v.lines.map((l, i) => <li key={i}>{l}</li>)}</ul>
          </Card>
          <Card title="Lost, by reason" subtitle={`${v.lost.n} enquiries · ${money(v.lost.value)}`}>
            {v.lost.reasons.length ? <Bars rows={v.lost.reasons} label="reason" /> : <EmptyState icon={<TrendingDown />} title="Nothing lost">No enquiries were marked lost in this week.</EmptyState>}
          </Card>
          <Card title="Lost, by customer type and by person">
            {v.lost.segments.length ? <Bars rows={v.lost.segments} label="segment" /> : <p className="text-sm text-ms-muted">—</p>}
            {v.lost.people.length > 0 && <div className="mt-4 border-t border-ms-line pt-3"><Bars rows={v.lost.people} label="name" /></div>}
          </Card>
          <Card title="Biggest ones lost" subtitle="With the salesperson's note on what happened">
            {v.lost.biggest.length ? (
              <ul className="divide-y divide-ms-line">
                {v.lost.biggest.map((b) => (
                  <li key={b.id} className="py-2 text-sm">
                    <Link href={`/sales/leads/${b.id}`} className="font-semibold hover:underline">{b.title}</Link> <span className="text-ms-muted">· {money(b.value)} · {b.owner}</span>
                    <p className="text-xs">{b.reason}{b.note ? `: “${b.note}”` : <span className="text-ms-warn"> · no note</span>}</p>
                  </li>
                ))}
              </ul>
            ) : <p className="text-sm text-ms-muted">—</p>}
          </Card>
          <Card title="Quotes that lapsed without an answer" subtitle={`${v.lapsed.n} quotes · ${money(v.lapsed.value)}${v.lapsed.opened ? ` · ${v.lapsed.opened} opened by the customer` : ''}`}>
            {v.lapsed.list.length ? (
              <ul className="divide-y divide-ms-line">
                {v.lapsed.list.map((q) => (
                  <li key={q.id} className="flex items-center justify-between gap-2 py-2 text-sm">
                    <Link href={`/sales/quotes/${q.id}`} className="min-w-0 hover:underline"><b>{q.customer || q.number}</b> <span className="text-ms-muted">{q.number} · {q.salesperson}</span></Link>
                    <span className="shrink-0 text-right">{money(q.amount)}{q.views ? <span className="block text-xs text-ms-ok">opened {q.views}×</span> : null}</span>
                  </li>
                ))}
              </ul>
            ) : <p className="text-sm text-ms-muted">None lapsed.</p>}
          </Card>
          <Card title="Discount on won and lost quotes" subtitle="Last 90 days, the middle value">
            {v.discount.won_n >= 3 && v.discount.lost_n >= 3 ? (
              <dl className="grid grid-cols-2 gap-3 text-center">
                <div className="rounded-ms bg-ms-ok-soft p-3"><dt className="text-xs text-ms-muted">Won ({v.discount.won_n})</dt><dd className="text-2xl font-bold">{v.discount.won_mid}%</dd></div>
                <div className="rounded-ms bg-ms-bad-soft p-3"><dt className="text-xs text-ms-muted">Lost ({v.discount.lost_n})</dt><dd className="text-2xl font-bold">{v.discount.lost_mid}%</dd></div>
              </dl>
            ) : <p className="text-sm text-ms-muted">Not enough won and lost quotes yet to compare.</p>}
            <p className="mt-3 text-sm text-ms-muted">Won in the same week: {v.won.n} orders · {money(v.won.value)}</p>
          </Card>
          {v.products && (
            <Card title="Products we lose most often" subtitle="Last 90 days: on quotes of lost enquiries, against quotes that became orders">
              {v.products.length ? (
                <table className="w-full text-sm">
                  <thead><tr className="text-left text-xs text-ms-muted"><th className="pb-1">Product</th><th className="pb-1 text-right">Lost</th><th className="pb-1 text-right">Won</th><th className="pb-1 text-right">Discount lost / won</th></tr></thead>
                  <tbody className="divide-y divide-ms-line">
                    {v.products.map((p) => (
                      <tr key={p.product_id}>
                        <td className="py-1.5"><Link href={`/products/${p.product_id}`} className="hover:underline">{p.name}</Link>
                          <span className="block text-xs text-ms-muted">{money(p.lost_value)} lost</span></td>
                        <td className="py-1.5 text-right font-semibold text-ms-bad">{p.lost}</td>
                        <td className="py-1.5 text-right text-ms-ok">{p.won}</td>
                        <td className="py-1.5 text-right text-xs">{p.lost_disc ?? '—'}% / {p.won_disc ?? '—'}%</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              ) : <p className="text-sm text-ms-muted">Not enough lost quotes in the last 90 days to show a pattern.</p>}
            </Card>
          )}
          {v.bands && v.bands.length > 0 && (
            <Card title="By quote size" subtitle="Last 90 days: how often we win at each quote value">
              <ul className="space-y-2">
                {v.bands.map((b) => {
                  const n = b.won + b.lost; const rate = n ? Math.round((b.won / n) * 100) : 0;
                  return (
                    <li key={b.band} className="text-sm">
                      <div className="flex justify-between gap-2"><span>{b.band}</span><span className="text-ms-muted">won {b.won} of {n} · {rate}%</span></div>
                      <div className="mt-1 flex h-2 overflow-hidden rounded-full bg-ms-bad-soft"><div className="h-2 bg-ms-ok" style={{ width: `${rate}%` }} /></div>
                    </li>
                  );
                })}
              </ul>
            </Card>
          )}
        </div>
      )}
    </>
  );
}
