import type { Metadata, Viewport } from 'next';
import { Manrope, Noto_Sans_Devanagari } from 'next/font/google';
import '@ms/ui/tokens.css';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '600', '700', '800'], variable: '--ms-font-loaded' });
const deva = Noto_Sans_Devanagari({ subsets: ['devanagari'], weight: ['400', '600', '700'], variable: '--ms-font-deva' });

export const metadata: Metadata = { title: 'Minimal Stroke · Factory tablet', robots: { index: false, follow: false } };
export const viewport: Viewport = { width: 'device-width', initialScale: 1, themeColor: '#121316' };

export default function KioskLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className={`${manrope.variable} ${deva.variable} ms-os min-h-screen bg-ms-bg text-ms-ink`} data-theme="light"
      style={{ fontFamily: 'var(--ms-font-loaded), var(--ms-font-deva), system-ui, sans-serif' }}>
      {children}
    </div>
  );
}
