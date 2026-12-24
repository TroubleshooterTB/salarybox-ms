'use client';

// Report builder: pick a list, its columns and filters, group it and see a chart. Reads the same lists as the
// workspaces with the person's own sign-in, so it shows only what they may already see. Save it, share it with
// roles, have it sent as an alert, and download it if your role may export that list (every download is logged).
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Button, Card, EmptyState, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { errorText } from '@/lib/os';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import {
  DATASETS, OPS, ROW_LIMIT, applyFilter, cellText, emptyConfig, toCsv,
  type Dataset, type FieldType, type Filter, type Op, type ReportConfig,
} from '@/lib/reports';

type Row = Record<string, unknown>;
interface Saved { id: string; name: string; dataset: string; config: ReportConfig; share_roles: string[]; schedule: string; owner_name: string | null; is_mine: boolean }
interface Group { label: string; value: number; count: number }

const SCHEDULE: Record<string, string> = { none: 'Not sent', daily: 'Every morning', weekly: 'Every Monday', monthly: 'On the 1st of the month' };

export default function ReportBuilderPage() {
  const access = useWorkspaceAccess();
  const sets = useMemo(() => DATASETS.filter((d) => access.isSuperAdmin || access.can(d.module, 'view')), [access]);
  const [ds, setDs] = useState<Dataset | null>(null);
  const [cfg, setCfg] = useState<ReportConfig | null>(null);
  const [rows, setRows] = useState<Row[] | null>(null);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [saved, setSaved] = useState<Saved[]>([]);
  const [current, setCurrent] = useState<Saved | null>(null);
  const [meta, setMeta] = useState({ name: '', share: [] as string[], schedule: 'none' });
  const [roles, setRoles] = useState<{ code: string; name: string }[]>([]);
  const [canExport, setCanExport] = useState(false);

  const loadSaved = useCallback(async () => {
    const { data } = await supabase.from('saved_report_list').select('*').order('name');
    setSaved((data as Saved[]) || []);
    return (data as Saved[]) || [];
  }, []);

  const pick = useCallback((d: Dataset, c?: ReportConfig) => {
    setDs(d); setCfg(c ? { ...emptyConfig(d), ...c } : emptyConfig(d)); setRows(null); setMsg(null);
    supabase.rpc('os_report_can_export', { p_dataset: d.key }).then(({ data }) => setCanExport(!!data));
  }, []);

  const open = useCallback((s: Saved) => {
    const d = DATASETS.find((x) => x.key === s.dataset); if (!d) return;
    setCurrent(s); setMeta({ name: s.name, share: s.share_roles || [], schedule: s.schedule }); pick(d, s.config);
  }, [pick]);

  useEffect(() => {
    supabase.from('role_templates').select('code, name').order('name').then(({ data }) => setRoles((data as { code: string; name: string }[]) || []));
    loadSaved().then((list) => {
      const id = new URLSearchParams(window.location.search).get('report');
      const s = id && list.find((x) => x.id === id);
      if (s) open(s);
    });
  }, [loadSaved, open]);

  const field = (k?: string) => ds?.fields.find((f) => f.key === k);

  const run = useCallback(async () => {
    if (!ds || !cfg) return;
    setBusy(true); setMsg(null);
    const need = new Set([...cfg.cols, ...(cfg.group ? [cfg.group] : []), ...(cfg.measure !== 'count' ? [cfg.measure] : [])]);
    let q = supabase.from(ds.view).select([...need].join(',')).limit(ROW_LIMIT);
    if (cfg.from) q = q.gte(ds.date, cfg.from);
    if (cfg.to) q = q.lte(ds.date, `${cfg.to}T23:59:59`);
    for (const f of cfg.filters) { const fd = field(f.field); if (fd) q = applyFilter(q, f, fd.type); }
    q = q.order(ds.date, { ascending: false, nullsFirst: false });
    const { data, error } = await q;
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: errorText(error) }); setRows([]); return; }
    setRows((data as unknown as Row[]) || []);
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [ds, cfg]);

  const groups: Group[] = useMemo(() => {
    if (!rows || !cfg?.group) return [];
    const gf = field(cfg.group); const map = new Map<string, Group>();
    for (const r of rows) {
      let key = r[cfg.group]; let label: string;
      if (gf?.type === 'date') { label = key ? String(key).slice(0, 7) : '—'; key = label; }
      else label = cellText(key, gf?.type || 'text');
      const g = map.get(label) || { label, value: 0, count: 0 };
      g.count += 1; g.value += cfg.measure === 'count' ? 1 : Number(r[cfg.measure] || 0);
      map.set(label, g);
    }
    const list = [...map.values()];
    if (gf?.type === 'date') return list.sort((a, b) => a.label.localeCompare(b.label));
    return cfg.sort === 'label' ? list.sort((a, b) => a.label.localeCompare(b.label)) : list.sort((a, b) => b.value - a.value);
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [rows, cfg]);

  const save = async (asNew: boolean) => {
    if (!ds || !cfg) return;
    const { data, error } = await supabase.rpc('os_report_save', { p: { id: asNew ? null : current?.id, name: meta.name, dataset: ds.key, config: cfg, share_roles: meta.share, schedule: meta.schedule } });
    if (error) { setMsg({ tone: 'bad', text: errorText(error) }); return; }
    const list = await loadSaved(); const s = list.find((x) => x.id === data);
    if (s) setCurrent(s);
    setMsg({ tone: 'ok', text: 'Report saved.' });
  };
  const remove = async () => {
    if (!current || !confirm(`Remove the report "${current.name}"?`)) return;
    const { error } = await supabase.rpc('os_report_delete', { p_id: current.id });
    if (error) { setMsg({ tone: 'bad', text: errorText(error) }); return; }
    setCurrent(null); setMeta({ name: '', share: [], schedule: 'none' }); loadSaved();
  };
  const download = async () => {
    if (!ds || !cfg || !rows) return;
    const { error } = await supabase.rpc('os_report_export', { p_dataset: ds.key, p_rows: rows.length, p_report: current?.id || null });
    if (error) { setMsg({ tone: 'bad', text: errorText(error) }); return; }
    const fields = cfg.cols.map((k) => field(k)).filter(Boolean) as Dataset['fields'];
    const blob = new Blob([toCsv(rows, fields)], { type: 'text/csv;charset=utf-8' });
    const a = document.createElement('a'); a.href = URL.createObjectURL(blob);
    a.download = `${(meta.name || ds.label).replace(/[^\w -]+/g, '')} ${new Date().toISOString().slice(0, 10)}.csv`; a.click();
  };

  const set = (p: Partial<ReportConfig>) => setCfg((c) => (c ? { ...c, ...p } : c));
  const setFilter = (i: number, p: Partial<Filter>) => set({ filters: cfg!.filters.map((f, j) => (j === i ? { ...f, ...p } : f)) });
  const measureField = cfg && cfg.measure !== 'count' ? field(cfg.measure) : null;
  const fmtVal = (v: number) => (measureField ? cellText(v, measureField.type) : v.toLocaleString('en-IN'));

  return (
    <>
      <PageHeader title="Report builder" subtitle="Make your own report from any list you can see: choose the rows, group them and get a chart. Save it, share it with a role, or have it sent to you." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}

      <div className="mb-4 flex flex-wrap items-end gap-2">
        <Field label="Saved reports">
          <Select value={current?.id || ''} onChange={(e) => { const s = saved.find((x) => x.id === e.target.value); if (s) open(s); }}>
            <option value="">{saved.length ? 'Open a saved report…' : 'No saved reports yet'}</option>
            {saved.map((s) => <option key={s.id} value={s.id}>{s.name}{s.is_mine ? '' : ` · from ${s.owner_name || 'a colleague'}`}</option>)}
          </Select>
        </Field>
        {current && <Button variant="ghost" onClick={() => { setCurrent(null); setMeta({ name: '', share: [], schedule: 'none' }); if (ds) pick(ds); }}>Start a new one</Button>}
      </div>

      <Card title="1 · What is it about?" className="mb-4">
        <div className="flex flex-wrap gap-2">
          {sets.map((d) => <Button key={d.key} size="sm" variant={ds?.key === d.key ? 'primary' : 'ghost'} onClick={() => { setCurrent(null); pick(d); }}>{d.label}</Button>)}
        </div>
        {sets.length === 0 && <p className="text-sm text-ms-muted">You do not have access to any list yet.</p>}
      </Card>

      {ds && cfg && (
        <>
          <div className="mb-4 grid gap-4 lg:grid-cols-2">
            <Card title="2 · Which rows?">
              <div className="grid grid-cols-2 gap-2">
                <Field label={`${field(ds.date)?.label || 'Date'} from`}><Input type="date" value={cfg.from || ''} onChange={(e) => set({ from: e.target.value })} /></Field>
                <Field label="to"><Input type="date" value={cfg.to || ''} onChange={(e) => set({ to: e.target.value })} /></Field>
              </div>
              <div className="mt-3 space-y-2">
                {cfg.filters.map((f, i) => {
                  const fd = field(f.field); const type: FieldType = fd?.type || 'text';
                  const needsValue = !['yes', 'no', 'empty', 'filled'].includes(f.op);
                  return (
                    <div key={i} className="flex flex-wrap items-center gap-2">
                      <Select value={f.field} onChange={(e) => { const nf = field(e.target.value); setFilter(i, { field: e.target.value, op: OPS[nf?.type || 'text'][0][0], value: '' }); }}>
                        {ds.fields.map((x) => <option key={x.key} value={x.key}>{x.label}</option>)}
                      </Select>
                      <Select value={f.op} onChange={(e) => setFilter(i, { op: e.target.value as Op })}>
                        {OPS[type].map(([k, l]) => <option key={k} value={k}>{l}</option>)}
                      </Select>
                      {needsValue && <Input className="w-40" type={type === 'date' ? 'date' : 'text'} inputMode={type === 'num' || type === 'money' ? 'decimal' : undefined}
                        value={f.value || ''} onChange={(e) => setFilter(i, { value: e.target.value })} />}
                      <button className="text-xs text-ms-muted underline" onClick={() => set({ filters: cfg.filters.filter((_, j) => j !== i) })}>Remove</button>
                    </div>
                  );
                })}
                <Button size="sm" variant="ghost" onClick={() => set({ filters: [...cfg.filters, { field: ds.fields[0].key, op: OPS[ds.fields[0].type][0][0], value: '' }] })}>+ Add a condition</Button>
              </div>
            </Card>
            <Card title="3 · Summary and chart">
              <div className="grid gap-2 sm:grid-cols-2">
                <Field label="Group by">
                  <Select value={cfg.group || ''} onChange={(e) => set({ group: e.target.value || undefined })}>
                    <option value="">No grouping (just the list)</option>
                    {ds.fields.filter((f) => f.type === 'text' || f.type === 'bool').map((f) => <option key={f.key} value={f.key}>{f.label}</option>)}
                    {ds.fields.filter((f) => f.type === 'date').map((f) => <option key={f.key} value={f.key}>Month of {f.label.toLowerCase()}</option>)}
                  </Select>
                </Field>
                <Field label="Show">
                  <Select value={cfg.measure} onChange={(e) => set({ measure: e.target.value })}>
                    <option value="count">How many</option>
                    {ds.fields.filter((f) => f.type === 'money' || f.type === 'num').map((f) => <option key={f.key} value={f.key}>Total {f.label.toLowerCase()}</option>)}
                  </Select>
                </Field>
                {cfg.group && field(cfg.group)?.type !== 'date' && (
                  <Field label="Order">
                    <Select value={cfg.sort || 'value'} onChange={(e) => set({ sort: e.target.value as 'value' | 'label' })}>
                      <option value="value">Biggest first</option><option value="label">A to Z</option>
                    </Select>
                  </Field>
                )}
                {cfg.group && <Field label="Chart"><Select value={cfg.chart} onChange={(e) => set({ chart: e.target.value as 'bar' | 'none' })}><option value="bar">Bar chart</option><option value="none">No chart</option></Select></Field>}
              </div>
              <p className="mt-3 text-xs font-semibold text-ms-muted">Columns in the list</p>
              <div className="mt-1 flex flex-wrap gap-1.5">
                {ds.fields.map((f) => {
                  const on = cfg.cols.includes(f.key);
                  return <button key={f.key} onClick={() => set({ cols: on ? cfg.cols.filter((c) => c !== f.key) : [...cfg.cols, f.key] })}
                    className={`rounded-full border px-2.5 py-1 text-xs ${on ? 'border-ms-ink bg-ms-ink text-white' : 'border-ms-line text-ms-muted'}`}>{f.label}</button>;
                })}
              </div>
            </Card>
          </div>
          <div className="mb-4 flex flex-wrap gap-2">
            <Button onClick={run} disabled={busy}>{busy ? 'Working…' : 'Show the report'}</Button>
            {rows && canExport && <Button variant="ghost" onClick={download}>Download (Excel / CSV)</Button>}
          </div>

          {rows && (
            rows.length === 0 ? <EmptyState title="No rows match">Try a wider date range or fewer conditions.</EmptyState> : (
              <>
                {rows.length >= ROW_LIMIT && <div className="mb-3"><Notice tone="bad">Only the first {ROW_LIMIT.toLocaleString('en-IN')} rows are used. Narrow the dates for exact totals.</Notice></div>}
                {cfg.group && groups.length > 0 && (
                  <Card title={`${measureField ? `Total ${measureField.label.toLowerCase()}` : 'How many'} by ${field(cfg.group)?.type === 'date' ? 'month' : field(cfg.group)?.label.toLowerCase()}`}
                    subtitle={`${rows.length.toLocaleString('en-IN')} ${ds.label.toLowerCase()}`} className="mb-4">
                    {cfg.chart === 'bar' && <Chart groups={groups} months={field(cfg.group)?.type === 'date'} fmt={fmtVal} />}
                    <table className="mt-4 w-full text-sm">
                      <thead className="text-left text-xs text-ms-muted"><tr><th className="py-1">{field(cfg.group)?.type === 'date' ? 'Month' : field(cfg.group)?.label}</th><th className="text-right">How many</th>{measureField && <th className="text-right">{measureField.label}</th>}</tr></thead>
                      <tbody>{groups.map((g) => (
                        <tr key={g.label} className="border-t border-ms-line/60"><td className="py-1.5">{field(cfg.group)?.type === 'date' && /^\d{4}-\d{2}$/.test(g.label) ? new Date(g.label + '-01T00:00:00').toLocaleDateString('en-IN', { month: 'short', year: 'numeric' }) : g.label}</td><td className="text-right tabular-nums">{g.count.toLocaleString('en-IN')}</td>{measureField && <td className="text-right tabular-nums">{fmtVal(g.value)}</td>}</tr>
                      ))}</tbody>
                    </table>
                  </Card>
                )}
                <Card title="The rows" subtitle={rows.length > 200 ? `First 200 of ${rows.length.toLocaleString('en-IN')} shown; the download has all of them.` : `${rows.length} rows`} className="mb-4">
                  <div className="overflow-x-auto">
                    <table className="w-full text-sm">
                      <thead className="text-left text-xs text-ms-muted"><tr>{cfg.cols.map((k) => { const f = field(k); return <th key={k} className={`whitespace-nowrap py-1 pr-3 ${f?.type === 'money' || f?.type === 'num' ? 'text-right' : ''}`}>{f?.label}</th>; })}</tr></thead>
                      <tbody>{rows.slice(0, 200).map((r, i) => (
                        <tr key={i} className="border-t border-ms-line/60">{cfg.cols.map((k) => { const f = field(k); return <td key={k} className={`py-1.5 pr-3 ${f?.type === 'money' || f?.type === 'num' ? 'text-right tabular-nums' : ''}`}>{cellText(r[k], f?.type || 'text')}</td>; })}</tr>
                      ))}</tbody>
                    </table>
                  </div>
                </Card>
              </>
            )
          )}

          <Card title={current ? (current.is_mine ? 'This saved report' : `Shared by ${current.owner_name || 'a colleague'}`) : 'Save this report'}>
            <div className="grid gap-2 sm:grid-cols-[2fr_1fr]">
              <Field label="Name"><Input value={meta.name} onChange={(e) => setMeta({ ...meta, name: e.target.value })} placeholder="e.g. Quotes by salesperson this month" /></Field>
              <Field label="Send it to me"><Select value={meta.schedule} onChange={(e) => setMeta({ ...meta, schedule: e.target.value })}>{Object.entries(SCHEDULE).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</Select></Field>
            </div>
            <p className="mt-3 text-xs font-semibold text-ms-muted">Share with these roles (each person still sees only the rows they may see)</p>
            <div className="mt-1 flex flex-wrap gap-1.5">
              {roles.filter((r) => !['partner_owner', 'partner_staff', 'architect', 'factory_worker', 'helper_loader', 'security_guard'].includes(r.code)).map((r) => {
                const on = meta.share.includes(r.code);
                return <button key={r.code} onClick={() => setMeta({ ...meta, share: on ? meta.share.filter((c) => c !== r.code) : [...meta.share, r.code] })}
                  className={`rounded-full border px-2.5 py-1 text-xs ${on ? 'border-ms-accent bg-ms-accent text-white' : 'border-ms-line text-ms-muted'}`}>{r.name}</button>;
              })}
            </div>
            <div className="mt-3 flex flex-wrap gap-2">
              {(!current || current.is_mine) && <Button size="sm" onClick={() => save(false)}>{current ? 'Save changes' : 'Save report'}</Button>}
              {current && <Button size="sm" variant="ghost" onClick={() => save(true)}>Save as a new report</Button>}
              {current?.is_mine && <Button size="sm" variant="ghost" onClick={remove}>Remove</Button>}
            </div>
            <p className="mt-2 text-xs text-ms-muted">A report that is sent arrives as an alert with a link; email follows once an email service is connected.</p>
          </Card>
        </>
      )}
    </>
  );
}

// One measure, one hue: horizontal bars for categories (top 15, the rest as "Other"), columns for months.
function Chart({ groups, months, fmt }: { groups: Group[]; months?: boolean; fmt: (v: number) => string }) {
  const [hover, setHover] = useState<string | null>(null);
  if (months) {
    const max = Math.max(...groups.map((g) => g.value), 1);
    return (
      <div className="flex h-56 items-end gap-[2px] border-b border-ms-line pt-6" role="img" aria-label="Chart by month">
        {groups.map((g) => (
          <div key={g.label} className="relative flex h-full flex-1 flex-col justify-end" onMouseEnter={() => setHover(g.label)} onMouseLeave={() => setHover(null)}>
            {hover === g.label && <div className="absolute -top-6 left-1/2 z-10 -translate-x-1/2 whitespace-nowrap rounded-md bg-ms-ink px-2 py-0.5 text-xs text-white">{g.label}: {fmt(g.value)}</div>}
            <div className={`rounded-t-[4px] ${hover === g.label ? 'bg-ms-ink' : 'bg-ms-accent'}`} style={{ height: `${(g.value / max) * 100}%`, minHeight: g.value > 0 ? 2 : 0 }} />
            <span className="mt-1 text-center text-[10px] text-ms-muted">{new Date(g.label + '-01T00:00:00').toLocaleDateString('en-IN', { month: 'short', year: '2-digit' })}</span>
          </div>
        ))}
      </div>
    );
  }
  const top = groups.slice(0, 15);
  const rest = groups.slice(15);
  const list = rest.length ? [...top, { label: `Other (${rest.length})`, value: rest.reduce((a, g) => a + g.value, 0), count: rest.reduce((a, g) => a + g.count, 0) }] : top;
  const max = Math.max(...list.map((g) => g.value), 1);
  return (
    <div className="space-y-[2px]" role="img" aria-label="Bar chart">
      {list.map((g) => (
        <div key={g.label} className="grid grid-cols-[minmax(90px,180px)_1fr] items-center gap-2 text-xs" onMouseEnter={() => setHover(g.label)} onMouseLeave={() => setHover(null)}>
          <span className="truncate text-ms-muted" title={g.label}>{g.label}</span>
          <div className="flex items-center gap-2">
            <div className={`h-4 rounded-r-[4px] ${hover === g.label ? 'bg-ms-ink' : 'bg-ms-accent'}`} style={{ width: `${(g.value / max) * 85}%`, minWidth: g.value > 0 ? 2 : 0 }} />
            <span className="tabular-nums text-ms-ink">{fmt(g.value)}{hover === g.label ? ` · ${g.count} rows` : ''}</span>
          </div>
        </div>
      ))}
    </div>
  );
}
