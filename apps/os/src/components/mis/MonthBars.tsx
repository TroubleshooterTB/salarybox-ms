'use client';

// A single-series column chart of ₹ per month. The latest month is drawn in the accent colour; hover (or focus) a
// column to read its value. A plain table of the same figures sits under the chart for screen readers.
import { useState } from 'react';
import { money, moneyShort } from '@/lib/sales';

export default function MonthBars({ data, height = 160, label = 'Bookings by month' }:
  { data: { month: string; amount: number }[]; height?: number; label?: string }) {
  const [hover, setHover] = useState<number | null>(null);
  const max = Math.max(1, ...data.map((d) => Number(d.amount)));
  const top = data.reduce((a, d) => Math.max(a, Number(d.amount)), 0);
  return (
    <figure aria-label={label}>
      <div className="relative" style={{ height }}>
        {/* recessive gridline at the top value */}
        <div className="absolute inset-x-0 top-0 border-t border-dashed border-ms-line" />
        <span className="absolute right-0 -top-4 text-[10px] text-ms-muted">{moneyShort(top)}</span>
        <div className="absolute inset-0 flex items-end gap-[2px]">
          {data.map((d, i) => {
            const h = Math.max(Number(d.amount) > 0 ? 2 : 0, (Number(d.amount) / max) * height);
            const last = i === data.length - 1;
            return (
              <button key={d.month} type="button" className="group relative flex h-full flex-1 items-end focus:outline-none"
                onMouseEnter={() => setHover(i)} onMouseLeave={() => setHover(null)} onFocus={() => setHover(i)} onBlur={() => setHover(null)}
                aria-label={`${d.month}: ${money(d.amount)}`}>
                <span className={`block w-full rounded-t-[4px] ${last ? 'bg-ms-accent' : 'bg-ms-muted'} ${hover === i ? 'opacity-100' : 'opacity-90'}`}
                  style={{ height: h }} />
                {hover === i && (
                  <span className="pointer-events-none absolute bottom-full left-1/2 z-10 mb-1 -translate-x-1/2 whitespace-nowrap rounded-ms border border-ms-line bg-ms-surface px-2 py-1 text-xs shadow">
                    <span className="text-ms-muted">{d.month}</span> <b>{money(d.amount)}</b>
                  </span>
                )}
              </button>
            );
          })}
        </div>
      </div>
      <div className="mt-1 flex gap-[2px] border-t border-ms-line pt-1 text-[10px] text-ms-muted">
        {data.map((d, i) => <span key={d.month} className="flex-1 text-center">{i % 2 === data.length % 2 || i === data.length - 1 ? d.month.slice(0, 3) : ''}</span>)}
      </div>
      <table className="sr-only"><caption>{label}</caption><tbody>
        {data.map((d) => <tr key={d.month}><th>{d.month}</th><td>{money(d.amount)}</td></tr>)}
      </tbody></table>
    </figure>
  );
}
