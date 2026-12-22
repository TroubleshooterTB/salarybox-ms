import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import MarketingShell from './MarketingShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Marketing · Minimal Stroke OS' };

export default function MarketingLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className={manrope.variable}>
      <MarketingShell>{children}</MarketingShell>
    </div>
  );
}
