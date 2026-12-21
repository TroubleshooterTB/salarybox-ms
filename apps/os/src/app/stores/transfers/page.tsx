'use client';

// Transfers: stock moving between plants, to a showroom or to a partner, on a delivery challan. A transfer is drafted,
// sent (the stock is then "on the way") and received at the other end, where any shortage is noted.

import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { PLACE_KIND, TRANSFER_KINDS, TRANSFER_STATUS, TRANSFER_TONE, shortDate, type Location, type Transfer, type TransferStatus } from '@/lib/purchase';

const TABS: { key: TransferStatus | 'all'; label: string }[] = [
  { key: 'sent', label: 'On the way' }, { key: 'draft', label: 'Drafts' }, { key: 'received', label: 'Received' }, { key: 'all', label: 'All' },
];

export default function Transfers() {
  const access = useWorkspaceAccess();
  const canEdit = access.can('inventory', 'edit');
  const [rows, setRows] = useState<Transfer[]>([]);
  const [places, setPlaces] = useState<Location[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [tab, setTab] = useState<TransferStatus | 'all'>('sent');
  const [adding, setAdding] = useState(false);

  const load = useCallback(async () => {
    const [t, p] = await Promise.all([
      supabase.from('stock_transfer_list').select('*').order('created_at', { ascending: false }).limit(300),
      supabase.from('stock_location_list').select('*').eq('is_active', true).in('kind', TRANSFER_KINDS).order('sort'),
    ]);
    setRows((t.data as Transfer[]) || []);
    setPlaces((p.data as Location[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const shown = rows.filter((r) => tab === 'all' || r.status === tab);
  return (
    <>
      <PageHeader title="Transfers" subtitle="Move stock between plants, to a showroom or to a partner. It travels on a delivery challan and is checked in at the other end."
        actions={canEdit ? <Button onClick={() => setAdding((a) => !a)} variant={adding ? 'ghost' : 'primary'}>{adding ? 'Close' : 'New transfer'}</Button> : undefined} />
      {adding && <NewTransfer places={places} />}
      <div className="mb-3 flex flex-wrap gap-2">
        {TABS.map((t) => (
          <button key={t.key} onClick={() => setTab(t.key)} className={`rounded-ms border px-3 py-1.5 text-sm font-semibold ${tab === t.key ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted'}`}>
            {t.label}{t.key !== 'all' ? ` (${rows.filter((r) => r.status === t.key).length})` : ''}
          </button>
        ))}
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? <Notice>Nothing here.</Notice> : (
        <ul className="space-y-2">
          {shown.map((r) => (
            <li key={r.id}>
              <Link href={`/stores/transfers/${r.id}`} className="flex items-center justify-between gap-3 rounded-ms border border-ms-line bg-ms-surface p-4 hover:bg-ms-bg">
                <div className="min-w-0">
                  <div className="font-bold">{r.number || 'Draft transfer'}</div>
                  <div className="truncate text-sm">{r.from_name} → {r.to_name}</div>
                  <div className="text-xs text-ms-muted">{[`${r.line_count} item${r.line_count === 1 ? '' : 's'}`, r.vehicle_no ? 'vehicle ' + r.vehicle_no : null,
                    r.status === 'sent' && r.sent_at ? 'sent ' + shortDate(r.sent_at.slice(0, 10)) : null, r.status === 'received' && r.received_at ? 'received ' + shortDate(r.received_at.slice(0, 10)) : null].filter(Boolean).join(' · ')}</div>
                </div>
                <div className="flex shrink-0 flex-col items-end gap-1">
                  <Badge tone={TRANSFER_TONE[r.status]}>{TRANSFER_STATUS[r.status]}</Badge>
                  {Number(r.short_qty) > 0 && <Badge tone="warn">Short on arrival</Badge>}
                </div>
              </Link>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}

function NewTransfer({ places }: { places: Location[] }) {
  const router = useRouter();
  const [from, setFrom] = useState('');
  const [to, setTo] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const label = (l: Location) => `${l.name}${l.plant_code && l.kind !== 'showroom' ? '' : ''} · ${PLACE_KIND[l.kind] || l.kind}`;
  const make = async () => {
    setBusy(true); setError('');
    const { data, error: e } = await supabase.rpc('os_transfer_save', { p_id: null, p: { from_location: from, to_location: to } });
    setBusy(false);
    if (e) setError(rpcError(e)); else router.push(`/stores/transfers/${data}`);
  };
  return (
    <Card title="New transfer" className="mb-4">
      <div className="grid gap-3 sm:grid-cols-2">
        <Field label="From"><Select value={from} onChange={(e) => setFrom(e.target.value)}><option value="">Pick a place</option>{places.map((l) => <option key={l.id} value={l.id}>{label(l)}</option>)}</Select></Field>
        <Field label="To"><Select value={to} onChange={(e) => setTo(e.target.value)}><option value="">Pick a place</option>{places.filter((l) => l.id !== from).map((l) => <option key={l.id} value={l.id}>{label(l)}</option>)}</Select></Field>
      </div>
      {error && <div className="mt-3"><Notice tone="bad">{error}</Notice></div>}
      <div className="mt-3"><Button onClick={make} disabled={busy || !from || !to}>Next: add items</Button></div>
      <p className="mt-2 text-xs text-ms-muted">Showrooms and partner places are added by the Purchase Manager in Purchase → Stock places.</p>
    </Card>
  );
}
