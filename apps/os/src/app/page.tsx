"use client";

// Start page. Where Minimal Stroke OS is installed, everyone with a role (and the Super Admin) lands on My day;
// everyone else, and the live SalaryBox database before the launch, goes to SalaryBox as before.
import { useEffect } from 'react';
import { useRouter } from 'next/navigation';
import useStore from '@/store';
import { supabase } from '@/lib/supabase';

export default function Home() {
  const { session, userRole } = useStore();
  const router = useRouter();

  useEffect(() => {
    if (!session) { router.push('/login'); return; }
    let alive = true;
    supabase.rpc('os_my_menu').then(({ data, error }) => {
      if (!alive) return;
      const m = data as { role_code: string | null; user_type: string | null; super_admin: boolean } | null;
      if (!error && m && m.user_type && m.user_type !== 'staff') { router.push('/p'); return; }
      if (!error && m && (m.super_admin || m.role_code)) { router.push('/home'); return; }
      if (userRole === 'Employee') router.push('/dashboard');
      else router.push('/admin');
    });
    return () => { alive = false; };
  }, [session, userRole, router]);

  return (
    <div className="min-h-screen bg-slate-950 flex items-center justify-center text-sky-400">
       <span className="font-bold">Opening Minimal Stroke…</span>
    </div>
  );
}
