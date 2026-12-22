'use client';

// System health: is the daily run working, are alerts going out, are AI calls failing, and what have people reported
// with "Report a problem". For the Super Admin and the developer.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { errorText } from '@/lib/os';
import { when } from '@/lib/sales';

interface Health {
  daily_run: { at: string; ok: boolean; failed_parts: string[] } | null;
  alerts: { waiting: number; oldest_waiting: string | null; failed_7d: number };
  ai: { calls_today: number; failed_today: number };
  inbox: { waiting_review: number };
  problems: { new: number; open: number };
  devices_pending: number;
  imports: { source: string; status: string; started_at: string }[] | null;
  storage_mb: number; database_mb: number;
}
interface Report { id: string; reported_by_name: string | null; page: string | null; note: string; screenshot_path: string | null; device: string | null; status: string; reply: string | null; handled_by_name: string | null; created_at: string }
const STATUS: Record<string, { label: string; tone: 'bad' | 'warn' | 'ok' | 'neutral' }> = { new: { label: 'New', tone: 'bad' }, seen: { label: 'Looking into it', tone: 'warn' }, fixed: { label: 'Fixed', tone: 'ok' }, wont_fix: { label: 'Not changing', tone: 'neutral' } };

export default function HealthPage() {
  const [h, setH] = useState<Health | null>(null);
  const [reports, setReports] = useState<Report[]>([]);
  const [filter, setFilter] = useState('open');
  const [reply, setReply] = useState<Record<string, string>>({});
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const [a, b] = await Promise.all([supabase.rpc('os_system_health'), supabase.from('problem_report_list').select('*').order('created_at', { ascending: false }).limit(200)]);
    setErr(errorText(a.error)); setH(a.data as Health); setReports((b.data as Report[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  const handle = async (id: string, status: string) => {
    const { error } = await supabase.rpc('os_problem_handle', { p_id: id, p_status: status, p_reply: reply[id] || null });
    if (error) setErr(errorText(error)); else load();
  };
  const shot = async (path: string) => { const { data } = await supabase.storage.from('os-files').createSignedUrl(path, 600); if (data?.signedUrl) window.open(data.signedUrl, '_blank'); };
  const list = reports.filter((r) => filter === 'all' || (filter === 'open' ? ['new', 'seen'].includes(r.status) : r.status === filter));
  const runAge = h?.daily_run ? (Date.now() - new Date(h.daily_run.at).getTime()) / 36e5 : null;

  return (
    <>
      <PageHeader title="System health" subtitle="Whether the daily run, alerts and AI reading are working, and the problems people have reported from their screens." actions={<Button size="sm" variant="ghost" onClick={load}>Refresh</Button>} />
      {err && <div className="mb-3"><Notice tone="bad">{err}</Notice></div>}
      {h && (
        <>
          {(!h.daily_run || (runAge ?? 0) > 26 || !h.daily_run.ok) && (
            <div className="mb-3"><Notice tone="bad">{!h.daily_run ? 'The daily run has not run yet. Check the scheduler on the server.' : !h.daily_run.ok ? `The last daily run had failures in: ${h.daily_run.failed_parts.join(', ')}.` : 'The daily run has not run for more than a day.'}</Notice></div>
          )}
          <div className="mb-4 grid gap-3 sm:grid-cols-3 lg:grid-cols-6">
            <Stat label="Daily run" value={h.daily_run ? (h.daily_run.ok ? 'Working' : 'Failures') : 'Not yet'} note={h.daily_run ? when(h.daily_run.at) : ''} />
            <Stat label="Alerts waiting" value={String(h.alerts.waiting)} note={h.alerts.oldest_waiting ? `oldest ${when(h.alerts.oldest_waiting)}` : 'none'} />
            <Stat label="Alerts failed (7 days)" value={String(h.alerts.failed_7d)} />
            <Stat label="AI calls today" value={String(h.ai.calls_today)} note={h.ai.failed_today ? `${h.ai.failed_today} failed` : 'none failed'} />
            <Stat label="Problems open" value={String(h.problems.open)} note={`${h.problems.new} new`} />
            <Stat label="Devices to approve" value={String(h.devices_pending)} />
          </div>
          <div className="mb-4 grid gap-3 sm:grid-cols-3">
            <Stat label="Enquiries waiting for review" value={String(h.inbox.waiting_review)} />
            <Stat label="Files stored" value={`${h.storage_mb.toLocaleString('en-IN')} MB`} note="100 GB included" />
            <Stat label="Database" value={`${h.database_mb.toLocaleString('en-IN')} MB`} />
          </div>
          {h.imports && h.imports.length > 0 && <p className="mb-4 text-xs text-ms-muted">Last imports: {h.imports.map((i) => `${i.source} (${i.status}, ${when(i.started_at)})`).join(' · ')}</p>}
        </>
      )}
      <Card title="Reported problems" actions={
        <Select value={filter} onChange={(e) => setFilter(e.target.value)}><option value="open">Open</option><option value="fixed">Fixed</option><option value="wont_fix">Not changing</option><option value="all">All</option></Select>
      }>
        {list.length === 0 && <p className="text-sm text-ms-muted">Nothing here.</p>}
        <div className="divide-y divide-ms-line">
          {list.map((r) => (
            <div key={r.id} className="py-3">
              <div className="flex flex-wrap items-start gap-2">
                <div className="min-w-0 flex-1">
                  <div className="text-sm font-semibold">{r.note}</div>
                  <div className="text-xs text-ms-muted">{r.reported_by_name} · {when(r.created_at)}{r.page ? ` · on ${r.page}` : ''}{r.device ? ` · ${r.device}` : ''}</div>
                  {r.reply && <div className="mt-1 text-xs">Reply: {r.reply}{r.handled_by_name ? ` (${r.handled_by_name})` : ''}</div>}
                </div>
                <Badge tone={STATUS[r.status].tone}>{STATUS[r.status].label}</Badge>
                {r.screenshot_path && <Button size="sm" variant="ghost" onClick={() => shot(r.screenshot_path!)}>Screenshot</Button>}
              </div>
              {['new', 'seen'].includes(r.status) && (
                <div className="mt-2 flex flex-wrap gap-2">
                  <div className="min-w-[220px] flex-1"><Input value={reply[r.id] || ''} placeholder="Reply to the person (optional)" onChange={(e) => setReply({ ...reply, [r.id]: e.target.value })} /></div>
                  {r.status === 'new' && <Button size="sm" variant="ghost" onClick={() => handle(r.id, 'seen')}>Looking into it</Button>}
                  <Button size="sm" onClick={() => handle(r.id, 'fixed')}>Fixed</Button>
                  <Button size="sm" variant="ghost" onClick={() => handle(r.id, 'wont_fix')}>Not changing</Button>
                </div>
              )}
            </div>
          ))}
        </div>
      </Card>
    </>
  );
}
