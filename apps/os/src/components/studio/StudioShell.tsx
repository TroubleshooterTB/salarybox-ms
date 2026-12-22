'use client';

import Link from 'next/link';
import AppSidebar from '@/components/os/AppSidebar';
import { usePathname, useRouter } from 'next/navigation';
import { createContext, useContext, useEffect, useState } from 'react';
import useStore from '@/store';
import { useOsAccess, type OsAccess } from '@/lib/os';
import HelpBar, { TrainingBanner } from '@/components/os/HelpBar';

const NAV = [
  { href: '/studio', label: 'Overview', module: null },
  { href: '/studio/users', label: 'Users & access', module: 'studio.users' },
  { href: '/studio/roles', label: 'Role templates', module: 'studio.users' },
  { href: '/studio/organisation', label: 'Brands & plants', module: 'studio.settings' },
  { href: '/studio/numbering', label: 'Document numbering', module: 'studio.settings' },
  { href: '/studio/sales', label: 'Sales settings', module: 'studio.settings' },
  { href: '/studio/inbox', label: 'Inbox channels', module: 'studio.settings' },
  { href: '/studio/features', label: 'Feature switches', module: 'studio.settings' },
  { href: '/studio/notifications', label: 'Notifications', module: 'studio.settings' },
  { href: '/studio/catalogue', label: 'Catalogue & finishes', module: 'catalogue' },
  { href: '/studio/imports', label: 'Data imports', module: 'studio.settings' },
  { href: '/studio/audit', label: 'Audit trail', module: 'studio.audit' },
  { href: '/studio/connections', label: 'Connections', module: 'studio.settings' },
  { href: '/studio/odoo-archive', label: 'Odoo archive', module: 'studio.settings' },
  { href: '/studio/health', label: 'System health', module: 'studio.settings' },
  { href: '/studio/devices', label: 'Devices', module: 'studio.users' },
  { href: '/studio/try-as', label: 'Try as a person', module: 'studio.users' },
];

const AccessContext = createContext<OsAccess | null>(null);
export function useStudioAccess() {
  const a = useContext(AccessContext);
  if (!a) throw new Error('useStudioAccess outside StudioShell');
  return a;
}

export default function StudioShell({ children }: { children: React.ReactNode }) {
  const { session, userRole, userProfile } = useStore();
  const router = useRouter();
  const pathname = usePathname();
  const access = useOsAccess('admin_studio', userRole);
  const [theme, setTheme] = useState<'light' | 'dark'>('light');
  const [menuOpen, setMenuOpen] = useState(false);

  useEffect(() => {
    const t = localStorage.getItem('ms-os-theme');
    if (t === 'dark' || t === 'light') setTheme(t);
  }, []);
  useEffect(() => { if (!session) router.push('/login'); }, [session, router]);
  useEffect(() => setMenuOpen(false), [pathname]);

  const toggleTheme = () => {
    const next = theme === 'light' ? 'dark' : 'light';
    setTheme(next);
    localStorage.setItem('ms-os-theme', next);
  };

  let body: React.ReactNode = children;
  if (!session || access.loading) {
    body = <p className="text-sm text-ms-muted">Loading…</p>;
  } else if (!access.available) {
    body = <Blocked title="Admin Studio isn't installed on this database yet"
      text="It arrives with the Minimal Stroke OS launch. Use the staging site to try it." />;
  } else if (!access.enabled) {
    body = <Blocked title="Admin Studio is switched off for you"
      text="The Super Admin can switch it on for you under Feature switches." />;
  }


  return (
    <AccessContext.Provider value={access}>
      <div className="ms-os min-h-screen bg-ms-bg font-ms text-ms-ink" data-theme={theme}>
        <TrainingBanner />
        <div className="flex min-h-screen">
          <aside className={`${menuOpen ? 'fixed inset-0 z-40 flex' : 'hidden'} w-full flex-col border-r border-ms-line bg-ms-side text-ms-side-ink md:sticky md:top-0 md:flex md:h-screen md:w-[264px] md:shrink-0 print:hidden`}>
            <AppSidebar access={access} theme={theme} toggleTheme={toggleTheme} onClose={() => setMenuOpen(false)} />
          </aside>
          <div className="min-w-0 flex-1">
            <div className="flex items-center justify-between border-b border-ms-line px-4 py-3 md:hidden">
              <button onClick={() => setMenuOpen(true)} className="flex items-center gap-1.5 rounded-full border border-ms-line bg-ms-surface px-3 py-1.5 text-sm font-semibold shadow-ms">☰ Menu</button>
              <span className="text-sm font-extrabold">Admin Studio</span>
            </div>
            <main className="mx-auto max-w-6xl px-4 pb-20 pt-6 md:px-8 md:pb-20 md:pt-8">{body}</main>
            {session && access.available && <HelpBar />}
          </div>
        </div>
      </div>
    </AccessContext.Provider>
  );
}

function Blocked({ title, text }: { title: string; text: string }) {
  return (
    <div className="mx-auto mt-16 max-w-md rounded-ms border border-ms-line bg-ms-surface p-6 text-center">
      <div className="text-base font-bold">{title}</div>
      <p className="mt-2 text-sm text-ms-muted">{text}</p>
    </div>
  );
}
