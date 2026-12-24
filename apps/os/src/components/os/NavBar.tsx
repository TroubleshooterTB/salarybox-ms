'use client';

// The navigation strip at the top of every page: Back, Home (My day) and where you are (area › page).
// On phones it is the sticky top bar with the menu button as well.
import Link from 'next/link';
import { useEffect } from 'react';
import { usePathname, useRouter } from 'next/navigation';
import { ArrowLeft, ChevronRight, Home, Menu } from 'lucide-react';
import { AREAS, MY_PAGES, type MenuPage } from '@/lib/menu';

// Pages opened in this visit (kept across page changes): Back goes back only when there is an earlier page of ours
let visited = 0;
let lastPath = '';

const match = (path: string, p: MenuPage) => path === p.href || (!p.exact && path.startsWith(p.href + '/'));

/** Where this page sits in the menu: its area (if any) and the closest menu page. Links stay live unless it is this page. */
export function crumbsFor(path: string): { label: string; href: string }[] {
  const best = (pages: MenuPage[]) => pages.filter((p) => match(path, p)).sort((a, b) => b.href.length - a.href.length)[0];
  for (const a of AREAS) {
    const page = best(a.pages);
    if (page || path === a.home || path.startsWith(a.home + '/')) {
      const out = [{ label: a.label, href: a.home }];
      if (page && page.href !== a.home) out.push({ label: page.label, href: page.href });
      return out;
    }
  }
  const mine = best(MY_PAGES);
  return mine ? [{ label: mine.label, href: mine.href }] : [];
}

export default function NavBar({ title, onMenu }: { title: string; onMenu: () => void }) {
  const path = usePathname() || '/';
  const router = useRouter();
  const crumbs = crumbsFor(path);
  const atHome = path === '/home';
  useEffect(() => { if (path !== lastPath) { visited += 1; lastPath = path; } }, [path]);
  const back = () => {
    // Back within the app when there is somewhere to go back to; otherwise up one level
    if (visited > 1) router.back();
    else router.push(crumbs.filter((c) => c.href !== path).slice(-1)[0]?.href || '/home');
  };
  const btn = 'inline-flex h-9 items-center gap-1.5 rounded-full border border-ms-line bg-ms-surface px-3 text-sm font-semibold text-ms-ink shadow-ms hover:bg-ms-surface-2';
  return (
    <div className="sticky top-0 z-30 border-b border-ms-line bg-ms-bg/90 backdrop-blur print:hidden">
      <div className="mx-auto flex max-w-7xl items-center gap-2 px-4 py-2 md:px-8">
        <button data-tour="menu-button" onClick={onMenu} className={`${btn} md:hidden`} aria-label="Menu"><Menu className="h-4 w-4" /></button>
        {!atHome && <button onClick={back} className={btn} aria-label="Go back"><ArrowLeft className="h-4 w-4" /><span className="hidden sm:inline">Back</span></button>}
        {!atHome && <Link href="/home" className={btn} aria-label="My day"><Home className="h-4 w-4" /><span className="hidden sm:inline">My day</span></Link>}
        <nav aria-label="You are here" className="ml-1 flex min-w-0 flex-1 items-center gap-1 overflow-hidden text-sm text-ms-muted">
          {crumbs.length ? crumbs.map((c, i) => (
            <span key={i} className={`flex min-w-0 items-center gap-1 ${i < crumbs.length - 2 ? 'hidden sm:flex' : ''}`}>
              {i > 0 && <ChevronRight className="h-3.5 w-3.5 shrink-0" />}
              {c.href !== path
                ? <Link href={c.href} className={`truncate hover:text-ms-ink hover:underline ${i === crumbs.length - 1 ? 'font-semibold text-ms-ink' : ''}`}>{c.label}</Link>
                : <span className="truncate font-semibold text-ms-ink">{c.label}</span>}
            </span>
          )) : <span className="truncate font-semibold text-ms-ink">{title}</span>}
        </nav>
      </div>
    </div>
  );
}
