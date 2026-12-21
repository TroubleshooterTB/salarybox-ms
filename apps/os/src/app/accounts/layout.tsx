import type { Metadata } from 'next';
import { Manrope } from 'next/font/google';
import '@ms/ui/tokens.css';
import AccountsShell from './AccountsShell';

const manrope = Manrope({ subsets: ['latin'], weight: ['400', '500', '600', '700', '800'], variable: '--ms-font-loaded' });

export const metadata: Metadata = { title: 'Accounts · Minimal Stroke OS' };

export default function AccountsLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className={manrope.variable}>
      <AccountsShell>{children}</AccountsShell>
    </div>
  );
}
