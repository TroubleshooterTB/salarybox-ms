import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import WorkspaceShell from '@/components/os/WorkspaceShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'My page · Minimal Stroke OS' };

export default function MeLayout({ children }: { children: React.ReactNode }) {
  return <div className={manrope.variable}><WorkspaceShell title="My page" feature="" nav={[{ href: '/me', label: 'My page', exact: true }, { href: '/me/role', label: 'My role' }, { href: '/me/team', label: 'Thanks and celebrations' }, { href: '/orders/tasks', label: 'My tasks' }]}>{children}</WorkspaceShell></div>;
}
