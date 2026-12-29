'use client';

// Send to Tally: pick dates, make an export of everything not sent before, download the file and import it in Tally.
// Each voucher goes once; if the import failed, undo the export and make it again.
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { money, rpcError, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { TALLY_KIND, TALLY_LEDGER_LABEL, download, tallyXml, ymdLocal, type TallyExport, type TallyVoucher } from '@/lib/accounts';

interface Pending { kind: string; ref_id: string; number: string; on_date: string; party: string; amount: number }

export default function TallyPage() {
  const now = new Date();
  const [from, setFrom] = useState(ymdLocal(new Date(now.getFullYear(), now.getMonth(), 1)));
  const [to, setTo] = useState(ymdLocal(now));
  const [kinds, setKinds] = useState<string[]>(Object.keys(TALLY_KIND));
  const [pending, setPending] = useState<Pending[]>([]);
  const [exports, setExports] = useState<TallyExport[]>([]);
  const [ledgers, setLedgers] = useState<Record<string, string>>({});
  const [editL, setEditL] = useState(false);
  const [undo, setUndo] = useState<{ id: string; why: string } | null>(null);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const [a, b, c] = await Promise.all([
      allPages(() => supabase.rpc('os_tally_pending', { p_from: from, p_to: to }).order('on_date').order('kind').order('ref_id')),
      supabase.from('tally_export_list').select('*').order('created_at', { ascending: false }).limit(50),
      supabase.from('os_settings').select('value').eq('key', 'tally.ledgers').maybeSingle(),
    ]);
    setPending((a.data as Pending[]) || []); setExports((b.data as TallyExport[]) || []);
    setLedgers(((c.data as { value: Record<string, string> } | null)?.value) || {});
  }, [from, to]);
  useEffect(() => { load(); }, [load]);

  const byKind = useMemo(() => {
    const m: Record<string, { n: number; amt: number }> = {};
    for (const p of pending) { m[p.kind] = m[p.kind] || { n: 0, amt: 0 }; m[p.kind].n++; m[p.kind].amt += Number(p.amount); }
    return m;
  }, [pending]);

  const run = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setMsg(null);
    const { data, error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return null; }
    setMsg({ tone: 'ok', text: ok }); await load();
    return data ?? true;
  };

  const fetchFile = async (e: TallyExport) => {
    setBusy(true); setMsg(null);
    const { data, error } = await supabase.rpc('os_tally_export_data', { p_export: e.id });
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    const d = data as { company: string; vouchers: TallyVoucher[] };
    download(`Tally ${e.from_date} to ${e.to_date}.xml`, tallyXml(d.company, d.vouchers), 'application/xml');
  };

  const make = async () => {
    const id = await run('os_tally_export_create', { p_from: from, p_to: to, p_kinds: kinds }, 'Export made. Download the file and import it in Tally (Gateway → Import → Vouchers).');
    if (id) { const e = (await supabase.from('tally_export_list').select('*').eq('id', id).maybeSingle()).data as TallyExport | null; if (e) fetchFile(e); }
  };

  const shown = pending.filter((p) => kinds.includes(p.kind));

  return (
    <>
      <PageHeader title="Send to Tally" subtitle="Makes a file of sales, receipts, bills, payments and notes for the Sr. Accountant to import into Tally, so nothing is typed twice." />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}

      <Card title="New export">
        <div className="grid gap-3 sm:grid-cols-4">
          <Field label="From"><Input type="date" value={from} onChange={(e) => setFrom(e.target.value)} /></Field>
          <Field label="To"><Input type="date" value={to} max={ymdLocal(now)} onChange={(e) => setTo(e.target.value)} /></Field>
        </div>
        <div className="mt-4 grid gap-2 sm:grid-cols-4">
          {Object.entries(TALLY_KIND).map(([k, label]) => (
            <label key={k} className="flex items-center gap-2 rounded-ms border border-ms-line px-3 py-2 text-sm">
              <input type="checkbox" checked={kinds.includes(k)} onChange={(e) => setKinds(e.target.checked ? [...kinds, k] : kinds.filter((x) => x !== k))} />
              <span className="flex-1">{label}</span><span className="font-semibold">{byKind[k]?.n || 0}</span>
            </label>
          ))}
        </div>
        <div className="mt-4 flex flex-wrap items-center gap-3">
          <Button disabled={busy || shown.length === 0} onClick={make}>Make export of {shown.length} {shown.length === 1 ? 'entry' : 'entries'}</Button>
          <span className="text-xs text-ms-muted">Only entries not sent before are included.</span>
        </div>
        {shown.length > 0 && (
          <div className="mt-4 max-h-80 overflow-y-auto">
            <Table head={['Date', 'Kind', 'Number', 'Party', 'Amount']}>
              {shown.map((p) => (
                <tr key={p.kind + p.ref_id} className="border-t border-ms-line">
                  <td className="py-1.5 pr-3 whitespace-nowrap">{shortDate(p.on_date)}</td>
                  <td className="py-1.5 pr-3">{TALLY_KIND[p.kind]}</td>
                  <td className="py-1.5 pr-3">{p.number}</td>
                  <td className="py-1.5 pr-3">{p.party}</td>
                  <td className="py-1.5">{money(p.amount)}</td>
                </tr>
              ))}
            </Table>
          </div>
        )}
      </Card>

      <div className="mt-6 grid gap-4 lg:grid-cols-3">
        <Card title="Exports" className="lg:col-span-2">
          {exports.length === 0 ? <p className="text-sm text-ms-muted">No exports yet.</p> : (
            <Table head={['Dates', 'Entries', 'Made', '', '']}>
              {exports.map((e) => (
                <tr key={e.id} className="border-t border-ms-line align-top">
                  <td className="py-2 pr-3 whitespace-nowrap">{shortDate(e.from_date)} – {shortDate(e.to_date)}</td>
                  <td className="py-2 pr-3">{e.vouchers}<div className="text-xs text-ms-muted">{Object.entries(e.counts || {}).map(([k, n]) => `${TALLY_KIND[k] || k}: ${n}`).join(' · ')}</div></td>
                  <td className="py-2 pr-3 text-xs">{when(e.created_at)}<div className="text-ms-muted">{e.created_by_name}</div></td>
                  <td className="py-2 pr-3">{e.status === 'undone' ? <Badge tone="neutral">Undone</Badge> : <Badge tone="ok">Sent</Badge>}
                    {e.undo_reason && <div className="text-xs text-ms-muted">{e.undo_reason}</div>}</td>
                  <td className="py-2 text-right">
                    {e.status === 'done' && (undo?.id === e.id ? (
                      <div className="flex items-center justify-end gap-2">
                        <Input className="w-40" placeholder="Why" value={undo.why} onChange={(x) => setUndo({ id: e.id, why: x.target.value })} />
                        <Button size="sm" disabled={busy} onClick={async () => { if (await run('os_tally_export_undo', { p_export: e.id, p_reason: undo.why }, 'Export undone. Its entries can be sent again.')) setUndo(null); }}>Undo</Button>
                      </div>
                    ) : (
                      <div className="flex justify-end gap-3">
                        <Button size="sm" disabled={busy} onClick={() => fetchFile(e)}>Download</Button>
                        <button className="text-xs text-ms-muted hover:text-ms-bad" onClick={() => setUndo({ id: e.id, why: '' })}>Undo</button>
                      </div>
                    ))}
                  </td>
                </tr>
              ))}
            </Table>
          )}
        </Card>

        <Card title="Ledger names in Tally" actions={!editL ? <Button size="sm" variant="ghost" onClick={() => setEditL(true)}>Change</Button> : undefined}>
          <p className="mb-3 text-xs text-ms-muted">These must match the ledger names in your Tally exactly. {'{rate}'} becomes the GST rate and {'{section}'} the TDS section.
            Customers and vendors are posted to ledgers with their own names.</p>
          <div className="space-y-2">
            {Object.keys(TALLY_LEDGER_LABEL).map((k) => (
              <div key={k} className="text-sm">
                <div className="text-xs text-ms-muted">{TALLY_LEDGER_LABEL[k]}</div>
                {editL ? <Input value={ledgers[k] || ''} onChange={(e) => setLedgers({ ...ledgers, [k]: e.target.value })} /> : <div className="font-medium">{ledgers[k] || '—'}</div>}
              </div>
            ))}
          </div>
          {editL && <div className="mt-3 flex gap-2">
            <Button size="sm" disabled={busy} onClick={async () => { if (await run('os_tally_ledgers_save', { p: ledgers }, 'Ledger names saved.')) setEditL(false); }}>Save</Button>
            <Button size="sm" variant="ghost" onClick={() => { setEditL(false); load(); }}>Close</Button></div>}
        </Card>
      </div>
    </>
  );
}
