'use client';

// Every product in one place: a photo grid with filters. Design and Marketing add and look after products here;
// everyone else finds a product, its photo, price and size.
import Link from 'next/link';
import { useEffect, useMemo, useState } from 'react';
import { Plus, Search } from 'lucide-react';
import { Badge, Button, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import ProductPhoto from '@/components/products/ProductPhoto';
import { loadMasters, rupees, STATUS_LABEL, STATUS_TONE, type Masters, type ProductRow } from '@/lib/products';

type Tab = 'active' | 'to_approve' | 'draft' | 'tidy' | 'retired';
const TABS: { key: Tab; label: string; hint: string }[] = [
  { key: 'active', label: 'In the catalogue', hint: 'Products Sales can quote' },
  { key: 'to_approve', label: 'Waiting for GM', hint: 'New products sent for approval' },
  { key: 'draft', label: 'Drafts', hint: 'Being prepared by Design or Marketing' },
  { key: 'tidy', label: 'Needs tidying', hint: 'In the catalogue but missing a code, category, collection or photo' },
  { key: 'retired', label: 'Retired', hint: 'No longer sold, and one-off items from old quotes' },
];
const PAGE = 60;
const COLS = 'id, code, legacy_code, name, status, mrp, proposed_mrp, image_path, brand_code, collection_name, category_name, needs_tidy, pending_mrp, pending_status, order_lines, photos';

export default function ProductsPage() {
  const access = useWorkspaceAccess();
  const canEdit = access.can('catalogue', 'edit');
  const [tab, setTab] = useState<Tab>('active');
  useEffect(() => { const t = new URLSearchParams(window.location.search).get('tab'); if (t && TABS.some((x) => x.key === t)) setTab(t as Tab); }, []);
  const [q, setQ] = useState('');
  const [brand, setBrand] = useState('');
  const [category, setCategory] = useState('');
  const [collection, setCollection] = useState('');
  const [sort, setSort] = useState<'name' | 'sold' | 'new'>('name');
  const [rows, setRows] = useState<ProductRow[]>([]);
  const [total, setTotal] = useState(0);
  const [limit, setLimit] = useState(PAGE);
  const [counts, setCounts] = useState<Partial<Record<Tab, number>>>({});
  const [m, setM] = useState<Masters | null>(null);
  const [error, setError] = useState('');
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    loadMasters().then(setM);
    const c = new URLSearchParams(window.location.search).get('collection');
    if (c) setCollection(c);
  }, []);
  useEffect(() => {
    (async () => {
      const c = async (f: (x: ReturnType<typeof base>) => ReturnType<typeof base>) => (await f(base()).limit(1)).count || 0;
      const base = () => supabase.from('product_list').select('id', { count: 'exact', head: true });
      const [a, t, d, ti, r] = await Promise.all([
        c((x) => x.eq('status', 'active')), c((x) => x.eq('status', 'to_approve')), c((x) => x.eq('status', 'draft')),
        c((x) => x.eq('status', 'active').eq('needs_tidy', true)), c((x) => x.eq('status', 'retired')),
      ]);
      setCounts({ active: a, to_approve: t, draft: d, tidy: ti, retired: r });
    })();
  }, []);
  useEffect(() => setLimit(PAGE), [tab, q, brand, category, collection, sort]);
  useEffect(() => {
    let alive = true;
    const t = setTimeout(async () => {
      setLoading(true);
      let x = supabase.from('product_list').select(COLS, { count: 'exact' });
      x = tab === 'tidy' ? x.eq('status', 'active').eq('needs_tidy', true) : x.eq('status', tab);
      if (brand) x = x.eq('brand_id', brand);
      if (category) x = category === 'none' ? x.is('category_id', null) : x.eq('category_id', category);
      if (collection) x = collection === 'none' ? x.is('collection_id', null) : x.eq('collection_id', collection);
      const s = q.trim().replace(/[,()]/g, ' ');
      if (s) x = x.or(`name.ilike.%${s}%,code.ilike.%${s}%,legacy_code.ilike.%${s}%`);
      x = sort === 'sold' ? x.order('order_lines', { ascending: false }).order('name')
        : sort === 'new' ? x.order('created_at', { ascending: false }) : x.order('name');
      const { data, count, error: e } = await x.range(0, limit - 1);
      if (!alive) return;
      setLoading(false);
      if (e) { setError(e.message); return; }
      setError(''); setRows((data as unknown as ProductRow[]) || []); setTotal(count || 0);
    }, 200);
    return () => { alive = false; clearTimeout(t); };
  }, [tab, q, brand, category, collection, sort, limit]);

  const collections = useMemo(() => (m?.collections || []).filter((c) => !brand || c.brand_id === brand), [m, brand]);
  const hint = TABS.find((t) => t.key === tab)?.hint;

  return (
    <>
      <PageHeader title="Products"
        subtitle="Every product we sell, with its photos, size and price. Design and Marketing add products; the GM approves new products and price changes before Sales can use them."
        actions={canEdit ? <Link href="/products/new"><Button><Plus className="h-4 w-4" />New product</Button></Link> : undefined} />

      <div className="mb-3 flex flex-wrap gap-1.5">
        {TABS.map((t) => (
          <button key={t.key} onClick={() => setTab(t.key)}
            className={`rounded-full border px-3.5 py-1.5 text-sm font-semibold transition ${tab === t.key ? 'border-ms-primary bg-ms-primary text-ms-on-primary' : 'border-ms-line bg-ms-surface text-ms-muted hover:text-ms-ink'}`}>
            {t.label}{counts[t.key] != null && <span className="ml-1.5 opacity-70">{counts[t.key]!.toLocaleString('en-IN')}</span>}
          </button>
        ))}
      </div>

      <div className="mb-4 grid gap-2 sm:grid-cols-2 lg:grid-cols-6">
        <div className="relative lg:col-span-2">
          <Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-ms-muted" />
          <Input className="pl-9" placeholder="Search name or code" value={q} onChange={(e) => setQ(e.target.value)} />
        </div>
        <Select value={brand} onChange={(e) => { setBrand(e.target.value); setCollection(''); }}>
          <option value="">All brands</option>
          {m?.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
        </Select>
        <Select value={category} onChange={(e) => setCategory(e.target.value)}>
          <option value="">All categories</option>
          <option value="none">No category yet</option>
          {m?.categories.filter((c) => c.is_active).map((c) => <option key={c.id} value={c.id}>{c.full_name || c.name}</option>)}
        </Select>
        <Select value={collection} onChange={(e) => setCollection(e.target.value)}>
            <option value="">All collections</option>
            <option value="none">No collection yet</option>
            {collections.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
        </Select>
        <Select value={sort} onChange={(e) => setSort(e.target.value as typeof sort)} aria-label="Sort">
            <option value="name">A–Z</option>
            <option value="sold">Most ordered</option>
            <option value="new">Newest</option>
        </Select>
      </div>

      {hint && <p className="mb-3 text-xs text-ms-muted">{hint} · {loading ? 'Loading…' : `${total.toLocaleString('en-IN')} product${total === 1 ? '' : 's'}`}</p>}
      {error && <Notice tone="bad">{error}</Notice>}
      {!loading && !rows.length && !error && (
        <div className="rounded-ms border border-dashed border-ms-line p-10 text-center text-sm text-ms-muted">
          Nothing here{q || brand || category || collection ? ' with these filters' : ''}.
        </div>
      )}

      <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-4 xl:grid-cols-6">
        {rows.map((p) => (
          <Link key={p.id} href={`/products/${p.id}${tab === 'tidy' ? '?tidy=1' : ''}`}
            className="group overflow-hidden rounded-[14px] border border-ms-line bg-ms-surface transition hover:-translate-y-0.5 hover:shadow-md">
            <div className="relative">
              <ProductPhoto catalogue={p.image_path} name={p.name} size="fill" rounded="rounded-none" className="border-0 border-b" />
              {p.status !== 'active' && <span className="absolute left-2 top-2"><Badge tone={STATUS_TONE[p.status]}>{STATUS_LABEL[p.status]}</Badge></span>}
              {p.pending_mrp != null && (
                <span className="absolute right-2 top-2"><Badge tone="warn">{p.pending_status === 'proposed' ? 'New MRP waiting' : 'MRP changing'}</Badge></span>
              )}
            </div>
            <div className="space-y-0.5 p-2.5">
              {tab === 'tidy' && (
                <div className="mb-1 flex flex-wrap gap-1">
                  {[!p.code && 'No code', !p.category_name && 'No category', !p.collection_name && 'No collection', !p.image_path && 'No photo', !p.brand_code && 'No brand']
                    .filter(Boolean).map((t) => <span key={t as string} className="rounded-full bg-ms-bad-soft px-1.5 py-0.5 text-[10px] font-bold text-ms-bad">{t}</span>)}
                </div>
              )}
              <div className="line-clamp-2 text-sm font-semibold leading-snug text-ms-ink group-hover:text-ms-primary">{p.name}</div>
              <div className="truncate text-[11px] text-ms-muted">
                {[p.brand_code, p.collection_name, p.category_name].filter(Boolean).join(' · ') || 'Not sorted yet'}
              </div>
              <div className="flex items-baseline justify-between gap-2 pt-1">
                <span className="text-sm font-bold text-ms-ink">{rupees(p.mrp ?? p.proposed_mrp)}</span>
                <span className="truncate font-mono text-[10px] text-ms-muted">{p.code || ''}</span>
              </div>
            </div>
          </Link>
        ))}
      </div>

      {rows.length < total && (
        <div className="mt-5 text-center">
          <Button variant="ghost" onClick={() => setLimit((l) => l + PAGE)}>Show more ({(total - rows.length).toLocaleString('en-IN')} left)</Button>
        </div>
      )}
    </>
  );
}
