import type { Metadata, Viewport } from "next";
import { Inter } from "next/font/google";
import "./globals.css";

const inter = Inter({ subsets: ["latin"] });

export const viewport: Viewport = {
  themeColor: "#020617",
  width: "device-width",
  initialScale: 1,
  maximumScale: 1,
  userScalable: false,
};

export const metadata: Metadata = {
  title: "Minimal Stroke OS",
  description: "Operations & Attendance Dashboard",
  manifest: "/manifest.json",
  appleWebApp: {
    capable: true,
    statusBarStyle: "black-translucent",
    title: "Minimal Stroke OS",
  },
  formatDetection: {
    telephone: false,
  },
};

import AuthProvider from "@/components/auth/AuthProvider";
import TryAsBanner from "@/components/os/TryAsBanner";
import OfflineSupport from "@/components/offline/OfflineSupport";
import LoadErrorNotice from "@/components/os/LoadErrorNotice";
import HideBrokenImages from "@/components/os/HideBrokenImages";

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="en">
      <head>
        <link rel="icon" href="/favicon.ico" />
        <link rel="apple-touch-icon" href="/icons/ms_icon.svg" />
      </head>
      <body className={`${inter.className} bg-slate-950 text-slate-100 min-h-screen`}>
        <AuthProvider>
          {children}
          <TryAsBanner />
          <OfflineSupport />
          <LoadErrorNotice />
          <HideBrokenImages />
        </AuthProvider>
      </body>
    </html>
  );
}
