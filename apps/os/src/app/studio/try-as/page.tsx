'use client';

// Try as a person (staging only): open the app exactly as one person sees it — their menus, their lists, their
// buttons — without knowing their password. A red bar at the bottom brings you back to your own account.
import { useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader } from '@ms/ui/components';
import { serverCall } from '@/lib/connect';
import { startTryAs } from '@/lib/tryAs';
import { useStudioAccess } from '@/components/studio/StudioShell';

interface Person { id: string; name: string; role: string; role_code: string; department: string; user_type: string; active: boolean; test: boolean }

// Where each person would go first from My day (kept for reference in the list).
const START: Record<string, string> = {
  md: '/mis', gm: '/mis', sales_head: '/sales', bdm: '/sales', store_manager: '/sales', asst_store_manager: '/sales', field_sales: '/sales',
  digital_marketer: '/marketing', social_media: '/marketing', design_lead: '/design', product_designer: '/design', jr_designer: '/design',
  om: '/orders', logistics_manager: '/dispatch', dispatch_exec: '/dispatch', helper_loader: '/dispatch', install_lead: '/dispatch/install',
  installer: '/dispatch/install', accountant: '/accounts', ca_readonly: '/accounts', cost_accountant: '/costing', admin_exec: '/office',
  hr_manager: '/hr', purchase_manager: '/purchase', stores_keeper: '/stores', mis_exec: '/mis', developer: '/studio',
  factory_manager: '/production', factory_admin: '/office', production_manager: '/production', production_engineer: '/production',
  qc_supervisor: '/production', line_supervisor: '/production', factory_worker: '/me', security_guard: '/office/gate',
  partner_owner: '/p', partner_staff: '/p', architect: '/p',
};
const DEPT: Record<string, string> = {
  leadership: 'Leadership', management: 'Management', sales: 'Sales', marketing: 'Marketing', design: 'Design', operations: 'Operations',
  logistics: 'Logistics & installation', finance: 'Finance & admin', hr: 'HR', purchase: 'Purchase & stores', it_mis: 'IT & reports',
  factory: 'Factory', quality: 'Quality', partners: 'Partners',
};

export default function TryAsPage() {
  const access = useStudioAccess();
  const [people, setPeople] = useState<Person[]>([]);
  const [q, setQ] = useState('');
  const [err, setErr] = useState('');
  const [busy, setBusy] = useState('');
  useEffect(() => {
    if (!access.isSuperAdmin) return;
    serverCall<{ people: Person[] }>('/api/os/try-as', undefined, 'GET').then((r) => { if (r.error) setErr(r.error); else setPeople(r.people || []); });
  }, [access.isSuperAdmin]);

  const groups = useMemo(() => {
    const s = q.trim().toLowerCase();
    const m = new Map<string, Person[]>();
    for (const p of people) {
      if (s && !`${p.name} ${p.role} ${p.department}`.toLowerCase().includes(s)) continue;
      const k = p.user_type !== 'staff' ? 'partners' : (p.department || 'other');
      m.set(k, [...(m.get(k) || []), p]);
    }
    return [...m.entries()].sort((a, b) => Object.keys(DEPT).indexOf(a[0]) - Object.keys(DEPT).indexOf(b[0]));
  }, [people, q]);

  const go = async (p: Person) => {
    setBusy(p.id); setErr('');
    const e = await startTryAs({ id: p.id, name: p.name, role: p.role });
    if (e) { setErr(e); setBusy(''); return; }
    window.location.href = p.user_type !== 'staff' ? '/p' : '/home';
  };

  if (!access.isSuperAdmin) return <Notice tone="warn">Only the Super Admin can open this page.</Notice>;
  return (
    <>
      <PageHeader title="Try as a person" subtitle="See the app exactly as someone else sees it: their menus, lists and buttons. Works on the staging site only. A red bar at the bottom brings you back to your own account." />
      {err && <Notice tone="bad">Could not switch: {err}</Notice>}
      <div className="mb-4 max-w-sm"><Input placeholder="Search a name, role or department" value={q} onChange={(e) => setQ(e.target.value)} /></div>
      {people.length === 0 && !err && <p className="text-sm text-ms-muted">Loading…</p>}
      <div className="grid gap-4 md:grid-cols-2">
        {groups.map(([k, list]) => (
          <Card key={k} title={DEPT[k] || 'Others'}>
            <ul className="divide-y divide-ms-line">
              {list.map((p) => (
                <li key={p.id} className="flex items-center justify-between gap-3 py-2">
                  <div className="min-w-0">
                    <div className="truncate text-sm font-semibold">{p.name} {p.test && <Badge tone="neutral">test</Badge>} {!p.active && <Badge tone="warn">inactive</Badge>}</div>
                    <div className="truncate text-xs text-ms-muted">{p.role || 'No role yet'}</div>
                  </div>
                  <Button size="sm" variant="ghost" disabled={!!busy} onClick={() => go(p)}>{busy === p.id ? 'Opening…' : 'Try as'}</Button>
                </li>
              ))}
            </ul>
          </Card>
        ))}
      </div>
    </>
  );
}
