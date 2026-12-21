import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import PurchaseShell from './PurchaseShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Purchase · Minimal Stroke OS' };

export default function PurchaseLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className={manrope.variable}>
      <PurchaseShell>{children}</PurchaseShell>
    </div>
  );
}
