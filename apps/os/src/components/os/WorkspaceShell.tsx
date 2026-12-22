'use client';

// Shell for a Minimal Stroke OS workspace (Sales, and later Operations, Factory, …): dark sidebar, theme switch,
// feature-switch gate. Same look as the Admin Studio.

import Link from 'next/link';
import { usePathname, useRouter } from 'next/navigation';
import { createContext, useContext, useEffect, useState } from 'react';
import useStore from '@/store';
import { useOsAccess, type Action, type OsAccess } from '@/lib/os';
import HelpBar, { TrainingBanner, trainingUrl, useDeviceCheck } from '@/components/os/HelpBar';

export interface NavItem { href: string; label: string; module?: string | null; action?: Action; exact?: boolean }

const AccessContext = createContext<OsAccess | null>(null);
export function useWorkspaceAccess() {
  const a = useContext(AccessContext);
  if (!a) throw new Error('useWorkspaceAccess outside WorkspaceShell');
  return a;
}

const WORKSPACES: { href: string; label: string; module: string | null; action?: Action }[] = [
  { href: '/sales', label: 'Sales', module: 'sales.leads' },
  { href: '/orders', label: 'Orders', module: 'sales.orders' },
  { href: '/orders/tasks', label: 'My tasks', module: null },
  { href: '/design', label: 'Design', module: 'design' },
  { href: '/costing', label: 'Costing', module: 'costing' },
  { href: '/production', label: 'Production', module: 'production' },
  { href: '/purchase', label: 'Purchase', module: 'purchase' },
  { href: '/stores', label: 'Stores', module: 'inventory' },
  { href: '/dispatch', label: 'Dispatch', module: 'dispatch' },
  { href: '/dispatch/install', label: 'Installations', module: 'installation' },
  { href: '/accounts', label: 'Accounts', module: 'accounts' },
  { href: '/service', label: 'After-sales', module: 'service' },
  { href: '/mis', label: 'Reports', module: 'mis.reports' },
  { href: '/marketing', label: 'Marketing', module: 'marketing' },
  { href: '/hr', label: 'HR', module: 'hr.recruitment' },
  { href: '/me', label: 'My page', module: null },
  { href: '/office', label: 'Office', module: 'office' },
  { href: '/office/gate', label: 'Gate log', module: 'office', action: 'create' },
  { href: '/network', label: 'Partners', module: 'partners' },
  { href: '/ideas', label: 'Ideas', module: null },
  { href: '/studio', label: 'Admin Studio', module: 'studio.settings' },
];

/** `feature` is the feature switch that opens the workspace; pass an empty string for pages every staff member has. */
export default function WorkspaceShell({ title, feature, nav, children }:
  { title: string; feature: string; nav: NavItem[]; children: React.ReactNode }) {
  const gated = feature !== '';
  const { session, userRole, userProfile } = useStore();
  const router = useRouter();
  const pathname = usePathname();
  const access = useOsAccess(feature, userRole);
  const [theme, setTheme] = useState<'light' | 'dark'>('light');
  const [menuOpen, setMenuOpen] = useState(false);
  const device = useDeviceCheck(!!session && access.available);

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
    body = <Blocked title={`${title} isn't installed on this database yet`}
      text="It arrives with the Minimal Stroke OS launch. Use the staging site to try it." />;
  } else if (device !== 'ok') {
    body = <Blocked title={device === 'blocked' ? 'This device is blocked' : 'This device is waiting for approval'}
      text={device === 'blocked' ? 'Ask the Super Admin if you think this is a mistake.' : 'The Super Admin has been told. Once they approve it in Admin Studio → Devices, reload this page.'} />;
  } else if (gated && !access.enabled) {
    body = <Blocked title={`${title} is switched off for you`}
      text="The Super Admin can switch it on for you in Admin Studio → Feature switches." />;
  }

  const items = nav.filter((n) => !n.module || access.can(n.module, n.action || 'view'));
  const others = WORKSPACES.filter((w) => !pathname?.startsWith(w.href) && (!w.module || access.can(w.module, w.action || 'view'))
    && !(w.href === '/orders/tasks' && pathname?.startsWith('/orders')));

  return (
    <AccessContext.Provider value={access}>
      <div className="ms-os min-h-screen bg-ms-bg font-ms text-ms-ink" data-theme={theme}>
        <TrainingBanner />
        <div className="flex min-h-screen">
          <aside className={`${menuOpen ? 'fixed inset-0 z-40 flex' : 'hidden'} w-full flex-col bg-ms-side text-ms-side-ink md:sticky md:top-0 md:flex md:h-screen md:w-56 md:shrink-0 print:hidden`}>
            <div className="flex items-center justify-between px-5 py-5">
              <div>
                <div className="text-[15px] font-extrabold tracking-tight">Minimal Stroke OS</div>
                <div className="text-[11px] font-semibold uppercase tracking-widest text-ms-side-muted">{title}</div>
              </div>
              <button className="text-ms-side-muted md:hidden" onClick={() => setMenuOpen(false)} aria-label="Close menu">✕</button>
            </div>
            <nav className="flex-1 space-y-0.5 overflow-y-auto px-3">
              {(access.enabled || !gated) && items.map((n) => {
                const active = n.exact ? pathname === n.href : pathname?.startsWith(n.href);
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
              <div className="flex flex-wrap gap-x-3 gap-y-1 pt-1">
                <button onClick={toggleTheme} className="hover:text-white">{theme === 'light' ? 'Dark theme' : 'Light theme'}</button>
                {others.map((w) => <Link key={w.href} href={w.href} className="hover:text-white">{w.label}</Link>)}
                {trainingUrl && <a href={trainingUrl} className="hover:text-white">Practice (training copy)</a>}
                <Link href="/" className="hover:text-white">SalaryBox</Link>
              </div>
            </div>
          </aside>
          <div className="min-w-0 flex-1">
            <div className="sticky top-0 z-30 flex items-center justify-between border-b border-ms-line bg-ms-bg px-4 py-3 md:hidden print:hidden">
              <button onClick={() => setMenuOpen(true)} className="text-sm font-semibold">☰ Menu</button>
              <span className="text-sm font-extrabold">{title}</span>
            </div>
            <main className="mx-auto max-w-7xl px-4 pb-20 pt-5 md:px-8 md:pb-20 md:pt-8 print:max-w-none print:p-0">{body}</main>
            {session && access.available && device === 'ok' && <HelpBar />}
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
