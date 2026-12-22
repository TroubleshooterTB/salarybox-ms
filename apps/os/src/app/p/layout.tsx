import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import PartnerShell from './PartnerShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Partner portal · Minimal Stroke' };

export default function PartnerLayout({ children }: { children: React.ReactNode }) {
  return <div className={manrope.variable}><PartnerShell>{children}</PartnerShell></div>;
}
