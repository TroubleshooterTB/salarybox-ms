'use client';

// Shell of the partner portal (dealers, franchises, export partners, architects): a plain top bar with the
// partner's name and a short menu. Partner staff see MRP only; the menu hides the account for them.
import Link from 'next/link';
import { usePathname, useRouter } from 'next/navigation';
import { createContext, useCallback, useContext, useEffect, useState } from 'react';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { readCart, type Exposure, type PartnerOrderRow, type PartnerStatus, type PartnerType } from '@/lib/partners';

export interface PartnerHome {
  partner: { id: string; name: string; type: PartnerType; status: PartnerStatus; city: string | null; agreement_to: string | null };
  owner: boolean;
  user_type: 'partner_owner' | 'partner_staff' | 'architect';
  brands: { brand_id: string; brand: string; discount_pct: number | null; target: number | null; achieved: number | null }[];
  orders: { open: number; on_hold: number; recent: PartnerOrderRow[] };
  account: Exposure | null;
  leads: { open: number; due: number };
}

const Ctx = createContext<{ home: PartnerHome; reload: () => void } | null>(null);
export function usePartner() {
  const c = useContext(Ctx);
  if (!c) throw new Error('usePartner outside PartnerShell');
  return c;
}

export default function PartnerShell({ children }: { children: React.ReactNode }) {
  const { session } = useStore();
  const router = useRouter();
  const pathname = usePathname();
  const [home, setHome] = useState<PartnerHome | null>(null);
  const [err, setErr] = useState('');
  const [cart, setCart] = useState(0);
  const [menu, setMenu] = useState(false);

  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('os_partner_home');
    if (error) setErr(error.message); else setHome(data as PartnerHome);
  }, []);
  useEffect(() => { if (!session) router.push('/login'); else load(); }, [session, router, load]);
  useEffect(() => {
    const n = () => setCart(readCart().reduce((s, l) => s + l.qty, 0));
    n(); window.addEventListener('ms-cart', n); return () => window.removeEventListener('ms-cart', n);
  }, []);
  useEffect(() => setMenu(false), [pathname]);

  let body: React.ReactNode = children;
  if (!session || (!home && !err)) body = <p className="text-sm text-ms-muted">Loading…</p>;
  else if (err) body = (
    <div className="mx-auto mt-16 max-w-md rounded-ms border border-ms-line bg-ms-surface p-6 text-center">
      <div className="text-base font-bold">This page is for our partners</div>
      <p className="mt-2 text-sm text-ms-muted">Your login is not linked to an active dealer, franchise or architect account. Please contact your Minimal Stroke contact.</p>
    </div>
  );

  const arch = home?.user_type === 'architect';
  const nav = !home ? [] : arch ? [
    { href: '/p', label: 'My clients' },
  ] : [
    { href: '/p', label: 'Home' },
    { href: '/p/catalogue', label: 'Catalogue' },
    { href: '/p/price-list', label: 'Price list' },
    { href: '/p/orders', label: 'Orders' },
    { href: '/p/leads', label: 'Leads' },
    { href: '/p/stock', label: 'My stock' },
    { href: '/p/requests', label: 'Requests' },
    ...(home.partner.type.startsWith('franchise') || home.partner.type === 'dealer' ? [{ href: '/p/quotes', label: 'Customer quotes' }] : []),
    ...(home.owner ? [{ href: '/p/account', label: 'Account' }, { href: '/p/team', label: 'Team' }] : []),
  ];
  return (
    <Ctx.Provider value={home ? { home, reload: load } : null}>
      <div className="ms-os min-h-screen bg-ms-bg font-ms text-ms-ink" data-theme="light">
        <header className="sticky top-0 z-30 border-b border-ms-line bg-ms-surface print:hidden">
          <div className="mx-auto flex max-w-6xl items-center justify-between gap-4 px-4 py-3">
            <div className="min-w-0">
              <div className="text-[11px] font-semibold uppercase tracking-widest text-ms-muted">Minimal Stroke · partner portal</div>
              <div className="truncate text-[15px] font-extrabold">{home?.partner.name || ' '}</div>
            </div>
            <nav className="hidden items-center gap-1 md:flex">
              {nav.map((n) => <NavLink key={n.href} href={n.href} label={n.label} active={n.href === '/p' ? pathname === '/p' : !!pathname?.startsWith(n.href)} />)}
              {home && !arch && <NavLink href="/p/cart" label={`Cart${cart ? ` (${cart})` : ''}`} active={pathname === '/p/cart'} />}
            </nav>
            <button className="text-sm font-semibold md:hidden" onClick={() => setMenu(!menu)}>{menu ? 'Close' : '☰ Menu'}{cart ? ` · ${cart}` : ''}</button>
          </div>
          {menu && (
            <nav className="flex flex-col gap-1 border-t border-ms-line px-4 py-2 md:hidden">
              {nav.map((n) => <NavLink key={n.href} href={n.href} label={n.label} active={pathname === n.href} />)}
              {home && !arch && <NavLink href="/p/cart" label={`Cart${cart ? ` (${cart})` : ''}`} active={pathname === '/p/cart'} />}
            </nav>
          )}
        </header>
        {home?.partner.status === 'suspended' && (
          <div className="bg-ms-bad px-4 py-2 text-center text-sm font-semibold text-white">Your account is on hold, so new orders are paused. Please contact us.</div>
        )}
        <main className="mx-auto max-w-6xl px-4 py-5 md:py-8">{body}</main>
      </div>
    </Ctx.Provider>
  );
}

function NavLink({ href, label, active }: { href: string; label: string; active: boolean }) {
  return <Link href={href} className={`rounded-ms px-3 py-2 text-sm font-semibold ${active ? 'bg-ms-surface-2 text-ms-ink' : 'text-ms-muted hover:text-ms-ink'}`}>{label}</Link>;
}
