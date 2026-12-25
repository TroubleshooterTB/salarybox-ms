'use client';

// Closing guide on an enquiry: what this follow-up should get, what to say instead of "just checking on the status",
// the questions that move it to a decision, answers to common objections, and live reasons to decide now.

import { useEffect, useState } from 'react';
import { Badge, Card } from '@ms/ui/components';
import { Target } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { money } from '@/lib/sales';

interface Playbook {
  code: string; title: string; when_text: string; goal: string; opener: string; questions: string[];
  objections: { if: string; say: string }[]; avoid: string | null; next_steps: string[];
}
interface Guide {
  code: string; playbook: Playbook | null; also: { code: string; title: string }[]; fill: Record<string, string>;
  levers: {
    quote?: { number: string; state: string; amount: number; valid_until: string | null; days_left: number | null; max_discount: number | null };
    days_quiet?: number; festive?: { name: string; deliver_by: string }; offer?: { name: string; pct: number; ends_on: string };
    discount_room?: number; collaborator?: string; from_reconnect?: boolean;
  };
}

export const NEXT_STEPS: [string, string][] = [
  ['showroom_visit', 'Showroom visit booked'], ['site_visit', 'Site visit booked'], ['material_selection', 'Fabric / finish selection booked'],
  ['revised_quote', 'Revised quote to send'], ['architect_meeting', 'Meeting with the architect'], ['decision_date', 'Decision date agreed'],
  ['advance_date', 'Advance payment date agreed'], ['none', 'No next step agreed'],
];

const fillIn = (t: string, f: Record<string, string>) => t.replace(/\{(\w+)\}/g, (m, k) => f[k] ?? (k === 'delivery' ? 'the promised date' : m));
const day = (d: string) => new Date(d).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' });

export default function ClosingGuide({ leadId }: { leadId: string }) {
  const [g, setG] = useState<Guide | null>(null);
  const [all, setAll] = useState<Playbook[]>([]);
  const [pick, setPick] = useState('');
  const [open, setOpen] = useState(false);
  useEffect(() => {
    supabase.rpc('os_closing_guide', { p_lead: leadId }).then(({ data }) => setG((data as Guide) || null));
    supabase.rpc('os_closing_playbooks').then(({ data }) => setAll(((data as Playbook[]) || []).filter((p) => p)));
  }, [leadId]);
  if (!g) return null;
  const pb = (pick && all.find((p) => p.code === pick)) || g.playbook;
  if (!pb) return null;
  const f = g.fill;
  const lv = g.levers;
  const reasons: string[] = [];
  if (lv.quote?.days_left != null && lv.quote.days_left >= 0) reasons.push(`The quote's prices hold for ${lv.quote.days_left} more ${lv.quote.days_left === 1 ? 'day' : 'days'} (till ${day(lv.quote.valid_until!)}).`);
  if (lv.festive) reasons.push(`For delivery by ${lv.festive.name} (${day(lv.festive.deliver_by)}), the order must be confirmed soon.`);
  if (lv.offer) reasons.push(`Offer running: ${lv.offer.name}, ${lv.offer.pct}% till ${day(lv.offer.ends_on)}.`);
  if (lv.discount_room) reasons.push(`You can still give up to ${lv.discount_room}% more on your own, if it closes the order today.`);
  if (lv.collaborator) reasons.push(`${lv.collaborator} is on this enquiry: get them on your side.`);
  if (lv.days_quiet && lv.days_quiet >= 5) reasons.push(`No contact for ${lv.days_quiet} days: bring something new (photos, a sample, a new date).`);

  return (
    <Card title="Closing guide" icon={<Target />} subtitle={pb.when_text}
      actions={<button onClick={() => setOpen((o) => !o)} className="text-xs font-bold text-ms-accent hover:underline">{open ? 'Less' : 'Full script'}</button>}>
      <div className="space-y-3 text-sm">
        <div>
          <div className="text-xs font-bold uppercase tracking-wide text-ms-muted">Goal of this call</div>
          <p className="font-semibold text-ms-ink">{pb.goal}</p>
        </div>
        <div>
          <div className="text-xs font-bold uppercase tracking-wide text-ms-muted">Say this</div>
          <p className="rounded-ms bg-ms-surface-2 p-2 italic">&ldquo;{fillIn(pb.opener, f)}&rdquo;</p>
        </div>
        {reasons.length > 0 && (
          <div>
            <div className="text-xs font-bold uppercase tracking-wide text-ms-muted">Reasons to decide now</div>
            <ul className="list-disc space-y-0.5 pl-5">{reasons.map((r) => <li key={r}>{r}</li>)}</ul>
          </div>
        )}
        {open && (
          <>
            <div>
              <div className="text-xs font-bold uppercase tracking-wide text-ms-muted">Questions that move it forward</div>
              <ul className="list-disc space-y-0.5 pl-5">{pb.questions.map((q) => <li key={q}>{fillIn(q, f)}</li>)}</ul>
            </div>
            {pb.objections.length > 0 && (
              <div>
                <div className="text-xs font-bold uppercase tracking-wide text-ms-muted">If they say…</div>
                <ul className="space-y-1.5">
                  {pb.objections.map((o) => (
                    <li key={o.if}><span className="font-semibold">&ldquo;{o.if}&rdquo;</span><br /><span className="text-ms-muted">→ {fillIn(o.say, f)}</span></li>
                  ))}
                </ul>
              </div>
            )}
            {pb.avoid && <p className="rounded-ms border border-ms-warn/40 bg-ms-warn-soft p-2 text-xs"><b>Avoid:</b> {pb.avoid}</p>}
            {lv.quote && <p className="text-xs text-ms-muted">Latest quote {lv.quote.number}: {money(lv.quote.amount)}{lv.quote.max_discount ? `, ${lv.quote.max_discount}% discount given` : ''}.</p>}
          </>
        )}
        <div className="flex flex-wrap items-center gap-1.5 border-t border-ms-line pt-2">
          <span className="text-xs text-ms-muted">Other situations:</span>
          {[{ code: g.code, title: g.playbook?.title || '' }, ...g.also].filter((x, i, a) => x.title && a.findIndex((y) => y.code === x.code) === i).map((x) => (
            <button key={x.code} onClick={() => { setPick(x.code === g.code ? '' : x.code); setOpen(true); }}>
              <Badge tone={(pick || g.code) === x.code ? 'accent' : 'neutral'}>{x.title}</Badge>
            </button>
          ))}
        </div>
      </div>
    </Card>
  );
}
