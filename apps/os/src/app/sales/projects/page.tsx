'use client';

// Projects to follow: every collaborator's site with its stage, furniture budget and when furnishing starts,
// so we quote before the furniture is bought elsewhere.

import Link from 'next/link';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, EmptyState, Field, Input, Notice, PageHeader, Select, Stat, Table } from '@ms/ui/components';
import { AlarmClock, HardHat, Sofa, Wallet } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { money, moneyShort, rpcError, when } from '@/lib/sales';
import { SITE_STAGES } from '@/components/sales/Loyalty';

interface Row {
  id: string; name: string; contact_id: string; contact_name: string; contact_salutation: string | null; city: string | null; status: string;
  owner_name: string | null; site_stage: string | null; expected_value: number | null; furnish_from: string | null; next_follow_on: string | null;
  follow_due: boolean; furnishing_soon: boolean; enquiries: number; open_enquiries: number; orders: number; order_value: number;
}

export default function ProjectsPage() {
  const [rows, setRows] = useState<Row[] | null>(null);
  const [show, setShow] = useState<'open' | 'soon' | 'due' | 'all'>('open');
  const [edit, setEdit] = useState<{ id: string; site_stage: string; expected_value: string; furnish_from: string; next_follow_on: string } | null>(null);
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const { data, error } = await supabase.from('project_pipeline_list').select('*').order('furnish_from', { ascending: true, nullsFirst: false }).limit(500);
    if (error) setErr(rpcError(error));
    setRows((data as Row[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  const open = useMemo(() => (rows || []).filter((r) => r.status !== 'done'), [rows]);
  const list = show === 'all' ? rows || [] : show === 'soon' ? open.filter((r) => r.furnishing_soon) : show === 'due' ? open.filter((r) => r.follow_due) : open;
  const save = async () => {
    if (!edit) return;
    setErr('');
    const { id, ...p } = edit;
    const { error } = await supabase.rpc('os_project_follow_save', { p_id: id, p });
    if (error) return setErr(rpcError(error));
    setEdit(null); load();
  };
  if (!rows) return <p className="text-sm text-ms-muted">Loading…</p>;

  return (
    <>
      <PageHeader title="Projects to follow" subtitle="Collaborators' sites from design to furnishing. You are told when furnishing is near and there is no enquiry yet." />
      <div className="mb-5 grid grid-cols-2 gap-3 lg:grid-cols-4">
        <Stat icon={<HardHat />} label="Open projects" value={open.length} />
        <Stat icon={<Sofa />} tone="warn" label="Furnishing soon, no enquiry" value={open.filter((r) => r.furnishing_soon).length} />
        <Stat icon={<AlarmClock />} tone="bad" label="Follow-up due" value={open.filter((r) => r.follow_due).length} />
        <Stat icon={<Wallet />} tone="ok" label="Furniture budget expected" value={moneyShort(open.reduce((a, r) => a + Number(r.expected_value || 0), 0))} />
      </div>
      <div className="mb-3 flex flex-wrap gap-2">
        {([['open', 'Open'], ['soon', 'Furnishing soon'], ['due', 'Follow-up due'], ['all', 'All']] as const).map(([k, l]) => (
          <Button key={k} size="sm" variant={show === k ? 'primary' : 'ghost'} onClick={() => setShow(k)}>{l}</Button>
        ))}
      </div>
      {err && <div className="mb-3"><Notice tone="bad">{err}</Notice></div>}
      {edit && (
        <Card title="Update project" className="mb-4">
          <div className="grid gap-3 sm:grid-cols-4">
            <Field label="Stage"><Select value={edit.site_stage} onChange={(e) => setEdit({ ...edit, site_stage: e.target.value })}>
              <option value="">Not known</option>{Object.entries(SITE_STAGES).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</Select></Field>
            <Field label="Furniture budget (₹)"><Input inputMode="numeric" value={edit.expected_value} onChange={(e) => setEdit({ ...edit, expected_value: e.target.value })} /></Field>
            <Field label="Furnishing starts"><Input type="date" value={edit.furnish_from} onChange={(e) => setEdit({ ...edit, furnish_from: e.target.value })} /></Field>
            <Field label="Next follow-up"><Input type="date" value={edit.next_follow_on} onChange={(e) => setEdit({ ...edit, next_follow_on: e.target.value })} /></Field>
          </div>
          <div className="mt-3 flex gap-2"><Button size="sm" onClick={save}>Save</Button><Button size="sm" variant="ghost" onClick={() => setEdit(null)}>Cancel</Button></div>
        </Card>
      )}
      {list.length === 0 ? <EmptyState title="Nothing here">Add projects on a collaborator's page, then set their stage and furnishing date here.</EmptyState> : (
        <Table head={['Project', 'Collaborator', 'Stage', 'Budget', 'Furnishing', 'Next follow-up', 'Enquiries / orders', '']}>
          {list.map((r) => (
            <tr key={r.id}>
              <td><div className="font-semibold">{r.name}</div><div className="text-xs text-ms-muted">{r.city || '—'}{r.owner_name ? ` · ${r.owner_name}` : ''}</div></td>
              <td className="text-xs"><Link className="hover:underline" href={`/sales/collaborators/${r.contact_id}`}>{[r.contact_salutation, r.contact_name].filter(Boolean).join(' ')}</Link></td>
              <td>{r.site_stage ? <Badge>{SITE_STAGES[r.site_stage]}</Badge> : <span className="text-xs text-ms-muted">—</span>}</td>
              <td className="whitespace-nowrap text-xs">{r.expected_value ? money(r.expected_value) : '—'}</td>
              <td className="whitespace-nowrap text-xs">{r.furnish_from ? when(r.furnish_from, false) : '—'}{r.furnishing_soon && <div><Badge tone="warn">Open an enquiry</Badge></div>}</td>
              <td className={`whitespace-nowrap text-xs ${r.follow_due ? 'font-semibold text-ms-bad' : ''}`}>{r.next_follow_on ? when(r.next_follow_on, false) : '—'}</td>
              <td className="text-xs">{r.enquiries} / {r.orders}{r.order_value ? ` · ${moneyShort(r.order_value)}` : ''}</td>
              <td className="whitespace-nowrap text-xs">
                <button className="text-ms-accent hover:underline" onClick={() => setEdit({ id: r.id, site_stage: r.site_stage || '', expected_value: r.expected_value ? String(r.expected_value) : '',
                  furnish_from: r.furnish_from || '', next_follow_on: r.next_follow_on || '' })}>Update</button>
                {r.open_enquiries === 0 && <> · <Link className="text-ms-accent hover:underline" href={`/sales/leads/new?project=${r.id}`}>New enquiry</Link></>}
              </td>
            </tr>
          ))}
        </Table>
      )}
    </>
  );
}
