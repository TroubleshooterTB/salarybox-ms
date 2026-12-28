'use client';

// The questions Costing could not answer itself, printed as a clean A4 sheet (Save as PDF): one list for the designer
// (?to=designer) and one for the client (?to=client). Always in English. Each says what we will price on until answered.
import { useParams, useSearchParams } from 'next/navigation';
import { Suspense, useEffect, useState } from 'react';
import { Button } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import type { ProjectView } from '@/lib/costingProjects';

const PRI = [['high', 'High priority: these change the price most'], ['medium', 'Medium priority'], ['low', 'Low priority: small confirmations']] as const;

export default function QuestionsPrintPage() {
  return <Suspense fallback={null}><QuestionsPrint /></Suspense>;
}

function QuestionsPrint() {
  const { id } = useParams<{ id: string }>();
  const to = useSearchParams().get('to') === 'client' ? 'client' : 'designer';
  const [p, setP] = useState<ProjectView | null>(null);
  const [error, setError] = useState('');
  const [all, setAll] = useState(false);
  useEffect(() => { supabase.rpc('os_cproj_view', { p_project: id }).then(({ data, error: e }) => (e ? setError(e.message) : setP(data as ProjectView))); }, [id]);
  if (error) return <p className="text-sm">{error}</p>;
  if (!p) return <p className="text-sm text-ms-muted">Loading…</p>;
  const qs = p.questions.filter((q) => q.route === to && (q.status === 'open' || (all && q.status === 'answered')));
  let n = 0;
  return (
    <div className="qprint">
      <style>{`
        @page { size: A4; margin: 14mm; }
        @media print { .no-print { display: none !important; } body { background: white; } }
        .qprint { color: #111; font-size: 11.5px; }
        .sheet { max-width: 182mm; margin: 0 auto; background: white; }
        @media screen { .sheet { padding: 14mm; box-shadow: 0 1px 6px rgba(0,0,0,.12); } }
        .q { break-inside: avoid; }
      `}</style>
      <div className="no-print mb-4 flex flex-wrap items-center justify-between gap-3">
        <div className="flex flex-wrap items-center gap-3 text-sm">
          {(['designer', 'client'] as const).map((k) => (
            <a key={k} href={`?to=${k}`} className={`rounded-full border px-3 py-1 font-semibold ${to === k ? 'border-black bg-black text-white' : 'border-neutral-300'}`}>For the {k} ({p.questions.filter((q) => q.route === k && q.status === 'open').length})</a>
          ))}
          <label className="flex items-center gap-2"><input type="checkbox" checked={all} onChange={(e) => setAll(e.target.checked)} />Include answered questions</label>
        </div>
        <Button variant="accent" onClick={() => window.print()}>Print / Save PDF</Button>
      </div>
      <div className="sheet">
        <div className="border-b-2 border-black pb-3">
          <div className="text-[10px] font-bold uppercase tracking-[0.2em] text-neutral-500">Minimal Stroke Studio Pvt. Ltd.</div>
          <h1 className="mt-1 text-xl font-bold">Questions for the {to}</h1>
          <div className="mt-1 text-[12px]">{p.name}{p.revision ? ` · ${p.revision}` : ''} · our ref. {p.number} · {new Date().toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' })}</div>
          {(p.client || p.designer) && <div className="text-[12px] text-neutral-600">{[p.client && `Client: ${p.client}`, p.designer && `Designer: ${p.designer}`].filter(Boolean).join(' · ')}</div>}
        </div>
        <p className="my-3 text-[12px]">{to === 'client' ? 'Thank you for the details shared so far. ' : ''}To price every item correctly we need the points below confirmed. <b>Where we state an assumption, we will price on it unless you advise otherwise.</b></p>
        {qs.length === 0 && <p>No open questions for the {to}.</p>}
        {PRI.map(([k, label]) => {
          const list = qs.filter((q) => q.priority === k);
          if (!list.length) return null;
          return (
            <section key={k} className="mb-4">
              <h2 className="mb-2 border-b border-neutral-300 pb-1 text-[12px] font-bold uppercase tracking-wider">{label} ({list.length})</h2>
              {list.map((q) => {
                n += 1;
                return (
                  <div key={q.id} className="q mb-2.5 grid grid-cols-[22px_1fr] gap-1">
                    <div className="font-bold">{n}.</div>
                    <div>
                      <div><b>{q.item_codes || 'All'}</b> — {q.question}</div>
                      {q.why && <div className="text-neutral-600">Why it matters: {q.why}</div>}
                      {q.assumption && <div className="mt-0.5">We will price on: <i>{q.assumption}</i></div>}
                      {q.status === 'answered' && q.answer && <div className="mt-0.5 text-green-800">Answered: {q.answer}</div>}
                      <div className="mt-1 h-5 border-b border-dotted border-neutral-400 text-[10px] text-neutral-400">Your answer</div>
                    </div>
                  </div>
                );
              })}
            </section>
          );
        })}
        <div className="mt-6 border-t border-neutral-300 pt-2 text-[10px] text-neutral-500">Please reply against each number. Prices are worked out from the drawings and specification in {p.revision || 'the revision received'}; any later change may change the price.</div>
      </div>
    </div>
  );
}
