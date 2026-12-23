'use client';

// A row of small product photos under an order or quote in lists: what the customer bought, at a glance.
import ProductPhoto from '@/components/products/ProductPhoto';

export interface StripLine { description: string | null; image_path: string | null; product: { name: string; image_path: string | null } | null }

export const lineName = (l: Pick<StripLine, 'description' | 'product'>) =>
  (l.description || l.product?.name || '').split('\n')[0].replace(/^\[[^\]]*\]\s*/, '').trim();

export default function ProductStrip({ lines, max = 5 }: { lines?: StripLine[]; max?: number }) {
  lines = lines?.filter((l) => !/delivery|installation charge|transport|freight|deduction|discount/i.test(lineName(l)));
  if (!lines?.length) return null;
  const more = lines.length - max;
  return (
    <div className="mt-1.5 flex items-center gap-1">
      {lines.slice(0, max).map((l, i) => (
        <span key={i} title={lineName(l)}><ProductPhoto own={l.image_path} catalogue={l.product?.image_path} name={lineName(l)} size="xs" rounded="rounded-md" /></span>
      ))}
      {more > 0 && <span className="ml-0.5 text-[11px] font-semibold text-ms-muted">+{more}</span>}
    </div>
  );
}

// The same lines as a list: a photo beside each name (order pages outside Sales).
export function ProductList({ lines }: { lines?: StripLine[] }) {
  lines = lines?.filter((l) => !/delivery|installation charge|transport|freight|deduction|discount/i.test(lineName(l)));
  if (!lines?.length) return null;
  return (
    <ul className="grid gap-2 sm:grid-cols-2">
      {lines.map((l, i) => (
        <li key={i} className="flex items-center gap-3">
          <ProductPhoto own={l.image_path} catalogue={l.product?.image_path} name={lineName(l)} size="sm" />
          <span className="min-w-0 text-sm font-medium leading-snug text-ms-ink">{lineName(l)}</span>
        </li>
      ))}
    </ul>
  );
}
