'use client';

// My role: the person's job role from the signed JD pack. What the job is for, who they report to, what they do each
// day, week, month and quarter, how their work is measured (KRAs and KPIs), what they may approve, and where they fit
// in the order journey (lifecycle A–N) with their own steps marked. Anyone can also look at another role.
import Link from 'next/link';
import { useEffect, useMemo, useState } from 'react';
import { Badge, Card, EmptyState, Notice, PageHeader, Select, Table, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';

interface Kpi { kra: string; kpi: string; target: string; already_set: boolean; measured_by: string }
interface Guide {
  role_code: string; no: number; title: string; dept: string | null; reports_to: string | null; direct_reports: string | null;
  indirect_reports: string | null; escalation: string | null; systems: string | null; purpose: string | null; steps: string[];
  duties: Record<'daily' | 'weekly' | 'monthly' | 'quarterly', string[]>; kpis: Kpi[]; reports: string | null; authority: string | null;
  does_steps: string[]; checks_steps: string[]; version: string;
}
interface Step { code: string; stage: string; stage_name: string; sort: number; step: string; done_by: string | null; checks: string | null }

const FREQ: [keyof Guide['duties'], string][] = [['daily', 'Every day'], ['weekly', 'Every week'], ['monthly', 'Every month'], ['quarterly', 'Every quarter']];
const none = (s: string | null) => !s || s === '—' || /^none\.?$/i.test(s.trim());

export default function MyRole() {
  const [guides, setGuides] = useState<Guide[]>([]);
  const [steps, setSteps] = useState<Step[]>([]);
  const [mine, setMine] = useState<string | null>(null);
  const [code, setCode] = useState<string | null>(null);
  const [onlyMine, setOnlyMine] = useState(true);
  const [loaded, setLoaded] = useState(false);
  const [asked, setAsked] = useState(false);

  useEffect(() => {
    (async () => {
      const [{ data: g }, { data: s }, { data: m }] = await Promise.all([
        supabase.from('role_guides').select('*').order('no'),
        supabase.from('lifecycle_steps').select('code, stage, stage_name, sort, step, done_by, checks').order('sort'),
        supabase.rpc('os_my_menu'),
      ]);
      const my = (m as { role_code: string | null } | null)?.role_code || null;
      const want = new URLSearchParams(window.location.search).get('role');
      setGuides((g as Guide[]) || []);
      setSteps((s as Step[]) || []);
      setMine(my);
      setAsked(!!want);
      setCode(want || my || ((g as Guide[]) || [])[0]?.role_code || null);
      setLoaded(true);
    })();
  }, []);

  const g = guides.find((x) => x.role_code === code) || null;
  const own = !!g && g.role_code === mine;
  const does = useMemo(() => new Set(g?.does_steps || []), [g]);
  const checks = useMemo(() => new Set(g?.checks_steps || []), [g]);
  const stages = useMemo(() => {
    const out: { stage: string; name: string; rows: Step[] }[] = [];
    for (const s of steps) {
      const last = out[out.length - 1];
      if (last && last.stage === s.stage) last.rows.push(s); else out.push({ stage: s.stage, name: s.stage_name, rows: [s] });
    }
    return out;
  }, [steps]);
  const involved = (rows: Step[]) => rows.filter((r) => does.has(r.code) || checks.has(r.code)).length;

  const pick = (c: string) => {
    setCode(c);
    window.history.replaceState(null, '', c === mine ? '/me/role' : `/me/role?role=${c}`);
    window.scrollTo({ top: 0 });
  };

  if (!loaded) return <PageHeader title="My role" subtitle="Loading…" />;
  if (!guides.length) return (
    <>
      <PageHeader title="My role" />
      <EmptyState title="Role guides are not loaded yet">The job roles, KRAs and KPIs will appear here once HR loads them.</EmptyState>
    </>
  );

  const you = own ? 'You' : 'This role';
  const people = [
    ['Department', g?.dept], ['Reports to', g?.reports_to], [own ? 'Your team' : 'Team', g?.direct_reports],
    ['Wider team', g?.indirect_reports], ['When something goes wrong', g?.escalation], [own ? 'Tools you use' : 'Tools used', g?.systems],
  ].filter(([, v]) => !none(v as string | null)) as [string, string][];

  return (
    <>
      <PageHeader
        title={own ? 'My role' : g ? g.title : 'Roles'}
        subtitle={own ? 'What your job is for, what you do and when, how your work is measured and where you fit in the order journey.' : 'Another role in the company, from the signed job descriptions.'}
        actions={
          <div className="flex items-center gap-2">
            {!own && mine && <button onClick={() => pick(mine)} className="text-sm font-semibold text-ms-accent hover:underline">Back to my role</button>}
            <Select value={code || ''} onChange={(e) => pick(e.target.value)} aria-label="See another role" className="w-64">
              {guides.map((x) => <option key={x.role_code} value={x.role_code}>{x.title}{x.role_code === mine ? ' (you)' : ''}</option>)}
            </Select>
          </div>
        }
      />
      {!mine && !asked && <div className="mb-3"><Notice>Your login has no job role yet, so you are seeing the first role. Ask HR to set your role.</Notice></div>}
      {mine && !asked && !guides.some((x) => x.role_code === mine) && <div className="mb-3"><Notice>There is no written job description for your role yet, so you are seeing the first role. Ask HR.</Notice></div>}

      {g && (
        <div className="space-y-4">
          <Card title={g.title} subtitle={`Job description version ${g.version}`}>
            <div className="px-5 pb-5">
              {g.purpose && <p className="mb-4 border-l-4 border-ms-accent pl-3 text-[15px] font-medium leading-relaxed text-ms-ink">{g.purpose}</p>}
              <dl className="grid gap-x-6 gap-y-3 sm:grid-cols-2 lg:grid-cols-3">
                {people.map(([k, v]) => (
                  <div key={k}><dt className="text-[11px] font-semibold uppercase tracking-wider text-ms-muted">{k}</dt><dd className="mt-0.5 text-sm text-ms-ink">{v}</dd></div>
                ))}
              </dl>
            </div>
          </Card>

          <Card title={own ? 'Your work' : 'The work'} subtitle="What is done every day, week, month and quarter.">
            <div className="grid gap-4 px-5 pb-5 sm:grid-cols-2 lg:grid-cols-4">
              {FREQ.map(([k, label]) => (
                <div key={k} className="rounded-ms bg-ms-surface-2 p-3">
                  <h3 className="mb-2 text-xs font-bold uppercase tracking-wider text-ms-muted">{label}</h3>
                  {(g.duties?.[k] || []).length
                    ? <ul className="space-y-1.5 text-sm text-ms-ink">{g.duties[k].map((d, i) => <li key={i} className="flex gap-2"><span className="mt-2 h-1.5 w-1.5 shrink-0 rounded-full bg-ms-accent" />{d}</li>)}</ul>
                    : <p className="text-sm text-ms-muted">Nothing fixed.</p>}
                </div>
              ))}
            </div>
          </Card>

          <Card title={own ? 'How your work is measured' : 'How the work is measured'} subtitle="Result areas (KRAs) and the numbers that show how it is going (KPIs). Scorecards use these each month.">
            <div className="px-5 pb-5">
              {g.kpis.length ? (
                <Table head={['Result area', 'Measure', 'Target', 'Measured by']}>
                  {g.kpis.map((k, i) => (
                    <tr key={i}>
                      <td className="font-semibold">{k.kra}</td>
                      <td>{k.kpi}</td>
                      <td><span className="font-semibold">{k.target}</span>{k.already_set && <span className="ml-2"><Badge tone="ok">Already in use</Badge></span>}</td>
                      <td className="text-ms-muted">{k.measured_by}</td>
                    </tr>
                  ))}
                </Table>
              ) : <p className="text-sm text-ms-muted">No measures written yet.</p>}
            </div>
          </Card>

          <div className="grid gap-4 lg:grid-cols-2">
            <Card title="Reports" subtitle={own ? 'What you send, and to whom.' : 'What this role sends, and to whom.'}>
              <p className="px-5 pb-5 text-sm leading-relaxed text-ms-ink">{none(g.reports) ? 'No fixed reports.' : g.reports}</p>
            </Card>
            <Card title={own ? 'What you may approve' : 'What this role may approve'} subtitle="Limits and decisions that belong to this role.">
              <p className="px-5 pb-5 text-sm leading-relaxed text-ms-ink">{none(g.authority) ? 'No approvals of its own.' : g.authority}</p>
            </Card>
          </div>

          <Card title={own ? 'Where you fit in the order journey' : 'Where this role fits in the order journey'}
            subtitle="Every step from the first enquiry to after-sales and new products, and who does and checks each one."
            actions={<Toggle checked={onlyMine} onChange={setOnlyMine} label={own ? 'Only my steps' : 'Only this role'} />}>
            <div className="px-5 pb-5">
              <div className="mb-4 flex flex-wrap gap-1.5">
                {stages.map((s) => {
                  const n = involved(s.rows);
                  return (
                    <a key={s.stage} href={`#stage-${s.stage}`} title={s.name}
                      className={`rounded-full px-2.5 py-1 text-xs font-semibold ${n ? 'bg-ms-accent text-white' : 'bg-ms-surface-2 text-ms-muted ring-1 ring-inset ring-ms-line'}`}>
                      {s.stage} · {s.name}{n ? ` (${n})` : ''}
                    </a>
                  );
                })}
              </div>
              <div className="mb-3 flex flex-wrap items-center gap-4 text-xs text-ms-muted">
                <span className="flex items-center gap-1.5"><span className="h-3 w-3 rounded-sm bg-ms-accent" />{you} {own ? 'do' : 'does'} this</span>
                <span className="flex items-center gap-1.5"><span className="h-3 w-3 rounded-sm bg-ms-warn" />{you} {own ? 'check or approve' : 'checks or approves'} this</span>
              </div>
              {!does.size && !checks.size && (
                <Notice>{own ? 'Your work supports the whole journey rather than one step of it.' : 'This role supports the whole journey rather than one step of it.'} The duties above say what that means day to day.</Notice>
              )}
              <div className="space-y-4">
                {stages.map((s) => {
                  const rows = onlyMine && (does.size || checks.size) ? s.rows.filter((r) => does.has(r.code) || checks.has(r.code)) : s.rows;
                  if (!rows.length) return null;
                  return (
                    <section key={s.stage} id={`stage-${s.stage}`} className="scroll-mt-20">
                      <h3 className="mb-1.5 text-sm font-bold text-ms-ink">{s.stage}. {s.name}</h3>
                      <ol className="overflow-hidden rounded-ms border border-ms-line/70">
                        {rows.map((r) => {
                          const d = does.has(r.code), c = checks.has(r.code);
                          return (
                            <li key={r.code} className={`flex gap-3 border-b border-ms-line/60 px-3 py-2.5 text-sm last:border-0 ${d ? 'border-l-4 border-l-ms-accent bg-ms-accent-soft' : c ? 'border-l-4 border-l-ms-warn bg-ms-warn-soft' : ''}`}>
                              <span className="w-9 shrink-0 font-mono text-xs font-bold text-ms-muted">{r.code}</span>
                              <div className="min-w-0 flex-1">
                                <p className={d || c ? 'font-semibold text-ms-ink' : 'text-ms-ink'}>{r.step}</p>
                                <p className="mt-0.5 text-xs text-ms-muted">Done by {r.done_by || '—'}{r.checks ? ` · Checked by ${r.checks}` : ''}</p>
                              </div>
                              {d && <Badge tone="accent">{own ? 'You do' : 'Does'}</Badge>}
                              {!d && c && <Badge tone="warn">{own ? 'You check' : 'Checks'}</Badge>}
                            </li>
                          );
                        })}
                      </ol>
                    </section>
                  );
                })}
              </div>
              {g.steps.length > 0 && (
                <details className="mt-4 rounded-ms bg-ms-surface-2 p-3 text-sm">
                  <summary className="cursor-pointer font-semibold text-ms-ink">The same steps in the words of the job description</summary>
                  <ul className="mt-2 space-y-1.5 text-ms-ink">{g.steps.map((t, i) => <li key={i}>{t}</li>)}</ul>
                </details>
              )}
            </div>
          </Card>

          {own && <p className="text-sm text-ms-muted">Something here is not what you do? Tell HR. Your signed job description is on <Link href="/me" className="font-semibold text-ms-accent hover:underline">My page</Link>.</p>}
        </div>
      )}
    </>
  );
}
