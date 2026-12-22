'use client';

// Bank matching: Accounts loads the day's bank statement (money received only). Each receipt is matched to a
// payment the salesperson recorded (same amount, reference in the narration or within 3 days) or to an order whose
// balance equals it. One tap confirms the match; anything else is set aside with a note (interest, refund…).
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Stat, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';

interface Line {
  id: string; txn_date: string; narration: string; ref: string | null; amount: number; status: string; account_name: string;
  suggest_payment_id: string | null; suggest_order_id: string | null; suggest_mode: string | null; suggest_ref: string | null;
  order_number: string | null; customer: string | null; note: string | null;
}
interface Row { date: string; narration: string; ref: string; amount: number }

// Reads a bank CSV: finds the date, description, reference and credit (deposit) columns by their headings.
function parseCsv(text: string): Row[] {
  const lines = text.split(/\r?\n/).filter((l) => l.trim());
  const split = (l: string) => (l.match(/("([^"]|"")*"|[^,]*)(,|$)/g) || []).map((c) => c.replace(/,$/, '').replace(/^"|"$/g, '').replace(/""/g, '"').trim());
  const hi = lines.findIndex((l) => /date/i.test(l) && /(credit|deposit|amount)/i.test(l));
  if (hi < 0) return [];
  const head = split(lines[hi]).map((h) => h.toLowerCase());
  const col = (re: RegExp) => head.findIndex((h) => re.test(h));
  const cDate = col(/date/), cNar = col(/narration|description|particular|remark/), cRef = col(/ref|chq|cheque|utr/);
  const cCr = col(/credit|deposit/) >= 0 ? col(/credit|deposit/) : col(/amount/);
  const toIso = (d: string) => {
    const m = d.match(/^(\d{1,2})[/-](\d{1,2}|[A-Za-z]{3})[/-](\d{2,4})$/);
    if (!m) return /^\d{4}-\d{2}-\d{2}/.test(d) ? d.slice(0, 10) : '';
    const mon = isNaN(Number(m[2])) ? 'janfebmaraprmayjunjulaugsepoctnovdec'.indexOf(m[2].toLowerCase()) / 3 + 1 : Number(m[2]);
    const y = m[3].length === 2 ? '20' + m[3] : m[3];
    return `${y}-${String(mon).padStart(2, '0')}-${m[1].padStart(2, '0')}`;
  };
  return lines.slice(hi + 1).map(split).map((c) => ({
    date: toIso(c[cDate] || ''), narration: cNar >= 0 ? c[cNar] : '', ref: cRef >= 0 ? c[cRef] : '',
    amount: Number(String(c[cCr] || '').replace(/[^\d.-]/g, '')) || 0,
  })).filter((r) => r.date && r.amount > 0);
}

export default function BankPage() {
  const [lines, setLines] = useState<Line[]>([]);
  const [tab, setTab] = useState<'open' | 'done'>('open');
  const [account, setAccount] = useState('PNB current account');
  const [text, setText] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [orderFor, setOrderFor] = useState<{ line: string; q: string; hits: { id: string; number: string; contact_name: string | null }[] } | null>(null);
  const [ignoreFor, setIgnoreFor] = useState<{ line: string; note: string } | null>(null);

  const load = useCallback(async () => {
    const q = supabase.from('bank_line_list').select('*').order('txn_date', { ascending: false }).limit(300);
    const { data } = await (tab === 'open' ? q.in('status', ['unmatched', 'suggested']) : q.in('status', ['matched', 'ignored']));
    setLines((data as Line[]) || []);
  }, [tab]);
  useEffect(() => { load(); }, [load]);

  const importRows = async (rows: Row[], file: string) => {
    if (!rows.length) { setMsg({ tone: 'bad', text: 'No money-received lines found. The file needs a Date column and a Credit (or Deposit) column.' }); return; }
    const { data, error } = await supabase.rpc('os_bank_import', { p_account: account, p_file: file, p_rows: rows });
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    const r = data as { added: number; already_loaded: number; suggested: number; unmatched: number };
    setMsg({ tone: 'ok', text: `${r.added} receipts loaded (${r.suggested} with a match found, ${r.unmatched} to look at)${r.already_loaded ? `; ${r.already_loaded} were already loaded` : ''}.` });
    setText(''); load();
  };
  const act = async (p: PromiseLike<{ error: { message?: string } | null }>, ok: string) => {
    setMsg(null);
    const { error } = await p;
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok }); setOrderFor(null); setIgnoreFor(null); load(); }
  };
  const findOrder = async (line: string, q: string) => {
    setOrderFor({ line, q, hits: [] });
    if (q.trim().length < 2) return;
    const s = q.trim().replace(/[%,()]/g, '');
    const { data } = await supabase.from('sales_order_list').select('id, number, contact_name').or(`number.ilike.%${s}%,contact_name.ilike.%${s}%`).neq('status', 'cancelled').limit(8);
    setOrderFor({ line, q, hits: (data as { id: string; number: string; contact_name: string | null }[]) || [] });
  };

  const open = lines.filter((l) => l.status !== 'matched' && l.status !== 'ignored');
  return (
    <>
      <PageHeader title="Bank matching" subtitle="Load the bank statement; receipts are matched to the payments and orders they belong to. Confirm with one tap." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <Card title="Load a statement" className="mb-4">
        <div className="grid gap-3 sm:grid-cols-[240px_1fr]">
          <Field label="Bank account"><Input value={account} onChange={(e) => setAccount(e.target.value)} /></Field>
          <Field label="Statement file (CSV from net banking)">
            <input type="file" accept=".csv,text/csv" onChange={async (e) => { const f = e.target.files?.[0]; if (f) importRows(parseCsv(await f.text()), f.name); }} />
          </Field>
        </div>
        <details className="mt-2 text-sm"><summary className="cursor-pointer text-ms-muted">Or paste the rows</summary>
          <textarea className="mt-2 w-full rounded-ms border border-ms-line bg-ms-surface p-2 font-mono text-xs" rows={5} value={text} onChange={(e) => setText(e.target.value)}
            placeholder={'Date,Narration,Ref No,Debit,Credit\n21/12/2026,NEFT-HDFC-ANANYA SHARMA,UTR123456,,59000'} />
          <Button size="sm" className="mt-2" onClick={() => importRows(parseCsv(text), 'pasted')}>Load</Button>
        </details>
      </Card>
      {tab === 'open' && (
        <div className="mb-4 grid grid-cols-3 gap-3">
          <Stat label="To confirm" value={open.filter((l) => l.status === 'suggested').length} />
          <Stat label="No match found" value={open.filter((l) => l.status === 'unmatched').length} />
          <Stat label="Value waiting" value={money(open.reduce((s, l) => s + Number(l.amount), 0))} />
        </div>
      )}
      <div className="mb-3 flex gap-2">
        <Button size="sm" variant={tab === 'open' ? 'primary' : 'ghost'} onClick={() => setTab('open')}>To match</Button>
        <Button size="sm" variant={tab === 'done' ? 'primary' : 'ghost'} onClick={() => setTab('done')}>Done</Button>
      </div>
      <Card>
        {lines.length === 0 ? <p className="text-sm text-ms-muted">{tab === 'open' ? 'Nothing waiting.' : 'Nothing yet.'}</p> : (
          <Table head={['Date', 'Narration', 'Amount', 'Match', '']}>
            {lines.map((l) => (
              <tr key={l.id}>
                <td className="whitespace-nowrap">{shortDate(l.txn_date)}</td>
                <td><p className="text-sm">{l.narration}</p>{l.ref && <p className="text-xs text-ms-muted">{l.ref}</p>}</td>
                <td className="whitespace-nowrap font-semibold">{money(l.amount)}</td>
                <td>
                  {l.status === 'matched' ? <Badge tone="ok">Matched{l.order_number ? ` · ${l.order_number}` : ''}</Badge>
                    : l.status === 'ignored' ? <span className="text-sm text-ms-muted">Set aside: {l.note}</span>
                    : l.suggest_payment_id ? <span className="text-sm">Payment waiting on <b>{l.order_number}</b>{l.customer ? ` · ${l.customer}` : ''} ({l.suggest_mode}{l.suggest_ref ? ` ${l.suggest_ref}` : ''})</span>
                    : l.suggest_order_id ? <span className="text-sm">Balance of <b>{l.order_number}</b>{l.customer ? ` · ${l.customer}` : ''}</span>
                    : <span className="text-sm text-ms-muted">No match found</span>}
                  {orderFor?.line === l.id && (
                    <div className="mt-2">
                      <Input autoFocus value={orderFor.q} placeholder="Order number or customer" onChange={(e) => findOrder(l.id, e.target.value)} />
                      {orderFor.hits.map((h) => (
                        <button key={h.id} className="block w-full px-2 py-1 text-left text-sm hover:bg-ms-surface-2"
                          onClick={() => act(supabase.rpc('os_bank_match', { p_line: l.id, p_payment: null, p_order: h.id, p_kind: 'balance' }), `Recorded on ${h.number}.`)}>
                          {h.number} · {h.contact_name}
                        </button>
                      ))}
                    </div>
                  )}
                  {ignoreFor?.line === l.id && (
                    <div className="mt-2 flex gap-2">
                      <Input autoFocus value={ignoreFor.note} placeholder="What is it? (interest, refund…)" onChange={(e) => setIgnoreFor({ line: l.id, note: e.target.value })} />
                      <Button size="sm" onClick={() => act(supabase.rpc('os_bank_ignore', { p_line: l.id, p_note: ignoreFor.note }), 'Set aside.')}>Save</Button>
                    </div>
                  )}
                </td>
                <td className="whitespace-nowrap">
                  {(l.status === 'suggested' || l.status === 'unmatched') && <>
                    {l.suggest_payment_id && <Button size="sm" onClick={() => act(supabase.rpc('os_bank_match', { p_line: l.id, p_payment: l.suggest_payment_id, p_order: null }), 'Payment checked and matched.')}>Confirm</Button>}
                    {!l.suggest_payment_id && l.suggest_order_id && <Button size="sm" onClick={() => act(supabase.rpc('os_bank_match', { p_line: l.id, p_payment: null, p_order: l.suggest_order_id, p_kind: 'balance' }), 'Recorded on the order.')}>Confirm</Button>}{' '}
                    <Button size="sm" variant="ghost" onClick={() => setOrderFor({ line: l.id, q: '', hits: [] })}>Pick order</Button>{' '}
                    <Button size="sm" variant="ghost" onClick={() => setIgnoreFor({ line: l.id, note: '' })}>Set aside</Button>
                  </>}
                  {l.order_number && l.status === 'matched' && <Link className="text-sm underline" href={`/orders`}>Orders</Link>}
                </td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
    </>
  );
}
