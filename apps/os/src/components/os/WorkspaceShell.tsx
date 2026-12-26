'use client';

// Shell for every Minimal Stroke OS screen: the one app sidebar (all areas a person may open), theme switch and the
// feature-switch gate. `nav` is kept for older callers; the menu itself comes from lib/menu.ts.

import NavBar from '@/components/os/NavBar';
import Link from 'next/link';
import { usePathname, useRouter } from 'next/navigation';
import { createContext, useContext, useEffect, useState } from 'react';
import useStore from '@/store';
import { useOsAccess, type Action, type OsAccess } from '@/lib/os';
import HelpBar, { TrainingBanner, useDeviceCheck } from '@/components/os/HelpBar';
import GuidedTour from '@/components/os/GuidedTour';
import ToastHost from '@/components/os/Toast';
import AppSidebar from '@/components/os/AppSidebar';
import { supabase } from '@/lib/supabase';

export interface NavItem { href: string; label: string; module?: string | null; action?: Action; exact?: boolean }

const AccessContext = createContext<OsAccess | null>(null);
export function useWorkspaceAccess() {
  const a = useContext(AccessContext);
  if (!a) throw new Error('useWorkspaceAccess outside WorkspaceShell');
  return a;
}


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
  // Usage view: count this screen once per 10 minutes per browser tab (screen name only, nothing typed).
  useEffect(() => {
    if (!session || !access.available || !pathname) return;
    try {
      const k = 'ms-os-seen:' + pathname; const t = Number(sessionStorage.getItem(k) || 0);
      if (Date.now() - t < 600000) return;
      sessionStorage.setItem(k, String(Date.now()));
    } catch { /* private mode */ }
    supabase.rpc('os_usage_ping', { p_path: pathname }).then(() => undefined, () => undefined);
  }, [session, access.available, pathname]);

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


  return (
    <AccessContext.Provider value={access}>
      <div className="ms-os min-h-screen bg-ms-bg font-ms text-ms-ink" data-theme={theme}>
        <TrainingBanner />
        <div className="flex min-h-screen">
          <aside data-tour="menu" className={`${menuOpen ? 'fixed inset-0 z-40 flex' : 'hidden'} w-full flex-col border-r border-ms-line bg-ms-side text-ms-side-ink md:sticky md:top-0 md:flex md:h-screen md:w-[264px] md:shrink-0 print:hidden`}>
            <AppSidebar access={access} theme={theme} toggleTheme={toggleTheme} onClose={() => setMenuOpen(false)} />
          </aside>
          <div className="min-w-0 flex-1">
            <NavBar title={title} onMenu={() => setMenuOpen(true)} />
            <main className="mx-auto max-w-7xl px-4 pb-20 pt-5 md:px-8 md:pb-20 md:pt-6 print:max-w-none print:p-0">{body}</main>
            {session && access.available && device === 'ok' && <HelpBar />}
            {session && access.available && device === 'ok' && <GuidedTour can={access.can} />}
            <ToastHost />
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
