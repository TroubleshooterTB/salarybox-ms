import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import DesignShell from './DesignShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Design · Minimal Stroke OS' };

export default function DesignLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className={manrope.variable}>
      <DesignShell>{children}</DesignShell>
    </div>
  );
}
