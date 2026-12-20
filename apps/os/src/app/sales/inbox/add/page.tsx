'use client';

// Add enquiries by hand: paste one message (WhatsApp forward, email, call note) or import a list
// (exhibition, campaign, Excel). Each row goes through the same reading, duplicate check and assignment as the
// automatic channels.

import Link from 'next/link';
import { useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { rpcError, useSalesSettings } from '@/lib/sales';
import { IMPORT_FIELDS, STATUS, guessColumns, readTable, type InboxItem } from '@/lib/inbox';

type Result = { added: number; by_status: Record<string, number>; ids: string[] };

export default function AddEnquiries() {
  const access = useWorkspaceAccess();
  const [tab, setTab] = useState<'paste' | 'list'>('paste');
  if (!access.can('sales.inbox', 'create')) {
    return <><PageHeader title="Add enquiries" /><Notice>You can view the inbox but not add to it.</Notice></>;
  }
  return (
    <>
      <PageHeader title="Add enquiries"
        subtitle="Each one is read, checked for duplicates and given an owner by the same rules as the automatic channels."
        actions={<Link href="/sales/inbox"><Button variant="ghost" size="sm">← Inbox</Button></Link>} />
      <div className="mb-4 flex gap-1">
        {([['paste', 'Paste a message'], ['list', 'Import a list']] as const).map(([t, l]) => (
          <button key={t} onClick={() => setTab(t)}
            className={`rounded-ms border px-3 py-1.5 text-sm ${tab === t ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>{l}</button>
        ))}
      </div>
      {tab === 'paste' ? <Paste /> : <ImportList />}
    </>
  );
}

function Outcome({ res }: { res: Result }) {
  const [rows, setRows] = useState<InboxItem[]>([]);
  useEffect(() => {
    if (res.ids.length === 0 || res.ids.length > 20) return;
    supabase.from('sales_inbox_list').select('*').in('id', res.ids).then(({ data }) => setRows((data as InboxItem[]) || []));
  }, [res]);
  const parts = Object.entries(res.by_status).map(([s, n]) => `${n} ${STATUS[s as InboxItem['status']]?.label.toLowerCase() || s}`);
  return (
    <Card title={`Added ${res.added}`}>
      <p className="text-sm">{parts.join(' · ') || 'Nothing added'}</p>
      {rows.length > 0 && (
        <ul className="mt-2 space-y-1 text-sm">
          {rows.map((r) => (
            <li key={r.id} className="flex items-center justify-between gap-2">
              <span className="truncate">{r.name || r.phone || 'Enquiry'}{r.assigned_name ? ` → ${r.assigned_name}` : ''}</span>
              {r.lead_id ? <Link className="underline" href={`/sales/leads/${r.lead_id}`}>Open lead</Link>
                : <Link className="underline" href={`/sales/inbox?item=${r.id}`}>{STATUS[r.status].label}</Link>}
            </li>
          ))}
        </ul>
      )}
    </Card>
  );
}

function Paste() {
  const settings = useSalesSettings();
  const [text, setText] = useState('');
  const [over, setOver] = useState({ name: '', phone: '', brand: '', segment: '' });
  const [parsed, setParsed] = useState<Record<string, string> | null>(null);
  const [res, setRes] = useState<Result | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  useEffect(() => {
    if (text.trim().length < 6) { setParsed(null); return; }
    const t = setTimeout(async () => {
      const { data } = await supabase.rpc('os_inbox_parse', { p_text: text });
      setParsed((data as Record<string, string>) || null);
    }, 350);
    return () => clearTimeout(t);
  }, [text]);

  const save = async () => {
    setError(''); setRes(null);
    if (!text.trim()) return setError('Paste the message first.');
    setBusy(true);
    const row = { body: text, ...Object.fromEntries(Object.entries(over).filter(([, v]) => v)) };
    const { data, error: e } = await supabase.rpc('os_inbox_capture', { p_channel: 'manual', p_rows: [row] });
    setBusy(false);
    if (e) return setError(rpcError(e));
    setRes(data as Result);
    setText(''); setOver({ name: '', phone: '', brand: '', segment: '' });
  };

  const LABEL: Record<string, string> = { name: 'Name', phone: 'Mobile', email: 'Email', city: 'City', pincode: 'Pincode', product_interest: 'Interested in', budget: 'Budget', brand_code: 'Brand' };
  return (
    <div className="grid gap-5 lg:grid-cols-[1fr_320px]">
      <Card>
        <Field label="Message" hint="A forwarded WhatsApp chat, an email, or notes from a call. Contact details are picked out automatically.">
          <textarea value={text} onChange={(e) => setText(e.target.value)} rows={9} autoFocus
            className="w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2 text-sm outline-none focus:border-ms-ink" />
        </Field>
        <div className="mt-3 grid gap-3 sm:grid-cols-4">
          <Field label="Name (if not in the text)"><Input value={over.name} onChange={(e) => setOver({ ...over, name: e.target.value })} /></Field>
          <Field label="Mobile (if not in the text)"><Input value={over.phone} onChange={(e) => setOver({ ...over, phone: e.target.value })} inputMode="tel" /></Field>
          <Field label="Brand">
            <Select value={over.brand} onChange={(e) => setOver({ ...over, brand: e.target.value })}>
              <option value="">Work it out</option>
              {settings.brands.map((b) => <option key={b.id} value={b.code}>{b.name}</option>)}
            </Select>
          </Field>
          <Field label="Segment">
            <Select value={over.segment} onChange={(e) => setOver({ ...over, segment: e.target.value })}>
              <option value="">Work it out</option>
              {settings.segments.map((s) => <option key={s.code} value={s.code}>{s.name}</option>)}
            </Select>
          </Field>
        </div>
        {error && <div className="mt-3"><Notice tone="bad">{error}</Notice></div>}
        <div className="mt-4"><Button variant="accent" disabled={busy} onClick={save}>{busy ? 'Adding…' : 'Add to inbox'}</Button></div>
      </Card>
      <div className="space-y-4">
        <Card title="What we read">
          {!parsed || Object.keys(parsed).length === 0 ? <p className="text-sm text-ms-muted">Nothing yet.</p> : (
            <dl className="space-y-1 text-sm">
              {Object.entries(parsed).map(([k, v]) => (
                <div key={k} className="flex justify-between gap-2"><dt className="text-ms-muted">{LABEL[k] || k}</dt><dd className="text-right font-semibold">{v}</dd></div>
              ))}
            </dl>
          )}
          <p className="mt-2 text-xs text-ms-muted">When an AI key is set up, harder messages are also read by AI after saving.</p>
        </Card>
        {res && <Outcome res={res} />}
      </div>
    </div>
  );
}

function ImportList() {
  const [text, setText] = useState('');
  const [fileName, setFileName] = useState('');
  const [campaign, setCampaign] = useState('');
  const [map, setMap] = useState<Record<string, number>>({});
  const [res, setRes] = useState<Result | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  const table = useMemo(() => readTable(text), [text]);
  const head = table[0] || [];
  const body = table.slice(1);
  useEffect(() => { setMap(guessColumns(head)); }, [text]); // eslint-disable-line react-hooks/exhaustive-deps

  const loadFile = async (file: File) => {
    setError(''); setRes(null); setFileName(file.name);
    if (/\.xlsx?$/i.test(file.name)) {
      const XLSX = await import('xlsx');
      const wb = XLSX.read(await file.arrayBuffer());
      setText(XLSX.utils.sheet_to_csv(wb.Sheets[wb.SheetNames[0]]));
    } else setText(await file.text());
    if (!campaign) setCampaign(file.name.replace(/\.[^.]+$/, ''));
  };

  const rows = body.map((r) => {
    const o: Record<string, string> = {};
    for (const [k, i] of Object.entries(map)) if (i >= 0 && r[i]) o[k] = r[i];
    // Columns not mapped are kept in the notes so nothing is lost
    const rest = head.map((h, i) => (Object.values(map).includes(i) || !r[i] ? '' : `${h}: ${r[i]}`)).filter(Boolean);
    if (rest.length) o.body = [o.body, ...rest].filter(Boolean).join('\n');
    return o;
  });

  const save = async () => {
    setError(''); setRes(null);
    if (map.name == null && map.phone == null && map.email == null) return setError('Choose which column holds the name, mobile or email.');
    if (rows.length > 1000) return setError('At most 1,000 rows at a time. Split the list.');
    setBusy(true);
    const { data, error: e } = await supabase.rpc('os_inbox_capture', { p_channel: 'import', p_rows: rows, p_campaign: campaign || null });
    setBusy(false);
    if (e) return setError(rpcError(e));
    setRes(data as Result);
  };

  return (
    <div className="space-y-4">
      <Card>
        <div className="grid gap-3 sm:grid-cols-[1fr_1fr]">
          <Field label="Excel or CSV file">
            <input type="file" accept=".csv,.txt,.xlsx,.xls" onChange={(e) => e.target.files?.[0] && loadFile(e.target.files[0])}
              className="block w-full text-sm" />
          </Field>
          <Field label="Campaign or event" hint="Tagged on every lead, e.g. WOFEX Mumbai 2026">
            <Input value={campaign} onChange={(e) => setCampaign(e.target.value)} />
          </Field>
        </div>
        <div className="mt-3">
          <Field label="…or paste rows from Excel (first row = headings)">
            <textarea value={text} onChange={(e) => { setText(e.target.value); setFileName(''); }} rows={5}
              className="w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2 font-mono text-xs outline-none focus:border-ms-ink" />
          </Field>
        </div>
      </Card>
      {head.length > 0 && (
        <Card title={`${body.length} rows${fileName ? ` from ${fileName}` : ''}`}>
          <div className="grid gap-3 sm:grid-cols-3 lg:grid-cols-5">
            {IMPORT_FIELDS.map(([key, label]) => (
              <Field key={key} label={label}>
                <Select value={map[key] ?? -1} onChange={(e) => setMap({ ...map, [key]: Number(e.target.value) })}>
                  <option value={-1}>—</option>
                  {head.map((h, i) => <option key={i} value={i}>{h || `Column ${i + 1}`}</option>)}
                </Select>
              </Field>
            ))}
          </div>
          <div className="mt-4 overflow-x-auto">
            <Table head={['Name', 'Mobile', 'Email', 'City', 'Interested in', 'Notes']}>
              {rows.slice(0, 5).map((r, i) => (
                <tr key={i} className="border-t border-ms-line">
                  {['name', 'phone', 'email', 'city', 'product_interest', 'body'].map((k) => (
                    <td key={k} className="max-w-[220px] truncate px-3 py-2 text-sm">{r[k] || <span className="text-ms-muted">—</span>}</td>
                  ))}
                </tr>
              ))}
            </Table>
            {rows.length > 5 && <p className="mt-1 text-xs text-ms-muted">…and {rows.length - 5} more</p>}
          </div>
          {error && <div className="mt-3"><Notice tone="bad">{error}</Notice></div>}
          <div className="mt-4 flex items-center gap-3">
            <Button variant="accent" disabled={busy || rows.length === 0} onClick={save}>{busy ? 'Importing…' : `Import ${rows.length} enquiries`}</Button>
            <Badge>Duplicates are added to the existing lead, not doubled</Badge>
          </div>
        </Card>
      )}
      {res && <Outcome res={res} />}
    </div>
  );
}
