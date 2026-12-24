'use client';

// Sales kit: our designed catalogues, my visiting card, and the links I have sent with who opened them.
// A link sent from here is personal: when the customer opens it, I am told and the lead warms up.
// Marketing adds catalogues (title, brand and the page pictures, each page linked to the products on it).
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { BookOpen } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { useSignedUrls, compressImage } from '@/lib/files';
import { ago, rpcError, useSalesSettings, waHref } from '@/lib/sales';
import { SHARE_LABEL, copyText, makeShareLink, type ShareKind } from '@/lib/salesTools';
import { LeadPicker, ProductPicker, type PickedLead, type PickedProduct } from '@/components/sales/Pickers';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';

interface Book { id: string; title: string; edition: string | null; brand_id: string | null; brand_name: string | null; cover_path: string | null; pages: number; active: boolean;
  page_list: { page_no: number; image_path: string | null; product_ids: string[] }[] }
interface Sent { id: string; kind: ShareKind; what: string; lead_id: string | null; lead_title: string | null; created_at: string; views: number;
  last_seen_at: string | null; seconds: number; top_pages: { page: number; seconds: number }[] }

export default function KitPage() {
  const { session } = useStore();
  const me = session?.user?.id;
  const access = useWorkspaceAccess();
  const settings = useSalesSettings();
  const [books, setBooks] = useState<Book[]>([]);
  const [sent, setSent] = useState<Sent[]>([]);
  const [lead, setLead] = useState<PickedLead | null>(null);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [link, setLink] = useState<{ url: string; text: string } | null>(null);
  const [adding, setAdding] = useState(false);
  const canEdit = access.can('catalogue', 'edit') || access.can('sales.quotes', 'approve');
  const covers = useSignedUrls('os-catalogue', books.map((b) => b.cover_path || b.page_list[0]?.image_path));

  const load = useCallback(async () => {
    const [b, s] = await Promise.all([
      supabase.from('catalogue_book_list').select('*').order('sort').order('title'),
      supabase.from('share_link_list').select('*').neq('kind', 'approval').order('created_at', { ascending: false }).limit(50),
    ]);
    setBooks((b.data as Book[]) || []); setSent((s.data as Sent[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);

  const share = async (kind: ShareKind, ref: string, what: string) => {
    setMsg(null);
    const r = await makeShareLink(kind, ref, lead?.id);
    if (r.error || !r.url) { setMsg({ tone: 'bad', text: r.error || 'Could not make the link' }); return; }
    const text = kind === 'card' ? `Here is my visiting card: ${r.url}` : `Here is the ${what} we spoke about: ${r.url}`;
    setLink({ url: r.url, text });
    load();
  };

  return (
    <>
      <PageHeader title="Sales kit" subtitle="Catalogues and your visiting card to send to customers. You are told when they open what you sent."
        actions={<div className="flex flex-wrap gap-2">
          <Link href="/sales/kit/print" className="rounded-full border border-ms-line bg-ms-surface px-4 py-2 text-sm font-semibold text-ms-ink hover:bg-ms-surface-2">Catalogue and price list PDF</Link>
          <Link href="/offline" className="rounded-full border border-ms-line bg-ms-surface px-4 py-2 text-sm font-semibold text-ms-ink hover:bg-ms-surface-2">Use offline</Link>
        </div>} />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <Card className="mb-4">
        <div className="grid gap-3 sm:grid-cols-[1fr_auto]">
          <Field label="Sending to (choose the lead so the view is noted on it)">
            {lead ? (
              <div className="flex items-center justify-between rounded-ms border border-ms-line px-3 py-2 text-sm">
                {lead.contact_name || lead.title}<button className="text-ms-muted" onClick={() => setLead(null)}>✕</button>
              </div>
            ) : <LeadPicker onPick={setLead} />}
          </Field>
          <div className="flex items-end"><Button variant="ghost" onClick={() => me && share('card', me, 'card')}>Send my visiting card</Button></div>
        </div>
        {link && (
          <div className="mt-3 rounded-ms bg-ms-surface-2 p-3 text-sm">
            <p className="break-all">{link.url}</p>
            <div className="mt-2 flex gap-2">
              {lead?.contact_phone && <a href={waHref(lead.contact_phone, link.text)} target="_blank" rel="noreferrer"><Button size="sm">Send on WhatsApp</Button></a>}
              <Button size="sm" variant="ghost" onClick={async () => setMsg((await copyText(link.text)) ? { tone: 'ok', text: 'Copied.' } : null)}>Copy</Button>
              <a href={link.url} target="_blank" rel="noreferrer"><Button size="sm" variant="ghost">Open</Button></a>
            </div>
          </div>
        )}
      </Card>

      <Card title="Catalogues" actions={canEdit ? <Button size="sm" variant="ghost" onClick={() => setAdding(!adding)}>{adding ? 'Close' : 'Add a catalogue'}</Button> : null}>
        {adding && <AddBook brands={settings.brands} onSaved={() => { setAdding(false); load(); }} />}
        {books.length === 0 ? <p className="text-sm text-ms-muted">No catalogues yet. Marketing adds them here.</p> : (
          <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
            {books.filter((b) => b.active).map((b) => {
              const c = b.cover_path || b.page_list[0]?.image_path;
              return (
                <div key={b.id} className="rounded-ms border border-ms-line p-2">
                  {c && covers[c] ? (
                    <div className="mb-2 aspect-[3/4] overflow-hidden rounded-ms bg-ms-surface-2"><img src={covers[c]} alt="" className="h-full w-full object-cover" /></div>
                  ) : (
                    <div className="mb-2 flex aspect-[4/3] flex-col items-center justify-center gap-2 rounded-ms bg-ms-accent-soft text-ms-accent">
                      <BookOpen className="h-8 w-8" /><span className="text-xs font-semibold">{b.pages} pages</span>
                    </div>
                  )}
                  <p className="text-sm font-semibold">{b.title}</p>
                  <p className="text-xs text-ms-muted">{b.brand_name}{b.edition ? ` · ${b.edition}` : ''} · {b.pages} pages</p>
                  <Button size="sm" className="mt-2 w-full" onClick={() => share('book', b.id, 'catalogue')}>Send</Button>
                </div>
              );
            })}
          </div>
        )}
        <div className="mt-4">
          <Field label="Or send one product">
            <ProductPicker onPick={(p: PickedProduct) => share('product', p.id, p.name)} />
          </Field>
        </div>
      </Card>

      <Card title="What I sent" className="mt-4">
        {sent.length === 0 ? <p className="text-sm text-ms-muted">Nothing sent yet.</p> : (
          <Table head={['Sent', 'What', 'To', 'Opened', 'Time spent', 'Most read pages']}>
            {sent.map((s) => (
              <tr key={s.id}>
                <td>{ago(s.created_at)}</td>
                <td>{s.kind === 'card' ? 'My visiting card' : `${SHARE_LABEL[s.kind]}: ${s.what}`}</td>
                <td>{s.lead_id ? <Link className="underline" href={`/sales/leads/${s.lead_id}`}>{s.lead_title}</Link> : '—'}</td>
                <td>{s.views > 0 ? <Badge tone={s.views >= 3 ? 'bad' : 'ok'}>{s.views}× · {ago(s.last_seen_at)}</Badge> : <span className="text-ms-muted">Not yet</span>}</td>
                <td>{s.seconds > 0 ? `${Math.round(s.seconds / 60) || '<1'} min` : '—'}</td>
                <td>{s.top_pages.length ? s.top_pages.slice(0, 3).map((p) => `p.${p.page}`).join(', ') : '—'}</td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
    </>
  );
}

function AddBook({ brands, onSaved }: { brands: { id: string; name: string }[]; onSaved: () => void }) {
  const [title, setTitle] = useState('');
  const [edition, setEdition] = useState('');
  const [brand, setBrand] = useState('');
  const [files, setFiles] = useState<File[]>([]);
  const [busy, setBusy] = useState('');
  const [err, setErr] = useState('');
  const save = async () => {
    setErr('');
    if (!title.trim()) { setErr('Give the catalogue a title'); return; }
    const { data: id, error } = await supabase.rpc('os_book_save', { p: { title, edition, brand_id: brand || null } });
    if (error) { setErr(rpcError(error)); return; }
    const pages: { page_no: number; image_path: string }[] = [];
    const sorted = [...files].sort((a, b) => a.name.localeCompare(b.name, undefined, { numeric: true }));
    for (let i = 0; i < sorted.length; i++) {
      setBusy(`Uploading page ${i + 1} of ${sorted.length}…`);
      const f = await compressImage(sorted[i], 1800);
      const path = `books/${id}/${i + 1}-${Date.now()}.${f.type === 'image/webp' ? 'webp' : 'jpg'}`;
      const up = await supabase.storage.from('os-catalogue').upload(path, f, { contentType: f.type, upsert: true });
      if (up.error) { setErr('A page could not be uploaded: ' + up.error.message); setBusy(''); return; }
      pages.push({ page_no: i + 1, image_path: path });
    }
    if (pages.length) {
      const r = await supabase.rpc('os_book_save', { p: { id, title, edition, brand_id: brand || null, cover_path: pages[0].image_path, pages } });
      if (r.error) { setErr(rpcError(r.error)); setBusy(''); return; }
    }
    setBusy(''); onSaved();
  };
  return (
    <div className="mb-4 grid gap-3 rounded-ms bg-ms-surface-2 p-3 sm:grid-cols-2">
      <Field label="Title"><Input value={title} onChange={(e) => setTitle(e.target.value)} placeholder="Suave Lifestyles" /></Field>
      <Field label="Edition"><Input value={edition} onChange={(e) => setEdition(e.target.value)} placeholder="2026" /></Field>
      <Field label="Brand"><Select value={brand} onChange={(e) => setBrand(e.target.value)}>
        <option value="">—</option>{brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
      </Select></Field>
      <Field label="Page pictures (in page order by file name)">
        <input type="file" accept="image/*" multiple onChange={(e) => setFiles(Array.from(e.target.files || []))} />
      </Field>
      {err && <div className="sm:col-span-2"><Notice tone="bad">{err}</Notice></div>}
      <div className="sm:col-span-2"><Button onClick={save} disabled={!!busy}>{busy || 'Save catalogue'}</Button></div>
    </div>
  );
}
