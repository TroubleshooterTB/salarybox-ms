import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import SalesShell from './SalesShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Sales · Minimal Stroke OS' };

export default function SalesLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className={manrope.variable}>
      <SalesShell>{children}</SalesShell>
    </div>
  );
}
