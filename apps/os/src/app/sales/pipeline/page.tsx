'use client';

// Pipeline: board of open leads by stage (move with one tap) and a searchable list of every lead.

import Link from 'next/link';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import {
  type LeadRow, TEMP_TONE, inDays, isOverdue, money, moneyShort, rpcError, useSalesSettings, when, leadSubtitle } from '@/lib/sales';

const PAGE = 50;

export default function Pipeline() {
  const { session } = useStore();
  const me = session?.user?.id;
  const access = useWorkspaceAccess();
  const settings = useSalesSettings();
  const [view, setView] = useState<'board' | 'list'>('board');
  const [who, setWho] = useState<'mine' | 'all'>('mine');
  const [brand, setBrand] = useState('');
  const [segment, setSegment] = useState('');
  const [q, setQ] = useState('');
  const [debounced, setDebounced] = useState('');
  const [rows, setRows] = useState<LeadRow[]>([]);
  const [drag, setDrag] = useState('');
  const [over, setOver] = useState('');
  const [total, setTotal] = useState(0);
  const [page, setPage] = useState(0);
  const [stageFilter, setStageFilter] = useState('');
  const [showArchived, setShowArchived] = useState(false);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState<string | null>(null);

  // People with a team/branch/all scope start on "everyone I can see"
  useEffect(() => {
    const s = access.permissions.get('sales.leads:view');
    if (access.isSuperAdmin || (s && s !== 'own')) setWho('all');
  }, [access.permissions, access.isSuperAdmin]);
  useEffect(() => { const t = setTimeout(() => setDebounced(q.trim()), 300); return () => clearTimeout(t); }, [q]);
  useEffect(() => setPage(0), [view, who, brand, segment, debounced, stageFilter, showArchived]);

  const openStages = useMemo(() => settings.stages.filter((s) => !s.is_closed), [settings.stages]);

  const load = useCallback(async () => {
    setLoading(true);
    setError('');
    let query = supabase.from('sales_lead_list').select('*', { count: 'exact' }).is('deleted_at', null);
    if (who === 'mine' && me) query = query.eq('owner_id', me);
    if (brand) query = query.eq('brand_id', brand);
    if (segment) query = query.eq('segment_code', segment);
    if (debounced) {
      const t = debounced.replace(/[%,()]/g, ' ');
      query = query.or(`title.ilike.%${t}%,contact_name.ilike.%${t}%,city.ilike.%${t}%,product_interest.ilike.%${t}%`);
    }
    if (view === 'board') {
      const since = new Date(); since.setDate(since.getDate() - 30);
      query = query.eq('archived', false)
        .or(`stage_code.in.(${openStages.map((s) => s.code).join(',') || 'new'}),closed_at.gte.${since.toISOString()}`)
        .order('next_followup_at', { ascending: true, nullsFirst: false }).limit(600);
    } else {
      if (!showArchived) query = query.eq('archived', false);
      if (stageFilter) query = query.eq('stage_code', stageFilter);
      query = query.order('updated_at', { ascending: false }).range(page * PAGE, page * PAGE + PAGE - 1);
    }
    const { data, error: e, count } = await query;
    if (e) setError(e.message);
    setRows((data as LeadRow[]) || []);
    setTotal(count || 0);
    setLoading(false);
  }, [who, me, brand, segment, debounced, view, openStages, showArchived, stageFilter, page]);

  useEffect(() => { if (settings.loaded) load(); }, [load, settings.loaded]);

  const move = async (lead: LeadRow, stage: string) => {
    if (stage === lead.stage_code) return;
    setBusy(lead.id);
    const needsDate = !lead.next_followup_at || isOverdue(lead.next_followup_at);
    const { error: e } = await supabase.rpc('os_lead_set_stage', {
      p_lead: lead.id, p_stage: stage, p_lost_reason: null, p_note: null,
      p_next_followup: needsDate ? inDays(2).toISOString() : null,
    });
    setBusy(null);
    if (e) { setError(rpcError(e)); return; }
    setRows((rs) => rs.map((r) => (r.id === lead.id ? { ...r, stage_code: stage } : r)));
  };

  const columns = settings.stages.map((s) => {
    const items = rows.filter((r) => r.stage_code === s.code);
    return { stage: s, items, value: items.reduce((a, r) => a + Number(r.expected_value || 0), 0) };
  });

  return (
    <>
      <PageHeader title="Pipeline" subtitle="Your enquiries by stage. Drag a card to move it. Won and lost show the last 30 days."
        actions={access.can('sales.leads', 'create') && <Link href="/sales/leads/new"><Button variant="accent">+ New enquiry</Button></Link>} />

      <div className="mb-4 flex flex-wrap items-center gap-2">
        <div className="inline-flex rounded-ms border border-ms-line bg-ms-surface p-0.5">
          {(['board', 'list'] as const).map((v) => (
            <button key={v} onClick={() => setView(v)}
              className={`rounded-ms px-3 py-1.5 text-sm font-semibold ${view === v ? 'bg-ms-primary text-ms-on-primary' : 'text-ms-muted hover:text-ms-ink'}`}>
              {v === 'board' ? 'Board' : 'List'}
            </button>
          ))}
        </div>
        <Select value={who} onChange={(e) => setWho(e.target.value as 'mine' | 'all')} className="w-auto">
          <option value="mine">My leads</option>
          <option value="all">Everyone I can see</option>
        </Select>
        <Select value={brand} onChange={(e) => setBrand(e.target.value)} className="w-auto">
          <option value="">All brands</option>
          {settings.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
        </Select>
        <Select value={segment} onChange={(e) => setSegment(e.target.value)} className="w-auto">
          <option value="">All segments</option>
          {settings.segments.map((s) => <option key={s.code} value={s.code}>{s.name}</option>)}
        </Select>
        {view === 'list' && (
          <>
            <Select value={stageFilter} onChange={(e) => setStageFilter(e.target.value)} className="w-auto">
              <option value="">All stages</option>
              {settings.stages.map((s) => <option key={s.code} value={s.code}>{s.name}</option>)}
            </Select>
            <label className="flex items-center gap-1.5 text-xs text-ms-muted">
              <input type="checkbox" checked={showArchived} onChange={(e) => setShowArchived(e.target.checked)} /> Include archived
            </label>
          </>
        )}
        <Input placeholder="Search name, city, product…" value={q} onChange={(e) => setQ(e.target.value)} className="w-full sm:w-64" />
      </div>
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}

      {view === 'board' ? (
        <div className="-mx-4 overflow-x-auto px-4 pb-2 md:mx-0 md:px-0">
          <div className="flex min-w-max gap-3">
            {columns.map(({ stage, items, value }) => (
              <div key={stage.code} className={`w-64 shrink-0 rounded-ms border bg-ms-surface-2/50 ${over === stage.code ? 'border-ms-accent' : 'border-ms-line'}`}
                onDragOver={(e) => { if (!stage.is_closed && drag) { e.preventDefault(); setOver(stage.code); } }}
                onDragLeave={() => setOver('')}
                onDrop={(e) => { e.preventDefault(); setOver(''); const l = rows.find((r) => r.id === drag); setDrag('');
                  if (l && l.stage_code !== stage.code && !stage.is_closed) move(l, stage.code); }}>
                <div className="flex items-baseline justify-between border-b border-ms-line px-3 py-2">
                  <span className="text-xs font-bold uppercase tracking-wider">{stage.name}</span>
                  <span className="text-[11px] text-ms-muted">{items.length} · {moneyShort(value)}</span>
                </div>
                <div className="max-h-[70vh] space-y-2 overflow-y-auto p-2">
                  {loading && items.length === 0 && <p className="p-2 text-xs text-ms-muted">Loading…</p>}
                  {!loading && items.length === 0 && <p className="p-2 text-xs text-ms-muted">Nothing here</p>}
                  {items.map((l) => (
                    <div key={l.id} draggable={!stage.is_closed && access.can('sales.leads', 'edit')}
                      onDragStart={() => setDrag(l.id)} onDragEnd={() => { setDrag(''); setOver(''); }}
                      className={`rounded-[12px] border border-ms-line/70 bg-ms-surface p-3 shadow-ms transition hover:shadow-ms-lg ${busy === l.id ? 'opacity-50' : ''} ${drag === l.id ? 'opacity-40' : ''}`}>
                      <Link href={`/sales/leads/${l.id}`} className="block">
                        <div className="flex items-start justify-between gap-2">
                          <span className="text-sm font-semibold leading-tight">{l.contact_name || l.title}</span>
                          {l.temperature && <Badge tone={TEMP_TONE[l.temperature]}>{l.temperature}</Badge>}
                        </div>
                        <div className="mt-0.5 truncate text-xs text-ms-muted">{leadSubtitle(l)}</div>
                        <div className="mt-1 flex flex-wrap gap-x-2 text-[11px] text-ms-muted">
                          {l.brand_code && <span>{l.brand_code}</span>}
                          <span>{settings.segmentName(l.segment_code)}</span>
                          {l.city && <span>{l.city}</span>}
                          {l.expected_value ? <span className="font-semibold text-ms-ink">{moneyShort(l.expected_value)}</span> : null}
                        </div>
                        {who === 'all' && <div className="mt-0.5 text-[11px] text-ms-muted">{l.owner_name || 'Unassigned'}</div>}
                      </Link>
                      <div className="mt-2 flex items-center justify-between gap-2 border-t border-ms-line/60 pt-2">
                        <span className={`text-[11px] font-semibold ${!stage.is_closed && isOverdue(l.next_followup_at) ? 'text-ms-bad' : 'text-ms-muted'}`}>
                          {stage.is_closed ? when(l.closed_at, false) : l.next_followup_at ? `Call ${when(l.next_followup_at)}` : 'No follow-up set'}
                        </span>
                        {!stage.is_closed && access.can('sales.leads', 'edit') && (
                          <select aria-label="Move to stage" value="" disabled={busy === l.id}
                            onChange={(e) => e.target.value && move(l, e.target.value)}
                            className="h-6 w-[68px] shrink-0 cursor-pointer rounded-full border border-ms-line bg-ms-surface-2 px-2 text-[11px] font-bold text-ms-muted hover:text-ms-accent">
                            <option value="">Move ›</option>
                            {openStages.filter((s) => s.code !== stage.code).map((s) => <option key={s.code} value={s.code}>{s.name}</option>)}
                          </select>
                        )}
                      </div>
                    </div>
                  ))}
                </div>
              </div>
            ))}
          </div>
        </div>
      ) : (
        <>
          <Table head={['Customer', 'Stage', 'Segment', 'Source', 'Owner', 'Value', 'Follow-up', 'Updated']}>
            {rows.map((l) => (
              <tr key={l.id}>
                <td>
                  <Link href={`/sales/leads/${l.id}`} className="font-semibold hover:underline">{l.contact_name || l.title}</Link>
                  <div className="text-xs text-ms-muted">{[l.brand_code, l.city, l.product_interest].filter(Boolean).join(' · ')}</div>
                </td>
                <td>
                  <Badge tone={l.stage_code === 'won' ? 'ok' : l.stage_code === 'lost' ? 'bad' : 'neutral'}>{settings.stageName(l.stage_code)}</Badge>
                  {l.archived && <span className="ml-1"><Badge>archived</Badge></span>}
                </td>
                <td className="text-xs">{settings.segmentName(l.segment_code)}</td>
                <td className="text-xs">{settings.sourceName(l.source_code)}</td>
                <td className="text-xs">{l.owner_name || 'Unassigned'}</td>
                <td className="whitespace-nowrap">{money(l.expected_value)}</td>
                <td className={`whitespace-nowrap text-xs ${isOverdue(l.next_followup_at) && l.stage_code !== 'won' && l.stage_code !== 'lost' ? 'font-semibold text-ms-bad' : ''}`}>
                  {when(l.next_followup_at)}
                </td>
                <td className="whitespace-nowrap text-xs text-ms-muted">{when(l.updated_at, false)}</td>
              </tr>
            ))}
          </Table>
          {!loading && rows.length === 0 && <p className="py-6 text-center text-sm text-ms-muted">No leads match.</p>}
          <div className="mt-3 flex items-center justify-between text-xs text-ms-muted">
            <span>{total.toLocaleString('en-IN')} leads</span>
            <div className="flex gap-2">
              <Button size="sm" variant="ghost" disabled={page === 0} onClick={() => setPage((p) => p - 1)}>Previous</Button>
              <Button size="sm" variant="ghost" disabled={(page + 1) * PAGE >= total} onClick={() => setPage((p) => p + 1)}>Next</Button>
            </div>
          </div>
        </>
      )}
    </>
  );
}
