'use client';

import WorkspaceShell from '@/components/os/WorkspaceShell';
import { LangSwitch } from '@/lib/costingLang';

// The menu comes from lib/menu.ts (one menu for the whole app); the language switch sits above every Costing page.
export default function CostingShell({ children }: { children: React.ReactNode }) {
  return (
    <WorkspaceShell title="Costing" feature="module_costing" nav={[]}>
      <div className="mb-3 flex justify-end print:hidden"><LangSwitch /></div>
      {children}
    </WorkspaceShell>
  );
}
