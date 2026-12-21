import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import CostingShell from './CostingShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Costing · Minimal Stroke OS' };

export default function CostingLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className={manrope.variable}>
      <CostingShell>{children}</CostingShell>
    </div>
  );
}
