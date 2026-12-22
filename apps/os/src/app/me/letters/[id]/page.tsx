'use client';

// Printed HR letter on the company letterhead (A4). Open to the person it is for and to HR.
import { useParams } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { LETTER } from '@/lib/hr';

interface Letter { id: string; kind: string; number: string | null; body: string | null; status: string; issued_at: string | null; person: string; employee_id: string | null; issued_by_name: string | null; issued_by_title: string | null }
interface Head { legal_name?: string; address?: string; gstin?: string; phone?: string; email?: string; cin?: string }

export default function LetterPrint() {
  const { id } = useParams<{ id: string }>();
  const [l, setL] = useState<Letter | null>(null);
  const [h, setH] = useState<Head>({});
  const [err, setErr] = useState('');
  useEffect(() => {
    (async () => {
      const [a, b] = await Promise.all([supabase.from('hr_letter_list').select('*').eq('id', id).maybeSingle(), supabase.rpc('os_hr_letterhead', {})]);
      if (!a.data) { setErr('This letter does not exist or is not yours.'); return; }
      setL(a.data as Letter); setH((b.data as Head) || {});
    })();
  }, [id]);
  if (err) return <p className="text-sm">{err}</p>;
  if (!l) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (l.status !== 'issued') return <p className="text-sm">This letter is not issued yet.</p>;
  const date = l.issued_at ? new Date(l.issued_at).toLocaleDateString('en-IN', { day: '2-digit', month: 'long', year: 'numeric' }) : '';
  return (
    <div className="letter-print">
      <style>{`
        @page { size: A4; margin: 18mm; }
        @media print { .no-print { display: none !important; } body { background: white; } aside, header { display: none !important; } }
        .letter-print { color: #111; background: white; font-size: 12.5px; line-height: 1.65; }
        .sheet { max-width: 174mm; margin: 0 auto; background: white; min-height: 240mm; display: flex; flex-direction: column; }
        @media screen { .sheet { padding: 18mm; box-shadow: 0 1px 6px rgba(0,0,0,.12); } }
      `}</style>
      <div className="no-print mb-4 flex items-center justify-between gap-3">
        <p className="text-sm text-ms-muted">Print or save as PDF. The letter number lets anyone check it with HR.</p>
        <Button variant="accent" onClick={() => window.print()}>Print / Save PDF</Button>
      </div>
      <div className="sheet">
        <div className="border-b-2 border-black pb-3">
          <p className="text-lg font-extrabold tracking-wide">{h.legal_name || 'Minimal Stroke Studio Pvt. Ltd.'}</p>
          <p className="text-[11px] text-neutral-600">{[h.address, h.gstin && `GSTIN ${h.gstin}`, h.cin && `CIN ${h.cin}`].filter(Boolean).join(' · ')}</p>
          <p className="text-[11px] text-neutral-600">{[h.phone, h.email].filter(Boolean).join(' · ')}</p>
        </div>
        <div className="mt-6 flex justify-between text-[12px]"><span>Ref: {l.number}</span><span>Date: {date}</span></div>
        <p className="mt-8 text-center font-bold uppercase tracking-wider">{LETTER[l.kind] || 'Letter'}</p>
        {['salary_certificate', 'experience', 'employment', 'address_proof', 'relieving'].includes(l.kind) && <p className="mt-6">To whom it may concern,</p>}
        <p className="mt-4 whitespace-pre-line">{l.body}</p>
        <div className="mt-auto pt-16">
          <p>For {h.legal_name || 'Minimal Stroke Studio Pvt. Ltd.'}</p>
          <p className="mt-12 font-semibold">{l.issued_by_name}</p>
          <p className="text-neutral-600">{l.issued_by_title || 'Human Resources'}</p>
        </div>
      </div>
    </div>
  );
}
