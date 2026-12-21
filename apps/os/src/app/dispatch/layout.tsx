import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import DispatchShell from './DispatchShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Dispatch · Minimal Stroke OS' };

export default function DispatchLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className={manrope.variable}>
      <DispatchShell>{children}</DispatchShell>
    </div>
  );
}
