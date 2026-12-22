import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import MisShell from './MisShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Reports · Minimal Stroke OS' };

export default function MisLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className={manrope.variable}>
      <MisShell>{children}</MisShell>
    </div>
  );
}
