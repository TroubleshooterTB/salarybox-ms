'use client';

// Photo library: approved photos, videos and brochures per brand, for posts, the sales kit and partners.
// Finished-installation photos arrive here on their own when the customer agreed to photos; Marketing keeps or drops them.
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, useSalesSettings } from '@/lib/sales';
import { compressImage, useSignedUrls } from '@/lib/files';
import { ASSET_KIND, useMarketingRole } from '@/lib/marketing';
import { ProductPicker, type PickedProduct } from '@/components/sales/Pickers';

interface Asset {
  id: string; brand_id: string | null; brand_name: string | null; kind: string; title: string | null; bucket: string; path: string; tags: string[];
  product_name: string | null; order_number: string | null; source: string; status: string; for_partners: boolean; created_at: string;
}

export default function LibraryPage() {
  const role = useMarketingRole();
  const settings = useSalesSettings();
  const [rows, setRows] = useState<Asset[]>([]);
  const [q, setQ] = useState('');
  const [brand, setBrand] = useState('');
  const [kind, setKind] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [up, setUp] = useState<{ brand_id: string; kind: string; title: string; tags: string; for_partners: boolean; product: PickedProduct | null }>({ brand_id: '', kind: 'photo', title: '', tags: '', for_partners: false, product: null });
  const [files, setFiles] = useState<File[]>([]);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const { data } = await supabase.from('marketing_asset_list').select('*').neq('status', 'rejected').order('created_at', { ascending: false }).limit(300);
    setRows((data as Asset[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  const catUrls = useSignedUrls('os-catalogue', rows.filter((r) => r.bucket === 'os-catalogue').map((r) => r.path));
  const fileUrls = useSignedUrls('os-files', rows.filter((r) => r.bucket === 'os-files').map((r) => r.path));
  const url = (a: Asset) => (a.bucket === 'os-files' ? fileUrls : catUrls)[a.path];

  const review = rows.filter((r) => r.status === 'review');
  const shown = useMemo(() => rows.filter((r) => r.status === 'approved'
    && (!brand || r.brand_id === brand) && (!kind || r.kind === kind)
    && (!q.trim() || [r.title, r.product_name, r.order_number, ...r.tags].join(' ').toLowerCase().includes(q.trim().toLowerCase()))), [rows, brand, kind, q]);

  const decide = async (a: Asset, status: 'approved' | 'rejected') => {
    const { error } = await supabase.rpc('os_asset_save', { p: { id: a.id, brand_id: a.brand_id, title: a.title, status } });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else load();
  };

  const upload = async () => {
    if (files.length === 0) { setMsg({ tone: 'bad', text: 'Choose the files first.' }); return; }
    setBusy(true); setMsg(null);
    try {
      for (const f0 of files) {
        const f = f0.type.startsWith('image/') ? await compressImage(f0) : f0;
        const path = `library/${up.brand_id || 'all'}/${Date.now()}-${f.name.replace(/[^\w.-]+/g, '_')}`;
        const r = await supabase.storage.from('os-catalogue').upload(path, f, { contentType: f.type, upsert: false });
        if (r.error) throw new Error(r.error.message);
        const { error } = await supabase.rpc('os_asset_save', { p: {
          path, brand_id: up.brand_id || null, kind: f.type.startsWith('video/') ? 'video' : up.kind, title: up.title || f0.name.replace(/\.[^.]+$/, ''),
          tags: up.tags.split(',').map((t) => t.trim()).filter(Boolean), product_id: up.product?.id || null, for_partners: up.for_partners,
        } });
        if (error) throw new Error(rpcError(error));
      }
      setMsg({ tone: 'ok', text: `${files.length} file${files.length === 1 ? '' : 's'} added to the library.` });
      setFiles([]); load();
    } catch (e) { setMsg({ tone: 'bad', text: (e as Error).message }); }
    setBusy(false);
  };

  return (
    <>
      <PageHeader title="Photo library" subtitle="Approved photos, videos and brochures per brand, for posts, the sales kit and partners. Finished-installation photos come in on their own when the customer agreed." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}

      {role.staff && review.length > 0 && (
        <Card title={`New photos to review (${review.length})`} className="mb-4">
          <div className="grid gap-3 sm:grid-cols-4">
            {review.map((a) => (
              <div key={a.id} className="rounded-md border border-ms-line p-2">
                {url(a) ? <img src={url(a)} alt="" className="mb-2 aspect-square w-full rounded object-cover" /> : <div className="mb-2 aspect-square w-full rounded bg-ms-surface-2" />}
                <p className="text-sm font-medium">{a.title}</p>
                <p className="text-xs text-ms-muted">From installation{a.order_number ? ` · ${a.order_number}` : ''}</p>
                <div className="mt-2 flex gap-2"><Button size="sm" onClick={() => decide(a, 'approved')}>Keep</Button><Button size="sm" variant="ghost" onClick={() => decide(a, 'rejected')}>Drop</Button></div>
              </div>
            ))}
          </div>
        </Card>
      )}

      <div className="mb-3 grid gap-2 sm:grid-cols-4">
        <Input value={q} placeholder="Search by name, product or tag" onChange={(e) => setQ(e.target.value)} />
        <Select value={brand} onChange={(e) => setBrand(e.target.value)}><option value="">All brands</option>{settings.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</Select>
        <Select value={kind} onChange={(e) => setKind(e.target.value)}><option value="">Everything</option>{Object.entries(ASSET_KIND).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</Select>
        <p className="self-center text-sm text-ms-muted">{shown.length} item{shown.length === 1 ? '' : 's'}</p>
      </div>
      {shown.length === 0 ? <p className="text-sm text-ms-muted">Nothing here yet.</p> : (
        <div className="grid gap-3 sm:grid-cols-5">
          {shown.map((a) => (
            <div key={a.id} className="rounded-md border border-ms-line bg-ms-surface p-2">
              {a.kind === 'video' ? <video src={url(a)} className="mb-2 aspect-square w-full rounded bg-ms-surface-2 object-cover" controls />
                : a.kind === 'photo' || a.kind === 'logo' ? (url(a) ? <img src={url(a)} alt="" className="mb-2 aspect-square w-full rounded object-cover" /> : <div className="mb-2 aspect-square w-full rounded bg-ms-surface-2" />)
                : <div className="mb-2 flex aspect-square w-full items-center justify-center rounded bg-ms-surface-2 text-sm text-ms-muted">{ASSET_KIND[a.kind]}</div>}
              <p className="truncate text-sm font-medium">{a.title || ASSET_KIND[a.kind]}</p>
              <p className="truncate text-xs text-ms-muted">{a.brand_name || 'All brands'}{a.product_name ? ` · ${a.product_name}` : ''}</p>
              <div className="mt-1 flex flex-wrap gap-1">{a.tags.slice(0, 3).map((t) => <Badge key={t}>{t}</Badge>)}{a.for_partners && <Badge tone="accent">Partners</Badge>}</div>
              {url(a) && <a href={url(a)} target="_blank" rel="noreferrer" className="mt-1 block text-xs text-ms-accent underline">Download</a>}
            </div>
          ))}
        </div>
      )}

      {role.staff && (
        <Card title="Add to the library" className="mt-4">
          <div className="grid gap-3 sm:grid-cols-3">
            <Field label="Files"><input type="file" multiple accept="image/*,video/*,application/pdf" onChange={(e) => setFiles(Array.from(e.target.files || []))} className="text-sm" /></Field>
            <Field label="Brand"><Select value={up.brand_id} onChange={(e) => setUp({ ...up, brand_id: e.target.value })}><option value="">All brands</option>{settings.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</Select></Field>
            <Field label="What it is"><Select value={up.kind} onChange={(e) => setUp({ ...up, kind: e.target.value })}>{Object.entries(ASSET_KIND).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</Select></Field>
            <Field label="Title (optional)" hint="Left empty, the file name is used"><Input value={up.title} onChange={(e) => setUp({ ...up, title: e.target.value })} /></Field>
            <Field label="Tags" hint="Comma separated: balcony, swing, rope"><Input value={up.tags} onChange={(e) => setUp({ ...up, tags: e.target.value })} /></Field>
            <Field label="Product (optional)">{up.product ? <p className="text-sm">{up.product.name} <button className="text-ms-accent" onClick={() => setUp({ ...up, product: null })}>change</button></p> : <ProductPicker onPick={(p) => setUp({ ...up, product: p })} />}</Field>
          </div>
          <div className="mt-3 flex items-center gap-4">
            <Toggle checked={up.for_partners} onChange={(v) => setUp({ ...up, for_partners: v })} label="Partners may download it" />
            <Button disabled={busy} onClick={upload}>{busy ? 'Uploading…' : 'Upload'}</Button>
          </div>
        </Card>
      )}
    </>
  );
}
