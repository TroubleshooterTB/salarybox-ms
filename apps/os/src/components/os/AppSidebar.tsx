'use client';
// The one sidebar for the whole app: search, "+ New", My day, then every area the person may open. The area of the
// current page is open; others open with a tap. Shown by every workspace and by Admin Studio.
import Link from 'next/link';
import { usePathname, useRouter } from 'next/navigation';
import { useEffect, useMemo, useRef, useState } from 'react';
import useStore from '@/store';
import { supabase } from '@/lib/supabase';
import type { OsAccess } from '@/lib/os';
import { AREAS, MY_PAGES, NEW_ACTIONS, currentArea, isActive, type MenuPage } from '@/lib/menu';
import { trainingUrl } from '@/components/os/HelpBar';
import { AREA_ICON, PAGE_ICON } from '@/lib/menuIcons';
import { ChevronDown, ChevronRight, LogOut, Moon, Plus, Search, Sun, X, CalendarDays } from 'lucide-react';

export interface MyMenu { features: string[]; role_code: string | null; role_name: string | null; user_type: string | null; super_admin: boolean }
let cached: { uid: string; menu: MyMenu } | null = null;

export function useMyMenu(): MyMenu | null {
  const { session } = useStore();
  const uid = session?.user?.id || '';
  const [menu, setMenu] = useState<MyMenu | null>(cached && cached.uid === uid ? cached.menu : null);
  useEffect(() => {
    if (!uid) return;
    if (cached && cached.uid === uid) { setMenu(cached.menu); return; }
    supabase.rpc('os_my_menu').then(({ data }) => {
      if (!data) return;
      cached = { uid, menu: data as MyMenu };
      setMenu(data as MyMenu);
    });
  }, [uid]);
  return menu;
}

export function useVisibleAreas(access: OsAccess) {
  const menu = useMyMenu();
  return useMemo(() => {
    if (!menu) return [];
    const allowed = (p: MenuPage) => (!p.module || access.can(p.module, p.action || 'view'))
      && (!p.wide || !p.module || access.isSuperAdmin || access.permissions.get(`${p.module}:${p.action || 'view'}`) !== 'own');
    return AREAS
      .filter((a) => menu.super_admin || menu.features.includes(a.feature))
      .map((a) => ({ ...a, pages: a.pages.filter(allowed) }))
      .filter((a) => a.pages.length > 0 && (!a.module || access.can(a.module, a.action || 'view')));
  }, [menu, access]);
}

export default function AppSidebar({ access, theme, toggleTheme, onClose }:
  { access: OsAccess; theme: 'light' | 'dark'; toggleTheme: () => void; onClose: () => void }) {
  const pathname = usePathname();
  const router = useRouter();
  const { session, userProfile } = useStore();
  const menu = useMyMenu();
  const areas = useVisibleAreas(access);
  const here = currentArea(pathname);
  const [open, setOpen] = useState<Record<string, boolean>>({});
  const [q, setQ] = useState('');
  const [newOpen, setNewOpen] = useState(false);
  const newRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    try { setOpen(JSON.parse(localStorage.getItem('ms-os-menu-open') || '{}')); } catch { /* none */ }
  }, []);
  useEffect(() => {
    const close = (e: MouseEvent) => { if (newRef.current && !newRef.current.contains(e.target as Node)) setNewOpen(false); };
    document.addEventListener('mousedown', close);
    return () => document.removeEventListener('mousedown', close);
  }, []);
  const [more, setMore] = useState<Record<string, boolean>>({});
  const toggle = (k: string) => {
    const next = { ...open, [k]: !(open[k] ?? k === here) };
    setOpen(next); localStorage.setItem('ms-os-menu-open', JSON.stringify(next));
  };
  const news = NEW_ACTIONS.filter((n) => (!n.feature || menu?.super_admin || menu?.features.includes(n.feature)) && (!n.module || access.can(n.module, n.action || 'view')));

  const link = (p: MenuPage, indent = false) => {
    const active = isActive(pathname, p);
    const Icon = !indent ? PAGE_ICON[p.href] : undefined;
    return (
      <Link key={p.href + p.label} href={p.href} onClick={onClose}
        className={`flex items-center gap-2.5 rounded-[10px] py-2 pr-3 text-[13px] font-semibold transition ${indent ? 'ml-[22px] border-l border-ms-line pl-4' : 'pl-3'} ${active ? 'bg-ms-accent-soft text-ms-accent' : 'text-ms-side-muted hover:bg-ms-surface-2 hover:text-ms-side-ink'}`}>
        {Icon && <Icon className="h-[18px] w-[18px] shrink-0" strokeWidth={2} />}
        <span className="truncate">{p.label}</span>
      </Link>
    );
  };

  return (
    <>
      <div className="flex items-center justify-between px-5 pb-4 pt-6">
        <Link href="/home" onClick={onClose} className="flex items-center gap-2.5">
          <span className="flex h-9 w-9 items-center justify-center rounded-[10px] bg-ms-accent text-sm font-extrabold text-white shadow-ms">MS</span>
          <span className="leading-tight">
            <span className="block text-[15px] font-extrabold tracking-tight text-ms-side-ink">Minimal Stroke</span>
            <span className="block text-[11px] font-semibold text-ms-side-muted">Operating system</span>
          </span>
        </Link>
        <button className="text-ms-side-muted md:hidden" onClick={onClose} aria-label="Close menu"><X className="h-5 w-5" /></button>
      </div>
      <div className="space-y-2 px-4 pb-3">
        <form className="relative" onSubmit={(e) => { e.preventDefault(); if (q.trim()) { router.push(`/search?q=${encodeURIComponent(q.trim())}`); onClose(); } }}>
          <Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-ms-side-muted" />
          <input value={q} onChange={(e) => setQ(e.target.value)} data-tour="search" placeholder="Search anything…"
            className="w-full rounded-full border border-ms-line bg-ms-surface-2 py-2 pl-9 pr-3 text-[13px] text-ms-side-ink placeholder:text-ms-side-muted focus:border-ms-accent focus:outline-none focus:ring-4 focus:ring-ms-accent-soft" />
        </form>
        {news.length > 0 && (
          <div className="relative" ref={newRef}>
            <button data-tour="create" onClick={() => setNewOpen((v) => !v)}
              className="flex w-full items-center justify-center gap-1.5 rounded-full bg-ms-accent px-3 py-2 text-[13px] font-bold text-white shadow-ms transition hover:brightness-95">
              <Plus className="h-4 w-4" strokeWidth={2.5} /> Create new</button>
            {newOpen && (
              <div className="absolute left-0 right-0 z-50 mt-2 overflow-hidden rounded-ms border border-ms-line bg-ms-surface py-1 shadow-ms-lg">
                {news.map((n) => (
                  <Link key={n.href + n.label} href={n.href} onClick={() => { setNewOpen(false); onClose(); }}
                    className="block px-4 py-2 text-[13px] font-semibold text-ms-ink hover:bg-ms-accent-soft hover:text-ms-accent">{n.label}</Link>
                ))}
              </div>
            )}
          </div>
        )}
      </div>
      <nav className="flex-1 space-y-0.5 overflow-y-auto px-3 pb-4">
        {menu?.user_type === 'staff' || menu?.super_admin || !menu ? MY_PAGES.map((p) => link(p)) : null}
        {areas.length > 0 && <div className="px-3 pb-1.5 pt-5 text-[10px] font-bold uppercase tracking-[0.14em] text-ms-side-muted">Work areas</div>}
        {areas.map((a) => {
          const isOpen = open[a.key] ?? a.key === here;
          const Icon = AREA_ICON[a.key] || CalendarDays;
          const mine = a.key === here;
          return (
            <div key={a.key}>
              <button onClick={() => toggle(a.key)}
                className={`flex w-full items-center gap-2.5 rounded-[10px] px-3 py-2 text-left text-[13px] font-semibold transition ${mine ? 'text-ms-side-ink' : 'text-ms-side-muted hover:bg-ms-surface-2 hover:text-ms-side-ink'}`}>
                <span className={`flex h-7 w-7 shrink-0 items-center justify-center rounded-[8px] ${mine ? 'bg-ms-accent text-white' : 'bg-ms-surface-2 text-ms-side-muted'}`}><Icon className="h-4 w-4" /></span>
                <span className="flex-1 truncate">{a.label}</span>
                {isOpen ? <ChevronDown className="h-4 w-4 text-ms-side-muted" /> : <ChevronRight className="h-4 w-4 text-ms-side-muted" />}
              </button>
              {isOpen && (() => {
                const main = a.pages.filter((p) => !p.more), extra = a.pages.filter((p) => p.more);
                const showMore = more[a.key] || extra.some((p) => isActive(pathname, p));
                return (
                  <div className="space-y-0.5 pb-2 pt-0.5">
                    {main.map((p) => link(p, true))}
                    {extra.length > 0 && (showMore ? extra.map((p) => link(p, true)) : (
                      <button onClick={() => setMore({ ...more, [a.key]: true })}
                        className="ml-[22px] flex items-center gap-1 border-l border-ms-line py-2 pl-4 text-[12px] font-bold text-ms-side-muted hover:text-ms-accent">
                        More ({extra.length}) <ChevronDown className="h-3.5 w-3.5" /></button>
                    ))}
                  </div>
                );
              })()}
            </div>
          );
        })}
      </nav>
      <div className="border-t border-ms-line px-4 py-4">
        <div className="flex items-center gap-3">
          <span className="flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-ms-accent-soft text-sm font-bold text-ms-accent">
            {(userProfile?.full_name || session?.user?.email || '?').trim().split(/\s+/).map((w: string) => w[0]).slice(0, 2).join('').toUpperCase()}
          </span>
          <div className="min-w-0 flex-1 text-xs">
            <div className="truncate font-bold text-ms-side-ink">{userProfile?.full_name || session?.user?.email}</div>
            <div className="truncate text-ms-side-muted">{menu?.role_name || (menu?.super_admin ? 'Super Admin' : '')}{menu?.super_admin && menu?.role_name ? ' · Super Admin' : ''}</div>
          </div>
          <button onClick={toggleTheme} className="rounded-full p-1.5 text-ms-side-muted hover:bg-ms-surface-2 hover:text-ms-side-ink" aria-label="Switch theme">
            {theme === 'light' ? <Moon className="h-4 w-4" /> : <Sun className="h-4 w-4" />}</button>
          <button onClick={() => supabase.auth.signOut()} className="rounded-full p-1.5 text-ms-side-muted hover:bg-ms-surface-2 hover:text-ms-side-ink" aria-label="Sign out"><LogOut className="h-4 w-4" /></button>
        </div>
        <div className="mt-2 flex flex-wrap gap-x-3 pl-12 text-[11px] font-semibold text-ms-side-muted">
          <Link href="/dashboard" className="hover:text-ms-accent">Attendance & leave</Link>
          {trainingUrl && <a href={trainingUrl} className="hover:text-ms-accent">Practice copy</a>}
        </div>
      </div>
    </>
  );
}
