import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import ProductsShell from './ProductsShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Products · Minimal Stroke OS' };

export default function ProductsLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className={manrope.variable}>
      <ProductsShell>{children}</ProductsShell>
    </div>
  );
}
