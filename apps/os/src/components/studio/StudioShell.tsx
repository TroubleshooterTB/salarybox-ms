'use client';

import Link from 'next/link';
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

  const nav = NAV.filter((n) => !n.module || access.can(n.module, 'view'));

  return (
    <AccessContext.Provider value={access}>
      <div className="ms-os min-h-screen bg-ms-bg font-ms text-ms-ink" data-theme={theme}>
        <TrainingBanner />
        <div className="flex min-h-screen">
          <aside className={`${menuOpen ? 'fixed inset-0 z-40 flex' : 'hidden'} w-full flex-col bg-ms-side text-ms-side-ink md:static md:flex md:w-60 md:shrink-0`}>
            <div className="flex items-center justify-between px-5 py-5">
              <div>
                <div className="text-[15px] font-extrabold tracking-tight">Minimal Stroke OS</div>
                <div className="text-[11px] font-semibold uppercase tracking-widest text-ms-side-muted">Admin Studio</div>
              </div>
              <button className="text-ms-side-muted md:hidden" onClick={() => setMenuOpen(false)} aria-label="Close menu">✕</button>
            </div>
            <nav className="flex-1 space-y-0.5 px-3">
              {access.enabled && nav.map((n) => {
                const active = n.href === '/studio' ? pathname === '/studio' : pathname?.startsWith(n.href);
                return (
                  <Link key={n.href} href={n.href}
                    className={`flex items-center gap-2 rounded-ms px-3 py-2 text-sm font-semibold transition ${active ? 'bg-white/10 text-white' : 'text-ms-side-muted hover:text-white'}`}>
                    <span className={`h-1.5 w-1.5 rounded-full ${active ? 'bg-ms-side-active' : 'bg-transparent'}`} />
                    {n.label}
                  </Link>
                );
              })}
            </nav>
            <div className="space-y-2 border-t border-white/10 px-5 py-4 text-xs text-ms-side-muted">
              <div className="truncate font-semibold text-ms-side-ink">{userProfile?.full_name || session?.user?.email}</div>
              <div>{userRole}</div>
              <div className="flex gap-3 pt-1">
                <button onClick={toggleTheme} className="hover:text-white">{theme === 'light' ? 'Dark theme' : 'Light theme'}</button>
                <Link href="/admin" className="hover:text-white">SalaryBox admin</Link>
              </div>
            </div>
          </aside>
          <div className="min-w-0 flex-1">
            <div className="flex items-center justify-between border-b border-ms-line px-4 py-3 md:hidden">
              <button onClick={() => setMenuOpen(true)} className="text-sm font-semibold">☰ Menu</button>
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
