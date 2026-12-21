'use client';

// My costing requests: status and price only (never the cost). Prices that are ready come first.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Notice, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { REQ_STATUS, REQ_TONE, type RequestRow, isOpenReq, rupees, slaLabel } from '@/lib/costing';
import { ago } from '@/lib/sales';

type Tab = 'ready' | 'open' | 'used' | 'all';

export default function MyCostingRequests() {
  const [rows, setRows] = useState<RequestRow[] | null>(null);
  const [tab, setTab] = useState<Tab>('ready');

  const load = useCallback(async () => {
    const { data } = await supabase.from('costing_request_list').select('*').eq('is_sales_side', true).order('created_at', { ascending: false }).limit(300);
    const r = (data as RequestRow[]) || [];
    setRows(r);
    if (!r.some((x) => (x.status === 'costed' || x.status === 'approved') && !x.used_at)) setTab('open');
  }, []);
  useEffect(() => { load(); }, [load]);

  const lists: Record<Tab, RequestRow[]> = {
    ready: (rows || []).filter((r) => (r.status === 'costed' || r.status === 'approved') && !r.used_at),
    open: (rows || []).filter((r) => isOpenReq(r.status) || r.status === 'waiting_approval'),
    used: (rows || []).filter((r) => !!r.used_at),
    all: rows || [],
  };
  const tabs: [Tab, string][] = [['ready', 'Price ready'], ['open', 'Being costed'], ['used', 'In a quotation'], ['all', 'All']];

  return (
    <>
      <PageHeader title="Costing requests" subtitle="Custom items you asked Costing to price. You get the MRP; use it in a quotation in one tap."
        actions={<Link href="/sales/costing/new"><Button variant="accent">Request costing</Button></Link>} />
      <div className="mb-4 flex flex-wrap gap-2">
        {tabs.map(([k, l]) => (
          <button key={k} onClick={() => setTab(k)}
            className={`rounded-ms border px-3 py-1.5 text-sm font-semibold ${tab === k ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>
            {l} ({lists[k].length})
          </button>
        ))}
      </div>
      {!rows ? <p className="text-sm text-ms-muted">Loading…</p> : lists[tab].length === 0 ? (
        <Notice>{tab === 'ready' ? 'No prices waiting for you.' : 'Nothing here.'}</Notice>
      ) : (
        <ul className="grid gap-3 md:grid-cols-2">
          {lists[tab].map((r) => {
            const sla = slaLabel(r.due_at, r.paused_at, !isOpenReq(r.status));
            return (
              <li key={r.id}>
                <Link href={`/sales/costing/${r.id}`} className="block rounded-ms border border-ms-line bg-ms-surface p-4 transition hover:border-ms-ink">
                  <div className="flex items-start justify-between gap-2">
                    <div className="min-w-0">
                      <div className="font-bold">{r.number} {r.urgent && <Badge tone="bad">Urgent</Badge>}</div>
                      <div className="truncate text-sm">{r.title} <span className="text-ms-muted">× {Number(r.qty)}</span></div>
                      <div className="text-xs text-ms-muted">{[r.contact_name, r.quote_number, ago(r.created_at)].filter(Boolean).join(' · ')}</div>
                    </div>
                    <Badge tone={REQ_TONE[r.status]}>{REQ_STATUS[r.status]}</Badge>
                  </div>
                  <div className="mt-2 flex flex-wrap gap-x-3 text-xs">
                    {r.unit_mrp != null ? <span className="text-sm font-bold">{rupees(r.unit_mrp)} <span className="text-xs font-normal text-ms-muted">per piece</span></span>
                      : isOpenReq(r.status) && <span className={sla.tone === 'bad' ? 'text-ms-bad' : 'text-ms-muted'}>{r.status === 'need_info' ? 'Costing asked you a question' : sla.text}</span>}
                    {r.used_quote_number && <span className="text-ms-ok">In {r.used_quote_number}</span>}
                  </div>
                </Link>
              </li>
            );
          })}
        </ul>
      )}
    </>
  );
}
