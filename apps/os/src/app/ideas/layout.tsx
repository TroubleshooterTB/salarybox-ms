import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import IdeasShell from './IdeasShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Ideas · Minimal Stroke OS' };

export default function IdeasLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className={manrope.variable}>
      <IdeasShell>{children}</IdeasShell>
    </div>
  );
}
