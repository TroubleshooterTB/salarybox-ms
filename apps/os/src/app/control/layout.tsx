import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import WorkspaceShell from '@/components/os/WorkspaceShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Control · Minimal Stroke OS' };

// Open to every staff login; each page and the database decide who sees what.
export default function Layout({ children }: { children: React.ReactNode }) {
  return (
    <div className={manrope.variable}>
      <WorkspaceShell title="Control" feature="" nav={[]}>{children}</WorkspaceShell>
    </div>
  );
}
