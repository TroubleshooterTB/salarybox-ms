import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import StudioShell from '@/components/studio/StudioShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Admin Studio · Minimal Stroke OS' };

export default function StudioLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className={manrope.variable}>
      <StudioShell>{children}</StudioShell>
    </div>
  );
}
