'use client';

// Show the customer: a full-screen catalogue for the showroom tablet. The customer pages through our catalogues or
// picks products; prices show only when the salesperson turns them on; no costs or other customers ever appear.
// "Make a quote" turns the picks into a draft Selection quotation on the chosen lead.
import { useRouter } from 'next/navigation';
import { useEffect, useMemo, useState } from 'react';
import { Button, Card, Notice, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useSignedUrls } from '@/lib/files';
import { money, rpcError } from '@/lib/sales';
import { LeadPicker, ProductPicker, type PickedLead, type PickedProduct } from '@/components/sales/Pickers';

interface Book { id: string; title: string; brand_name: string | null; brand_id: string | null; page_list: { page_no: number; image_path: string | null; product_ids: string[] }[] }
interface Pick { id: string; name: string; mrp: number; qty: number }

export default function PresentPage() {
  const router = useRouter();
  const [books, setBooks] = useState<Book[]>([]);
  const [book, setBook] = useState<Book | null>(null);
  const [page, setPage] = useState(0);
  const [prices, setPrices] = useState(false);
  const [picks, setPicks] = useState<Pick[]>([]);
  const [pageProducts, setPageProducts] = useState<PickedProduct[]>([]);
  const [lead, setLead] = useState<PickedLead | null>(null);
  const [full, setFull] = useState(false);
  const [err, setErr] = useState('');
  const [busy, setBusy] = useState(false);

  useEffect(() => { supabase.from('catalogue_book_list').select('id, title, brand_name, brand_id, page_list').eq('active', true).order('sort')
    .then(({ data }) => setBooks((data as Book[]) || [])); }, []);
  const p = book?.page_list[page];
  const urls = useSignedUrls('os-catalogue', book ? book.page_list.map((x) => x.image_path) : books.map((b) => b.page_list[0]?.image_path));
  useEffect(() => {
    const ids = p?.product_ids || [];
    if (!ids.length) { setPageProducts([]); return; }
    supabase.from('products').select('id, name, code, mrp, brand_id, image_path').in('id', ids).then(({ data }) => setPageProducts((data as PickedProduct[]) || []));
  }, [p]);

  const add = (x: { id: string; name: string; mrp: number }) => setPicks((l) => l.some((y) => y.id === x.id) ? l.map((y) => y.id === x.id ? { ...y, qty: y.qty + 1 } : y) : [...l, { id: x.id, name: x.name, mrp: Number(x.mrp), qty: 1 }]);
  const total = useMemo(() => picks.reduce((s, x) => s + x.mrp * x.qty, 0), [picks]);
  const goFull = async () => { try { await document.documentElement.requestFullscreen(); setFull(true); } catch { setFull(true); } };
  const exit = async () => { if (document.fullscreenElement) await document.exitFullscreen().catch(() => null); setFull(false); };

  const makeQuote = async () => {
    setErr('');
    if (!lead) { setErr('Choose the lead first'); return; }
    if (!picks.length) { setErr('Pick at least one product'); return; }
    setBusy(true);
    const { data: q, error } = await supabase.rpc('os_quote_create', { p_lead: lead.id, p_type: 'selection', p_brand: lead.brand_id || book?.brand_id || null });
    if (error) { setErr(rpcError(error)); setBusy(false); return; }
    const r = await supabase.rpc('os_quote_add_lines', { p_quote: q, p: { lines: picks.map((x) => ({ product_id: x.id, qty: x.qty, discount_pct: 0 })) } });
    setBusy(false);
    if (r.error) { setErr(rpcError(r.error)); return; }
    await exit();
    router.push(`/sales/quotes/${q}`);
  };

  return (
    <div className={full ? 'fixed inset-0 z-50 overflow-auto bg-ms-bg p-4' : ''}>
      <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
        <h1 className="text-xl font-bold">{book ? book.title : 'Our catalogues'}</h1>
        <div className="flex items-center gap-3">
          <Toggle checked={prices} onChange={setPrices} label="Show prices" />
          {book && <Button size="sm" variant="ghost" onClick={() => { setBook(null); setPage(0); }}>All catalogues</Button>}
          {full ? <Button size="sm" variant="ghost" onClick={exit}>Exit</Button> : <Button size="sm" onClick={goFull}>Full screen</Button>}
        </div>
      </div>
      {!full && <p className="mb-3 text-sm text-ms-muted">For the showroom tablet: let the customer browse. Costs and other customers never show here.</p>}
      <div className="grid gap-4 lg:grid-cols-[1fr_320px]">
        <div>
          {!book ? (
            books.length === 0 ? <Card><p className="text-sm text-ms-muted">No catalogues yet. Add them in the Sales kit.</p></Card> : (
              <div className="grid grid-cols-2 gap-3 sm:grid-cols-3">
                {books.map((b) => (
                  <button key={b.id} className="rounded-ms border border-ms-line p-2 text-left" onClick={() => { setBook(b); setPage(0); }}>
                    <div className="mb-2 aspect-[3/4] overflow-hidden rounded-ms bg-ms-surface-2">
                      {b.page_list[0]?.image_path && urls[b.page_list[0].image_path] ? <img src={urls[b.page_list[0].image_path]} alt="" className="h-full w-full object-cover" /> : null}
                    </div>
                    <p className="font-semibold">{b.title}</p><p className="text-xs text-ms-muted">{b.brand_name}</p>
                  </button>
                ))}
              </div>
            )
          ) : (
            <>
              <div className="overflow-hidden rounded-ms border border-ms-line bg-ms-surface">
                {p?.image_path && urls[p.image_path] ? <img src={urls[p.image_path]} alt="" className="block w-full" /> : <div className="p-20 text-center text-ms-muted">Page {page + 1}</div>}
              </div>
              <div className="mt-2 flex flex-wrap gap-2">
                {pageProducts.map((x) => (
                  <Button key={x.id} size="sm" variant="ghost" onClick={() => add(x)}>+ {x.name}{prices ? ` · ${money(x.mrp)}` : ''}</Button>
                ))}
              </div>
              <div className="mt-3 flex items-center justify-between">
                <Button variant="ghost" disabled={page === 0} onClick={() => setPage(page - 1)}>← Back</Button>
                <span className="text-sm text-ms-muted">Page {page + 1} of {book.page_list.length}</span>
                <Button variant="ghost" disabled={page >= book.page_list.length - 1} onClick={() => setPage(page + 1)}>Next →</Button>
              </div>
            </>
          )}
        </div>
        <Card title="The customer likes">
          <ProductPicker onPick={add} placeholder="Add any product" />
          <div className="mt-3 space-y-2">
            {picks.length === 0 ? <p className="text-sm text-ms-muted">Nothing picked yet.</p> : picks.map((x) => (
              <div key={x.id} className="flex items-center justify-between gap-2 text-sm">
                <span>{x.name}</span>
                <span className="flex items-center gap-1">
                  <Button size="sm" variant="ghost" onClick={() => setPicks((l) => l.map((y) => y.id === x.id ? { ...y, qty: Math.max(0, y.qty - 1) } : y).filter((y) => y.qty > 0))}>−</Button>
                  {x.qty}
                  <Button size="sm" variant="ghost" onClick={() => add(x)}>+</Button>
                </span>
              </div>
            ))}
            {prices && picks.length > 0 && <p className="border-t border-ms-line pt-2 text-right font-semibold">{money(total)} <span className="text-xs font-normal text-ms-muted">MRP incl. GST</span></p>}
          </div>
          <div className="mt-4 space-y-2 border-t border-ms-line pt-3">
            <p className="text-xs text-ms-muted">For the salesperson</p>
            {lead ? <p className="text-sm">{lead.contact_name || lead.title} <button className="text-ms-muted" onClick={() => setLead(null)}>✕</button></p> : <LeadPicker onPick={setLead} />}
            {err && <Notice tone="bad">{err}</Notice>}
            <Button className="w-full" disabled={busy} onClick={makeQuote}>Make a quotation</Button>
          </div>
        </Card>
      </div>
    </div>
  );
}
