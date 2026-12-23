import withPWAFunc from 'next-pwa';

const withPWA = withPWAFunc({
  dest: 'public',
  disable: process.env.NODE_ENV === 'development',
  register: true,
  skipWaiting: true,
});

/** @type {import('next').NextConfig} */
const nextConfig = {
  reactStrictMode: true,
  transpilePackages: ['@ms/ui'],
  images: {
    unoptimized: true, 
  },
  // Turbopack is default in Next.js 16 — no config needed.
  // Empty turbopack key silences the webpack conflict warning.
  turbopack: {},
  // Until the GM picks the "one app" day, attendance, leave, payslips and the SalaryBox admin stay in the SalaryBox
  // app: set SALARYBOX_URL (e.g. https://salarybox-ms.vercel.app) on the live OS site and these pages open SalaryBox.
  // Remove it on the "one app" day and the same screens open inside Minimal Stroke OS.
  async redirects() {
    const sb = (process.env.SALARYBOX_URL || '').replace(/\/$/, '');
    if (!sb) return [];
    return [
      { source: '/dashboard', destination: `${sb}/dashboard`, permanent: false },
      { source: '/dashboard/:path*', destination: `${sb}/dashboard/:path*`, permanent: false },
      { source: '/admin', destination: `${sb}/admin`, permanent: false },
      { source: '/admin/:path*', destination: `${sb}/admin/:path*`, permanent: false },
    ];
  },
};

export default withPWA(nextConfig);
