'use client';

// A big tappable summary tile: an icon, a number, what it counts, one line of detail, and where it leads.
import Link from 'next/link';
import { ChevronRight } from 'lucide-react';

export type TileTone = 'bad' | 'warn' | 'ok' | 'accent' | 'neutral';

export default function LinkTile({ href, icon, label, sub, big, tone = 'neutral' }:
  { href: string; icon: React.ReactNode; label: string; sub?: string; big: React.ReactNode; tone?: TileTone }) {
  const t = tone === 'bad' ? 'bg-ms-bad-soft text-ms-bad' : tone === 'warn' ? 'bg-ms-warn-soft text-ms-warn' : tone === 'ok' ? 'bg-ms-ok-soft text-ms-ok'
    : tone === 'accent' ? 'bg-ms-accent-soft text-ms-accent' : 'bg-ms-surface-2 text-ms-muted';
  return (
    <Link href={href} className="flex min-w-0 items-center gap-3 rounded-ms border border-ms-line/70 bg-ms-surface p-4 shadow-ms transition hover:shadow-ms-lg">
      <span className={`flex h-11 w-11 shrink-0 items-center justify-center rounded-full [&>svg]:h-5 [&>svg]:w-5 ${t}`}>{icon}</span>
      <span className="min-w-0 flex-1">
        <span className="flex items-baseline gap-2"><span className="shrink-0 text-2xl font-extrabold text-ms-ink">{big}</span><span className="truncate text-sm font-bold text-ms-ink">{label}</span></span>
        {sub && <span className="block truncate text-xs text-ms-muted">{sub}</span>}
      </span>
      <ChevronRight className="h-4 w-4 shrink-0 text-ms-muted" />
    </Link>
  );
}
