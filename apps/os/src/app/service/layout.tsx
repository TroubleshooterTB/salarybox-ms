import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import ServiceShell from './ServiceShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'After-sales · Minimal Stroke OS' };

export default function ServiceLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className={manrope.variable}>
      <ServiceShell>{children}</ServiceShell>
    </div>
  );
}
