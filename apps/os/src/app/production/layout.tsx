import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import ProductionShell from './ProductionShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Production · Minimal Stroke OS' };

export default function ProductionLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className={manrope.variable}>
      <ProductionShell>{children}</ProductionShell>
    </div>
  );
}
