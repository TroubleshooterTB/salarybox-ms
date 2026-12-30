'use client';

// Tomorrow's plan: my follow-ups, booked visits and collaborator meetings for a day, in time order, with a route on
// Google Maps through every place that has an address. Sent to me at 7 pm the evening before.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Button, Card, EmptyState, Input, PageHeader } from '@ms/ui/components';
import { CalendarCheck, MapPin, Navigation } from 'lucide-react';
import { supabase } from '@/lib/supabase';

interface P { kind: string; at: string | null; title: string; sub: string | null; address: string | null; href: string }
const KIND: Record<string, { label: string; tone: 'accent' | 'ok' | 'neutral' | 'warn' }> = {
  followup: { label: 'Follow-up', tone: 'accent' }, visit: { label: 'Visit', tone: 'ok' }, collaborator: { label: 'Meet', tone: 'warn' },
};
const ymd = (d: Date) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;

export default function Tomorrow() {
  const [day, setDay] = useState(() => ymd(new Date(Date.now() + 864e5)));
  const [rows, setRows] = useState<P[] | null>(null);
  useEffect(() => { setRows(null); supabase.rpc('os_my_plan', { p_day: day }).then(({ data }) => setRows((data as P[]) || [])); }, [day]);
  const stops = (rows || []).filter((r) => r.address).map((r) => r.address!.trim());
  // Google Maps takes up to 9 stops between start and destination
  const route = stops.length ? `https://www.google.com/maps/dir/?api=1&travelmode=driving&destination=${encodeURIComponent(stops[stops.length - 1])}`
    + (stops.length > 1 ? `&waypoints=${encodeURIComponent(stops.slice(0, -1).slice(0, 9).join('|'))}` : '') : '';
  const label = new Date(day + 'T00:00').toLocaleDateString('en-IN', { weekday: 'long', day: 'numeric', month: 'short' });
  return (
    <>
      <PageHeader title="Tomorrow's plan" subtitle="Your calls, visits and meetings for the day, in time order, with the route on the map."
        actions={route ? <a href={route} target="_blank" rel="noreferrer"><Button variant="accent"><Navigation className="h-4 w-4" /> Route on Google Maps ({stops.length})</Button></a> : undefined} />
      <div className="mb-4 flex flex-wrap items-center gap-2">
        <Button size="sm" variant="ghost" onClick={() => setDay(ymd(new Date()))}>Today</Button>
        <Button size="sm" variant="ghost" onClick={() => setDay(ymd(new Date(Date.now() + 864e5)))}>Tomorrow</Button>
        <Input type="date" value={day} onChange={(e) => e.target.value && setDay(e.target.value)} className="max-w-[170px]" />
        <span className="text-sm font-semibold">{label}</span>
      </div>
      <Card>
        {rows === null ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? (
          <EmptyState icon={<CalendarCheck />} title="Nothing planned">No follow-ups, visits or meetings on this day.</EmptyState>
        ) : (
          <ol className="divide-y divide-ms-line/70">
            {rows.map((r, i) => (
              <li key={i} className="flex items-start gap-3 py-3">
                <span className="w-16 shrink-0 pt-0.5 text-sm font-bold tabular-nums">{r.at ? new Date(r.at).toLocaleTimeString('en-IN', { hour: 'numeric', minute: '2-digit' }) : 'Any time'}</span>
                <div className="min-w-0 flex-1">
                  <div className="flex flex-wrap items-center gap-2"><Badge tone={KIND[r.kind]?.tone || 'neutral'}>{KIND[r.kind]?.label || r.kind}</Badge>
                    <Link href={r.href} className="text-sm font-semibold hover:underline">{r.title}</Link></div>
                  {r.sub && <div className="text-xs text-ms-muted">{r.sub}</div>}
                  {r.address && <a href={`https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(r.address)}`} target="_blank" rel="noreferrer" className="mt-0.5 inline-flex items-center gap-1 text-xs text-ms-accent hover:underline"><MapPin className="h-3 w-3" />{r.address}</a>}
                </div>
              </li>
            ))}
          </ol>
        )}
      </Card>
      {rows && rows.length > 0 && stops.length < rows.length && <p className="mt-2 text-xs text-ms-muted">{rows.length - stops.length} item{rows.length - stops.length === 1 ? ' has' : 's have'} no address, so {rows.length - stops.length === 1 ? 'it is' : 'they are'} not on the route.</p>}
    </>
  );
}
