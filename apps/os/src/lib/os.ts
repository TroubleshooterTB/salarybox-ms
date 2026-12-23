'use client';

// Minimal Stroke OS: access checks and shared types for the ERP screens.
// The database enforces every rule (row-level security and server functions); these helpers only decide what to
// show, so a hidden button is never the only protection.

import { useCallback, useEffect, useState } from 'react';
import { supabase } from './supabase';

export type Action = 'view' | 'create' | 'edit' | 'approve' | 'delete' | 'export';
export type Scope = 'own' | 'team' | 'branch' | 'plant' | 'brand' | 'all';
export const ACTIONS: Action[] = ['view', 'create', 'edit', 'approve', 'delete', 'export'];
export const SCOPES: Scope[] = ['own', 'team', 'branch', 'plant', 'brand', 'all'];
export const SCOPE_LABEL: Record<Scope, string> = {
  own: 'Own', team: 'Team', branch: 'Branch', plant: 'Plant', brand: 'Brand', all: 'All',
};

export interface OsAccess {
  loading: boolean;
  /** false when this database has no Minimal Stroke OS tables yet (e.g. live SalaryBox before launch) */
  available: boolean;
  enabled: boolean;
  isSuperAdmin: boolean;
  permissions: Map<string, Scope>;
  can: (module: string, action: Action) => boolean;
  reload: () => void;
}

export function useOsAccess(feature = 'admin_studio', userRole?: string | null): OsAccess {
  const [state, setState] = useState({ loading: true, available: false, enabled: false, perms: new Map<string, Scope>(), superAdmin: null as boolean | null });
  const [tick, setTick] = useState(0);

  useEffect(() => {
    let alive = true;
    (async () => {
      const [flag, perms, sa] = await Promise.all([
        supabase.rpc('os_feature_enabled', { p_key: feature }),
        supabase.rpc('os_my_permissions'),
        supabase.rpc('os_am_super_admin'),
      ]);
      if (!alive) return;
      if (flag.error) {
        setState({ loading: false, available: false, enabled: false, perms: new Map(), superAdmin: null });
        return;
      }
      const map = new Map<string, Scope>();
      for (const p of (perms.data as { module_code: string; action: string; scope: Scope }[]) || []) {
        map.set(`${p.module_code}:${p.action}`, p.scope);
      }
      setState({ loading: false, available: true, enabled: flag.data === true, perms: map, superAdmin: sa.error ? null : sa.data === true });
    })();
    return () => { alive = false; };
  }, [feature, tick]);

  // A SalaryBox Super Admin is an OS Super Admin only when the OS says so (GM/MD role or no OS role).
  // Until the database has that check, fall back to the SalaryBox role.
  const isSuperAdmin = state.superAdmin ?? userRole === 'Super Admin';
  // Display only: the database decides what is really allowed.
  const can = useCallback((module: string, action: Action) => isSuperAdmin || state.perms.has(`${module}:${action}`), [state.perms, isSuperAdmin]);
  return {
    loading: state.loading,
    available: state.available,
    enabled: state.enabled,
    isSuperAdmin,
    permissions: state.perms,
    can,
    reload: () => setTick((t) => t + 1),
  };
}

export function errorText(e: unknown): string {
  if (!e) return '';
  if (typeof e === 'string') return e;
  const m = (e as { message?: string }).message || String(e);
  if (/row-level security|permission denied/i.test(m)) return 'You do not have permission to make this change.';
  return m;
}
