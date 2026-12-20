'use client';

import { useEffect, useState } from 'react';
import Link from 'next/link';
import { Card, PageHeader, Stat, Badge } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useStudioAccess } from '@/components/studio/StudioShell';
import { SCOPE_LABEL, type Scope } from '@/lib/os';

export default function StudioOverview() {
  const access = useStudioAccess();
  const [counts, setCounts] = useState<Record<string, number | null>>({});
  const [modules, setModules] = useState<{ code: string; name: string }[]>([]);

  useEffect(() => {
    (async () => {
      const count = async (t: string, f?: (q: any) => any) => {
        let q = supabase.from(t).select('*', { count: 'exact', head: true });
        if (f) q = f(q);
        const { count: c } = await q;
        return c ?? null;
      };
      const [users, mapped, roles, brands, plants, flagsOn] = await Promise.all([
        count('profiles'),
        count('user_access'),
        count('role_templates', (q) => q.eq('is_active', true)),
        count('brands', (q) => q.eq('is_active', true)),
        count('plants', (q) => q.eq('is_active', true)),
        count('os_feature_flags', (q) => q.eq('enabled', true)),
      ]);
      setCounts({ users, mapped, roles, brands, plants, flagsOn });
      const { data } = await supabase.from('os_modules').select('code, name').order('sort');
      setModules(data || []);
    })();
  }, []);

  const mine = modules
    .map((m) => ({ ...m, scope: access.permissions.get(`${m.code}:view`) as Scope | undefined }))
    .filter((m) => m.scope);

  return (
    <>
      <PageHeader title="Overview" subtitle="Settings, people and access for Minimal Stroke OS. Every change here is recorded in the audit trail." />
      <div className="grid grid-cols-2 gap-3 md:grid-cols-3">
        <Stat label="People" value={counts.users ?? '–'} note={`${counts.mapped ?? '–'} have an OS role`} />
        <Stat label="Role templates" value={counts.roles ?? '–'} note="From the signed JD pack" />
        <Stat label="Brands · Plants" value={`${counts.brands ?? '–'} · ${counts.plants ?? '–'}`} />
        <Stat label="Modules on for everyone" value={counts.flagsOn ?? '–'} note="Each module starts switched off" />
      </div>
      <div className="mt-6 grid gap-4 md:grid-cols-2">
        <Card title="Next steps">
          <ol className="list-decimal space-y-2 pl-5 text-sm">
            <li>Give each person a role template in <Link className="font-semibold underline" href="/studio/users">Users &amp; access</Link>.</li>
            <li>Review the starting permissions in <Link className="font-semibold underline" href="/studio/roles">Role templates</Link>.</li>
            <li>Check brands, series and plants in <Link className="font-semibold underline" href="/studio/organisation">Brands &amp; plants</Link>.</li>
            <li>Confirm number formats in <Link className="font-semibold underline" href="/studio/numbering">Document numbering</Link>.</li>
          </ol>
        </Card>
        <Card title="What you can open">
          {access.isSuperAdmin ? (
            <p className="text-sm">You are the Super Admin: you can see and change everything.</p>
          ) : (
            <div className="flex flex-wrap gap-2">
              {mine.length === 0 && <p className="text-sm text-ms-muted">No modules yet.</p>}
              {mine.map((m) => <Badge key={m.code}>{m.name} · {SCOPE_LABEL[m.scope!]}</Badge>)}
            </div>
          )}
        </Card>
      </div>
    </>
  );
}
