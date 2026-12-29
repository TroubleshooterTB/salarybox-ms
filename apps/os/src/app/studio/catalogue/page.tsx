'use client';

import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Select, Stat, Table, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { useStudioAccess } from '@/components/studio/StudioShell';
import { errorText } from '@/lib/os';
import { useSignedUrls } from '@/lib/files';

interface Family { code: string; name: string; sort: number }
interface Finish {
  id: string; family_code: string; code: string | null; name: string; maker: string | null; notes: string | null;
  image_path: string | null; is_active: boolean; is_discontinued: boolean;
}
interface Product {
  id: string; code: string | null; legacy_code: string | null; name: string; mrp: number | null; image_path: string | null;
  is_catalogue: boolean; archived: boolean; use_count: number; product_type: string;
  category: { full_name: string | null } | null; brand: { code: string } | null;
}

const PAGE = 48;
const money = (n: number | null) => (n == null ? '—' : '₹' + Math.round(n).toLocaleString('en-IN'));

export default function CataloguePage() {
  const [tab, setTab] = useState<'finishes' | 'products'>('finishes');
  return (
    <>
      <PageHeader title="Catalogue & finishes"
        subtitle="Finish masters (fabrics, wicker and rope, powder coats, wood, stone, glass) and the product catalogue. Only active finishes are offered in quotes, the configurator and the partner portal." />
      <div className="mb-4 inline-flex rounded-ms border border-ms-line bg-ms-surface p-0.5">
        {(['finishes', 'products'] as const).map((t) => (
          <button key={t} onClick={() => setTab(t)}
            className={`rounded-ms px-4 py-1.5 text-sm font-semibold ${tab === t ? 'bg-ms-primary text-ms-on-primary' : 'text-ms-muted hover:text-ms-ink'}`}>
            {t === 'finishes' ? 'Finishes' : 'Products'}
          </button>
        ))}
      </div>
      {tab === 'finishes' ? <Finishes /> : <Products />}
    </>
  );
}

function Finishes() {
  const access = useStudioAccess();
  const canEdit = access.can('catalogue', 'edit');
  const [families, setFamilies] = useState<Family[]>([]);
  const [counts, setCounts] = useState<Record<string, { all: number; active: number }>>({});
  const [family, setFamily] = useState('fabric');
  const [rows, setRows] = useState<Finish[]>([]);
  const [q, setQ] = useState('');
  const [show, setShow] = useState<'all' | 'active' | 'inactive'>('all');
  const [limit, setLimit] = useState(PAGE);
  const [error, setError] = useState('');

  useEffect(() => {
    (async () => {
      const [f, c] = await Promise.all([
        supabase.from('finish_families').select('*').order('sort'),
        allPages(() => supabase.from('finish_options').select('family_code, is_active').order('id')),
      ]);
      setFamilies(f.data || []);
      const m: Record<string, { all: number; active: number }> = {};
      for (const r of c.data || []) {
        m[r.family_code] ??= { all: 0, active: 0 };
        m[r.family_code].all++;
        if (r.is_active) m[r.family_code].active++;
      }
      setCounts(m);
    })();
  }, []);

  const load = useCallback(async () => {
    const { data, error: e } = await allPages(() => supabase.from('finish_options')
      .select('id, family_code, code, name, maker, notes, image_path, is_active, is_discontinued')
      .eq('family_code', family).order('sort').order('name').order('id'));
    setError(errorText(e)); setRows(data || []); setLimit(PAGE);
  }, [family]);
  useEffect(() => { load(); }, [load]);

  const visible = useMemo(() => {
    const s = q.trim().toLowerCase();
    return rows.filter((r) => (show === 'all' || (show === 'active') === r.is_active)
      && (!s || r.name.toLowerCase().includes(s) || (r.code || '').toLowerCase().includes(s) || (r.maker || '').toLowerCase().includes(s)));
  }, [rows, q, show]);
  const page = visible.slice(0, limit);
  const urls = useSignedUrls('os-catalogue', page.map((r) => r.image_path));

  const setActive = async (r: Finish, on: boolean) => {
    setError('');
    setRows((all) => all.map((x) => (x.id === r.id ? { ...x, is_active: on } : x)));
    const { error: e } = await supabase.from('finish_options').update({ is_active: on }).eq('id', r.id);
    if (e) { setError(errorText(e)); load(); }
  };

  return (
    <>
      <div className="mb-4 flex flex-wrap gap-2">
        {families.map((f) => (
          <button key={f.code} onClick={() => setFamily(f.code)}
            className={`rounded-ms border px-3 py-1.5 text-xs font-semibold ${family === f.code ? 'border-ms-ink bg-ms-ink text-ms-surface' : 'border-ms-line bg-ms-surface text-ms-ink hover:bg-ms-surface-2'}`}>
            {f.name} <span className="opacity-60">{counts[f.code]?.all ?? 0}</span>
          </button>
        ))}
      </div>
      <div className="mb-4 flex flex-wrap gap-2">
        <div className="w-72"><Input placeholder="Search name, code or maker" value={q} onChange={(e) => setQ(e.target.value)} /></div>
        <div className="w-40">
          <Select value={show} onChange={(e) => setShow(e.target.value as typeof show)}>
            <option value="all">All</option><option value="active">Active only</option><option value="inactive">Inactive only</option>
          </Select>
        </div>
        <span className="self-center text-xs text-ms-muted">{visible.length} shown · {counts[family]?.active ?? 0} active</span>
      </div>
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 md:grid-cols-4 xl:grid-cols-6">
        {page.map((r) => (
          <div key={r.id} className={`overflow-hidden rounded-ms border border-ms-line bg-ms-surface ${r.is_active ? '' : 'opacity-60'}`}>
            <div className="aspect-square bg-ms-surface-2">
              {r.image_path && urls[r.image_path]
                // eslint-disable-next-line @next/next/no-img-element
                ? <img src={urls[r.image_path]} alt={r.name} loading="lazy" className="h-full w-full object-cover" />
                : <div className="flex h-full items-center justify-center text-[11px] text-ms-muted">{r.image_path ? 'Loading…' : 'No swatch'}</div>}
            </div>
            <div className="p-2.5">
              <div className="line-clamp-2 min-h-[2.4em] text-xs font-semibold leading-tight text-ms-ink" title={r.name}>{r.name}</div>
              <div className="mt-1.5 flex items-center justify-between gap-1">
                <span className="flex flex-wrap gap-1">
                  {r.maker && <Badge>{r.maker}</Badge>}
                  {r.is_discontinued && <Badge tone="bad">Discontinued</Badge>}
                </span>
                <Toggle checked={r.is_active} disabled={!canEdit} label={`Active: ${r.name}`} onChange={(on) => setActive(r, on)} />
              </div>
            </div>
          </div>
        ))}
      </div>
      {visible.length > limit && (
        <div className="mt-4 text-center"><Button variant="ghost" onClick={() => setLimit((l) => l + PAGE)}>Show more ({visible.length - limit} left)</Button></div>
      )}
    </>
  );
}

function Products() {
  const [rows, setRows] = useState<Product[]>([]);
  const [total, setTotal] = useState(0);
  const [stats, setStats] = useState({ catalogue: 0, archived: 0, noPhoto: 0, noBrand: 0 });
  const [q, setQ] = useState('');
  const [which, setWhich] = useState<'catalogue' | 'archived' | 'all'>('catalogue');
  const [pageNo, setPageNo] = useState(0);
  const [error, setError] = useState('');

  useEffect(() => {
    (async () => {
      const c = (f: (b: ReturnType<typeof base>) => ReturnType<typeof base>) => f(base()).then((r) => r.count || 0);
      const base = () => supabase.from('products').select('id', { count: 'exact', head: true });
      const [cat, arc, nop, nob] = await Promise.all([
        c((b) => b.eq('is_catalogue', true)), c((b) => b.eq('archived', true)),
        c((b) => b.eq('is_catalogue', true).is('image_path', null)), c((b) => b.eq('is_catalogue', true).is('brand_id', null)),
      ]);
      setStats({ catalogue: cat, archived: arc, noPhoto: nop, noBrand: nob });
    })();
  }, []);

  const load = useCallback(async () => {
    let qy = supabase.from('products')
      .select('id, code, legacy_code, name, mrp, image_path, is_catalogue, archived, use_count, product_type, category:product_categories(full_name), brand:brands(code)', { count: 'exact' })
      .order('use_count', { ascending: false }).order('name')
      .range(pageNo * 50, pageNo * 50 + 49);
    if (which === 'catalogue') qy = qy.eq('is_catalogue', true);
    if (which === 'archived') qy = qy.eq('archived', true);
    const s = q.trim().replace(/[%,()]/g, ' ');
    if (s) qy = qy.or(`name.ilike.%${s}%,legacy_code.ilike.%${s}%,code.ilike.%${s}%`);
    const { data, count, error: e } = await qy;
    setError(errorText(e)); setRows((data as unknown as Product[]) || []); setTotal(count || 0);
  }, [q, which, pageNo]);
  useEffect(() => { const t = setTimeout(load, 250); return () => clearTimeout(t); }, [load]);
  const urls = useSignedUrls('os-catalogue', rows.map((r) => r.image_path));

  return (
    <>
      <div className="mb-4 grid grid-cols-2 gap-3 md:grid-cols-4">
        <Stat label="Catalogue products" value={stats.catalogue.toLocaleString('en-IN')} note="Quoted 2 or more times in Odoo" />
        <Stat label="Archived one-offs" value={stats.archived.toLocaleString('en-IN')} note="Kept for quote history" />
        <Stat label="Catalogue without photo" value={stats.noPhoto} />
        <Stat label="Catalogue without brand" value={stats.noBrand} note="Filled from the clean-up sheet" />
      </div>
      <Card>
        <div className="mb-3 flex flex-wrap gap-2">
          <div className="w-72"><Input placeholder="Search name or code" value={q} onChange={(e) => { setQ(e.target.value); setPageNo(0); }} /></div>
          <div className="w-44">
            <Select value={which} onChange={(e) => { setWhich(e.target.value as typeof which); setPageNo(0); }}>
              <option value="catalogue">Catalogue</option><option value="archived">Archived one-offs</option><option value="all">Everything</option>
            </Select>
          </div>
          <span className="self-center text-xs text-ms-muted">{total.toLocaleString('en-IN')} products</span>
        </div>
        {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
        <Table head={['', 'Product', 'Code', 'Category', 'Brand', 'MRP', 'Quoted']}>
          {rows.map((p) => (
            <tr key={p.id}>
              <td className="w-14">
                <div className="h-10 w-10 overflow-hidden rounded-ms bg-ms-surface-2">
                  {/* eslint-disable-next-line @next/next/no-img-element */}
                  {p.image_path && urls[p.image_path] && <img src={urls[p.image_path]} alt="" loading="lazy" className="h-full w-full object-cover" />}
                </div>
              </td>
              <td className="max-w-[22rem]"><div className="truncate font-semibold" title={p.name}>{p.name}</div>
                {p.product_type !== 'made' && <Badge>{p.product_type}</Badge>}{p.archived && <> <Badge>Archived</Badge></>}</td>
              <td className="whitespace-nowrap font-mono text-xs">{p.code || <span className="text-ms-muted">{p.legacy_code || '—'}</span>}</td>
              <td className="max-w-[14rem] truncate text-xs text-ms-muted" title={p.category?.full_name || ''}>{p.category?.full_name || '—'}</td>
              <td>{p.brand ? <Badge tone="accent">{p.brand.code}</Badge> : <span className="text-xs text-ms-muted">—</span>}</td>
              <td className="whitespace-nowrap text-right tabular-nums">{money(p.mrp)}</td>
              <td className="text-right tabular-nums">{p.use_count}</td>
            </tr>
          ))}
        </Table>
        <div className="mt-3 flex items-center justify-end gap-2 text-xs text-ms-muted">
          <Button size="sm" variant="ghost" disabled={pageNo === 0} onClick={() => setPageNo((n) => n - 1)}>Previous</Button>
          <span>Page {pageNo + 1} of {Math.max(1, Math.ceil(total / 50))}</span>
          <Button size="sm" variant="ghost" disabled={(pageNo + 1) * 50 >= total} onClick={() => setPageNo((n) => n + 1)}>Next</Button>
        </div>
      </Card>
    </>
  );
}
