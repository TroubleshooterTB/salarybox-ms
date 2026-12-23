'use client';

// Quote in a minute: find any past quote (by number, customer or product) and copy it onto this enquiry.
// Items, material choices and pictures come across; catalogue items take today's price; discounts are checked again.
import { useRouter } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button, Input } from '@ms/ui/components';
import { Copy } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';

interface Q { id: string; number: string | null; contact_name: string | null; city: string | null; amount_total: number | null; quote_date: string | null; salesperson_name: string | null }

export default function CopyQuote({ leadId }: { leadId: string }) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [q, setQ] = useState('');
  const [rows, setRows] = useState<Q[]>([]);
  const [busy, setBusy] = useState(''); const [err, setErr] = useState('');
  useEffect(() => {
    if (!open) return;
    const t = setTimeout(async () => {
      let r = supabase.from('sales_quote_list').select('id, number, contact_name, city, amount_total, quote_date, salesperson_name')
        .neq('lead_id', leadId).order('quote_date', { ascending: false }).limit(8);
      const s = q.trim().replace(/[%,()]/g, '');
      if (s.length >= 2) {
        // also match quotes that contain a product with this name
        const { data: ln } = await supabase.from('quote_lines').select('quote_id').ilike('description', `%${s}%`).limit(40);
        const ids = [...new Set(((ln as { quote_id: string }[]) || []).map((x) => x.quote_id))];
        r = r.or([`number.ilike.%${s}%`, `contact_name.ilike.%${s}%`, `city.ilike.%${s}%`, ids.length ? `id.in.(${ids.join(',')})` : ''].filter(Boolean).join(','));
      }
      const { data } = await r; setRows((data as Q[]) || []);
    }, 250);
    return () => clearTimeout(t);
  }, [q, open, leadId]);
  const copy = async (id: string) => {
    setBusy(id); setErr('');
    const { data, error } = await supabase.rpc('os_quote_copy_to', { p_quote: id, p_lead: leadId });
    setBusy('');
    if (error) return setErr(rpcError(error));
    router.push(`/sales/quotes/${data}`);
  };
  if (!open) return <Button size="sm" variant="ghost" onClick={() => setOpen(true)}><Copy className="h-3.5 w-3.5" /> Copy a past quote</Button>;
  return (
    <div className="mt-3 w-full rounded-ms border border-ms-line p-3">
      <div className="mb-2 flex items-center justify-between gap-2"><span className="text-sm font-semibold">Copy a past quote onto this enquiry</span>
        <button className="text-xs text-ms-muted" onClick={() => setOpen(false)}>Close</button></div>
      <Input autoFocus value={q} onChange={(e) => setQ(e.target.value)} placeholder="Quote number, customer, city or a product like “Reva swing”" />
      <ul className="mt-2 divide-y divide-ms-line/70">
        {rows.map((r) => (
          <li key={r.id} className="flex items-center justify-between gap-3 py-2 text-sm">
            <span className="min-w-0"><span className="font-semibold">{r.number}</span> · {r.contact_name}{r.city ? `, ${r.city}` : ''}
              <span className="block text-xs text-ms-muted">{r.quote_date} · {r.salesperson_name} · {money(r.amount_total)}</span></span>
            <Button size="sm" disabled={!!busy} onClick={() => copy(r.id)}>{busy === r.id ? 'Copying…' : 'Copy'}</Button>
          </li>
        ))}
        {rows.length === 0 && <li className="py-3 text-center text-xs text-ms-muted">No quotes found.</li>}
      </ul>
      {err && <p className="mt-2 text-xs text-ms-bad">{err}</p>}
      <p className="mt-2 text-[11px] text-ms-muted">Items, material choices and pictures are copied. Catalogue items take today&apos;s price, and discounts are checked again.</p>
    </div>
  );
}
