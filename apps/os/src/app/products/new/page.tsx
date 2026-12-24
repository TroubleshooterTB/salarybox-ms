'use client';

// Start a new product as a draft. Photos, finishes and packing are added on the product page; then it goes to the GM.
import { useRouter } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button, Card, Notice, PageHeader, Steps } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import ProductForm, { draftToJson, emptyDraft, type ProductDraft } from '@/components/products/ProductForm';
import { loadMasters, type Masters } from '@/lib/products';

export default function NewProduct() {
  const router = useRouter();
  const access = useWorkspaceAccess();
  const [m, setM] = useState<Masters | null>(null);
  const [d, setD] = useState<ProductDraft>(emptyDraft());
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [similar, setSimilar] = useState<{ id: string; name: string; status: string }[]>([]);
  useEffect(() => { loadMasters().then(setM); }, []);
  useEffect(() => {
    const n = d.name.trim();
    if (n.length < 3) { setSimilar([]); return; }
    const t = setTimeout(async () => {
      const { data } = await supabase.from('product_list').select('id, name, status').ilike('name', `%${n.replace(/[%,()]/g, ' ')}%`).neq('status', 'retired').limit(5);
      setSimilar((data as typeof similar) || []);
    }, 300);
    return () => clearTimeout(t);
  }, [d.name]);

  if (!access.can('catalogue', 'edit')) return <Notice tone="warn">Only Design and Marketing add products.</Notice>;

  const save = async () => {
    setBusy(true); setError('');
    const { data, error: e } = await supabase.rpc('os_product_save', { p_id: null, p: draftToJson(d, true) });
    setBusy(false);
    if (e) { setError(rpcError(e)); return; }
    router.push(`/products/${data}?added=1`);
  };

  return (
    <>
      <PageHeader title="New product" subtitle="Start with the basics. Next you add photos and finishes, then send it to the GM. Sales can quote it once it is approved." />
      <div className="mb-5"><Steps steps={['Basics', 'Photos and finishes', 'GM approves', 'In the catalogue']} current={0} /></div>
      <Card>
        {m ? <ProductForm d={d} set={(p) => setD((x) => ({ ...x, ...p }))} m={m} /> : <p className="text-sm text-ms-muted">Loading…</p>}
        {similar.length > 0 && (
          <Notice tone="warn">
            Similar names already exist: {similar.map((s, i) => (
              <span key={s.id}>{i > 0 && ', '}<a className="font-semibold underline" href={`/products/${s.id}`} target="_blank" rel="noreferrer">{s.name}</a></span>
            ))}. Check it is not the same product.
          </Notice>
        )}
        {error && <div className="mt-3"><Notice tone="bad">{error}</Notice></div>}
        <div className="mt-5 flex justify-end gap-2">
          <Button variant="ghost" onClick={() => router.back()}>Cancel</Button>
          <Button onClick={save} disabled={busy || !d.name.trim()}>{busy ? 'Saving…' : 'Save draft and add photos'}</Button>
        </div>
      </Card>
    </>
  );
}
