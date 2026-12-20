import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import OrdersShell from './OrdersShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Orders · Minimal Stroke OS' };

export default function OrdersLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className={manrope.variable}>
      <OrdersShell>{children}</OrdersShell>
    </div>
  );
}
