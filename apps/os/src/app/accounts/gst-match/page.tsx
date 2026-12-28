'use client';

// GST purchase match: our purchase bills against the GSTR-2B from the GST portal, so input GST is claimed only on bills
// the vendor has filed, and vendors who have not filed are chased before the return. Accounts, GM and MD only.

import { useCallback, useEffect, useMemo, useState } from 'react';
import * as XLSX from 'xlsx';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { AlertTriangle, CheckCircle2, Download, FileUp, Link2, Unlink } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { money, moneyShort, rpcError, when } from '@/lib/sales';
import { read2B, readRegister } from '@/lib/gstFiles';

interface Row {
  id: string; source: '2b' | 'tally' | 'erp'; gstin: string | null; party: string | null; doc_type: string; doc_no: string | null; doc_date: string | null;
  taxable: number; tax: number; itc_available: boolean | null; reason: string | null; status: string | null; by_hand: boolean; checked: boolean; note: string | null;
  match_id: string | null; match_doc_no: string | null; match_doc_date: string | null; match_taxable: number | null; match_tax: number | null; bill_number: string | null;
}
interface Summary {
  books_source: 'erp' | 'tally'; matched_at: string | null; files: { source: string; filename: string; rows: number; at: string }[];
  counts: Record<string, { n: number; tax: number }>; itc_2b: number; itc_not_available: number; at_risk: number; tolerance: number;
}
const STATUS: Record<string, { label: string; tone: 'ok' | 'warn' | 'bad' | 'neutral' }> = {
  matched: { label: 'Matched', tone: 'ok' },
  differs: { label: 'Amounts differ', tone: 'warn' },
  likely: { label: 'Likely match (bill no. written differently)', tone: 'neutral' },
  only_2b: { label: 'In 2B, not in our books', tone: 'warn' },
  only_books: { label: 'Not in 2B yet: input GST at risk', tone: 'bad' },
  other_month: { label: "In another month's 2B", tone: 'neutral' },
};
const ORDER = ['only_books', 'differs', 'only_2b', 'likely', 'other_month', 'matched'];
const lastMonth = () => { const d = new Date(); d.setDate(1); d.setMonth(d.getMonth() - 1); return d.toISOString().slice(0, 7); };
const monthName = (p: string) => new Date(p + '-01').toLocaleDateString('en-IN', { month: 'long', year: 'numeric' });

export default function GstMatch() {
  const [period, setPeriod] = useState(lastMonth());
  const [sum, setSum] = useState<Summary | null>(null);
  const [rows, setRows] = useState<Row[]>([]);
  const [books, setBooks] = useState<'erp' | 'tally'>('erp');
  const [show, setShow] = useState('only_books');
  const [pick, setPick] = useState<{ a?: string; b?: string }>({});
  const [busy, setBusy] = useState('');
  const [err, setErr] = useState('');
  const [msg, setMsg] = useState('');
  const [allowed, setAllowed] = useState<boolean | null>(null);

  const load = useCallback(async () => {
    const s = await supabase.rpc('os_gst_summary', { p_period: period });
    if (s.error) { if (/Only Accounts/.test(s.error.message)) setAllowed(false); else setErr(rpcError(s.error)); return; }
    setAllowed(true);
    setSum(s.data as Summary); setBooks((s.data as Summary).books_source);
    const r = await allPages(() => supabase.from('gst_recon_row_list').select('*').eq('period', period).order('party').order('id'));
    if (r.error) return setErr(rpcError(r.error));
    setRows(r.data as Row[]);
  }, [period]);
  useEffect(() => { setPick({}); load(); }, [load]);

  const bookSrc = sum?.books_source || books;
  const shown = useMemo(() => rows.filter((r) => r.status === show && (['only_books', 'other_month'].includes(show) ? r.source !== '2b' : r.source === '2b')), [rows, show]);
  const count = (k: string) => {
    const src = ['only_books', 'other_month'].includes(k) ? bookSrc : '2b';
    return sum?.counts[`${src}:${k}`] || { n: 0, tax: 0 };
  };
  if (allowed === false) return <Notice tone="bad">Only Accounts, the GM and the MD can use the GST purchase match.</Notice>;

  const upload = async (kind: '2b' | 'tally', file: File | undefined) => {
    if (!file) return;
    setErr(''); setMsg(''); setBusy(kind);
    try {
      const data = kind === '2b' ? await read2B(file) : await readRegister(file);
      const { data: n, error } = await supabase.rpc('os_gst_load', { p_period: period, p_source: kind, p_filename: file.name, p_rows: data });
      if (error) throw new Error(rpcError(error));
      setMsg(`${n} ${kind === '2b' ? 'bills from the GSTR-2B' : 'bills from the Tally purchase register'} loaded. Press Match.`);
      if (kind === 'tally') setBooks('tally');
      await load();
    } catch (e) { setErr(e instanceof Error ? e.message : String(e)); }
    setBusy('');
  };
  const match = async () => {
    setErr(''); setMsg(''); setBusy('match');
    const { error } = await supabase.rpc('os_gst_match', { p_period: period, p_books: books });
    setBusy('');
    if (error) return setErr(rpcError(error));
    setMsg('Matched.'); setPick({}); load();
  };
  const act = async (p: PromiseLike<{ error: { message: string } | null }>, ok: string) => {
    setErr('');
    const { error } = await p;
    if (error) return setErr(rpcError(error));
    setMsg(ok); setPick({}); load();
  };
  const exportXlsx = () => {
    const out = [...rows].sort((a, b) => ORDER.indexOf(a.status || '') - ORDER.indexOf(b.status || '')).map((r) => ({
      Status: STATUS[r.status || '']?.label || r.status || '', From: r.source === '2b' ? 'GSTR-2B' : r.source === 'tally' ? 'Tally' : 'Our bills',
      Vendor: r.party, GSTIN: r.gstin, Type: r.doc_type === 'cn' ? 'Credit note' : r.doc_type === 'dn' ? 'Debit note' : 'Invoice', 'Bill no.': r.doc_no, Date: r.doc_date,
      Taxable: r.taxable, GST: r.tax, 'Matched with': r.match_doc_no, 'Their taxable': r.match_taxable, 'Their GST': r.match_tax,
      'ITC available': r.itc_available === false ? 'No' : r.source === '2b' ? 'Yes' : '', Reason: r.reason, Checked: r.checked ? 'Yes' : '', Note: r.note,
    }));
    const wb = XLSX.utils.book_new();
    XLSX.utils.book_append_sheet(wb, XLSX.utils.json_to_sheet(out), 'Match');
    XLSX.writeFile(wb, `GST purchase match ${period}.xlsx`);
  };
  const chase = (r: Row) => `Dear ${r.party || 'Sir/Madam'},\nYour bill ${r.doc_no || ''} dated ${r.doc_date ? when(r.doc_date, false) : ''} for ${money(r.taxable + r.tax)} (GST ${money(r.tax)}) is not showing in our GSTR-2B for ${monthName(period)}. Please file it in your GSTR-1 so we can take the input credit. GSTIN: 27AATCM4621P1ZP.\nMinimal Stroke Studio, Accounts`;
  const at = sum?.matched_at;
  const files = (s: string) => sum?.files.find((f) => f.source === s);

  return (
    <>
      <PageHeader title="GST purchase match (GSTR-2B)" subtitle="Check our purchase bills against what vendors have filed, before claiming input GST in GSTR-3B." />
      {msg && <div className="mb-3"><Notice tone="ok">{msg}</Notice></div>}
      {err && <div className="mb-3"><Notice tone="bad">{err}</Notice></div>}

      <Card className="mb-5" title="1. Pick the month and load the files">
        <div className="grid gap-4 md:grid-cols-3">
          <Field label="Month of the return"><Input type="month" value={period} onChange={(e) => setPeriod(e.target.value)} /></Field>
          <Field label="GSTR-2B from the GST portal" hint={files('2b') ? `${files('2b')!.filename} · ${files('2b')!.rows} bills` : 'Returns → GSTR-2B → Download JSON or Excel'}>
            <label className="flex cursor-pointer items-center gap-2 rounded-ms border border-dashed border-ms-line px-3 py-2 text-sm hover:bg-ms-surface-2">
              <FileUp className="h-4 w-4" /> {busy === '2b' ? 'Reading…' : 'Choose file'}
              <input type="file" accept=".json,.xlsx,.xls" className="hidden" onChange={(e) => { upload('2b', e.target.files?.[0]); e.target.value = ''; }} />
            </label>
          </Field>
          <Field label="Our purchase bills" hint={books === 'tally' ? (files('tally') ? `${files('tally')!.filename} · ${files('tally')!.rows} bills` : 'Tally: Display → Account Books → Purchase Register → Export to Excel') : 'Vendor bills entered in this system with GST'}>
            <div className="space-y-2">
              <Select value={books} onChange={(e) => setBooks(e.target.value as 'erp' | 'tally')}>
                <option value="erp">Bills in this system</option><option value="tally">Purchase register from Tally</option>
              </Select>
              {books === 'tally' && (
                <label className="flex cursor-pointer items-center gap-2 rounded-ms border border-dashed border-ms-line px-3 py-2 text-sm hover:bg-ms-surface-2">
                  <FileUp className="h-4 w-4" /> {busy === 'tally' ? 'Reading…' : 'Choose Tally Excel'}
                  <input type="file" accept=".xlsx,.xls" className="hidden" onChange={(e) => { upload('tally', e.target.files?.[0]); e.target.value = ''; }} />
                </label>
              )}
            </div>
          </Field>
        </div>
        <div className="mt-4 flex flex-wrap items-center gap-3">
          <Button onClick={match} disabled={busy === 'match'}>{busy === 'match' ? 'Matching…' : at ? 'Match again' : 'Match'}</Button>
          {at && <span className="text-xs text-ms-muted">Last matched {when(at)}. Pairs you made by hand are kept.</span>}
          {rows.length > 0 && <Button size="sm" variant="ghost" onClick={exportXlsx}><Download className="h-3.5 w-3.5" /> Excel for the CA</Button>}
        </div>
      </Card>

      {at && sum && (
        <>
          <div className="mb-4 grid grid-cols-2 gap-3 lg:grid-cols-4">
            <Stat icon={<CheckCircle2 />} tone="ok" label="Input GST in 2B" value={moneyShort(sum.itc_2b)} note={`${count('matched').n} bills match our books`} />
            <Stat icon={<AlertTriangle />} tone={sum.at_risk > 0 ? 'bad' : 'ok'} label="Input GST at risk" value={moneyShort(sum.at_risk)} note={`${count('only_books').n} bills the vendor has not filed`} />
            <Stat icon={<AlertTriangle />} tone={count('differs').n ? 'warn' : 'ok'} label="Amounts differ" value={String(count('differs').n)} note="same bill, different figures" />
            <Stat icon={<AlertTriangle />} tone={count('only_2b').n ? 'warn' : 'ok'} label="Not in our books" value={String(count('only_2b').n)} note={sum.itc_not_available ? `${sum.itc_not_available} marked ITC not available` : 'vendor billed, we did not enter'} />
          </div>

          <div className="mb-3 flex flex-wrap gap-2">
            {ORDER.map((k) => (
              <button key={k} onClick={() => { setShow(k); setPick({}); }}
                className={`rounded-full border px-3 py-1 text-xs ${show === k ? 'border-ms-ink bg-ms-ink text-white' : 'border-ms-line hover:bg-ms-surface-2'}`}>
                {STATUS[k].label} · {count(k).n}
              </button>
            ))}
          </div>

          {(pick.a || pick.b) && (
            <div className="mb-3"><Notice tone="warn">
              {pick.a && pick.b ? <span className="flex items-center gap-3">Pair the two bills you picked as the same bill?
                <Button size="sm" onClick={() => act(supabase.rpc('os_gst_pair', { p_a: pick.a, p_b: pick.b }), 'Paired.')}><Link2 className="h-3.5 w-3.5" /> Pair</Button></span>
                : `Now pick the matching bill in "${pick.a ? STATUS.only_books.label : STATUS.only_2b.label}".`}
            </Notice></div>
          )}

          <div className="overflow-x-auto rounded-ms border border-ms-line">
            <table className="w-full text-sm">
              <thead className="bg-ms-surface-2 text-left text-xs text-ms-muted"><tr>
                {['only_2b', 'only_books'].includes(show) && <th className="p-2" />}
                <th className="p-2">Vendor</th><th className="p-2">Bill</th><th className="p-2 text-right">Taxable</th><th className="p-2 text-right">GST</th>
                {['matched', 'differs', 'likely'].includes(show) && <th className="p-2">In our books</th>}
                <th className="p-2">Checked</th><th className="p-2" /></tr></thead>
              <tbody>
                {shown.map((r) => {
                  const pickKey = r.source === '2b' ? 'a' : 'b';
                  return (
                    <tr key={r.id} className="border-t border-ms-line/70 align-top">
                      {['only_2b', 'only_books'].includes(show) && <td className="p-2"><input type="radio" checked={pick[pickKey] === r.id} onChange={() => setPick({ ...pick, [pickKey]: r.id })} title="Pick to pair by hand" /></td>}
                      <td className="p-2 text-xs"><b>{r.party || '—'}</b><div className="text-ms-muted">{r.gstin || 'no GSTIN'}</div></td>
                      <td className="p-2 text-xs">{r.doc_type === 'cn' ? 'Credit note ' : r.doc_type === 'dn' ? 'Debit note ' : ''}{r.doc_no || '—'}<div className="text-ms-muted">{r.doc_date ? when(r.doc_date, false) : ''}{r.bill_number ? ` · ${r.bill_number}` : ''}</div>
                        {r.itc_available === false && <Badge tone="bad">ITC not available{r.reason ? `: ${r.reason}` : ''}</Badge>}</td>
                      <td className="p-2 text-right text-xs">{money(r.taxable)}</td>
                      <td className="p-2 text-right text-xs">{money(r.tax)}</td>
                      {['matched', 'differs', 'likely'].includes(show) && (
                        <td className="p-2 text-xs">{r.match_doc_no || '—'} {r.match_doc_date ? `· ${when(r.match_doc_date, false)}` : ''}
                          {show === 'differs' && <div className="text-ms-warn">Taxable {money(r.match_taxable || 0)} ({money((r.match_taxable || 0) - r.taxable)}), GST {money(r.match_tax || 0)} ({money((r.match_tax || 0) - r.tax)})</div>}
                          {r.by_hand && <div className="text-ms-muted">paired by hand</div>}</td>
                      )}
                      <td className="p-2"><input type="checkbox" checked={r.checked} onChange={(e) => act(supabase.rpc('os_gst_mark', { p_row: r.id, p_checked: e.target.checked, p_note: null }), e.target.checked ? 'Marked as checked.' : 'Unmarked.')} />
                        {r.note && <div className="mt-1 max-w-48 text-xs text-ms-muted">{r.note}</div>}</td>
                      <td className="whitespace-nowrap p-2 text-xs">
                        {r.match_id && <button className="text-ms-accent hover:underline" onClick={() => act(supabase.rpc('os_gst_unpair', { p_row: r.id }), 'Unpaired.')}><Unlink className="mr-1 inline h-3 w-3" />Unpair</button>}
                        {show === 'only_books' && <button className="ml-2 text-ms-accent hover:underline" onClick={() => { navigator.clipboard?.writeText(chase(r)); setMsg('Message to the vendor copied. Paste it in WhatsApp or email.'); }}>Copy message to vendor</button>}
                        <button className="ml-2 text-ms-muted hover:underline" onClick={() => { const n = prompt('Note on this bill'); if (n) act(supabase.rpc('os_gst_mark', { p_row: r.id, p_checked: r.checked, p_note: n }), 'Note saved.'); }}>Note</button>
                      </td>
                    </tr>
                  );
                })}
                {!shown.length && <tr><td colSpan={8} className="p-4 text-center text-sm text-ms-muted">Nothing here.</td></tr>}
              </tbody>
            </table>
          </div>
          <p className="mt-2 text-xs text-ms-muted">Amounts within ₹{sum.tolerance} count as the same. Claim input GST in GSTR-3B only for matched bills; follow up the rest with the vendor.</p>
        </>
      )}
    </>
  );
}
