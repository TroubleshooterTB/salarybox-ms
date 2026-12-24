'use client';

import WorkspaceShell from '@/components/os/WorkspaceShell';

export default function ProductsShell({ children }: { children: React.ReactNode }) {
  return <WorkspaceShell title="Products" feature="module_products" nav={[]}>{children}</WorkspaceShell>;
}
