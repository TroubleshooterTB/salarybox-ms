'use client';

// Assignment rules: which salesperson gets a new enquiry. Checked top to bottom; the first rule that matches wins.
// Before any rule: the same customer with an open lead → that lead; an earlier customer → their last owner.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { rpcError, useSalesSettings } from '@/lib/sales';
import { MODE, type Channel, type Rule } from '@/lib/inbox';

interface Person { id: string; full_name: string }
type Draft = Omit<Rule, 'id' | 'assigned_count' | 'user_names' | 'cities' | 'pincode_prefixes' | 'keywords'> & {
  id: string | null; cities: string; pincode_prefixes: string; keywords: string;
};

const blank = (sort: number): Draft => ({
  id: null, name: '', sort, is_active: true, channel_codes: [], source_codes: [], brand_ids: [], segment_codes: [],
  cities: '', pincode_prefixes: '', keywords: '', set_segment: null, set_brand: null, mode: 'round_robin', user_ids: [], note: null,
});

export default function RulesPage() {
  const access = useWorkspaceAccess();
  const canEdit = access.can('sales.inbox', 'edit');
  const settings = useSalesSettings();
  const [rules, setRules] = useState<Rule[] | null>(null);
  const [channels, setChannels] = useState<Channel[]>([]);
  const [people, setPeople] = useState<Person[]>([]);
  const [auto, setAuto] = useState<boolean | null>(null);
  const [draft, setDraft] = useState<Draft | null>(null);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const [r, c, p, s] = await Promise.all([
      supabase.from('lead_assignment_rule_list').select('*').order('sort').order('name'),
      supabase.from('inbox_channels').select('code, name, kind, sort').order('sort'),
      supabase.rpc('os_sales_people', { p_module: 'sales.leads' }),
      supabase.from('os_settings').select('value').eq('key', 'inbox.auto_assign').maybeSingle(),
    ]);
    if (r.error) setMsg({ tone: 'bad', text: rpcError(r.error) });
    setRules((r.data as Rule[]) || []);
    setChannels((c.data as Channel[]) || []);
    setPeople((p.data as Person[]) || []);
    setAuto(s.data ? s.data.value !== false : true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const list = (xs: string[], f: (x: string) => string = (x) => x) => xs.map(f).join(', ');
  const brandName = (id: string) => settings.brands.find((b) => b.id === id)?.name || '?';
  const chanName = (c: string) => channels.find((x) => x.code === c)?.name || c;

  const edit = ({ user_names: _n, assigned_count: _c, ...r }: Rule) => setDraft({ ...r, cities: r.cities.join(', '), pincode_prefixes: r.pincode_prefixes.join(', '), keywords: r.keywords.join(', ') });
  const save = async () => {
    if (!draft) return;
    setBusy(true); setMsg(null);
    const { id, ...p } = draft;
    const { error } = await supabase.rpc('os_inbox_rule_save', { p_id: id, p });
    setBusy(false);
    if (error) return setMsg({ tone: 'bad', text: rpcError(error) });
    setDraft(null); setMsg({ tone: 'ok', text: 'Rule saved. New enquiries use it straight away.' }); load();
  };
  const remove = async (r: Rule) => {
    if (!confirm(`Delete the rule “${r.name}”?`)) return;
    const { error } = await supabase.rpc('os_inbox_rule_delete', { p_id: r.id });
    if (error) return setMsg({ tone: 'bad', text: rpcError(error) });
    load();
  };
  const toggle = async (r: Rule, on: boolean) => {
    const { user_names: _n, ...rest } = r;
    const { error } = await supabase.rpc('os_inbox_rule_save', { p_id: r.id, p: { ...rest, is_active: on } });
    if (error) return setMsg({ tone: 'bad', text: rpcError(error) });
    load();
  };

  return (
    <>
      <PageHeader title="Assignment rules"
        subtitle="Who gets a new enquiry. Rules are checked from the top; the first one that matches gives the lead an owner."
        actions={<div className="flex gap-2">
          <Link href="/sales/inbox"><Button variant="ghost" size="sm">← Inbox</Button></Link>
          {canEdit && <Button variant="accent" size="sm" onClick={() => setDraft(blank(((rules?.at(-1)?.sort) || 0) + 10))}>Add rule</Button>}
        </div>} />
      {auto === false && <div className="mb-4"><Notice tone="warn">Automatic assignment is switched off in Studio → Inbox channels. Every enquiry waits for review.</Notice></div>}
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}

      <Card className="mb-4">
        <ol className="list-decimal space-y-1 pl-5 text-sm text-ms-muted">
          <li>Same mobile or email with an open lead → added to that lead; its owner is told.</li>
          <li>A past customer → their last salesperson (if still active).</li>
          <li>The rules below, from the top.</li>
          <li>Nothing matched, or no phone or email → waits in the inbox for the Sales Head.</li>
        </ol>
      </Card>

      {draft && canEdit && (
        <Card title={draft.id ? 'Edit rule' : 'New rule'} className="mb-4">
          <div className="grid gap-3 sm:grid-cols-3">
            <Field label="Name *"><Input value={draft.name} onChange={(e) => setDraft({ ...draft, name: e.target.value })} placeholder="e.g. Pune swings" /></Field>
            <Field label="Order" hint="Lower runs first"><Input value={String(draft.sort)} onChange={(e) => setDraft({ ...draft, sort: Number(e.target.value.replace(/\D/g, '')) || 0 })} inputMode="numeric" /></Field>
            <Field label="How to share">
              <Select value={draft.mode} onChange={(e) => setDraft({ ...draft, mode: e.target.value as Rule['mode'] })}>
                {Object.entries(MODE).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
              </Select>
            </Field>
          </div>
          <p className="mb-2 mt-4 text-xs font-semibold uppercase tracking-wider text-ms-muted">When (leave a group empty for “any”)</p>
          <div className="grid gap-4 sm:grid-cols-2">
            <Checks label="Channel" all={channels.map((c) => [c.code, c.name])} value={draft.channel_codes} onChange={(v) => setDraft({ ...draft, channel_codes: v })} />
            <Checks label="Source" all={settings.sources.map((s) => [s.code, s.name])} value={draft.source_codes} onChange={(v) => setDraft({ ...draft, source_codes: v })} />
            <Checks label="Brand" all={settings.brands.map((b) => [b.id, b.name])} value={draft.brand_ids} onChange={(v) => setDraft({ ...draft, brand_ids: v })} />
            <Checks label="Segment" all={settings.segments.map((s) => [s.code, s.name])} value={draft.segment_codes} onChange={(v) => setDraft({ ...draft, segment_codes: v })} />
          </div>
          <div className="mt-3 grid gap-3 sm:grid-cols-3">
            <Field label="Cities" hint="Comma separated. City or pincode must match"><Input value={draft.cities} onChange={(e) => setDraft({ ...draft, cities: e.target.value })} placeholder="Pune, Pimpri" /></Field>
            <Field label="Pincodes starting with" hint="e.g. 411, 412"><Input value={draft.pincode_prefixes} onChange={(e) => setDraft({ ...draft, pincode_prefixes: e.target.value })} /></Field>
            <Field label="Words in the message" hint="Any one of them, e.g. swing, jhula"><Input value={draft.keywords} onChange={(e) => setDraft({ ...draft, keywords: e.target.value })} /></Field>
          </div>
          <p className="mb-2 mt-4 text-xs font-semibold uppercase tracking-wider text-ms-muted">Then</p>
          <div className="grid gap-4 sm:grid-cols-[2fr_1fr_1fr]">
            <Checks label="Give it to *" all={people.map((p) => [p.id, p.full_name])} value={draft.user_ids} onChange={(v) => setDraft({ ...draft, user_ids: v })} />
            <Field label="Set segment if unknown">
              <Select value={draft.set_segment || ''} onChange={(e) => setDraft({ ...draft, set_segment: e.target.value || null })}>
                <option value="">—</option>
                {settings.segments.map((s) => <option key={s.code} value={s.code}>{s.name}</option>)}
              </Select>
            </Field>
            <Field label="Set brand if unknown">
              <Select value={draft.set_brand || ''} onChange={(e) => setDraft({ ...draft, set_brand: e.target.value || null })}>
                <option value="">—</option>
                {settings.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
              </Select>
            </Field>
          </div>
          <div className="mt-3"><Field label="Note"><Input value={draft.note || ''} onChange={(e) => setDraft({ ...draft, note: e.target.value })} /></Field></div>
          <div className="mt-4 flex gap-2">
            <Button variant="accent" disabled={busy} onClick={save}>{busy ? 'Saving…' : 'Save rule'}</Button>
            <Button variant="ghost" onClick={() => setDraft(null)}>Cancel</Button>
          </div>
        </Card>
      )}

      {!rules ? <p className="text-sm text-ms-muted">Loading…</p> : rules.length === 0 ? (
        <Notice>No rules yet, so every new customer waits for review. Add one, e.g. “Swings → Urban Jula team, take turns”.</Notice>
      ) : (
        <div className="space-y-3">
          {rules.map((r) => {
            const when = [
              r.channel_codes.length && `channel ${list(r.channel_codes, chanName)}`,
              r.source_codes.length && `source ${list(r.source_codes, settings.sourceName)}`,
              r.brand_ids.length && `brand ${list(r.brand_ids, brandName)}`,
              r.segment_codes.length && `segment ${list(r.segment_codes, settings.segmentName)}`,
              (r.cities.length || r.pincode_prefixes.length) && `area ${[...r.cities, ...r.pincode_prefixes.map((x) => x + '…')].join(', ')}`,
              r.keywords.length && `mentions ${list(r.keywords)}`,
            ].filter(Boolean);
            return (
              <Card key={r.id}>
                <div className="flex flex-wrap items-start justify-between gap-3">
                  <div className="min-w-0">
                    <div className="flex items-center gap-2">
                      <span className="text-xs text-ms-muted">#{r.sort}</span>
                      <span className="font-bold">{r.name}</span>
                      {!r.is_active && <Badge>Off</Badge>}
                    </div>
                    <p className="mt-1 text-sm">When {when.length ? when.join(' and ') : 'any enquiry'}</p>
                    <p className="text-sm">→ {r.user_names.join(', ') || 'Nobody'} <span className="text-ms-muted">({MODE[r.mode].toLowerCase()})</span>
                      {r.set_segment ? ` · segment ${settings.segmentName(r.set_segment)}` : ''}{r.set_brand ? ` · brand ${brandName(r.set_brand)}` : ''}</p>
                    <p className="mt-1 text-xs text-ms-muted">{r.assigned_count} leads given so far{r.note ? ` · ${r.note}` : ''}</p>
                  </div>
                  {canEdit && (
                    <div className="flex items-center gap-2">
                      <Toggle checked={r.is_active} onChange={(v) => toggle(r, v)} label="Rule on" />
                      <Button size="sm" variant="ghost" onClick={() => edit(r)}>Edit</Button>
                      <Button size="sm" variant="ghost" onClick={() => remove(r)}>Delete</Button>
                    </div>
                  )}
                </div>
              </Card>
            );
          })}
        </div>
      )}
      {!canEdit && <div className="mt-4"><Notice>Only the Sales Head and above can change rules.</Notice></div>}
    </>
  );
}

function Checks({ label, all, value, onChange }: { label: string; all: [string, string][]; value: string[]; onChange: (v: string[]) => void }) {
  return (
    <div>
      <div className="mb-1 text-xs font-semibold text-ms-muted">{label}</div>
      <div className="flex flex-wrap gap-1">
        {all.map(([k, l]) => {
          const on = value.includes(k);
          return (
            <button key={k} type="button" onClick={() => onChange(on ? value.filter((x) => x !== k) : [...value, k])}
              className={`rounded-ms border px-2 py-1 text-xs ${on ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>{l}</button>
          );
        })}
      </div>
    </div>
  );
}
