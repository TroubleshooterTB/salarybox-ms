'use client';

// Failed pieces: the Factory Manager decides to rework them (a new job card), scrap them, or use them as they are.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { pcs, REWORK_STATUS, REWORK_TONE, type ReworkRequest } from '@/lib/floor';

type Centre = { id: string; name: string; mode: string };

export default function ReworkPage() {
  const [rows, setRows] = useState<ReworkRequest[]>([]);
  const [centres, setCentres] = useState<Centre[]>([]);
  const [tab, setTab] = useState<'open' | 'done'>('open');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [loaded, setLoaded] = useState(false);

  const load = useCallback(async () => {
    const q = supabase.from('rework_request_list').select('*').order('created_at', { ascending: false }).limit(100);
    const { data } = tab === 'open' ? await q.eq('status', 'to_approve') : await q.neq('status', 'to_approve');
    setRows((data as ReworkRequest[]) || []); setLoaded(true);
  }, [tab]);
  useEffect(() => { load(); }, [load]);
  useEffect(() => {
    supabase.from('work_centre_list').select('id, name, mode:default_mode').order('sort').then(({ data }) => setCentres(((data as Centre[]) || []).filter((c) => c.mode === 'in_house')));
  }, []);

  return (
    <>
      <PageHeader title="Failed pieces" subtitle="Pieces that failed a quality check. Decide: make them again, scrap them, or use them as they are." />
      <div className="mb-4 flex gap-1">
        <Button size="sm" variant={tab === 'open' ? 'primary' : 'ghost'} onClick={() => setTab('open')}>To decide</Button>
        <Button size="sm" variant={tab === 'done' ? 'primary' : 'ghost'} onClick={() => setTab('done')}>Decided</Button>
      </div>
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? (
        <Card><p className="text-sm text-ms-muted">{tab === 'open' ? 'Nothing waiting for a decision.' : 'No decisions yet.'}</p></Card>
      ) : (
        <div className="space-y-3">
          {rows.map((r) => <Row key={r.id} r={r} centres={centres} onDone={(t) => { setMsg({ tone: 'ok', text: t }); load(); }} onError={(t) => setMsg({ tone: 'bad', text: t })} />)}
        </div>
      )}
    </>
  );
}

function Row({ r, centres, onDone, onError }: { r: ReworkRequest; centres: Centre[]; onDone: (t: string) => void; onError: (t: string) => void }) {
  const [decision, setDecision] = useState<'rework' | 'scrap' | 'use_as_is'>('rework');
  const [centre, setCentre] = useState(r.work_centre_id);
  const [note, setNote] = useState('');
  const decide = async () => {
    const { error } = await supabase.rpc('os_rework_decide', { p_req: r.id, p: { decision, work_centre_id: centre, note } });
    if (error) onError(rpcError(error));
    else onDone(decision === 'rework' ? 'A rework job card has been made.' : decision === 'scrap' ? 'Marked as scrap.' : 'The pieces go on as they are.');
  };
  return (
    <Card>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="min-w-0">
          <div className="font-semibold">{pcs(r.qty)} piece(s) failed at {r.work_centre_name}</div>
          <div className="text-sm">{r.description}</div>
          <div className="text-sm text-ms-bad">{r.cause}</div>
          <div className="text-xs text-ms-muted">
            <Link href={`/production/cards/${r.job_card_id}`} className="underline">{r.card_number}</Link>
            {r.order_number ? ` · ${r.order_number}` : ''} · checked by {r.inspected_by_name || '—'} · {when(r.created_at)}
          </div>
        </div>
        <Badge tone={REWORK_TONE[r.status]}>{REWORK_STATUS[r.status]}</Badge>
      </div>
      {r.status === 'to_approve' && r.can_decide && (
        <div className="mt-3 space-y-3 border-t border-ms-line pt-3">
          <div className="flex flex-wrap gap-1">
            <Button size="sm" variant={decision === 'rework' ? 'primary' : 'ghost'} onClick={() => setDecision('rework')}>Make them again</Button>
            <Button size="sm" variant={decision === 'use_as_is' ? 'primary' : 'ghost'} onClick={() => setDecision('use_as_is')}>Use as they are</Button>
            <Button size="sm" variant={decision === 'scrap' ? 'accent' : 'ghost'} onClick={() => setDecision('scrap')}>Scrap</Button>
          </div>
          <div className="grid gap-3 sm:grid-cols-2">
            {decision === 'rework' && (
              <Field label="Where to fix them"><Select value={centre} onChange={(e) => setCentre(e.target.value)}>
                {centres.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</Select></Field>
            )}
            <Field label={decision === 'rework' ? 'Instructions (optional)' : 'Reason (needed)'}>
              <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder={decision === 'use_as_is' ? 'e.g. Mark is under the cushion, customer will not see it' : ''} /></Field>
          </div>
          <Button size="sm" disabled={decision !== 'rework' && !note.trim()} onClick={decide}>Confirm</Button>
        </div>
      )}
      {r.status !== 'to_approve' && (
        <div className="mt-2 text-xs text-ms-muted">
          {r.decided_by_name} · {r.decided_at ? when(r.decided_at) : ''}{r.decision_note ? ` · ${r.decision_note}` : ''}
          {r.rework_card_id && <> · <Link href={`/production/cards/${r.rework_card_id}`} className="underline">{r.rework_card_number}</Link></>}
        </div>
      )}
    </Card>
  );
}
