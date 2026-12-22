"use client";

import LoginForm from '@/components/auth/LoginForm';
import useStore from '@/store';
import { useRouter } from 'next/navigation';
import { useEffect } from 'react';

export default function LoginPage() {
  const { session, userRole } = useStore();
  const router = useRouter();

  useEffect(() => {
    // The start page decides: My day for Minimal Stroke OS roles, SalaryBox for everyone else.
    if (session) router.push('/');
  }, [session, userRole, router]);

  return (
    <div className="min-h-screen flex items-center justify-center bg-slate-950 px-4">
      <div className="w-full max-w-md">
        <LoginForm />
      </div>
    </div>
  );
}
