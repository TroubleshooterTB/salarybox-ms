import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import OfficeShell from './OfficeShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Office · Minimal Stroke OS' };

export default function OfficeLayout({ children }: { children: React.ReactNode }) {
  return <div className={manrope.variable}><OfficeShell>{children}</OfficeShell></div>;
}
