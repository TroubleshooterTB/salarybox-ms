import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Minimal Stroke Studio · Installation job', robots: { index: false, follow: false } };

export default function JobLayout({ children }: { children: React.ReactNode }) {
  return <div className={`${manrope.variable} ms-os min-h-screen bg-ms-bg font-ms text-ms-ink`} data-theme="light">{children}</div>;
}
