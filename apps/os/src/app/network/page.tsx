'use client';

// Partners: every dealer, franchise, export partner and architect we work with, where they are in onboarding,
// their brands and discount, credit and territory. Add a new partner here.
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat, Table } from '@ms/ui/components';
import { Ban, CalendarClock, Handshake, UserPlus } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { moneyShort, rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { STATUS, TYPE_LABEL, type PartnerRow, type PartnerStatus, type PartnerType } from '@/lib/partners';

export default function PartnersPage() {
  const router = useRouter();
  const [rows, setRows] = useState<PartnerRow[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [type, setType] = useState<'' | PartnerType>('');
  const [status, setStatus] = useState<'' | PartnerStatus>('');
  const [q, setQ] = useState('');
  const [showNew, setShowNew] = useState(false);

  const load = useCallback(async () => {
    const { data } = await allPages(() => supabase.from('partner_list').select('*').order('name').order('id'));
    setRows((data as PartnerRow[]) || []); setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const shown = useMemo(() => {
    const k = q.trim().toLowerCase();
    return rows.filter((r) => (!type || r.partner_type === type) && (!status || r.status === status)
      && (!k || [r.name, r.city, r.pincode, r.parent_name, r.gstin].some((x) => (x || '').toLowerCase().includes(k))));
  }, [rows, type, status, q]);

  const active = rows.filter((r) => r.status === 'active');
  const onboarding = rows.filter((r) => ['applied', 'kyc', 'agreement'].includes(r.status));
  return (
    <>
      <PageHeader title="Partners"
        subtitle="Dealers, franchises, export partners and architects: brands and discount, credit, territory and logins."
        actions={<Button onClick={() => setShowNew(!showNew)}>{showNew ? 'Close' : 'Add a partner'}</Button>} />
      {showNew && <NewPartner partners={rows} onDone={(id) => router.push(`/network/${id}`)} />}
      <div className="mb-4 grid grid-cols-2 gap-3 sm:grid-cols-4">
        <Stat label="Active" icon={<Handshake />} tone="accent" value={active.length} note={`${active.filter((r) => r.partner_type.startsWith('franchise')).length} franchises`} />
        <Stat label="Being onboarded" value={onboarding.length} icon={<UserPlus />} />
        <Stat label="Suspended" value={rows.filter((r) => r.status === 'suspended').length} icon={<Ban />} />
        <Stat icon={<CalendarClock />} label="Agreements ending in 30 days" value={rows.filter((r) => r.renewal_due && r.status === 'active').length} />
      </div>
      <div className="mb-4 flex flex-wrap gap-2">
        <Select className="max-w-[200px]" value={type} onChange={(e) => setType(e.target.value as PartnerType | '')}>
          <option value="">All types</option>
          {(Object.keys(TYPE_LABEL) as PartnerType[]).map((t) => <option key={t} value={t}>{TYPE_LABEL[t]}</option>)}
        </Select>
        <Select className="max-w-[180px]" value={status} onChange={(e) => setStatus(e.target.value as PartnerStatus | '')}>
          <option value="">Any status</option>
          {(Object.keys(STATUS) as PartnerStatus[]).map((s) => <option key={s} value={s}>{STATUS[s].label}</option>)}
        </Select>
        <Input className="max-w-xs" value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search name, city, pincode, GSTIN" />
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? (
        <Card><p className="text-sm text-ms-muted">{rows.length ? 'Nothing matches.' : 'No partners yet. Add the first one above.'}</p></Card>
      ) : (
        <Table head={['Partner', 'Type', 'Status', 'Brands and discount', 'Credit', 'Territory', 'Agreement until']}>
          {shown.map((r) => (
            <tr key={r.id} className="border-t border-ms-line align-top">
              <td className="py-2 pr-3">
                <Link className="font-medium underline" href={`/network/${r.id}`}>{r.name}</Link>
                <div className="text-xs text-ms-muted">{[r.city, r.parent_name && `under ${r.parent_name}`].filter(Boolean).join(' · ')}</div>
              </td>
              <td className="py-2 pr-3">{TYPE_LABEL[r.partner_type]}{r.model && <div className="text-xs uppercase text-ms-muted">{r.model}</div>}</td>
              <td className="py-2 pr-3"><Badge tone={STATUS[r.status].tone}>{STATUS[r.status].label}</Badge></td>
              <td className="py-2 pr-3 text-xs">
                {r.brands.length === 0 ? <span className="text-ms-muted">None yet</span>
                  : r.brands.map((b) => <div key={b.brand_id}>{b.brand} · {b.discount_pct}% off{!b.active && ' (paused)'}</div>)}
              </td>
              <td className="py-2 pr-3 text-xs">{r.credit_days > 0 ? `${r.credit_days} days · up to ${moneyShort(r.credit_limit)}` : 'Pays before dispatch'}</td>
              <td className="py-2 pr-3 text-xs">{r.territory.length ? `${r.territory.length} pincodes` : '—'}</td>
              <td className="py-2 pr-3 text-xs">
                {shortDate(r.agreement_to)}
                {r.renewal_due && r.status === 'active' && <div><Badge tone="warn">Renew soon</Badge></div>}
              </td>
            </tr>
          ))}
        </Table>
      )}
    </>
  );
}

function NewPartner({ partners, onDone }: { partners: PartnerRow[]; onDone: (id: string) => void }) {
  const [f, setF] = useState({ name: '', partner_type: 'dealer' as PartnerType, phone: '', email: '', city: '', pincode: '', gstin: '', parent_id: '', model: '' });
  const [err, setErr] = useState('');
  const [busy, setBusy] = useState(false);
  const set = (k: keyof typeof f) => (e: { target: { value: string } }) => setF({ ...f, [k]: e.target.value });
  const masters = partners.filter((p) => p.partner_type === 'franchise_master');
  const save = async () => {
    setBusy(true); setErr('');
    const { data, error } = await supabase.rpc('os_partner_save', { p: f });
    setBusy(false);
    if (error) setErr(rpcError(error)); else onDone(data as string);
  };
  return (
    <Card title="New partner" className="mb-5">
      <div className="grid gap-3 sm:grid-cols-3">
        <Field label="Name (firm or person)"><Input value={f.name} onChange={set('name')} placeholder="Casa Decor, Nashik" /></Field>
        <Field label="Type">
          <Select value={f.partner_type} onChange={set('partner_type')}>
            {(Object.keys(TYPE_LABEL) as PartnerType[]).map((t) => <option key={t} value={t}>{TYPE_LABEL[t]}</option>)}
          </Select>
        </Field>
        {f.partner_type === 'franchise_unit' ? (
          <Field label="Master franchise" hint="A master franchise holds up to 5 Urban Jula units">
            <Select value={f.parent_id} onChange={set('parent_id')}>
              <option value="">None</option>
              {masters.map((m) => <option key={m.id} value={m.id}>{m.name}</option>)}
            </Select>
          </Field>
        ) : f.partner_type.startsWith('franchise') ? (
          <Field label="Who runs the store">
            <Select value={f.model} onChange={set('model')}>
              <option value="">Not decided</option>
              <option value="fofo">They own and run it (FOFO)</option>
              <option value="foco">They own it, we run it (FOCO)</option>
            </Select>
          </Field>
        ) : <div />}
        <Field label="Phone"><Input value={f.phone} onChange={set('phone')} inputMode="tel" /></Field>
        <Field label="Email"><Input value={f.email} onChange={set('email')} type="email" /></Field>
        <Field label="GSTIN" hint="Needed before the partner can be activated"><Input value={f.gstin} onChange={set('gstin')} /></Field>
        <Field label="City"><Input value={f.city} onChange={set('city')} /></Field>
        <Field label="Pincode"><Input value={f.pincode} onChange={set('pincode')} inputMode="numeric" maxLength={6} /></Field>
      </div>
      {err && <div className="mt-3"><Notice tone="bad">{err}</Notice></div>}
      <div className="mt-3 flex gap-2"><Button onClick={save} disabled={busy || !f.name.trim()}>{busy ? 'Saving…' : 'Add partner'}</Button></div>
      <p className="mt-2 text-xs text-ms-muted">They start as &quot;Applied&quot;. Discount and credit are set by the GM or MD on the partner&apos;s page.</p>
    </Card>
  );
}
