'use client';

// Ideas for new products, open to every staff member: submit one and follow it through the stage gates.

import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { ago, rpcError } from '@/lib/sales';
import { NPD_STAGE, NPD_STATUS, NPD_TONE, type NpdIdea } from '@/lib/production';

interface Opt { id: string; name: string }
const empty = { title: '', description: '', brand_id: '', target_mrp: '', expected_per_month: '' };

export default function IdeasPage() {
  const me = useStore().session?.user?.id;
  const router = useRouter();
  const [rows, setRows] = useState<NpdIdea[]>([]);
  const [brands, setBrands] = useState<Opt[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [form, setForm] = useState(empty);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  const load = useCallback(async () => {
    if (!me) return;
    const [i, b] = await Promise.all([
      supabase.from('npd_idea_list').select('*').eq('proposed_by', me).order('created_at', { ascending: false }),
      supabase.from('brands').select('id,name').order('name'),
    ]);
    setRows((i.data as NpdIdea[]) || []);
    setBrands((b.data as Opt[]) || []);
    setLoaded(true);
  }, [me]);
  useEffect(() => { load(); }, [load]);

  const submit = async () => {
    setBusy(true);
    setError('');
    const { data, error: e } = await supabase.rpc('os_npd_submit', { p: form });
    setBusy(false);
    if (e) { setError(rpcError(e)); return; }
    setForm(empty);
    router.push(`/ideas/${data}`);
  };

  return (
    <>
      <PageHeader title="Ideas for new products" subtitle="Seen something customers ask for, or a design we should make? Send it to the Design Lead. Add photos or a sketch on the next page." />
      <div className="grid gap-5 lg:grid-cols-[1fr_1fr]">
        <Card title="Submit an idea">
          <div className="space-y-3">
            <Field label="What is it?"><Input value={form.title} onChange={(e) => setForm({ ...form, title: e.target.value })} placeholder="e.g. Rope swing with a canopy" /></Field>
            <Field label="Describe it" hint="Who asks for it, materials, size, where it would sell">
              <textarea className="w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2 text-sm outline-none focus:border-ms-ink" rows={4}
                value={form.description} onChange={(e) => setForm({ ...form, description: e.target.value })} />
            </Field>
            <div className="grid gap-3 sm:grid-cols-3">
              <Field label="Brand"><Select value={form.brand_id} onChange={(e) => setForm({ ...form, brand_id: e.target.value })}>
                <option value="">Not sure</option>{brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</Select></Field>
              <Field label="Price it should sell at (₹)"><Input type="number" value={form.target_mrp} onChange={(e) => setForm({ ...form, target_mrp: e.target.value })} /></Field>
              <Field label="Sales per month"><Input type="number" value={form.expected_per_month} onChange={(e) => setForm({ ...form, expected_per_month: e.target.value })} /></Field>
            </div>
            {error && <Notice tone="bad">{error}</Notice>}
            <Button onClick={submit} disabled={busy || !form.title.trim()}>Submit</Button>
          </div>
        </Card>
        <Card title="My ideas">
          {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? <p className="text-sm text-ms-muted">You have not sent any ideas yet.</p> : (
            <ul className="divide-y divide-ms-line">
              {rows.map((r) => (
                <li key={r.id}>
                  <Link href={`/ideas/${r.id}`} className="flex items-start justify-between gap-2 py-2.5 hover:bg-ms-surface-2">
                    <div className="min-w-0">
                      <div className="font-semibold">{r.title}</div>
                      <div className="text-xs text-ms-muted">{[r.number, ago(r.created_at), r.status === 'in_development' && 'stage: ' + NPD_STAGE[r.stage]].filter(Boolean).join(' · ')}</div>
                    </div>
                    <Badge tone={NPD_TONE[r.status]}>{NPD_STATUS[r.status]}</Badge>
                  </Link>
                </li>
              ))}
            </ul>
          )}
        </Card>
      </div>
    </>
  );
}
