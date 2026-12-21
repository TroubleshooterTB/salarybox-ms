'use client';

// New product development: ideas waiting for the Design Lead, then a board by stage gate.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Notice, PageHeader, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { ago, money } from '@/lib/sales';
import { NPD_STAGE, NPD_STAGES, NPD_STATUS, NPD_TONE, type NpdIdea } from '@/lib/production';

export default function NpdBoardPage() {
  const [rows, setRows] = useState<NpdIdea[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [closed, setClosed] = useState(false);

  const load = useCallback(async () => {
    const { data } = await supabase.from('npd_idea_list').select('*').order('updated_at', { ascending: false }).limit(300);
    setRows((data as NpdIdea[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const waiting = rows.filter((r) => r.status === 'submitted');
  const dev = rows.filter((r) => r.status === 'in_development');
  const done = rows.filter((r) => ['published', 'rejected', 'dropped'].includes(r.status));
  const signing = dev.filter((r) => r.stage === 'signoff' && r.my_signer_role);

  return (
    <>
      <PageHeader title="New products"
        subtitle="Anyone on staff submits an idea at Ideas. The Design Lead shortlists it, then it passes concept, drawing, prototype, costing and sign-off before it is published to the catalogue." />
      <div className="mb-5 grid grid-cols-2 gap-3 md:grid-cols-4">
        <Stat label="Waiting for review" value={waiting.length} />
        <Stat label="In development" value={dev.length} />
        <Stat label="Waiting for my sign-off" value={signing.length} />
        <Stat label="Published" value={rows.filter((r) => r.status === 'published').length} />
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : (
        <>
          {waiting.length > 0 && (
            <section className="mb-6">
              <h2 className="mb-2 text-sm font-bold">Waiting for review</h2>
              <ul className="grid gap-3 md:grid-cols-3">{waiting.map((r) => <IdeaCard key={r.id} r={r} />)}</ul>
            </section>
          )}
          <h2 className="mb-2 text-sm font-bold">In development</h2>
          {dev.length === 0 ? <Notice>No ideas in development.</Notice> : (
            <div className="grid gap-3 overflow-x-auto pb-2 md:grid-cols-6">
              {NPD_STAGES.map((s) => (
                <div key={s} className="min-w-[180px] rounded-ms bg-ms-surface-2 p-2">
                  <div className="mb-2 px-1 text-[11px] font-semibold uppercase tracking-wider text-ms-muted">{NPD_STAGE[s]} ({dev.filter((r) => r.stage === s).length})</div>
                  <ul className="space-y-2">{dev.filter((r) => r.stage === s).map((r) => <IdeaCard key={r.id} r={r} compact />)}</ul>
                </div>
              ))}
            </div>
          )}
          <button className="mt-6 text-sm font-semibold text-ms-muted hover:text-ms-ink" onClick={() => setClosed(!closed)}>
            {closed ? 'Hide' : 'Show'} published and closed ({done.length})
          </button>
          {closed && <ul className="mt-2 grid gap-3 md:grid-cols-3">{done.map((r) => <IdeaCard key={r.id} r={r} />)}</ul>}
        </>
      )}
    </>
  );
}

function IdeaCard({ r, compact }: { r: NpdIdea; compact?: boolean }) {
  return (
    <li>
      <Link href={`/design/npd/${r.id}`} className="block rounded-ms border border-ms-line bg-ms-surface p-3 transition hover:border-ms-ink">
        <div className="flex items-start justify-between gap-2">
          <div className="min-w-0 font-semibold leading-snug">{r.title}</div>
          {!compact && <Badge tone={NPD_TONE[r.status]}>{NPD_STATUS[r.status]}</Badge>}
        </div>
        <div className="mt-1 text-xs text-ms-muted">{[r.number, r.brand_code, r.target_mrp && money(r.target_mrp), r.proposed_by_name, ago(r.created_at)].filter(Boolean).join(' · ')}</div>
        {r.status === 'in_development' && (
          <div className="mt-2 text-xs">
            {r.gate_missing.length === 0 ? <span className="text-ms-ok">Ready to move on</span> : <span className="text-ms-warn">{r.gate_missing[0]}{r.gate_missing.length > 1 ? ` +${r.gate_missing.length - 1}` : ''}</span>}
            {r.stage === 'signoff' && r.my_signer_role && <div className="font-semibold">Your sign-off</div>}
          </div>
        )}
      </Link>
    </li>
  );
}
