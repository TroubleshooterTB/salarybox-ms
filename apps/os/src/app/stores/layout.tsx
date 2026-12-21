import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import StoresShell from './StoresShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Stores · Minimal Stroke OS' };

export default function StoresLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className={manrope.variable}>
      <StoresShell>{children}</StoresShell>
    </div>
  );
}
