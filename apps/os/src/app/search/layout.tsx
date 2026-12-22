import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import WorkspaceShell from '@/components/os/WorkspaceShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });
export const metadata: Metadata = { title: 'Search · Minimal Stroke OS' };

export default function SearchLayout({ children }: { children: React.ReactNode }) {
  return <div className={manrope.variable}><WorkspaceShell title="Search" feature="" nav={[]}>{children}</WorkspaceShell></div>;
}
