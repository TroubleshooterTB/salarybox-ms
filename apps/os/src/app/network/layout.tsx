import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import NetworkShell from './NetworkShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Partners · Minimal Stroke OS' };

export default function NetworkLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className={manrope.variable}>
      <NetworkShell>{children}</NetworkShell>
    </div>
  );
}
