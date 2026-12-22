'use client';

// Insurance: factory fire, stock, transit, staff accident, machinery. Renewal reminders 30, 15 and 7 days before,
// an alert when stock is worth more than the stock policy covers, and claims from first report to settlement.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { inr } from '@/lib/hr';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { CLAIM, POLICY_KIND, dueText, openStored, uploadOfficeFile } from '@/lib/office';

const fullDate = (d: string) => new Date(d + 'T00:00:00').toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' });

interface Policy { id: string; kind: string; insurer: string; policy_no: string; covers: string | null; sum_insured: number; premium: number | null; starts_on: string; ends_on: string; agent: string | null; file_path: string | null; owner_name: string | null; days_left: number; running: boolean; open_claims: number }
interface Claim { id: string; policy_id: string; insurer: string; policy_no: string; policy_kind: string; incident_on: string; what: string; loss_amount: number; status: string; claim_no: string | null; settled_amount: number | null; note: string | null; order_number: string | null; updated_at: string }

export default function InsurancePage() {
  const canEdit = useWorkspaceAccess().can('office', 'edit');
  const [pols, setPols] = useState<Policy[]>([]);
  const [claims, setClaims] = useState<Claim[]>([]);
  const [cover, setCover] = useState<{ stock_value: number; sum_insured: number } | null>(null);
  const [pf, setPf] = useState<Record<string, string> | null>(null);
  const [file, setFile] = useState<File | null>(null);
  const [cf, setCf] = useState<Record<string, string> | null>(null);
  const [upd, setUpd] = useState<Record<string, string>>({});
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const [p, c, s] = await Promise.all([
      supabase.from('insurance_policy_list').select('*').order('ends_on'),
      supabase.from('insurance_claim_list').select('*').order('incident_on', { ascending: false }),
      supabase.rpc('os_stock_cover'),
    ]);
    setPols((p.data as Policy[]) || []); setClaims((c.data as Claim[]) || []); setCover(s.data as { stock_value: number; sum_insured: number });
  }, []);
  useEffect(() => { load(); }, [load]);
  const run = async (fn: () => PromiseLike<{ error: { message?: string } | null }>, ok: string, after?: () => void) => {
    setMsg(null); const { error } = await fn();
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok }); after?.(); load(); }
  };
  const savePolicy = async () => {
    if (!pf) return;
    try {
      const path = file ? await uploadOfficeFile('insurance', file) : null;
      await run(() => supabase.rpc('os_policy_save', { p: { ...pf, file_path: path } }), 'Policy saved.', () => { setPf(null); setFile(null); });
    } catch (e) { setMsg({ tone: 'bad', text: rpcError(e as { message?: string }) }); }
  };
  const short = cover && cover.sum_insured > 0 && cover.stock_value > cover.sum_insured;

  return (
    <>
      <PageHeader title="Insurance" subtitle="Company policies with renewal reminders, a check that stock is fully covered, and claims from the first report to the money received." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-4 grid gap-3 sm:grid-cols-4">
        <Stat label="Running policies" value={String(pols.filter((p) => p.running).length)} />
        <Stat label="Stock value" value={inr(cover?.stock_value)} note="At average buying price" />
        <Stat label="Stock insured for" value={inr(cover?.sum_insured)} note={short ? 'Less than the stock value' : cover?.sum_insured ? 'Covers the stock' : 'No stock policy running'} />
        <Stat label="Open claims" value={String(claims.filter((c) => !['settled', 'rejected', 'withdrawn'].includes(c.status)).length)} />
      </div>
      {short && <div className="mb-3"><Notice tone="bad">Stock is worth {inr(cover!.stock_value - cover!.sum_insured)} more than the stock policy covers. Ask the insurer to raise the sum insured.</Notice></div>}

      <Card title="Policies" actions={canEdit && <Button size="sm" variant="ghost" onClick={() => { setPf(pf ? null : { kind: 'fire' }); setFile(null); }}>{pf ? 'Close' : 'Add policy'}</Button>}>
        {pf && (
          <div className="mb-3 grid items-end gap-2 rounded-ms border border-ms-line p-3 sm:grid-cols-4">
            <Field label="Kind"><Select value={pf.kind} onChange={(e) => setPf({ ...pf, kind: e.target.value })}>{Object.entries(POLICY_KIND).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</Select></Field>
            <Field label="Insurer"><Input value={pf.insurer || ''} placeholder="New India Assurance" onChange={(e) => setPf({ ...pf, insurer: e.target.value })} /></Field>
            <Field label="Policy number"><Input value={pf.policy_no || ''} onChange={(e) => setPf({ ...pf, policy_no: e.target.value })} /></Field>
            <Field label="Sum insured (₹)"><Input type="number" value={pf.sum_insured || ''} onChange={(e) => setPf({ ...pf, sum_insured: e.target.value })} /></Field>
            <Field label="Premium (₹)"><Input type="number" value={pf.premium || ''} onChange={(e) => setPf({ ...pf, premium: e.target.value })} /></Field>
            <Field label="From"><Input type="date" value={pf.starts_on || ''} onChange={(e) => setPf({ ...pf, starts_on: e.target.value })} /></Field>
            <Field label="To"><Input type="date" value={pf.ends_on || ''} onChange={(e) => setPf({ ...pf, ends_on: e.target.value })} /></Field>
            <Field label="Agent"><Input value={pf.agent || ''} onChange={(e) => setPf({ ...pf, agent: e.target.value })} /></Field>
            <div className="sm:col-span-2"><Field label="What it covers"><Input value={pf.covers || ''} placeholder="Factory building, machinery and stock at Chakan" onChange={(e) => setPf({ ...pf, covers: e.target.value })} /></Field></div>
            <Field label="Policy file"><Input type="file" accept="image/*,application/pdf" onChange={(e) => setFile(e.target.files?.[0] || null)} /></Field>
            <Button onClick={savePolicy}>Save</Button>
          </div>
        )}
        {pols.length === 0 && <p className="text-sm text-ms-muted">No policies recorded.</p>}
        <div className="divide-y divide-ms-line">
          {pols.map((p) => (
            <div key={p.id} className="flex flex-wrap items-center gap-2 py-2.5">
              <div className="min-w-0 flex-1">
                <div className="text-sm font-semibold">{POLICY_KIND[p.kind]} · {p.insurer} <span className="font-normal text-ms-muted">{p.policy_no}</span></div>
                <div className="text-xs text-ms-muted">{inr(p.sum_insured)} insured{p.premium ? ` · premium ${inr(p.premium)}` : ''} · {fullDate(p.starts_on)} to {fullDate(p.ends_on)}{p.covers ? ` · ${p.covers}` : ''}</div>
              </div>
              {p.open_claims > 0 && <Badge tone="warn">{p.open_claims} open claim{p.open_claims === 1 ? '' : 's'}</Badge>}
              <Badge tone={!p.running ? 'neutral' : p.days_left <= 30 ? 'warn' : 'ok'}>{!p.running ? (p.days_left < 0 ? 'Ended' : 'Not started') : p.days_left <= 30 ? `Renew ${dueText(p.days_left)}` : 'Running'}</Badge>
              {p.file_path && <Button size="sm" variant="ghost" onClick={() => openStored(p.file_path!)}>Open</Button>}
              {canEdit && <Button size="sm" variant="ghost" onClick={() => setPf(Object.fromEntries(Object.entries(p).filter(([, v]) => v != null && typeof v !== 'object').map(([k, v]) => [k, String(v)])))}>Change</Button>}
            </div>
          ))}
        </div>
      </Card>

      <div className="mt-4">
        <Card title="Claims" actions={canEdit && pols.length > 0 && <Button size="sm" variant="ghost" onClick={() => setCf(cf ? null : { policy_id: pols.find((p) => p.running)?.id || pols[0].id, incident_on: new Date().toISOString().slice(0, 10) })}>{cf ? 'Close' : 'New claim'}</Button>}>
          {cf && (
            <div className="mb-3 grid items-end gap-2 rounded-ms border border-ms-line p-3 sm:grid-cols-5">
              <Field label="Policy"><Select value={cf.policy_id} onChange={(e) => setCf({ ...cf, policy_id: e.target.value })}>{pols.map((p) => <option key={p.id} value={p.id}>{POLICY_KIND[p.kind]} · {p.policy_no}</option>)}</Select></Field>
              <Field label="When it happened"><Input type="date" value={cf.incident_on} onChange={(e) => setCf({ ...cf, incident_on: e.target.value })} /></Field>
              <div className="sm:col-span-2"><Field label="What happened"><Input value={cf.what || ''} placeholder="Two swing frames dented in transit to Goa" onChange={(e) => setCf({ ...cf, what: e.target.value })} /></Field></div>
              <Field label="Loss (₹)"><Input type="number" value={cf.loss_amount || ''} onChange={(e) => setCf({ ...cf, loss_amount: e.target.value })} /></Field>
              <Button onClick={() => run(() => supabase.rpc('os_claim_save', { p: cf }), 'Claim recorded.', () => setCf(null))}>Record</Button>
            </div>
          )}
          {claims.length === 0 && <p className="text-sm text-ms-muted">No claims.</p>}
          <div className="divide-y divide-ms-line">
            {claims.map((c) => {
              const st = CLAIM[c.status]; const u = upd[c.id] || '';
              return (
                <div key={c.id} className="flex flex-wrap items-center gap-2 py-2.5">
                  <div className="min-w-0 flex-1">
                    <div className="text-sm font-semibold">{c.what}</div>
                    <div className="text-xs text-ms-muted">{shortDate(c.incident_on)} · {POLICY_KIND[c.policy_kind]} {c.policy_no} · loss {inr(c.loss_amount)}{c.claim_no ? ` · claim ${c.claim_no}` : ''}{c.settled_amount != null ? ` · received ${inr(c.settled_amount)}` : ''}</div>
                  </div>
                  <Badge tone={st.tone}>{st.label}</Badge>
                  {canEdit && !['settled', 'rejected', 'withdrawn'].includes(c.status) && (
                    <>
                      <div className="w-44"><Select value="" onChange={(e) => {
                        const s = e.target.value; if (!s) return;
                        const amt = s === 'settled' ? window.prompt('Amount the insurer paid (₹)') : null;
                        if (s === 'settled' && !amt) return;
                        run(() => supabase.rpc('os_claim_save', { p: { id: c.id, status: s, settled_amount: amt, claim_no: u || null } }), 'Claim updated.');
                      }}>
                        <option value="">Move to…</option>
                        {Object.entries(CLAIM).filter(([k]) => k !== c.status && k !== 'intimated').map(([k, v]) => <option key={k} value={k}>{v.label}</option>)}
                      </Select></div>
                      {!c.claim_no && <div className="w-40"><Input value={u} placeholder="Claim no." onChange={(e) => setUpd({ ...upd, [c.id]: e.target.value })} /></div>}
                    </>
                  )}
                </div>
              );
            })}
          </div>
        </Card>
      </div>
    </>
  );
}
